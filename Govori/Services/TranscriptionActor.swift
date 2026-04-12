import Foundation
import AVFoundation
import FluidAudio

actor TranscriptionActor {
    // These managers are not Sendable, but they are only ever accessed from within this actor,
    // making concurrent access impossible. We use nonisolated(unsafe) to bypass the Sendable
    // requirement while maintaining actual safety through actor isolation.
    private nonisolated(unsafe) var asrManager: AsrManager?
    private var models: AsrModels?
    func loadModels(modelDir: URL) async throws {
        let models = try await AsrModels.downloadAndLoad(version: .v3)
        self.models = models
        let manager = AsrManager(config: .default)
        try await manager.initialize(models: models)
        self.asrManager = manager
    }

    var isLoaded: Bool {
        asrManager != nil
    }

    func transcribe(buffer: sending AVAudioPCMBuffer) async throws -> String {
        guard let asrManager else {
            throw TranscriptionError.modelNotLoaded
        }
        let result = try await asrManager.transcribe(buffer, source: .microphone)
        return result.text
    }

    func transcribe(samples: [Float]) async throws -> String {
        guard let asrManager else {
            throw TranscriptionError.modelNotLoaded
        }
        let result = try await asrManager.transcribe(samples, source: .system)
        return result.text
    }

}

enum TranscriptionError: Error, LocalizedError {
    case modelNotLoaded
    case recordingEmpty
    case apiFailed(String)

    var errorDescription: String? {
        switch self {
        case .modelNotLoaded: "Speech recognition model is not loaded yet."
        case .recordingEmpty: "No audio was recorded."
        case .apiFailed(let msg): "API transcription failed: \(msg)"
        }
    }
}
