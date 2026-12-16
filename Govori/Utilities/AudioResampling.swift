import AVFoundation
import TinyASR

/// Conversions to the 16 kHz mono Float32 format all local speech engines expect.
enum AudioResampling {
    static let targetSampleRate: Double = 16_000

    /// Resamples mono Float32 `samples` recorded at `sampleRate` to 16 kHz.
    static func resample(_ samples: [Float], from sampleRate: Double) throws -> [Float] {
        guard sampleRate != targetSampleRate, !samples.isEmpty else { return samples }
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else {
            throw AudioResamplingError.unsupportedFormat
        }
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        return StreamingResampler().convert(buffer)
    }

    /// Reads an audio file of any supported format and returns 16 kHz mono Float32 samples.
    static func samples(fromFile url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let resampler = StreamingResampler()
        let chunkFrames: AVAudioFrameCount = 65_536
        var result: [Float] = []
        while file.framePosition < file.length {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunkFrames) else {
                throw AudioResamplingError.unsupportedFormat
            }
            try file.read(into: buffer, frameCount: chunkFrames)
            if buffer.frameLength == 0 { break }
            result.append(contentsOf: resampler.convert(buffer))
        }
        return result
    }
}

enum AudioResamplingError: LocalizedError {
    case unsupportedFormat

    var errorDescription: String? {
        "The audio format is not supported"
    }
}
