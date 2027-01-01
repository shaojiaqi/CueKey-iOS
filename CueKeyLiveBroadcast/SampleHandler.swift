import Foundation
import ReplayKit
import CoreImage
import CoreGraphics
import CueKeyCore

/// Optional ReplayKit Broadcast Upload Extension for live screen reading.
/// Strict 50MB memory discipline:
/// - Zero LLM / network requests inside this extension.
/// - Samples 1 video frame every 2.0s inside `autoreleasepool`, downsampled to 640px RGB (~2.9MB transient)
///   so VisionChatOcrEngine retains full bubble background color + avatar column dual-signal accuracy.
/// - Applies relaxed live conversation gate (`hasLiveChatContent`) before persisting up to 6
///   recent deduplicated OTHER messages into App Group shared storage.
public final class SampleHandler: RPBroadcastSampleHandler {

    private lazy var sharedStore = CueKeySharedStore()
    private lazy var ciContext = CIContext(options: [
        .cacheIntermediates: false,
        .workingColorSpace: NSNull(),
        .priorityRequestLow: true
    ])
    private let ocrQueue = DispatchQueue(label: "chat.jiaqi.cuekey.live.ocr", qos: .utility)

    private let broadcastMaxWidth: Int = 640
    private let sampleIntervalSeconds: TimeInterval = 2.0
    private var lastProcessedTimestamp: TimeInterval = 0
    private var isProcessingFrame = false
    private var broadcastGeneration: UInt64 = 0
    private var isBroadcastStopped = false
    private var cachedSelfDisplayName: String = ""
    private let stateLock = NSLock()
    private var currentSnapshot = LiveScreenSnapshot()

    public override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        stateLock.lock()
        broadcastGeneration &+= 1
        isBroadcastStopped = false
        let activeGen = broadcastGeneration
        // Always start a brand-new session cleanly (never resurrect stale messages from a Jetsam-killed prior session!)
        let initial = LiveScreenSnapshot(
            isBroadcasting: true,
            heartbeatAtEpochMs: nowMs,
            updatedAtEpochMs: nowMs,
            detectedContactName: nil,
            formattedTranscript: "",
            recentOtherMessages: [],
            isGroupChat: false
        )
        currentSnapshot = initial
        stateLock.unlock()

        ocrQueue.async { [weak self] in
            guard let self else { return }
            let selfName = self.sharedStore.loadSelfProfile().displayName
            self.stateLock.lock()
            guard self.broadcastGeneration == activeGen, !self.isBroadcastStopped else {
                self.stateLock.unlock()
                return
            }
            self.cachedSelfDisplayName = selfName
            let snap = self.currentSnapshot
            self.stateLock.unlock()
            self.sharedStore.saveLiveScreenSnapshot(snap)
        }
    }

    public override func broadcastPaused() {
        persistStoppedState(clearCapturedMessages: false)
    }

    public override func broadcastResumed() {
        stateLock.lock()
        let activeGen = broadcastGeneration
        let stopped = isBroadcastStopped
        stateLock.unlock()
        guard !stopped else { return }
        updateHeartbeat(isBroadcasting: true, expectedGeneration: activeGen)
    }

    public override func broadcastFinished() {
        // Synchronously persist stopped state + post Darwin notification BEFORE returning,
        // because iOS may terminate the Broadcast Upload Extension immediately after broadcastFinished() returns.
        persistStoppedState(clearCapturedMessages: true)
    }

    public override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        // Strictly ignore audio frames; only process video frames on a 2s throttle.
        guard sampleBufferType == .video else { return }

        let now = Date().timeIntervalSince1970
        stateLock.lock()
        let shouldProcess = !isBroadcastStopped && !isProcessingFrame && (now - lastProcessedTimestamp >= sampleIntervalSeconds)
        let activeGen = broadcastGeneration
        if shouldProcess {
            isProcessingFrame = true
            lastProcessedTimestamp = now
        }
        stateLock.unlock()

        guard shouldProcess else { return }

        // Single-pass downsample directly via CIContext (eliminates redundant second CGContext bitmap copy)
        // and immediately purge CIContext caches to stay well below iOS's 50MB ReplayKit Jetsam cap.
        let downsampledFrame: CGImage? = autoreleasepool {
            defer { ciContext.clearCaches() }
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return nil }
            let width = CVPixelBufferGetWidth(pixelBuffer)
            let height = CVPixelBufferGetHeight(pixelBuffer)
            guard width > 0, height > 0 else { return nil }

            let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
            let scale = width > broadcastMaxWidth
                ? CGFloat(broadcastMaxWidth) / CGFloat(width)
                : 1.0
            let scaled = scale < 1.0
                ? ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                : ciImage

            return ciContext.createCGImage(scaled, from: scaled.extent)
        }

        guard let frameImage = downsampledFrame else {
            finishFrame()
            return
        }

        ocrQueue.async { [weak self] in
            guard let self else { return }
            defer { self.finishFrame() }

            autoreleasepool {
                let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
                do {
                    self.stateLock.lock()
                    let selfDisplayName = self.cachedSelfDisplayName
                    self.stateLock.unlock()
                    let parsed = try VisionChatOcrEngine.recognizeAndParse(
                        cgImage: frameImage,
                        maxWidth: self.broadcastMaxWidth,
                        grayscale: false,
                        alreadyPrepared: true,
                        selfDisplayName: selfDisplayName
                    )

                    let gatePassed = parsed.hasLiveChatContent
                    self.stateLock.lock()
                    // Race guard: if broadcastFinished() ran while OCR was in flight, NEVER resurrect isBroadcasting = true!
                    guard self.broadcastGeneration == activeGen, !self.isBroadcastStopped else {
                        self.stateLock.unlock()
                        return
                    }
                    var next = self.currentSnapshot
                    next.isBroadcasting = true
                    next.heartbeatAtEpochMs = nowMs

                    // Relaxed live conversation gate: accepts two-sided chats AND single-side text
                    // (e.g., SELF sent an image while OTHER sent text bubbles), filtering only system UI.
                    let cleanOtherMessages = parsed.latestOtherMessages
                        .filter { !ChatScreenshotLayoutParser.isOcrNoiseFragment($0) }
                    if gatePassed && !cleanOtherMessages.isEmpty {
                        let mergedOther = ChatScreenshotLayoutParser.mergeRecentOtherMessages(
                            existing: next.recentOtherMessages,
                            incoming: cleanOtherMessages,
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

                    self.sharedStore.saveLiveScreenSnapshot(next, notify: true)
                    let capturedCount = next.recentOtherMessages.count
                    self.sharedStore.saveLiveDiagnostics(
                        epochMs: nowMs,
                        lineCount: parsed.rawLineCount,
                        gatePassed: gatePassed,
                        status: capturedCount > 0
                            ? "监听中(已捕获\(capturedCount)条)"
                            : "监听中(识别\(parsed.rawLineCount)行·等待聊天气泡)"
                    )
                } catch {
                    self.updateHeartbeat(isBroadcasting: true, expectedGeneration: activeGen)
                    self.sharedStore.saveLiveDiagnostics(
                        epochMs: nowMs,
                        lineCount: 0,
                        gatePassed: false,
                        status: "OCR异常: \(error.localizedDescription)"
                    )
                }
            }
        }
    }

    private func finishFrame() {
        stateLock.lock()
        isProcessingFrame = false
        stateLock.unlock()
    }

    private func persistStoppedState(clearCapturedMessages: Bool) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        stateLock.lock()
        broadcastGeneration &+= 1
        if clearCapturedMessages {
            isBroadcastStopped = true
        }
        var next = currentSnapshot
        next.isBroadcasting = false
        next.heartbeatAtEpochMs = 0
        next.updatedAtEpochMs = nowMs
        if clearCapturedMessages {
            next.recentOtherMessages = []
            next.formattedTranscript = ""
            next.detectedContactName = nil
        }
        currentSnapshot = next
        stateLock.unlock()
        sharedStore.saveLiveScreenSnapshot(next, notify: true)
        sharedStore.saveLiveDiagnostics(
            epochMs: nowMs,
            lineCount: 0,
            gatePassed: false,
            status: "已停止直播"
        )
    }

    private func updateHeartbeat(isBroadcasting: Bool, expectedGeneration: UInt64) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        ocrQueue.async { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            guard self.broadcastGeneration == expectedGeneration, !self.isBroadcastStopped else {
                self.stateLock.unlock()
                return
            }
            var next = self.currentSnapshot
            next.isBroadcasting = isBroadcasting
            next.heartbeatAtEpochMs = isBroadcasting ? nowMs : 0
            if !isBroadcasting {
                next.updatedAtEpochMs = nowMs
            }
            self.currentSnapshot = next
            self.stateLock.unlock()
            self.sharedStore.saveLiveScreenSnapshot(next, notify: true)
        }
    }
}
