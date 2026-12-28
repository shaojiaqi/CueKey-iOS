import Foundation
import ReplayKit
import CoreImage
import CoreGraphics
import CueKeyCore

/// Optional ReplayKit Broadcast Upload Extension for live screen reading.
/// Strict 50MB memory discipline:
/// - Zero LLM / network requests inside this extension.
/// - Samples 1 video frame every 2.0s inside `autoreleasepool`, downsampled to 720px grayscale.
/// - Applies two-sided conversation gate (`hasTwoSidedConversation`) before persisting up to 6
///   recent deduplicated OTHER messages into App Group shared storage.
public final class SampleHandler: RPBroadcastSampleHandler {

    private let sharedStore = CueKeySharedStore()
    private let ciContext = CIContext(options: [
        .cacheIntermediates: false,
        .workingColorSpace: NSNull()
    ])
    private let ocrQueue = DispatchQueue(label: "com.shaojiaqi.cuekey.live.ocr", qos: .utility)

    private let sampleIntervalSeconds: TimeInterval = 2.0
    private var lastProcessedTimestamp: TimeInterval = 0
    private var isProcessingFrame = false
    private let stateLock = NSLock()
    private var currentSnapshot = LiveScreenSnapshot()

    public override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        var initial = sharedStore.loadLiveScreenSnapshot() ?? LiveScreenSnapshot()
        initial.isBroadcasting = true
        initial.heartbeatAtEpochMs = nowMs
        currentSnapshot = initial
        sharedStore.saveLiveScreenSnapshot(initial)
    }

    public override func broadcastPaused() {
        updateHeartbeat(isBroadcasting: false)
    }

    public override func broadcastResumed() {
        updateHeartbeat(isBroadcasting: true)
    }

    public override func broadcastFinished() {
        updateHeartbeat(isBroadcasting: false)
    }

    public override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        // Strictly ignore audio frames; only process video frames on a 2s throttle.
        guard sampleBufferType == .video else { return }

        let now = Date().timeIntervalSince1970
        stateLock.lock()
        let shouldProcess = !isProcessingFrame && (now - lastProcessedTimestamp >= sampleIntervalSeconds)
        if shouldProcess {
            isProcessingFrame = true
            lastProcessedTimestamp = now
        }
        stateLock.unlock()

        guard shouldProcess else { return }

        // Extract and immediately downsample pixel buffer inside autoreleasepool so CVPixelBuffer is released fast.
        let downsampledGray: CGImage? = autoreleasepool {
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return nil }
            let width = CVPixelBufferGetWidth(pixelBuffer)
            let height = CVPixelBufferGetHeight(pixelBuffer)
            guard width > 0, height > 0 else { return nil }

            let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
            let scale = width > VisionChatOcrEngine.defaultMaxWidth
                ? CGFloat(VisionChatOcrEngine.defaultMaxWidth) / CGFloat(width)
                : 1.0
            let scaled = scale < 1.0
                ? ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                : ciImage

            guard let cgImg = ciContext.createCGImage(scaled, from: scaled.extent) else { return nil }
            return VisionChatOcrEngine.resize(
                cgImage: cgImg,
                maxWidth: VisionChatOcrEngine.defaultMaxWidth,
                grayscale: true
            ) ?? cgImg
        }

        guard let frameImage = downsampledGray else {
            finishFrame()
            return
        }

        ocrQueue.async { [weak self] in
            guard let self else { return }
            defer { self.finishFrame() }

            autoreleasepool {
                let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
                do {
                    let parsed = try VisionChatOcrEngine.recognizeAndParse(
                        cgImage: frameImage,
                        maxWidth: VisionChatOcrEngine.defaultMaxWidth,
                        grayscale: true
                    )

                    self.stateLock.lock()
                    var next = self.currentSnapshot
                    next.isBroadcasting = true
                    next.heartbeatAtEpochMs = nowMs

                    // Conversation gate: only persist chat transcript when BOTH OTHER and SELF bubbles exist.
                    if parsed.hasTwoSidedConversation {
                        let mergedOther = ChatScreenshotLayoutParser.mergeRecentOtherMessages(
                            existing: next.recentOtherMessages,
                            incoming: parsed.latestOtherMessages,
                            limit: 6
                        )
                        next.updatedAtEpochMs = nowMs
                        next.detectedContactName = parsed.detectedContactName ?? next.detectedContactName
                        next.formattedTranscript = parsed.formattedTranscript
                        next.recentOtherMessages = mergedOther
                        next.isGroupChat = parsed.isGroupChat
                    }
                    self.currentSnapshot = next
                    self.stateLock.unlock()

                    self.sharedStore.saveLiveScreenSnapshot(next)
                } catch {
                    self.updateHeartbeat(isBroadcasting: true)
                }
            }
        }
    }

    private func finishFrame() {
        stateLock.lock()
        isProcessingFrame = false
        stateLock.unlock()
    }

    private func updateHeartbeat(isBroadcasting: Bool) {
        stateLock.lock()
        var next = currentSnapshot
        next.isBroadcasting = isBroadcasting
        next.heartbeatAtEpochMs = Int64(Date().timeIntervalSince1970 * 1000)
        currentSnapshot = next
        stateLock.unlock()
        sharedStore.saveLiveScreenSnapshot(next)
    }
}
