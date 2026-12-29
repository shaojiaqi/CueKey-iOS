import Foundation

public struct PcmSpeechEnergy: Equatable, Sendable {
    public let peakAmplitude: Int
    public let rms: Double
    public let totalDurationMs: Int64
    public let voicedDurationMs: Int64
    public let voicedFrameCount: Int
    public let totalFrameCount: Int
    public let hasEffectiveSpeech: Bool
}

public enum VoiceActivityDetector {
    public static let frameDurationMs = 20
    public static let defaultMinPeakAmplitude = 180
    public static let defaultFrameRmsThreshold = 70.0
    public static let defaultMinOverallRms = 35.0
    public static let defaultMinVoicedDurationMs: Int64 = 60

    public static func analyzePcmSpeechEnergy(
        pcmBytes: Data,
        sampleRate: Int = WavEncoder.defaultSampleRate,
        minPeakAmplitude: Int = defaultMinPeakAmplitude,
        frameRmsThreshold: Double = defaultFrameRmsThreshold,
        minOverallRms: Double = defaultMinOverallRms,
        minVoicedDurationMs: Int64 = defaultMinVoicedDurationMs
    ) -> PcmSpeechEnergy {
        let sampleCount = pcmBytes.count / 2
        guard sampleCount > 0, sampleRate > 0 else {
            return PcmSpeechEnergy(
                peakAmplitude: 0,
                rms: 0,
                totalDurationMs: 0,
                voicedDurationMs: 0,
                voicedFrameCount: 0,
                totalFrameCount: 0,
                hasEffectiveSpeech: false
            )
        }

        let samplesPerFrame = max((sampleRate * frameDurationMs) / 1000, 1)
        var peak = 0
        var totalSumSquares = 0.0
        var frameSumSquares = 0.0
        var frameSampleCount = 0
        var voicedFrameCount = 0
        var totalFrameCount = 0

        pcmBytes.withUnsafeBytes { rawBuf in
            let bytes = rawBuf.bindMemory(to: UInt8.self)
            for i in 0..<sampleCount {
                let lo = Int16(bytes[i * 2])
                let hi = Int16(Int8(bitPattern: bytes[i * 2 + 1]))
                let sample = Int((hi << 8) | (lo & 0xFF))
                let absSample = abs(sample)
                if absSample > peak { peak = absSample }

                let d = Double(sample)
                let sq = d * d
                totalSumSquares += sq
                frameSumSquares += sq
                frameSampleCount += 1

                if frameSampleCount == samplesPerFrame {
                    totalFrameCount += 1
                    let frameRms = sqrt(frameSumSquares / Double(frameSampleCount))
                    if frameRms >= frameRmsThreshold {
                        voicedFrameCount += 1
                    }
                    frameSumSquares = 0.0
                    frameSampleCount = 0
                }
            }
        }

        if frameSampleCount >= samplesPerFrame / 2 {
            totalFrameCount += 1
            let frameRms = sqrt(frameSumSquares / Double(frameSampleCount))
            if frameRms >= frameRmsThreshold {
                voicedFrameCount += 1
            }
        }

        let overallRms = sqrt(totalSumSquares / Double(sampleCount))
        let totalDurationMs = (Int64(sampleCount) * 1000) / Int64(sampleRate)
        let voicedDurationMs = Int64(voicedFrameCount) * Int64(frameDurationMs)

        let hasSpeech = peak >= minPeakAmplitude &&
            overallRms >= minOverallRms &&
            voicedDurationMs >= minVoicedDurationMs

        return PcmSpeechEnergy(
            peakAmplitude: peak,
            rms: overallRms,
            totalDurationMs: totalDurationMs,
            voicedDurationMs: voicedDurationMs,
            voicedFrameCount: voicedFrameCount,
            totalFrameCount: totalFrameCount,
            hasEffectiveSpeech: hasSpeech
        )
    }

    public static func computeChunkLevel(pcmBytes: Data) -> (level01: Float, dbfs: Int) {
        let sampleCount = pcmBytes.count / 2
        guard sampleCount > 0 else { return (0, -60) }
        var sumSq = 0.0
        pcmBytes.withUnsafeBytes { rawBuf in
            let bytes = rawBuf.bindMemory(to: UInt8.self)
            for i in 0..<sampleCount {
                let lo = Int16(bytes[i * 2])
                let hi = Int16(Int8(bitPattern: bytes[i * 2 + 1]))
                let s = Double((hi << 8) | (lo & 0xFF))
                sumSq += s * s
            }
        }
        let rms = sqrt(sumSq / Double(sampleCount))
        let dbfs: Int
        if rms < 1.0 {
            dbfs = -60
        } else {
            dbfs = min(max(Int(20.0 * log10(rms / 32768.0)), -60), 0)
        }
        let level01 = min(max((Float(dbfs) + 52.0) / 40.0, 0), 1)
        return (level01, dbfs)
    }

    public static func formatLevelBars(_ level01: Float) -> String {
        let clamped = min(max(level01, 0), 1)
        let activeCount = min(max(Int(clamped * 5.0 + 0.35), 0), 5)
        let glyphs: [Character] = ["▂", "▃", "▅", "▆", "█"]
        var out = ""
        for i in 0..<5 {
            out.append(i < activeCount ? glyphs[i] : "▁")
        }
        return out
    }
}

public enum WavEncoder {
    public static let defaultSampleRate = 16_000
    public static let channelsMono = 1
    public static let bitsPerSample = 16
    public static let headerSizeBytes = 44

    public static func encodePcm16MonoToWav(
        pcmBytes: Data,
        sampleRate: Int = defaultSampleRate
    ) -> Data {
        let dataSize = UInt32(pcmBytes.count)
        let chunkSize = 36 + dataSize
        let byteRate = UInt32(sampleRate * channelsMono * (bitsPerSample / 8))
        let blockAlign = UInt16(channelsMono * (bitsPerSample / 8))

        var out = Data(capacity: headerSizeBytes + pcmBytes.count)
        out.append(contentsOf: "RIFF".utf8)
        out.appendLE(chunkSize)
        out.append(contentsOf: "WAVE".utf8)
        out.append(contentsOf: "fmt ".utf8)
        out.appendLE(UInt32(16))
        out.appendLE(UInt16(1))
        out.appendLE(UInt16(channelsMono))
        out.appendLE(UInt32(sampleRate))
        out.appendLE(byteRate)
        out.appendLE(blockAlign)
        out.appendLE(UInt16(bitsPerSample))
        out.append(contentsOf: "data".utf8)
        out.appendLE(dataSize)
        out.append(pcmBytes)
        return out
    }

    /// Generates an in-memory all-zero silent 16kHz 16-bit mono WAV for background audio keep-alive
    /// (`AVAudioPlayer` looping playback without engaging microphone hardware).
    public static func generateSilentWav(
        durationSeconds: Double = 0.1,
        sampleRate: Int = defaultSampleRate
    ) -> Data {
        let clampedDuration = max(durationSeconds, 0.02)
        let sampleCount = max(Int((Double(sampleRate) * clampedDuration).rounded()), 1)
        let silentPcm = Data(count: sampleCount * (bitsPerSample / 8) * channelsMono)
        return encodePcm16MonoToWav(pcmBytes: silentPcm, sampleRate: sampleRate)
    }

    /// Extracts raw PCM payload from a RIFF/WAVE file by walking chunks until `"data"`,
    /// safely handling `AVAudioRecorder` files that insert `FLLR` / `JUNK` padding chunks before `data`.
    public static func extractPcm16FromWav(_ wavData: Data) -> Data {
        guard wavData.count >= 12,
              String(data: wavData.subdata(in: 0..<4), encoding: .ascii) == "RIFF",
              String(data: wavData.subdata(in: 8..<12), encoding: .ascii) == "WAVE" else {
            return wavData.count > headerSizeBytes ? wavData.subdata(in: headerSizeBytes..<wavData.count) : Data()
        }

        var offset = 12
        while offset + 8 <= wavData.count {
            let chunkId = String(data: wavData.subdata(in: offset..<(offset + 4)), encoding: .ascii) ?? ""
            let b0 = UInt32(wavData[offset + 4])
            let b1 = UInt32(wavData[offset + 5]) << 8
            let b2 = UInt32(wavData[offset + 6]) << 16
            let b3 = UInt32(wavData[offset + 7]) << 24
            let chunkSize = Int(b0 | b1 | b2 | b3)
            let payloadStart = offset + 8

            if chunkId == "data" {
                let payloadEnd = min(payloadStart + max(chunkSize, 0), wavData.count)
                if payloadEnd > payloadStart {
                    return wavData.subdata(in: payloadStart..<payloadEnd)
                }
                return Data()
            }

            let paddedSize = chunkSize + (chunkSize % 2)
            let nextOffset = payloadStart + paddedSize
            if nextOffset <= offset { break }
            offset = nextOffset
        }

        return wavData.count > headerSizeBytes ? wavData.subdata(in: headerSizeBytes..<wavData.count) : Data()
    }
}

private extension Data {
    mutating func appendLE(_ value: UInt32) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    mutating func appendLE(_ value: UInt16) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
}

public enum VoiceFillerCleaner {
    public static func stripAsrTagsOnly(_ rawText: String) -> String {
        rawText.replacingOccurrences(of: "<\\|[^|>]+\\|>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func clean(_ rawText: String) -> String {
        let withoutTags = stripAsrTagsOnly(rawText)
        guard !withoutTags.isEmpty else { return "" }
        var text = withoutTags
        for _ in 0..<2 {
            text = text.replacingOccurrences(
                of: "^(?:(?:嗯+|呃+|额+|啊+|那个|就是说|然后呢)[，,、。…\\s]+)+",
                with: "",
                options: .regularExpression
            )
            text = text.replacingOccurrences(
                of: "([，,。！？?!；;])\\s*(?:(?:呃+|额+|嗯+|啊+|那个|就是说)[，,、…\\s]+)+",
                with: "$1",
                options: .regularExpression
            )
        }
        text = text.replacingOccurrences(of: "[，,]{2,}", with: "，", options: .regularExpression)
        text = text.replacingOccurrences(of: "^[，,、；;\\s]+", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "[ \\t]{2,}", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return text.isEmpty ? withoutTags : text
    }
}
