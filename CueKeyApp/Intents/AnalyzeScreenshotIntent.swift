import Foundation
import AppIntents
import UniformTypeIdentifiers
import os
import CueKeyCore

/// Standard AppIntent for Shortcuts & Back Tap ("轻点背面" / Action Button).
/// Accepts a screenshot directly from the "Take Screenshot" Shortcut action, runs on-device
/// vision OCR + geometric layout parsing in background without ever saving to Photos, and writes
/// the structured transcript into App Group shared cache for CueKeyKeyboard to read in < 1s.
public struct AnalyzeScreenshotIntent: AppIntent {
    private static let logger = Logger(subsystem: "chat.jiaqi.cuekey", category: "AnalyzeScreenshotIntent")

    public static var title: LocalizedStringResource = "CueKey 分析截图"
    public static var description = IntentDescription("使用本机离线视觉引擎识别聊天截图并写入分寸键盘共享缓存（绝不写入系统相册）。")
    public static var openAppWhenRun: Bool = false
    public static var isDiscoverable: Bool = true

    @Parameter(
        title: "截图",
        description: "自动衔接上一步「截屏」动作的输出",
        supportedTypeIdentifiers: ["public.image", "public.png", "public.jpeg", "public.heic", "public.heif"],
        inputConnectionBehavior: .connectToPreviousIntentResult
    )
    public var screenshot: IntentFile

    public static var parameterSummary: some ParameterSummary {
        Summary("静默分析 \(\.$screenshot)")
    }

    public init() {}

    public func perform() async throws -> some IntentResult {
        let store = CueKeySharedStore()
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        Self.logger.notice("AnalyzeScreenshotIntent.perform() invoked")

        let imageData = loadScreenshotDataSafely(from: screenshot)
        guard !imageData.isEmpty else {
            Self.logger.error("AnalyzeScreenshotIntent received empty screenshot data")
            store.updateIpcDiagnostics { diag in
                diag.lastShortcutRunEpochMs = nowMs
                diag.lastShortcutStatus = "失败: 未收到截图数据(请检查快捷指令输入连接)"
            }
            CueKeyDarwinNotifier.shared.post(.screenshotUpdated)
            return .result()
        }

        do {
            let rawLines = try VisionChatOcrEngine.recognizeLines(
                imageData: imageData,
                maxWidth: VisionChatOcrEngine.defaultMaxWidth,
                grayscale: false
            )
            let selfDisplayName = store.loadSelfProfile().displayName
            let parsed = ChatScreenshotLayoutParser.parse(rawLines, selfDisplayName: selfDisplayName)

            // Shortcuts screenshot MUST NEVER drop single-sided or minimal text via conversation gates.
            let finalTranscript: String
            let finalCharCount: Int
            if !parsed.formattedTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                finalTranscript = parsed.formattedTranscript
                finalCharCount = max(parsed.totalCharCount, finalTranscript.count)
            } else if !rawLines.isEmpty {
                let fallbackText = rawLines
                    .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .map { "[对方] \($0)" }
                    .joined(separator: "\n")
                finalTranscript = fallbackText
                finalCharCount = fallbackText.count
            } else {
                finalTranscript = ""
                finalCharCount = 0
            }

            guard !finalTranscript.isEmpty else {
                Self.logger.notice("AnalyzeScreenshotIntent OCR returned 0 text lines")
                store.updateIpcDiagnostics { diag in
                    diag.lastShortcutRunEpochMs = nowMs
                    diag.lastShortcutStatus = "失败: 截图(\(imageData.count / 1024)KB)未识别出文字"
                }
                CueKeyDarwinNotifier.shared.post(.screenshotUpdated)
                return .result()
            }

            let cache = SharedScreenshotCache(
                transcript: finalTranscript,
                detectedContactName: parsed.detectedContactName,
                timestamps: parsed.timestamps,
                totalCharCount: finalCharCount,
                looksLikeImageHeavy: parsed.looksLikeImageHeavy,
                isGroupChat: parsed.isGroupChat,
                capturedAtEpochMs: nowMs,
                sourceLabel: "Shortcuts"
            )
            store.saveScreenshotCache(cache, notify: true)
            store.updateIpcDiagnostics { diag in
                diag.lastShortcutRunEpochMs = nowMs
                diag.lastShortcutStatus = "成功: \(finalCharCount)字(\(rawLines.count)行)"
            }
            Self.logger.notice("AnalyzeScreenshotIntent succeeded: \(finalCharCount) chars, \(rawLines.count) lines")
        } catch {
            Self.logger.error("AnalyzeScreenshotIntent OCR failed")
            store.updateIpcDiagnostics { diag in
                diag.lastShortcutRunEpochMs = nowMs
                diag.lastShortcutStatus = "失败: \(error.localizedDescription)"
            }
            CueKeyDarwinNotifier.shared.post(.screenshotUpdated)
        }
        return .result()
    }

    private func loadScreenshotDataSafely(from file: IntentFile) -> Data {
        if !file.data.isEmpty {
            return file.data
        }
        if let url = file.fileURL {
            let scoped = url.startAccessingSecurityScopedResource()
            defer {
                if scoped { url.stopAccessingSecurityScopedResource() }
            }
            if let mapped = try? Data(contentsOf: url, options: .mappedIfSafe), !mapped.isEmpty {
                return mapped
            }
            if let raw = try? Data(contentsOf: url), !raw.isEmpty {
                return raw
            }
        }
        return Data()
    }
}

public struct StopVoiceRecordingIntent: AppIntent {
    public static var title: LocalizedStringResource = "CueKey 停止后台语音"
    public static var description = IntentDescription("静默停止当前后台语音录音并立即触发转写，无需切换界面。")
    public static var openAppWhenRun: Bool = false

    public init() {}

    public func perform() async throws -> some IntentResult {
        let store = CueKeySharedStore()
        let cmd = BackgroundVoiceCommand(action: .stop, mode: .direct)
        store.saveVoiceCommand(cmd)
        CueKeyDarwinNotifier.shared.post(.voiceRequestStop)
        return .result()
    }
}

public struct CueKeyShortcutsProvider: AppShortcutsProvider {
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AnalyzeScreenshotIntent(),
            phrases: [
                "用 \(.applicationName) 分析截图",
                "使用 \(.applicationName) 读取聊天截图",
                "Analyze screenshot with \(.applicationName)"
            ],
            shortTitle: "CueKey 分析截图",
            systemImageName: "text.viewfinder"
        )
        AppShortcut(
            intent: StopVoiceRecordingIntent(),
            phrases: [
                "用 \(.applicationName) 停止语音",
                "Stop voice with \(.applicationName)"
            ],
            shortTitle: "停止后台语音",
            systemImageName: "stop.circle"
        )
    }
}
