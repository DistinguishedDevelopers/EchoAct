import Foundation
import FluidAudio

// C interface of the Parakeet plugin, called by the EchoAct host through `dlsym`.
// Keep this in sync with `ParakeetPluginBridge` in the app. Bump `abiVersion` on any incompatible change.
//
// All long-running calls are asynchronous: they return immediately and later invoke the callback with
// `status` 0 (success, `text` = result or nil) or non-zero (failure, `text` = message). The callback may be
// invoked on any thread. Strings passed to the callback are only valid for the duration of the call.

public typealias EchoActPluginCallback = @convention(c) (UnsafeMutableRawPointer?, Int32, UnsafePointer<CChar>?) -> Void

private let abiVersion: Int32 = 1

/// The host's callback plus its opaque context pointer; the host guarantees the context stays valid until the
/// callback has run, and the callback may be called from any thread.
private struct Reply: @unchecked Sendable {
    let callback: EchoActPluginCallback
    let context: UnsafeMutableRawPointer?

    func succeed(_ text: String?) {
        if let text {
            text.withCString { callback(context, 0, $0) }
        } else {
            callback(context, 0, nil)
        }
    }

    func fail(_ error: Error) {
        error.localizedDescription.withCString { callback(context, 1, $0) }
    }
}

private actor ParakeetEngine {
    private var manager: AsrManager?
    private var loadTask: Task<AsrManager, Error>?

    func load() async throws {
        if manager != nil { return }
        // The (possibly long) model download runs as its own task so `cancelLoad()` can stop it.
        let task = Task {
            let models = try await AsrModels.downloadAndLoad(version: .v3)
            let manager = AsrManager(config: .default)
            try await manager.initialize(models: models)
            return manager
        }
        loadTask = task
        defer { loadTask = nil }
        manager = try await task.value
    }

    func cancelLoad() {
        loadTask?.cancel()
    }

    func transcribe(_ samples: [Float]) async throws -> String {
        guard let manager else { throw ParakeetPluginError.notLoaded }
        return try await manager.transcribe(samples, source: .system).text
    }

    func unload() {
        manager = nil
    }
}

private enum ParakeetPluginError: LocalizedError {
    case notLoaded
    case noAudio
    var errorDescription: String? {
        switch self {
        case .notLoaded: "Parakeet models are not loaded"
        case .noAudio: "No audio samples to transcribe"
        }
    }
}

private let engine = ParakeetEngine()

@_cdecl("echoact_parakeet_abi_version")
public func echoactParakeetAbiVersion() -> Int32 {
    abiVersion
}

/// Downloads (first time only) and loads the Parakeet models.
@_cdecl("echoact_parakeet_load")
public func echoactParakeetLoad(_ callback: EchoActPluginCallback, _ context: UnsafeMutableRawPointer?) {
    let reply = Reply(callback: callback, context: context)
    Task {
        do {
            try await engine.load()
            reply.succeed(nil)
        } catch {
            reply.fail(error)
        }
    }
}

/// Transcribes 16 kHz mono Float32 samples. The samples are copied before this function returns.
@_cdecl("echoact_parakeet_transcribe")
public func echoactParakeetTranscribe(
    _ samples: UnsafePointer<Float>?,
    _ count: Int64,
    _ callback: EchoActPluginCallback,
    _ context: UnsafeMutableRawPointer?
) {
    let reply = Reply(callback: callback, context: context)
    guard let samples, count > 0 else {
        reply.fail(ParakeetPluginError.noAudio)
        return
    }
    let copy = Array(UnsafeBufferPointer(start: samples, count: Int(count)))
    Task {
        do {
            reply.succeed(try await engine.transcribe(copy))
        } catch {
            reply.fail(error)
        }
    }
}

/// Cancels a running `echoact_parakeet_load` (its callback then reports a failure). Optional for hosts to call.
@_cdecl("echoact_parakeet_cancel")
public func echoactParakeetCancel() {
    Task { await engine.cancelLoad() }
}

/// Releases the loaded models.
@_cdecl("echoact_parakeet_unload")
public func echoactParakeetUnload() {
    Task { await engine.unload() }
}
