import Foundation
import AppIntents
import UniformTypeIdentifiers
import CueKeyCore

/// Standard AppIntent for Shortcuts & Back Tap ("轻点背面" / Action Button).
/// Accepts a screenshot directly from the "Take Screenshot" Shortcut action, runs on-device
/// vision OCR + geometric layout parsing in background without ever saving to Photos, and writes
/// the structured transcript into App Group shared cache for CueKeyKeyboard to read in < 1s.
public struct AnalyzeScreenshotIntent: AppIntent {
    public static var title: LocalizedStringResource = "CueKey 分析截图"
    public static var description = IntentDescription("使用本机离线视觉引擎识别聊天截图并写入分寸键盘共享缓存（绝不写入系统相册）。")
    public static var openAppWhenRun: Bool = false

    @Parameter(
        title: "截图",
        description: "自动衔接上一步「截屏」动作的输出",
        supportedTypeIdentifiers: ["public.image", "public.png", "public.jpeg"],
        inputConnectionBehavior: .connectToPreviousIntentResult
    )
    public var screenshot: IntentFile

    public static var parameterSummary: some ParameterSummary {
        Summary("静默分析 \(\.$screenshot)")
    }

    public init() {}

    public func perform() async throws -> some IntentResult {
        let imageData = screenshot.data
        guard !imageData.isEmpty else {
            return .result()
        }

        let parsed = try VisionChatOcrEngine.recognizeAndParse(
            imageData: imageData,
            maxWidth: VisionChatOcrEngine.defaultMaxWidth,
            grayscale: false
        )

        let cache = SharedScreenshotCache(
            transcript: parsed.formattedTranscript,
            detectedContactName: parsed.detectedContactName,
            timestamps: parsed.timestamps,
            totalCharCount: parsed.totalCharCount,
            looksLikeImageHeavy: parsed.looksLikeImageHeavy,
            isGroupChat: parsed.isGroupChat,
            capturedAtEpochMs: Int64(Date().timeIntervalSince1970 * 1000),
            sourceLabel: "Shortcuts"
        )
        CueKeySharedStore().saveScreenshotCache(cache)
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
    }
}
