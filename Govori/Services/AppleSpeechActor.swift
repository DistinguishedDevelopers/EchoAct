import Foundation
import AVFoundation
import Speech

actor AppleSpeechActor {
    private nonisolated(unsafe) var recognizer: SFSpeechRecognizer?

    var isLoaded: Bool {
        recognizer?.isAvailable ?? false
    }

    func initialize() async -> Bool {
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }

        guard status == .authorized else {
            print("Apple Speech authorization denied: \(status.rawValue)")
            return false
        }

        let recognizer = SFSpeechRecognizer()
        self.recognizer = recognizer

        guard let recognizer, recognizer.isAvailable else {
            print("Apple Speech recognizer not available")
            return false
        }

        print("Apple Speech recognizer ready (on-device: \(recognizer.supportsOnDeviceRecognition))")
        return true
    }

    /// Starts a live recognition session that reports partial text while audio is appended.
    /// Only a preview: the final text still comes from `transcribe(buffers:)`.
    func makeLiveSession(onText: @escaping @Sendable (String) -> Void) -> AppleLiveSession? {
        guard let recognizer, recognizer.isAvailable else { return nil }
        return AppleLiveSession(recognizer: recognizer, onText: onText)
    }

    func transcribe(buffers: sending [AVAudioPCMBuffer]) async throws -> String {
        guard let recognizer, recognizer.isAvailable else {
            throw TranscriptionError.modelNotLoaded
        }

        guard !buffers.isEmpty else {
            throw TranscriptionError.recordingEmpty
        }

        let format = buffers[0].format
        let sampleRate = format.sampleRate

        // Split long recordings into shorter chunks for reliable recognition.
        let maxChunkSeconds = 20.0
        let maxChunkFrames = Int(sampleRate * maxChunkSeconds)

        var chunks: [[AVAudioPCMBuffer]] = [[]]
        var currentFrames = 0

        for buffer in buffers {
            chunks[chunks.count - 1].append(buffer)
            currentFrames += Int(buffer.frameLength)
            if currentFrames >= maxChunkFrames {
                chunks.append([])
                currentFrames = 0
            }
        }

        let totalFrames = buffers.reduce(0) { $0 + Int($1.frameLength) }
        let totalDuration = Double(totalFrames) / sampleRate
        let nonEmptyChunks = chunks.filter { !$0.isEmpty }
        print("🗣️ Apple Speech: \(buffers.count) buffers, \(String(format: "%.1f", totalDuration))s total, \(nonEmptyChunks.count) chunk(s)")

        // Transcribe each chunk via temp file
        var results: [String] = []
        for (i, chunk) in chunks.enumerated() where !chunk.isEmpty {
            let chunkFrames = chunk.reduce(0) { $0 + Int($1.frameLength) }
            let chunkDuration = Double(chunkFrames) / sampleRate
            print("   Chunk \(i + 1)/\(nonEmptyChunks.count): \(chunk.count) buffers, \(String(format: "%.1f", chunkDuration))s")

            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("apple_speech_\(i)_\(UUID().uuidString).wav")

            // Write a standard WAV (16-bit, interleaved) — AVAudioEngine tap format
            // uses Float32 non-interleaved which produces non-standard WAV files that
            // SFSpeechRecognizer may not fully parse for longer audio.
            do {
                let wavSettings: [String: Any] = [
                    AVFormatIDKey: Int(kAudioFormatLinearPCM),
                    AVSampleRateKey: sampleRate,
                    AVNumberOfChannelsKey: format.channelCount,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsNonInterleaved: false
                ]
                let audioFile = try AVAudioFile(
                    forWriting: tempURL,
                    settings: wavSettings,
                    commonFormat: .pcmFormatFloat32,
                    interleaved: false
                )
                for buffer in chunk {
                    try audioFile.write(from: buffer)
                }
            }

            let text = try await transcribeFile(url: tempURL)
            try? FileManager.default.removeItem(at: tempURL)
            print("   Chunk \(i + 1) result: \"\(text.prefix(100))\"")
            if !text.isEmpty {
                results.append(text)
            }
        }

        guard !results.isEmpty else {
            throw TranscriptionError.apiFailed("Apple Speech detected no speech in the recording.")
        }

        return results.joined(separator: " ")
    }

    func transcribeFile(url: URL) async throws -> String {
        guard let recognizer, recognizer.isAvailable else {
            throw TranscriptionError.modelNotLoaded
        }

        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        // Don't force on-device — let Apple pick the best model for the audio length

        return try await withCheckedThrowingContinuation { continuation in
            var hasResumed = false
            var longestText = ""

            recognizer.recognitionTask(with: request) { result, error in
                guard !hasResumed else { return }

                if let result {
                    let text = result.bestTranscription.formattedString
                    if text.count > longestText.count {
                        longestText = text
                    }
                    if result.isFinal {
                        hasResumed = true
                        continuation.resume(returning: longestText)
                        return
                    }
                }

                if let error {
                    hasResumed = true
                    if longestText.isEmpty {
                        continuation.resume(throwing: error)
                    } else {
                        // Return what we have even if there's an error at the end
                        print("   ⚠️ Apple Speech error after partial results: \(error.localizedDescription)")
                        continuation.resume(returning: longestText)
                    }
                }
            }
        }
    }
}


/// Feeds microphone buffers to `SFSpeechRecognizer` as they arrive and reports the running text.
final class AppleLiveSession: @unchecked Sendable {
    private let request = SFSpeechAudioBufferRecognitionRequest()
    private var task: SFSpeechRecognitionTask?

    init(recognizer: SFSpeechRecognizer, onText: @escaping @Sendable (String) -> Void) {
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        task = recognizer.recognitionTask(with: request) { result, _ in
            if let text = result?.bestTranscription.formattedString { onText(text) }
        }
    }

    /// Safe to call from the audio-consumer thread; `SFSpeechAudioBufferRecognitionRequest` is thread-safe for appends.
    func append(_ buffer: AVAudioPCMBuffer) {
        request.append(buffer)
    }

    func cancel() {
        request.endAudio()
        task?.cancel()
        task = nil
    }
}
