import Foundation
import AppIntents
import UniformTypeIdentifiers
import CueKeyCore

/// Standard AppIntent for Apple Shortcuts & Back Tap ("轻点背面" / Action Button).
/// Accepts a screenshot directly from the "Take Screenshot" Shortcut action, runs Apple Vision
/// on-device OCR + geometric layout parsing in background without ever saving to Photos, and writes
/// the structured transcript into App Group shared cache for CueKeyKeyboard to read in < 1s.
public struct AnalyzeScreenshotIntent: AppIntent {
    public static var title: LocalizedStringResource = "CueKey 分析截图"
    public static var description = IntentDescription("使用 Apple Vision 离线识别聊天截图并写入分寸键盘共享缓存（绝不写入系统相册）。")
    public static var openAppWhenRun: Bool = false

    @Parameter(
        title: "截图",
        description: "将快捷指令「截屏」动作的输出连接到此处",
        supportedTypeIdentifiers: ["public.image", "public.png", "public.jpeg"]
    )
    public var screenshot: IntentFile

    public init() {}

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let imageData = screenshot.data
        guard !imageData.isEmpty else {
            return .result(dialog: "截图数据为空，请确认已将「截屏」输出传给 CueKey。")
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

        let contactHint = parsed.detectedContactName.map { "「\($0)」" } ?? ""
        return .result(dialog: "CueKey 已离线提取\(contactHint)共 \(parsed.messages.count) 条消息，请回到分寸键盘点按「读快捷指令/截图」。")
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
