import Testing
import Foundation
@testable import EchoAct

@Suite("Parakeet plugin — locations")
struct ParakeetPluginLocationTests {
    @Test("Asset name contains the app version and platform")
    func assetName() {
        #expect(ParakeetPluginLocation.assetName(version: "1.3.0") == "EchoAct-Parakeet-1.3.0-macOS-universal.dylib")
    }

    @Test("Download URL points at the release of the same version")
    func downloadURL() {
        UserDefaults.standard.removeObject(forKey: "parakeetPluginURL")
        let url = ParakeetPluginLocation.downloadURL(version: "1.3.0")
        #expect(url?.absoluteString ==
                "https://github.com/DistinguishedDevelopers/EchoAct/releases/download/v1.3.0/EchoAct-Parakeet-1.3.0-macOS-universal.dylib")
    }

    @Test("Checksum URL is the asset URL plus .sha256")
    func checksumURL() {
        UserDefaults.standard.removeObject(forKey: "parakeetPluginURL")
        let url = ParakeetPluginLocation.checksumURL(version: "1.3.0")
        #expect(url?.absoluteString.hasSuffix("EchoAct-Parakeet-1.3.0-macOS-universal.dylib.sha256") == true)
    }

    @Test("Models directory is where FluidAudio keeps the Parakeet v3 models")
    func modelsDirectory() {
        #expect(ParakeetPluginLocation.modelsDirectory.path.hasSuffix("FluidAudio/Models/parakeet-tdt-0.6b-v3"))
    }

    @Test("Each version installs into its own folder")
    func installDirectories() {
        let a = ParakeetPluginLocation.installedURL(version: "1.3.0")
        let b = ParakeetPluginLocation.installedURL(version: "1.4.0")
        #expect(a != b)
        #expect(a.lastPathComponent == ParakeetPluginLocation.fileName)
        #expect(a.deletingLastPathComponent().lastPathComponent == "1.3.0")
    }
}

@Suite("Parakeet plugin — integrity")
struct PluginIntegrityTests {
    @Test("SHA-256 of known data")
    func sha256() {
        // Well-known digest of "abc"
        #expect(PluginIntegrity.sha256Hex(of: Data("abc".utf8)) ==
                "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test("Checksum file: bare digest and shasum output are both accepted")
    func parseChecksum() {
        let digest = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        #expect(PluginIntegrity.expectedChecksum(from: digest) == digest)
        #expect(PluginIntegrity.expectedChecksum(from: "\(digest)  EchoAct-Parakeet.dylib\n") == digest)
        #expect(PluginIntegrity.expectedChecksum(from: digest.uppercased()) == digest)
    }

    @Test("Checksum file: garbage is rejected")
    func parseChecksumGarbage() {
        #expect(PluginIntegrity.expectedChecksum(from: "") == nil)
        #expect(PluginIntegrity.expectedChecksum(from: "<html>Not Found</html>") == nil)
        #expect(PluginIntegrity.expectedChecksum(from: "abc123") == nil)
    }

    @Test("Matching checksum passes, modified data fails")
    func verifyChecksum() throws {
        let data = Data("plugin bytes".utf8)
        let digest = PluginIntegrity.sha256Hex(of: data)
        try PluginIntegrity.verifyChecksum(of: data, expected: digest)
        #expect(throws: PluginIntegrityError.self) {
            try PluginIntegrity.verifyChecksum(of: Data("tampered".utf8), expected: digest)
        }
    }

    @Test("Signature requirement is tied to the team")
    func requirement() {
        let text = PluginIntegrity.requirementString(teamID: "ABCDE12345")
        #expect(text.contains("anchor apple generic"))
        #expect(text.contains("\"ABCDE12345\""))
    }

    @Test("A file that is not signed is rejected")
    func unsignedFileRejected() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("unsigned-\(UUID().uuidString).dylib")
        try Data("not a library".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: PluginIntegrityError.self) {
            try PluginIntegrity.verifySignature(at: url, teamID: "ABCDE12345")
        }
    }

    @Test("Verification fails when the app has no team identity")
    func noTeamID() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("x-\(UUID().uuidString).dylib")
        try Data("x".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: PluginIntegrityError.self) {
            try PluginIntegrity.verifySignature(at: url, teamID: nil)
        }
    }
}

@Suite("Parakeet plugin — manager")
@MainActor
struct ParakeetPluginManagerTests {
    @Test("Not installed for a version that was never downloaded")
    func notInstalled() {
        let manager = ParakeetPluginManager(appVersion: "0.0.0-test-\(UUID().uuidString)")
        #expect(manager.status == .notInstalled)
        #expect(!manager.isInstalled)
    }

    @Test("Loading fails cleanly and reports the error when the download is not available")
    func downloadFailureIsReported() async {
        // Point the download at a closed local port so no network is used.
        UserDefaults.standard.set("http://127.0.0.1:1/plugin.dylib", forKey: "parakeetPluginURL")
        defer { UserDefaults.standard.removeObject(forKey: "parakeetPluginURL") }
        let manager = ParakeetPluginManager(appVersion: "0.0.0-test-\(UUID().uuidString)")
        await #expect(throws: (any Error).self) { _ = try await manager.ensureLoaded() }
        if case .failed = manager.status {} else { Issue.record("status should be .failed, was \(manager.status)") }
    }
}
