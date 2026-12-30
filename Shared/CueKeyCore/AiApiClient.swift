import Foundation

public struct ApiCallError: LocalizedError, Sendable {
    public let httpCode: Int?
    public let isRetryable: Bool
    public let friendlyMessage: String

    public init(httpCode: Int?, isRetryable: Bool, friendlyMessage: String) {
        self.httpCode = httpCode
        self.isRetryable = isRetryable
        self.friendlyMessage = friendlyMessage
    }

    public var errorDescription: String? { friendlyMessage }
}

public struct ConnectionTestResult: Equatable, Sendable {
    public let success: Bool
    public let latencyMs: Int64
    public let message: String

    public init(success: Bool, latencyMs: Int64, message: String) {
        self.success = success
        self.latencyMs = latencyMs
        self.message = message
    }
}

public protocol LlmGateway: Sendable {
    func chatCompletion(
        config: AiConfig,
        apiKey: String,
        systemPrompt: String,
        userPrompt: String,
        temperature: Double,
        maxTokens: Int,
        jsonMode: Bool
    ) async throws -> String

    func chatCompletionMessages(
        config: AiConfig,
        apiKey: String,
        messages: [ChatMessage],
        temperature: Double,
        maxTokens: Int
    ) async throws -> String

    func chatCompletionMessagesStream(
        config: AiConfig,
        apiKey: String,
        messages: [ChatMessage],
        temperature: Double,
        maxTokens: Int,
        onDelta: @escaping @Sendable (String) async -> Void
    ) async throws -> String

    func visionCompletion(
        config: AiConfig,
        apiKey: String,
        prompt: String,
        base64Jpeg: String,
        maxTokens: Int
    ) async throws -> String

    func jevSystemOneJudge(
        config: AiConfig,
        jevApiKey: String,
        mode: AssistMode,
        contextText: String,
        persona: PersonaProfile
    ) async throws -> String

    func testConnection(config: AiConfig, apiKey: String) async -> ConnectionTestResult

    func transcribeAudio(
        wavBytes: Data,
        config: AiConfig,
        apiKey: String
    ) async -> Result<String, Error>

    func consumeLastFailoverNotice() -> String?
}

public extension LlmGateway {
    func chatCompletionMessages(
        config: AiConfig,
        apiKey: String,
        messages: [ChatMessage],
        temperature: Double = 0.4,
        maxTokens: Int = 700
    ) async throws -> String {
        let sys = messages.first(where: { $0.role == AskAiSession.roleSystem })?.content ?? ""
        let user = messages.filter { $0.role != AskAiSession.roleSystem }
            .map { "\($0.role): \($0.content)" }
            .joined(separator: "\n")
        return try await chatCompletion(
            config: config,
            apiKey: apiKey,
            systemPrompt: sys,
            userPrompt: user,
            temperature: temperature,
            maxTokens: maxTokens,
            jsonMode: false
        )
    }

    func chatCompletionMessagesStream(
        config: AiConfig,
        apiKey: String,
        messages: [ChatMessage],
        temperature: Double = 0.4,
        maxTokens: Int = 700,
        onDelta: @escaping @Sendable (String) async -> Void
    ) async throws -> String {
        let full = try await chatCompletionMessages(
            config: config,
            apiKey: apiKey,
            messages: messages,
            temperature: temperature,
            maxTokens: maxTokens
        )
        await onDelta(full)
        return full
    }

    func transcribeAudio(wavBytes: Data, config: AiConfig, apiKey: String) async -> Result<String, Error> {
        .failure(ApiCallError(httpCode: nil, isRetryable: false, friendlyMessage: "ASR 未配置"))
    }

    func consumeLastFailoverNotice() -> String? { nil }
}

/// URLSession-based OpenAI-compatible + Jev Track B HTTP client with automatic primary -> fallback failover.
/// Security: API keys are sent strictly in the Authorization header and are never logged or echoed.
public final class AiApiClient: LlmGateway, @unchecked Sendable {
    private let session: URLSession
    private let lock = NSLock()
    private var lastFailoverNotice: String?

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 14
            cfg.timeoutIntervalForResource = 45
            cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.session = URLSession(configuration: cfg)
        }
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    public func consumeLastFailoverNotice() -> String? {
        lock.lock()
        defer { lock.unlock() }
        let current = lastFailoverNotice
        lastFailoverNotice = nil
        return current
    }

    private func setFailoverNotice(_ notice: String?) {
        lock.lock()
        defer { lock.unlock() }
        lastFailoverNotice = notice
    }

    public func chatCompletion(
        config: AiConfig,
        apiKey: String,
        systemPrompt: String,
        userPrompt: String,
        temperature: Double = 0.3,
        maxTokens: Int = 512,
        jsonMode: Bool = false
    ) async throws -> String {
        try await chatCompletionInternal(
            config: config,
            apiKey: apiKey,
            messages: [
                ChatMessage(role: AskAiSession.roleSystem, content: systemPrompt),
                ChatMessage(role: AskAiSession.roleUser, content: userPrompt)
            ],
            temperature: temperature,
            maxTokens: maxTokens,
            jsonMode: jsonMode
        )
    }

    public func chatCompletionMessages(
        config: AiConfig,
        apiKey: String,
        messages: [ChatMessage],
        temperature: Double = 0.4,
        maxTokens: Int = 700
    ) async throws -> String {
        try await chatCompletionInternal(
            config: config,
            apiKey: apiKey,
            messages: messages,
            temperature: temperature,
            maxTokens: maxTokens,
            jsonMode: false
        )
    }

    public func chatCompletionMessagesStream(
        config: AiConfig,
        apiKey: String,
        messages: [ChatMessage],
        temperature: Double = 0.4,
        maxTokens: Int = 700,
        onDelta: @escaping @Sendable (String) async -> Void
    ) async throws -> String {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw ApiCallError(httpCode: nil, isRetryable: false, friendlyMessage: "尚未配置 API Key，请先在主 App「模型与语音」页填写。")
        }
        let primaryModel = config.textModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? AiConfig.defaultTextModel
            : config.textModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let endpoint = Self.normalizeChatEndpoint(config.baseUrl)
        guard let url = URL(string: endpoint) else {
            throw ApiCallError(httpCode: nil, isRetryable: false, friendlyMessage: "Base URL 地址无效，请在「模型与语音」页检查。")
        }

        let msgPayload: [[String: Any]] = messages.map { ["role": $0.role, "content": $0.content] }
        var bodyDict = buildChatRequestBody(
            model: primaryModel,
            messages: msgPayload,
            temperature: temperature,
            maxTokens: maxTokens,
            jsonMode: false,
            includeDisableThinking: config.disableThinking
        )
        bodyDict["stream"] = true

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: bodyDict)

        do {
            let (bytes, response) = try await session.bytes(for: request)
            try Task.checkCancellation()
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(code) else {
                let mapped = mapHttpFailure(code: code, rawBody: "", prefix: "对话请求失败")
                // Non-retryable (e.g., 401/403/404): fail fast immediately — NEVER triple-request!
                guard mapped.isRetryable else {
                    throw mapped
                }
                let fallbackModel = config.fallbackTextModel.trimmingCharacters(in: .whitespacesAndNewlines)
                if !fallbackModel.isEmpty, fallbackModel != primaryModel {
                    let full = try await executeChatWithModel(
                        config: config,
                        apiKey: key,
                        model: fallbackModel,
                        messages: messages,
                        temperature: temperature,
                        maxTokens: maxTokens,
                        jsonMode: false
                    )
                    setFailoverNotice("主模型繁忙 · 已自动切至高速备用")
                    await onDelta(full)
                    return full
                }
                throw mapped
            }

            var accumulated = ""
            var lastEmitCount = 0
            for try await line in bytes.lines {
                try Task.checkCancellation()
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed.hasPrefix("data:") else { continue }
                let payload = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
                if payload == "[DONE]" { break }
                guard let data = payload.data(using: .utf8),
                      let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      let choices = root["choices"] as? [[String: Any]],
                      let delta = choices.first?["delta"] as? [String: Any],
                      let piece = delta["content"] as? String,
                      !piece.isEmpty else {
                    continue
                }
                accumulated.append(piece)
                if accumulated.count - lastEmitCount >= 6 {
                    lastEmitCount = accumulated.count
                    await onDelta(accumulated)
                }
            }
            try Task.checkCancellation()
            let final = accumulated.trimmingCharacters(in: .whitespacesAndNewlines)
            if !final.isEmpty {
                await onDelta(final)
                return final
            }
            let full = try await executeChatWithModel(
                config: config,
                apiKey: key,
                model: primaryModel,
                messages: messages,
                temperature: temperature,
                maxTokens: maxTokens,
                jsonMode: false
            )
            await onDelta(full)
            return full
        } catch {
            if Task.isCancelled || error is CancellationError { throw error }
            // Gate fallback strictly on retryable errors or transient transport failures (never retry 401/403!)
            let shouldFallback: Bool
            if let apiErr = error as? ApiCallError {
                shouldFallback = apiErr.isRetryable
            } else {
                shouldFallback = (error is URLError)
            }
            let fallbackModel = config.fallbackTextModel.trimmingCharacters(in: .whitespacesAndNewlines)
            if shouldFallback, !fallbackModel.isEmpty, fallbackModel != primaryModel {
                let full = try await executeChatWithModel(
                    config: config,
                    apiKey: key,
                    model: fallbackModel,
                    messages: messages,
                    temperature: temperature,
                    maxTokens: maxTokens,
                    jsonMode: false
                )
                setFailoverNotice("主模型繁忙 · 已自动切至高速备用")
                await onDelta(full)
                return full
            }
            throw error
        }
    }

    private func chatCompletionInternal(
        config: AiConfig,
        apiKey: String,
        messages: [ChatMessage],
        temperature: Double,
        maxTokens: Int,
        jsonMode: Bool
    ) async throws -> String {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw ApiCallError(httpCode: nil, isRetryable: false, friendlyMessage: "尚未配置 API Key，请先在主 App「模型与语音」页填写。")
        }
        let primaryModel = config.textModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? AiConfig.defaultTextModel
            : config.textModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackModel = config.fallbackTextModel.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            return try await executeChatWithModel(
                config: config,
                apiKey: key,
                model: primaryModel,
                messages: messages,
                temperature: temperature,
                maxTokens: maxTokens,
                jsonMode: jsonMode
            )
        } catch let primaryErr as ApiCallError {
            if primaryErr.isRetryable && !fallbackModel.isEmpty && fallbackModel != primaryModel {
                do {
                    let result = try await executeChatWithModel(
                        config: config,
                        apiKey: key,
                        model: fallbackModel,
                        messages: messages,
                        temperature: temperature,
                        maxTokens: maxTokens,
                        jsonMode: jsonMode
                    )
                    setFailoverNotice("主模型繁忙 · 已自动切至高速备用")
                    return result
                } catch let fallbackErr as ApiCallError {
                    throw ApiCallError(
                        httpCode: fallbackErr.httpCode,
                        isRetryable: fallbackErr.isRetryable,
                        friendlyMessage: "主备模型均暂时不可用：\(fallbackErr.friendlyMessage)"
                    )
                }
            }
            throw primaryErr
        }
    }

    private func executeChatWithModel(
        config: AiConfig,
        apiKey: String,
        model: String,
        messages: [ChatMessage],
        temperature: Double,
        maxTokens: Int,
        jsonMode: Bool
    ) async throws -> String {
        let endpoint = Self.normalizeChatEndpoint(config.baseUrl)
        let msgPayload: [[String: Any]] = messages.map { ["role": $0.role, "content": $0.content] }

        let bodyDict = buildChatRequestBody(
            model: model,
            messages: msgPayload,
            temperature: temperature,
            maxTokens: maxTokens,
            jsonMode: jsonMode,
            includeDisableThinking: config.disableThinking
        )

        let first = try await executePost(urlString: endpoint, apiKey: apiKey, jsonObject: bodyDict)
        if first.isSuccess {
            return try extractAssistantContent(first.body)
        }

        if first.code == 400 && (config.disableThinking || jsonMode) {
            let retryDict = buildChatRequestBody(
                model: model,
                messages: msgPayload,
                temperature: temperature,
                maxTokens: maxTokens,
                jsonMode: false,
                includeDisableThinking: false
            )
            let retry = try await executePost(urlString: endpoint, apiKey: apiKey, jsonObject: retryDict)
            if retry.isSuccess {
                return try extractAssistantContent(retry.body)
            }
            throw mapHttpFailure(code: retry.code, rawBody: retry.body)
        }

        throw mapHttpFailure(code: first.code, rawBody: first.body)
    }

    public func visionCompletion(
        config: AiConfig,
        apiKey: String,
        prompt: String,
        base64Jpeg: String,
        maxTokens: Int = 600
    ) async throws -> String {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw ApiCallError(httpCode: nil, isRetryable: false, friendlyMessage: "尚未配置 API Key，请先在主 App「模型与语音」页填写。")
        }
        let endpoint = Self.normalizeChatEndpoint(config.baseUrl)
        let visionModel = config.visionModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? AiConfig.defaultVisionModel
            : config.visionModel.trimmingCharacters(in: .whitespacesAndNewlines)

        let messages: [[String: Any]] = [
            [
                "role": "user",
                "content": [
                    [
                        "type": "image_url",
                        "image_url": ["url": "data:image/jpeg;base64,\(base64Jpeg)"]
                    ],
                    [
                        "type": "text",
                        "text": prompt
                    ]
                ]
            ]
        ]

        let bodyDict = buildChatRequestBody(
            model: visionModel,
            messages: messages,
            temperature: 0.2,
            maxTokens: maxTokens,
            jsonMode: false,
            includeDisableThinking: config.disableThinking
        )

        let first = try await executePost(urlString: endpoint, apiKey: key, jsonObject: bodyDict)
        if first.isSuccess {
            return try extractAssistantContent(first.body)
        }
        if first.code == 400 && config.disableThinking {
            let retryDict = buildChatRequestBody(
                model: visionModel,
                messages: messages,
                temperature: 0.2,
                maxTokens: maxTokens,
                jsonMode: false,
                includeDisableThinking: false
            )
            let retry = try await executePost(urlString: endpoint, apiKey: key, jsonObject: retryDict)
            if retry.isSuccess {
                return try extractAssistantContent(retry.body)
            }
            throw mapHttpFailure(code: retry.code, rawBody: retry.body, prefix: "截图识图失败")
        }
        throw mapHttpFailure(code: first.code, rawBody: first.body, prefix: "截图识图失败")
    }

    public func jevSystemOneJudge(
        config: AiConfig,
        jevApiKey: String,
        mode: AssistMode,
        contextText: String,
        persona: PersonaProfile
    ) async throws -> String {
        let base = config.jevBaseUrl.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let key = jevApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = config.jevModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty, !key.isEmpty, !model.isEmpty else {
            throw ApiCallError(httpCode: nil, isRetryable: false, friendlyMessage: "Jev systemone 配置不完整")
        }
        let endpoint = base.hasSuffix("/v1/systemone") ? base : "\(base)/v1/systemone"
        let payload: [String: Any] = [
            "model": model,
            "mode": mode.rawValue.lowercased(),
            "text": contextText,
            "persona": [
                "name": persona.name,
                "relationship": persona.relationshipStage,
                "taboos": persona.preferencesAndTaboos,
                "positioning": persona.myPositioning
            ]
        ]
        let response = try await executePost(urlString: endpoint, apiKey: key, jsonObject: payload)
        if !response.isSuccess {
            throw mapHttpFailure(code: response.code, rawBody: response.body, prefix: "Jev 研判接口失败")
        }
        return response.body
    }

    public func testConnection(config: AiConfig, apiKey: String) async -> ConnectionTestResult {
        let start = Date()
        do {
            let reply = try await chatCompletion(
                config: config,
                apiKey: apiKey,
                systemPrompt: "你是一个连通性测试助手。",
                userPrompt: "请只回复：OK",
                temperature: 0.0,
                maxTokens: 16,
                jsonMode: false
            )
            let latencyMs = Int64(Date().timeIntervalSince(start) * 1000)
            let failover = consumeLastFailoverNotice()
            let extra = failover.map { "（\($0)）" } ?? ""
            let shortReply = String(reply.trimmingCharacters(in: .whitespacesAndNewlines).prefix(24))
            return ConnectionTestResult(
                success: true,
                latencyMs: latencyMs,
                message: "连接成功（\(latencyMs)ms）：\(shortReply)\(extra)"
            )
        } catch {
            let latencyMs = Int64(Date().timeIntervalSince(start) * 1000)
            return ConnectionTestResult(
                success: false,
                latencyMs: latencyMs,
                message: error.localizedDescription
            )
        }
    }

    public func transcribeAudio(
        wavBytes: Data,
        config: AiConfig,
        apiKey: String
    ) async -> Result<String, Error> {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            return .failure(ApiCallError(httpCode: nil, isRetryable: false, friendlyMessage: "尚未配置 API Key，无法调用云端语音识别。"))
        }
        guard wavBytes.count > WavEncoder.headerSizeBytes else {
            return .failure(ApiCallError(httpCode: nil, isRetryable: false, friendlyMessage: "录音数据为空，请重试。"))
        }

        let endpoint = Self.normalizeAudioTranscriptionsEndpoint(config.baseUrl)
        guard let url = URL(string: endpoint) else {
            return .failure(ApiCallError(httpCode: nil, isRetryable: false, friendlyMessage: "Base URL 格式无效"))
        }

        let model = config.asrModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? AiConfig.defaultAsrModel
            : config.asrModel.trimmingCharacters(in: .whitespacesAndNewlines)

        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()
        body.append(contentsOf: "--\(boundary)\r\n".utf8)
        body.append(contentsOf: "Content-Disposition: form-data; name=\"model\"\r\n\r\n".utf8)
        body.append(contentsOf: "\(model)\r\n".utf8)

        body.append(contentsOf: "--\(boundary)\r\n".utf8)
        body.append(contentsOf: "Content-Disposition: form-data; name=\"file\"; filename=\"voice.wav\"\r\n".utf8)
        body.append(contentsOf: "Content-Type: audio/wav\r\n\r\n".utf8)
        body.append(wavBytes)
        body.append(contentsOf: "\r\n--\(boundary)--\r\n".utf8)

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 20 // 2 attempts <= 40.5s, strictly within keyboard's 45s processing freshness window
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body

        var lastError: Error?
        for attempt in 1...2 {
            do {
                let (data, response) = try await session.data(for: req)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                let raw = String(data: data, encoding: .utf8) ?? ""
                guard (200...299).contains(code) else {
                    let mapped = mapHttpFailure(code: code, rawBody: raw, prefix: "语音识别失败")
                    if attempt == 1 && mapped.isRetryable {
                        lastError = mapped
                        try? await Task.sleep(nanoseconds: 450_000_000)
                        continue
                    }
                    return .failure(mapped)
                }
                let parsedText = extractTranscriptionText(raw)
                let finalText = config.voiceAutoCleanFillers
                    ? VoiceFillerCleaner.clean(parsedText)
                    : VoiceFillerCleaner.stripAsrTagsOnly(parsedText)
                if finalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return .failure(ApiCallError(httpCode: nil, isRetryable: false, friendlyMessage: "未识别到清晰人声，请靠近麦克风重试。"))
                }
                return .success(finalText)
            } catch let urlErr as URLError {
                let msg = urlErr.code == .timedOut
                    ? "语音识别响应超时，请稍后重试"
                    : "网络连接异常，无法调用云端语音识别"
                let mapped = ApiCallError(httpCode: nil, isRetryable: true, friendlyMessage: msg)
                if attempt == 1 {
                    lastError = mapped
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    continue
                }
                return .failure(mapped)
            } catch {
                return .failure(error)
            }
        }
        return .failure(lastError ?? ApiCallError(httpCode: nil, isRetryable: true, friendlyMessage: "语音识别响应超时，请稍后重试"))
    }

    // MARK: - Helpers

    public static func normalizeChatEndpoint(_ baseUrl: String) -> String {
        let trimmed = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let clean = trimmed.isEmpty ? AiConfig.defaultSiliconFlowBaseUrl : trimmed
        if clean.hasSuffix("/chat/completions") { return clean }
        if clean.hasSuffix("/v1") { return "\(clean)/chat/completions" }
        return "\(clean)/v1/chat/completions"
    }

    public static func normalizeAudioTranscriptionsEndpoint(_ baseUrl: String) -> String {
        let trimmed = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let clean = trimmed.isEmpty ? AiConfig.defaultSiliconFlowBaseUrl : trimmed
        if clean.hasSuffix("/audio/transcriptions") { return clean }
        if clean.hasSuffix("/chat/completions") {
            return clean.replacingOccurrences(of: "/chat/completions", with: "/audio/transcriptions")
        }
        if clean.hasSuffix("/v1") { return "\(clean)/audio/transcriptions" }
        return "\(clean)/v1/audio/transcriptions"
    }

    private func buildChatRequestBody(
        model: String,
        messages: [[String: Any]],
        temperature: Double,
        maxTokens: Int,
        jsonMode: Bool,
        includeDisableThinking: Bool
    ) -> [String: Any] {
        var dict: [String: Any] = [
            "model": model,
            "messages": messages,
            "temperature": temperature,
            "max_tokens": maxTokens
        ]
        if jsonMode {
            dict["response_format"] = ["type": "json_object"]
        }
        if includeDisableThinking {
            dict["enable_thinking"] = false
        }
        return dict
    }

    private struct HttpResult {
        let code: Int
        let isSuccess: Bool
        let body: String
    }

    private func executePost(
        urlString: String,
        apiKey: String,
        jsonObject: [String: Any]
    ) async throws -> HttpResult {
        guard let url = URL(string: urlString) else {
            throw ApiCallError(httpCode: nil, isRetryable: false, friendlyMessage: "Base URL 地址无效，请在「模型与语音」页检查。")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: jsonObject)

        do {
            let (data, response) = try await session.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let body = String(data: data, encoding: .utf8) ?? ""
            return HttpResult(code: code, isSuccess: (200...299).contains(code), body: body)
        } catch let urlErr as URLError {
            switch urlErr.code {
            case .timedOut:
                throw ApiCallError(httpCode: nil, isRetryable: true, friendlyMessage: "模型响应超时，请稍后重试或配置备用模型")
            case .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost:
                throw ApiCallError(httpCode: nil, isRetryable: true, friendlyMessage: "无法连接到模型服务，请检查网络或 Base URL")
            default:
                throw ApiCallError(httpCode: nil, isRetryable: true, friendlyMessage: "网络波动导致请求中断，请稍后重试")
            }
        }
    }

    private func mapHttpFailure(code: Int, rawBody: String, prefix: String = "生成失败") -> ApiCallError {
        let retryable = code == 429 || (500...599).contains(code)
        let reason: String
        switch code {
        case 401, 403:
            reason = "API Key 无效或额度不足，请在「模型与语音」页检查密钥"
        case 404:
            reason = "模型名称或端点地址不存在，请在「模型与语音」页核对"
        case 429:
            reason = "请求过于频繁或触发限流（HTTP 429），请稍候重试"
        case 500...599:
            reason = "模型服务端暂时繁忙（HTTP \(code)），请稍后重试"
        default:
            let safe = extractSafeMessage(rawBody)
            reason = safe.isEmpty ? "\(prefix)（HTTP \(code)）" : "\(prefix)（HTTP \(code)）：\(safe)"
        }
        return ApiCallError(httpCode: code, isRetryable: retryable, friendlyMessage: reason)
    }

    private func extractAssistantContent(_ rawJson: String) throws -> String {
        guard let data = rawJson.data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any] else {
            throw ApiCallError(httpCode: nil, isRetryable: false, friendlyMessage: "模型返回格式异常，请重试")
        }
        if let str = message["content"] as? String {
            return str.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let parts = message["content"] as? [[String: Any]] {
            return parts.compactMap { $0["text"] as? String }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    private func extractTranscriptionText(_ rawBody: String) -> String {
        let trimmed = rawBody.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if let data = trimmed.data(using: .utf8),
           let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let text = root["text"] as? String {
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    private func extractSafeMessage(_ rawBody: String) -> String {
        guard let data = rawBody.data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return ""
        }
        let msg = ((root["error"] as? [String: Any])?["message"] as? String)
            ?? (root["message"] as? String)
            ?? ""
        let redacted = msg.replacingOccurrences(of: "sk-[A-Za-z0-9_-]{8,}", with: "[REDACTED]", options: .regularExpression)
        return String(redacted.prefix(80))
    }
}
