import Testing
import Foundation
@testable import EchoAct

@Suite("SettingsService")
@MainActor
struct SettingsServiceTests {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    @Test("Default config is created when no file exists")
    func defaultConfig() throws {
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let configURL = tempDir.appendingPathComponent("config.json")
        let service = SettingsService(configURL: configURL)
        #expect(service.hotkeyBindings.count >= 3)
        #expect(service.providers.isEmpty)
        // A fresh config is seeded with the two built-in actions.
        #expect(service.customActions.map(\.name) == ["Translate (LLM)", "Smart Fix"])
    }

    @Test("Saves and loads config round-trip")
    func saveAndLoad() throws {
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let configURL = tempDir.appendingPathComponent("config.json")
        let service = SettingsService(configURL: configURL)
        let provider = LLMProviderConfig(name: "Test", baseURL: "http://localhost", apiKey: "key", model: "m")
        service.providers.append(provider)
        service.save()

        let service2 = SettingsService(configURL: configURL)
        #expect(service2.providers.count == 1)
        #expect(service2.providers[0].name == "Test")
    }
}
