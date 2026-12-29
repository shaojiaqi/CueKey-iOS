import Foundation
import CoreGraphics
import ImageIO
import Vision

/// Low-memory on-device Apple Vision OCR engine shared by Shortcuts AppIntent and ReplayKit Broadcast Extension.
/// Always downsamples to `maxWidth` (default 720px) inside an `autoreleasepool` to stay well inside
/// iOS 50MB extension memory limits.
public enum VisionChatOcrEngine {
    public static let defaultMaxWidth: Int = 720
    public static let recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]

    public static func recognizeAndParse(
        imageData: Data,
        maxWidth: Int = defaultMaxWidth,
        grayscale: Bool = false
    ) throws -> ParsedChatScreenshot {
        let lines = try recognizeLines(imageData: imageData, maxWidth: maxWidth, grayscale: grayscale)
        return ChatScreenshotLayoutParser.parse(lines)
    }

    public static func recognizeAndParse(
        cgImage: CGImage,
        maxWidth: Int = defaultMaxWidth,
        grayscale: Bool = false,
        alreadyPrepared: Bool = false
    ) throws -> ParsedChatScreenshot {
        let lines = try recognizeLines(
            cgImage: cgImage,
            maxWidth: maxWidth,
            grayscale: grayscale,
            alreadyPrepared: alreadyPrepared
        )
        return ChatScreenshotLayoutParser.parse(lines)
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
        var recognizedLines: [OcrTextLine] = []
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

                recognizedLines.append(OcrTextLine(
                    text: text,
                    leftRatio: left,
                    topRatio: top,
                    rightRatio: right,
                    bottomRatio: bottom,
                    pixelToneHint: .unknown
                ))
            }
        }
        request.recognitionLevel = .accurate
        request.recognitionLanguages = recognitionLanguages
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])
        if let requestError {
            throw requestError
        }
        return recognizedLines
    }
}
