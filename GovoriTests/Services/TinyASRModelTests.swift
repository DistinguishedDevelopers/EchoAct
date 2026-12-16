import Foundation
import Testing
import TinyASR
@testable import EchoAct

@Suite("TinyASR model files")
struct TinyASRModelTests {
    private func makeDirectory(with files: [String]) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("tinyasr-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for file in files {
            try Data([0]).write(to: directory.appendingPathComponent(file))
        }
        return directory
    }

    @Test("A bundle needs its model, the VAD and (optionally) the paragraph model")
    func requiredFiles() {
        #expect(TinyASRModel.enRuUk.requiredFiles(paragraphs: false) == ["en-ru-uk.tzf", "silero_vad.onnx"])
        #expect(TinyASRModel.enRuUk.requiredFiles(paragraphs: true).last == "tinypar.tpar")
    }

    @Test("Downloaded only when every required file exists")
    func isDownloaded() throws {
        let complete = try makeDirectory(with: ["en-ru-uk.tzf", "silero_vad.onnx", "tinypar.tpar"])
        defer { try? FileManager.default.removeItem(at: complete) }
        #expect(TinyASRModel.enRuUk.isDownloaded(in: complete, paragraphs: true))

        let partial = try makeDirectory(with: ["en-ru-uk.tzf", "silero_vad.onnx"])
        defer { try? FileManager.default.removeItem(at: partial) }
        #expect(!TinyASRModel.enRuUk.isDownloaded(in: partial, paragraphs: true))
        #expect(TinyASRModel.enRuUk.isDownloaded(in: partial, paragraphs: false))
    }

    @Test("Another language bundle is not considered downloaded")
    func otherBundle() throws {
        let directory = try makeDirectory(with: ["en-ru-uk.tzf", "silero_vad.onnx", "tinypar.tpar"])
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(!TinyASRModel.frDe.isDownloaded(in: directory, paragraphs: true))
    }
}
