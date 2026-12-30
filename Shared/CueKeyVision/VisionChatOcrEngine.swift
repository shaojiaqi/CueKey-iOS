import Foundation
import CoreGraphics
import ImageIO
import Vision
import CueKeyCore

/// Low-memory on-device Apple Vision OCR engine shared by Shortcuts AppIntent and ReplayKit Broadcast Extension.
/// Always downsamples to `maxWidth` (default 720px) inside an `autoreleasepool` to stay well inside
/// iOS 50MB extension memory limits, and performs dual-signal pixel tone classification:
///   Signal A: Bubble fill chroma & canvas contrast around each OCR text bounding box
///   Signal B: Left/right avatar column presence fallback (for monochrome/grayscale or low-chroma themes)
public enum VisionChatOcrEngine {
    public static let defaultMaxWidth: Int = 720
    public static let recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR", "fr-FR", "es-ES", "de-DE"]
    private static let toneSampleMaxWidth: Int = 360

    public static func recognizeAndParse(
        imageData: Data,
        maxWidth: Int = defaultMaxWidth,
        grayscale: Bool = false,
        selfDisplayName: String? = nil
    ) throws -> ParsedChatScreenshot {
        let lines = try recognizeLines(imageData: imageData, maxWidth: maxWidth, grayscale: grayscale)
        return ChatScreenshotLayoutParser.parse(lines, selfDisplayName: selfDisplayName)
    }

    public static func recognizeAndParse(
        cgImage: CGImage,
        maxWidth: Int = defaultMaxWidth,
        grayscale: Bool = false,
        alreadyPrepared: Bool = false,
        selfDisplayName: String? = nil
    ) throws -> ParsedChatScreenshot {
        let lines = try recognizeLines(
            cgImage: cgImage,
            maxWidth: maxWidth,
            grayscale: grayscale,
            alreadyPrepared: alreadyPrepared
        )
        return ChatScreenshotLayoutParser.parse(lines, selfDisplayName: selfDisplayName)
    }

    public static func recognizeLines(
        imageData: Data,
        maxWidth: Int = defaultMaxWidth,
        grayscale: Bool = false
    ) throws -> [OcrTextLine] {
        try autoreleasepool {
            guard let downsampled = downsample(imageData: imageData, maxWidth: maxWidth, grayscale: grayscale) else {
                throw NSError(domain: "VisionChatOcrEngine", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法解码截图图像"])
            }
            return try runVisionRequest(on: downsampled)
        }
    }

    public static func recognizeLines(
        cgImage: CGImage,
        maxWidth: Int = defaultMaxWidth,
        grayscale: Bool = false,
        alreadyPrepared: Bool = false
    ) throws -> [OcrTextLine] {
        try autoreleasepool {
            let prepared = alreadyPrepared
                ? cgImage
                : (resize(cgImage: cgImage, maxWidth: maxWidth, grayscale: grayscale) ?? cgImage)
            return try runVisionRequest(on: prepared)
        }
    }

    public static func downsample(
        imageData: Data,
        maxWidth: Int = defaultMaxWidth,
        grayscale: Bool = false
    ) -> CGImage? {
        autoreleasepool {
            guard let source = CGImageSourceCreateWithData(imageData as CFData, nil) else { return nil }
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let pixelWidth = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? maxWidth
            let pixelHeight = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? maxWidth
            let scale = pixelWidth > maxWidth ? Double(maxWidth) / Double(pixelWidth) : 1.0
            let maxPixelSize = max(Int(Double(max(pixelWidth, pixelHeight)) * scale), 64)

            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: false,
                kCGImageSourceShouldCache: false,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
            ]
            guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                return nil
            }
            if grayscale {
                return resize(cgImage: thumb, maxWidth: maxWidth, grayscale: true) ?? thumb
            }
            return thumb
        }
    }

    public static func resize(
        cgImage: CGImage,
        maxWidth: Int = defaultMaxWidth,
        grayscale: Bool = false
    ) -> CGImage? {
        autoreleasepool {
            let srcW = cgImage.width
            let srcH = cgImage.height
            guard srcW > 0, srcH > 0 else { return nil }

            let targetW: Int
            let targetH: Int
            if srcW > maxWidth {
                targetW = maxWidth
                targetH = max(Int(Double(srcH) * Double(maxWidth) / Double(srcW)), 1)
            } else {
                targetW = srcW
                targetH = srcH
            }

            let colorSpace = grayscale ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB()
            let bitmapInfo: UInt32 = grayscale
                ? CGImageAlphaInfo.none.rawValue
                : CGImageAlphaInfo.premultipliedLast.rawValue

            guard let ctx = CGContext(
                data: nil,
                width: targetW,
                height: targetH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) else {
                return nil
            }
            ctx.interpolationQuality = .medium
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
            return ctx.makeImage()
        }
    }

    private static func runVisionRequest(on cgImage: CGImage) throws -> [OcrTextLine] {
        struct RawOcrBox {
            let text: String
            let left: Float
            let top: Float
            let right: Float
            let bottom: Float
        }

        var rawBoxes: [RawOcrBox] = []
        var requestError: Error?

        let request = VNRecognizeTextRequest { req, err in
            if let err {
                requestError = err
                return
            }
            guard let observations = req.results as? [VNRecognizedTextObservation] else { return }
            for obs in observations {
                guard let candidate = obs.topCandidates(1).first else { continue }
                let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }

                // Vision uses bottom-left normalized origin [0, 1]; convert to top-left screen coordinates.
                let box = obs.boundingBox
                let left = Float(max(0, min(1, box.minX)))
                let right = Float(max(0, min(1, box.maxX)))
                let top = Float(max(0, min(1, 1.0 - box.maxY)))
                let bottom = Float(max(0, min(1, 1.0 - box.minY)))

                rawBoxes.append(RawOcrBox(
                    text: text,
                    left: left,
                    top: top,
                    right: right,
                    bottom: bottom
                ))
            }
        }
        request.recognitionLevel = .accurate
        request.recognitionLanguages = recognitionLanguages
        request.automaticallyDetectsLanguage = true
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])
        if let requestError {
            throw requestError
        }
        guard !rawBoxes.isEmpty else { return [] }

        // Render ONE compact RGBA buffer (<= 360px wide, < 1 MB RAM) inside autoreleasepool
        // to sample bubble fill color + left/right avatar columns for every recognized line.
        let sampler: RgbaPixelSampler? = autoreleasepool {
            RgbaPixelSampler(cgImage: cgImage, maxWidth: toneSampleMaxWidth)
        }

        return rawBoxes.map { box in
            let hint = sampler?.classifyToneHint(
                leftRatio: box.left,
                topRatio: box.top,
                rightRatio: box.right,
                bottomRatio: box.bottom
            ) ?? .unknown
            return OcrTextLine(
                text: box.text,
                leftRatio: box.left,
                topRatio: box.top,
                rightRatio: box.right,
                bottomRatio: box.bottom,
                pixelToneHint: hint
            )
        }
    }

    // MARK: - Lightweight Dual-Signal Pixel Sampler

    private struct RGB {
        let r: Int
        let g: Int
        let b: Int

        var chroma: Int { max(r, max(g, b)) - min(r, min(g, b)) }
        var luma: Int { (299 * r + 587 * g + 114 * b) / 1000 }
        func manhattanDistance(to other: RGB) -> Int {
            abs(r - other.r) + abs(g - other.g) + abs(b - other.b)
        }
    }

    private final class RgbaPixelSampler {
        let width: Int
        let height: Int
        let bytesPerRow: Int
        let pixels: [UInt8]
        let canvasColor: RGB
        let isGrayscale: Bool

        init?(cgImage: CGImage, maxWidth: Int) {
            let srcW = cgImage.width
            let srcH = cgImage.height
            guard srcW >= 16, srcH >= 16 else { return nil }

            let targetW: Int
            let targetH: Int
            if srcW > maxWidth {
                targetW = maxWidth
                targetH = max(Int(Double(srcH) * Double(maxWidth) / Double(srcW)), 16)
            } else {
                targetW = srcW
                targetH = srcH
            }

            let bpr = targetW * 4
            var buf = [UInt8](repeating: 0, count: bpr * targetH)
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

            let ok: Bool = buf.withUnsafeMutableBytes { rawPtr in
                guard let base = rawPtr.baseAddress,
                      let ctx = CGContext(
                        data: base,
                        width: targetW,
                        height: targetH,
                        bitsPerComponent: 8,
                        bytesPerRow: bpr,
                        space: colorSpace,
                        bitmapInfo: bitmapInfo
                      ) else {
                    return false
                }
                ctx.interpolationQuality = .low
                ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
                return true
            }
            guard ok else { return nil }

            self.width = targetW
            self.height = targetH
            self.bytesPerRow = bpr
            self.pixels = buf

            // Estimate chat canvas background color via median of far-left and far-right margin strips
            // across the chat body [y: 0.14..0.84], plus check whether the frame is monochrome/grayscale.
            var bgRs: [Int] = []
            var bgGs: [Int] = []
            var bgBs: [Int] = []
            var maxObservedChroma = 0

            let yStart = Int(Float(targetH) * 0.14)
            let yEnd = max(yStart + 1, Int(Float(targetH) * 0.84))
            let yStep = max(1, (yEnd - yStart) / 40)
            let leftMarginXs = [max(0, Int(Float(targetW) * 0.008)), max(0, Int(Float(targetW) * 0.018))]
            let rightMarginXs = [min(targetW - 1, Int(Float(targetW) * 0.982)), min(targetW - 1, Int(Float(targetW) * 0.992))]
            let probeXs = [Int(Float(targetW) * 0.25), Int(Float(targetW) * 0.50), Int(Float(targetW) * 0.75)]

            var y = yStart
            while y < yEnd {
                for x in leftMarginXs + rightMarginXs {
                    let off = y * bpr + x * 4
                    let r = Int(buf[off]), g = Int(buf[off + 1]), b = Int(buf[off + 2])
                    bgRs.append(r)
                    bgGs.append(g)
                    bgBs.append(b)
                    let c = max(r, max(g, b)) - min(r, min(g, b))
                    if c > maxObservedChroma { maxObservedChroma = c }
                }
                for x in probeXs {
                    let off = y * bpr + x * 4
                    let r = Int(buf[off]), g = Int(buf[off + 1]), b = Int(buf[off + 2])
                    let c = max(r, max(g, b)) - min(r, min(g, b))
                    if c > maxObservedChroma { maxObservedChroma = c }
                }
                y += yStep
            }

            if !bgRs.isEmpty {
                bgRs.sort()
                bgGs.sort()
                bgBs.sort()
                let mid = bgRs.count / 2
                self.canvasColor = RGB(r: bgRs[mid], g: bgGs[mid], b: bgBs[mid])
            } else {
                self.canvasColor = RGB(r: 237, g: 237, b: 237)
            }
            self.isGrayscale = maxObservedChroma <= 6
        }

        @inline(__always)
        private func pixel(x: Int, y: Int) -> RGB {
            let cx = max(0, min(width - 1, x))
            let cy = max(0, min(height - 1, y))
            let off = cy * bytesPerRow + cx * 4
            return RGB(r: Int(pixels[off]), g: Int(pixels[off + 1]), b: Int(pixels[off + 2]))
        }

        func classifyToneHint(
            leftRatio: Float,
            topRatio: Float,
            rightRatio: Float,
            bottomRatio: Float
        ) -> PixelToneHint {
            // Skip status bar, nav header, bottom input chrome, and full-width banners.
            guard topRatio >= 0.095, bottomRatio <= 0.915 else { return .unknown }
            let boxWidthRatio = rightRatio - leftRatio
            let boxHeightRatio = bottomRatio - topRatio
            guard boxWidthRatio > 0.005, boxWidthRatio < 0.86, boxHeightRatio > 0.004 else {
                return .unknown
            }

            let x0 = Int(leftRatio * Float(width))
            let x1 = Int(rightRatio * Float(width))
            let y0 = Int(topRatio * Float(height))
            let y1 = Int(bottomRatio * Float(height))

            // Sample bubble padding halo ring tightly around the text box (avoids text stroke pixels).
            // In 360px sample space, standard chat bubble padding is ~6-12px horizontally & ~4-10px vertically.
            let padXNear = max(2, Int(Float(width) * 0.008))
            let padXFar = max(4, Int(Float(width) * 0.020))
            let padYNear = max(2, Int(Float(height) * 0.004))
            let padYFar = max(3, Int(Float(height) * 0.010))

            var rs: [Int] = []
            var gs: [Int] = []
            var bs: [Int] = []
            rs.reserveCapacity(96)
            gs.reserveCapacity(96)
            bs.reserveCapacity(96)

            func collect(_ x: Int, _ y: Int) {
                guard x >= 0, x < width, y >= 0, y < height else { return }
                let p = pixel(x: x, y: y)
                rs.append(p.r)
                gs.append(p.g)
                bs.append(p.b)
            }

            // Top & bottom halo strips along text width
            let xCount = max(4, min(18, (x1 - x0) / 3 + 2))
            for i in 0..<xCount {
                let frac = xCount == 1 ? 0.5 : Float(i) / Float(xCount - 1)
                let sx = x0 + Int(Float(max(x1 - x0, 1)) * frac)
                collect(sx, y0 - padYNear)
                collect(sx, y0 - padYFar)
                collect(sx, y1 + padYNear)
                collect(sx, y1 + padYFar)
            }

            // Left & right halo strips along text height
            let yCount = max(3, min(8, (y1 - y0) / 2 + 2))
            for i in 0..<yCount {
                let frac = yCount == 1 ? 0.5 : Float(i) / Float(yCount - 1)
                let sy = y0 + Int(Float(max(y1 - y0, 1)) * frac)
                collect(x0 - padXNear, sy)
                collect(x0 - padXFar, sy)
                collect(x1 + padXNear, sy)
                collect(x1 + padXFar, sy)
            }

            guard !rs.isEmpty else { return .unknown }
            rs.sort()
            gs.sort()
            bs.sort()
            let mid = rs.count / 2
            let bubbleColor = RGB(r: rs[mid], g: gs[mid], b: bs[mid])

            let bubbleChroma = bubbleColor.chroma
            let distFromCanvas = bubbleColor.manhattanDistance(to: canvasColor)
            let lumaDiffFromCanvas = abs(bubbleColor.luma - canvasColor.luma)

            // Determine whether this text sits inside a real bubble (distinct from chat canvas)
            // vs floating directly on the canvas (timestamps, group sender names, system notices).
            let isInsideDistinctBubble = distFromCanvas >= 18 || lumaDiffFromCanvas >= 8

            // Signal A: Chromatic Bubble Background Color (when frame is color)
            if !isGrayscale {
                // High-chroma colored bubble distinct from canvas -> verify avatar rail first so
                // left-side colored cards (mini-programs, red envelopes, Xiaohongshu shares) NEVER invert to SELF!
                if bubbleChroma >= 22 && distFromCanvas >= 24 {
                    if let avatarHint = sampleAvatarColumnHint(topRatio: topRatio, bottomRatio: bottomRatio) {
                        return avatarHint
                    }
                    return .selfTint
                }

                // Neutral (low-chroma) bubble clearly distinct from chat canvas -> OTHER
                // Covers WeChat light white (#FFFFFF on #EDEDED: dist=54, chroma=0),
                // WeChat dark gray (#2C2C2C on #111111: dist=81, chroma=0),
                // iMessage light/dark gray (#E9E9EB / #262629), WhatsApp white (#FFFFFF).
                // Note: If the user has a monochrome/neutral theme where BOTH bubbles are neutral,
                // double-check avatar columns before committing to .otherTint!
                if bubbleChroma <= 14 && distFromCanvas >= 18 {
                    if let avatarHint = sampleAvatarColumnHint(topRatio: topRatio, bottomRatio: bottomRatio) {
                        return avatarHint
                    }
                    return .otherTint
                }
            }

            // Signal B: Left/Right Avatar Column Detection (fallback for grayscale ReplayKit frames,
            // custom wallpapers, or monochrome themes). Strictly gated on `isInsideDistinctBubble`
            // so canvas-floating timestamps & group sender names remain `.unknown`.
            if isInsideDistinctBubble,
               let avatarHint = sampleAvatarColumnHint(topRatio: topRatio, bottomRatio: bottomRatio) {
                return avatarHint
            }

            return .unknown
        }

        /// Inspects left avatar rail (`x in [0.025, 0.135]`) vs right avatar rail (`x in [0.865, 0.975]`)
        /// around the line's vertical band. Returns `.selfTint` when only the right avatar rail has
        /// strong non-canvas content, `.otherTint` when only the left avatar rail does, else `nil`.
        private func sampleAvatarColumnHint(topRatio: Float, bottomRatio: Float) -> PixelToneHint? {
            let bandTop = max(0.095, topRatio - 0.015)
            let bandBottom = min(0.915, bottomRatio + 0.025)
            let y0 = Int(bandTop * Float(height))
            let y1 = max(y0 + 1, Int(bandBottom * Float(height)))

            let leftRatio = nonCanvasPixelRatio(
                x0: Int(0.025 * Float(width)),
                x1: Int(0.135 * Float(width)),
                y0: y0,
                y1: y1
            )
            let rightRatio = nonCanvasPixelRatio(
                x0: Int(0.865 * Float(width)),
                x1: Int(0.975 * Float(width)),
                y0: y0,
                y1: y1
            )

            if rightRatio >= 0.22 && leftRatio <= 0.08 {
                return .selfTint
            }
            if leftRatio >= 0.22 && rightRatio <= 0.08 {
                return .otherTint
            }
            return nil
        }

        private func nonCanvasPixelRatio(x0: Int, x1: Int, y0: Int, y1: Int) -> Float {
            let sx0 = max(0, min(width - 1, x0))
            let sx1 = max(sx0 + 1, min(width, x1))
            let sy0 = max(0, min(height - 1, y0))
            let sy1 = max(sy0 + 1, min(height, y1))

            let stepX = max(1, (sx1 - sx0) / 8)
            let stepY = max(1, (sy1 - sy0) / 8)

            var total = 0
            var nonCanvas = 0
            var y = sy0
            while y < sy1 {
                var x = sx0
                while x < sx1 {
                    let p = pixel(x: x, y: y)
                    let dist = p.manhattanDistance(to: canvasColor)
                    let lumaDiff = abs(p.luma - canvasColor.luma)
                    if dist >= 28 || lumaDiff >= 14 {
                        nonCanvas += 1
                    }
                    total += 1
                    x += stepX
                }
                y += stepY
            }
            guard total > 0 else { return 0 }
            return Float(nonCanvas) / Float(total)
        }
    }
}
