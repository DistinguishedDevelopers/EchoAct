import Foundation
import CryptoKit
import Security
import Darwin

// The Parakeet speech engine (FluidAudio) is not part of the app binary. It lives in a separately built, signed and
// notarized dynamic library that is downloaded the first time the user chooses Parakeet. See `Plugins/ParakeetPlugin`.

// MARK: - Locations and naming

enum ParakeetPluginLocation {
    /// Version of the C interface between the app and the plugin. Must match `abiVersion` in the plugin.
    static let abiVersion: Int32 = 1

    static let fileName = "libParakeetPlugin.dylib"
    private static let releaseBase = "https://github.com/DistinguishedDevelopers/EchoAct/releases/download"
    /// Developer override (e.g. a local test server); not used in normal operation.
    private static let overrideKey = "parakeetPluginURL"

    /// Release asset name, e.g. `EchoAct-Parakeet-1.3.0-macOS-universal.dylib`.
    static func assetName(version: String) -> String {
        "EchoAct-Parakeet-\(version)-macOS-universal.dylib"
    }

    static func downloadURL(version: String) -> URL? {
        if let override = UserDefaults.standard.string(forKey: overrideKey), let url = URL(string: override) {
            return url
        }
        return URL(string: "\(releaseBase)/v\(version)/\(assetName(version: version))")
    }

    static func checksumURL(version: String) -> URL? {
        downloadURL(version: version).map { $0.appendingPathExtension("sha256") }
    }

    /// `<Application Support>/EchoAct/Plugins/Parakeet`; each app version gets its own subfolder.
    static var rootDirectory: URL {
        Constants.appSupportDirectory.appendingPathComponent("Plugins/Parakeet", isDirectory: true)
    }

    /// Where FluidAudio (inside the plugin) keeps the Parakeet v3 models. Used only as a hint to tell the user the
    /// models are already on disk; the plugin itself decides what to download.
    static var modelsDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FluidAudio/Models/parakeet-tdt-0.6b-v3", isDirectory: true)
    }

    static func installDirectory(version: String) -> URL {
        rootDirectory.appendingPathComponent(version, isDirectory: true)
    }

    static func installedURL(version: String) -> URL {
        installDirectory(version: version).appendingPathComponent(fileName)
    }
}

// MARK: - Integrity

enum PluginIntegrityError: LocalizedError {
    case checksumMissing
    case checksumMismatch
    case appNotSigned
    case invalidSignature(String)

    var errorDescription: String? {
        switch self {
        case .checksumMissing: "The plugin checksum could not be read."
        case .checksumMismatch: "The downloaded plugin is corrupted (checksum mismatch)."
        case .appNotSigned: "EchoAct is not signed with a developer team, so the plugin cannot be verified."
        case .invalidSignature(let reason): "The plugin is not signed by the same developer as EchoAct (\(reason))."
        }
    }
}

enum PluginIntegrity {
    static func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Extracts the hex digest from a `.sha256` file, which is either just the digest or `shasum` output
    /// (`<digest>  <file name>`).
    static func expectedChecksum(from fileContents: String) -> String? {
        guard let first = fileContents.split(whereSeparator: \.isWhitespace).first else { return nil }
        let digest = first.lowercased()
        let isHex = digest.count == 64 && digest.allSatisfy { $0.isHexDigit }
        return isHex ? digest : nil
    }

    static func verifyChecksum(of data: Data, expected: String) throws {
        guard sha256Hex(of: data) == expected.lowercased() else { throw PluginIntegrityError.checksumMismatch }
    }

    /// Requirement the plugin must satisfy: a certificate chaining to Apple, issued to our own team.
    static func requirementString(teamID: String) -> String {
        "anchor apple generic and certificate leaf[subject.OU] = \"\(teamID)\""
    }

    /// Team identifier the running app is signed with, or nil for ad-hoc / unsigned builds.
    static func hostTeamID() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return nil }
        return dict[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// Verifies the code signature of the plugin at `url` against our team requirement.
    static func verifySignature(at url: URL, teamID: String? = hostTeamID()) throws {
        guard let teamID else { throw PluginIntegrityError.appNotSigned }
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &staticCode) == errSecSuccess, let staticCode else {
            throw PluginIntegrityError.invalidSignature("unreadable")
        }
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(requirementString(teamID: teamID) as CFString, [], &requirement) == errSecSuccess,
              let requirement else {
            throw PluginIntegrityError.invalidSignature("bad requirement")
        }
        let status = SecStaticCodeCheckValidity(staticCode, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), requirement)
        guard status == errSecSuccess else {
            let message = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
            throw PluginIntegrityError.invalidSignature(message)
        }
    }
}

// MARK: - Loaded plugin (C interface)

enum ParakeetPluginError: LocalizedError {
    case cannotLoad(String)
    case missingSymbol(String)
    case incompatible(found: Int32, expected: Int32)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .cannotLoad(let reason): "The Parakeet plugin could not be loaded: \(reason)"
        case .missingSymbol(let name): "The Parakeet plugin is incomplete (missing \(name))."
        case .incompatible(let found, let expected):
            "The Parakeet plugin is incompatible with this version of EchoAct (interface \(found), expected \(expected))."
        case .failed(let message): message
        }
    }
}

/// The dynamically loaded plugin. Wraps its asynchronous C functions in Swift concurrency.
final class ParakeetPluginBridge: @unchecked Sendable {
    private typealias Callback = @convention(c) (UnsafeMutableRawPointer?, Int32, UnsafePointer<CChar>?) -> Void
    private typealias AbiVersionFn = @convention(c) () -> Int32
    private typealias LoadFn = @convention(c) (Callback, UnsafeMutableRawPointer?) -> Void
    private typealias TranscribeFn = @convention(c) (UnsafePointer<Float>?, Int64, Callback, UnsafeMutableRawPointer?) -> Void
    private typealias UnloadFn = @convention(c) () -> Void
    private typealias CancelFn = @convention(c) () -> Void

    /// Carries the continuation through the C callback's `void *` context.
    private final class Box: @unchecked Sendable {
        private let continuation: CheckedContinuation<String?, Error>
        private let lock = NSLock()
        private var finished = false
        init(_ continuation: CheckedContinuation<String?, Error>) { self.continuation = continuation }

        /// Resumes the waiting caller once; later results (e.g. the plugin's late answer after a cancel) are dropped.
        func finish(_ result: Result<String?, Error>) {
            lock.lock()
            let alreadyDone = finished
            finished = true
            lock.unlock()
            if !alreadyDone { continuation.resume(with: result) }
        }
    }

    private static let callback: Callback = { context, status, text in
        guard let context else { return }
        let box = Unmanaged<Box>.fromOpaque(context).takeRetainedValue()
        let message = text.map { String(cString: $0) }
        if status == 0 {
            box.finish(.success(message))
        } else {
            box.finish(.failure(ParakeetPluginError.failed(message ?? "Unknown error")))
        }
    }

    private let loadFn: LoadFn
    private let transcribeFn: TranscribeFn
    private let unloadFn: UnloadFn
    /// Optional: plugins built before cancellation was added do not export it.
    private let cancelFn: CancelFn?

    /// Whether this plugin build can stop a running model download. Older plugins keep downloading when cancelled.
    var supportsCancel: Bool { cancelFn != nil }

    /// Loads the library at `url`. The caller must have verified its integrity first.
    init(url: URL) throws {
        guard let handle = dlopen(url.path, RTLD_NOW | RTLD_LOCAL) else {
            throw ParakeetPluginError.cannotLoad(String(cString: dlerror()))
        }
        func symbol<T>(_ name: String, as type: T.Type) throws -> T {
            guard let pointer = dlsym(handle, name) else { throw ParakeetPluginError.missingSymbol(name) }
            return unsafeBitCast(pointer, to: type)
        }
        let abiVersion = try symbol("echoact_parakeet_abi_version", as: AbiVersionFn.self)
        let found = abiVersion()
        guard found == ParakeetPluginLocation.abiVersion else {
            throw ParakeetPluginError.incompatible(found: found, expected: ParakeetPluginLocation.abiVersion)
        }
        loadFn = try symbol("echoact_parakeet_load", as: LoadFn.self)
        transcribeFn = try symbol("echoact_parakeet_transcribe", as: TranscribeFn.self)
        unloadFn = try symbol("echoact_parakeet_unload", as: UnloadFn.self)
        cancelFn = dlsym(handle, "echoact_parakeet_cancel").map { unsafeBitCast($0, to: CancelFn.self) }
    }

    /// Downloads (first time) and loads the Parakeet models inside the plugin.
    func loadModels() async throws {
        // On cancel, ask the plugin to stop (plugins without cancel support keep downloading in the background) and
        // return to the caller right away instead of waiting for the plugin's answer.
        let holder = BoxHolder()
        try await withTaskCancellationHandler {
            _ = try await call(holder: holder) { [loadFn] context in loadFn(Self.callback, context) }
        } onCancel: { [cancelFn] in
            cancelFn?()
            holder.box?.finish(.failure(CancellationError()))
        }
    }

    /// Lets the cancellation handler reach the pending call's box.
    private final class BoxHolder: @unchecked Sendable {
        private let lock = NSLock()
        private var _box: Box?
        var box: Box? {
            get { lock.lock(); defer { lock.unlock() }; return _box }
            set { lock.lock(); defer { lock.unlock() }; _box = newValue }
        }
    }

    /// Transcribes 16 kHz mono samples.
    func transcribe(samples: [Float]) async throws -> String {
        let text = try await call { [transcribeFn] context in
            samples.withUnsafeBufferPointer { transcribeFn($0.baseAddress, Int64($0.count), Self.callback, context) }
        }
        return text ?? ""
    }

    func unload() {
        unloadFn()
    }

    private func call(holder: BoxHolder? = nil, _ start: (UnsafeMutableRawPointer) -> Void) async throws -> String? {
        try await withCheckedThrowingContinuation { continuation in
            let box = Box(continuation)
            holder?.box = box
            if Task.isCancelled {
                box.finish(.failure(CancellationError()))
                return
            }
            let context = Unmanaged.passRetained(box).toOpaque()
            start(context)
        }
    }
}

// MARK: - Download and install

@MainActor
@Observable
final class ParakeetPluginManager {
    enum Status: Equatable {
        case notInstalled
        /// Download in progress; `fraction` is nil until the size is known.
        case downloading(fraction: Double?)
        case installed
        case failed(String)
    }

    private(set) var status: Status
    private var bridge: ParakeetPluginBridge?
    private var installTask: Task<ParakeetPluginBridge, Error>?
    let appVersion: String

    init(appVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0") {
        self.appVersion = appVersion
        status = FileManager.default.fileExists(atPath: ParakeetPluginLocation.installedURL(version: appVersion).path)
            ? .installed : .notInstalled
    }

    var isInstalled: Bool { status == .installed }

    /// The plugin and the Parakeet models are both already on disk, so using Parakeet needs no download.
    var isReadyOnDisk: Bool {
        isInstalled && FileManager.default.fileExists(
            atPath: ParakeetPluginLocation.modelsDirectory.appendingPathComponent("Encoder.mlmodelc").path)
    }

    /// Whether the loaded plugin can abort its model download (see `ParakeetPluginBridge.supportsCancel`).
    var canCancelModelDownload: Bool { bridge?.supportsCancel ?? false }

    /// Returns the loaded plugin, downloading and verifying it first if necessary. Concurrent callers share one install.
    func ensureLoaded() async throws -> ParakeetPluginBridge {
        if let bridge { return bridge }
        if let installTask { return try await installTask.value }
        let task = Task { try await self.installAndLoad() }
        installTask = task
        defer { installTask = nil }
        do {
            // The install runs in its own task, so cancellation has to be forwarded to it.
            let loaded = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            bridge = loaded
            return loaded
        } catch {
            if Task.isCancelled || error is CancellationError {
                // Cancelled by the user: not an error. Remove a half-finished download state.
                status = FileManager.default.fileExists(atPath: ParakeetPluginLocation.installedURL(version: appVersion).path)
                    ? .installed : .notInstalled
                throw CancellationError()
            }
            status = .failed(error.localizedDescription)
            throw error
        }
    }

    /// Deletes the downloaded plugin. A plugin that is already loaded stays active until the app restarts.
    func remove() {
        try? FileManager.default.removeItem(at: ParakeetPluginLocation.rootDirectory)
        if bridge == nil { status = .notInstalled }
    }

    // MARK: Private

    private func installAndLoad() async throws -> ParakeetPluginBridge {
        let url = ParakeetPluginLocation.installedURL(version: appVersion)
        if !FileManager.default.fileExists(atPath: url.path) {
            try await download(to: url)
        }
        // Verify on every load: the file lives in a user-writable folder.
        try PluginIntegrity.verifySignature(at: url)
        let loaded = try ParakeetPluginBridge(url: url)
        status = .installed
        removeOtherVersions()
        return loaded
    }

    private func download(to destination: URL) async throws {
        guard let assetURL = ParakeetPluginLocation.downloadURL(version: appVersion),
              let checksumURL = ParakeetPluginLocation.checksumURL(version: appVersion) else {
            throw ParakeetPluginError.cannotLoad("invalid download address")
        }
        status = .downloading(fraction: nil)

        let (checksumData, checksumResponse) = try await URLSession.shared.data(from: checksumURL)
        try Self.requireOK(checksumResponse, what: "plugin checksum")
        guard let expected = PluginIntegrity.expectedChecksum(from: String(decoding: checksumData, as: UTF8.self)) else {
            throw PluginIntegrityError.checksumMissing
        }

        let (bytes, response) = try await URLSession.shared.bytes(from: assetURL)
        try Self.requireOK(response, what: "plugin")
        let total = response.expectedContentLength
        var data = Data()
        if total > 0 { data.reserveCapacity(Int(total)) }
        var sinceUpdate = 0
        for try await byte in bytes {
            data.append(byte)
            sinceUpdate += 1
            if sinceUpdate >= 256 * 1024, total > 0 {
                sinceUpdate = 0
                status = .downloading(fraction: Double(data.count) / Double(total))
            }
        }

        try PluginIntegrity.verifyChecksum(of: data, expected: expected)

        let directory = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let partial = directory.appendingPathComponent(ParakeetPluginLocation.fileName + ".part")
        try data.write(to: partial, options: .atomic)
        do {
            try PluginIntegrity.verifySignature(at: partial)
        } catch {
            try? FileManager.default.removeItem(at: partial)
            throw error
        }
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: partial, to: destination)
    }

    private static func requireOK(_ response: URLResponse, what: String) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            throw ParakeetPluginError.cannotLoad("downloading the \(what) failed (HTTP \(http.statusCode))")
        }
    }

    /// Plugins of older app versions are no longer needed.
    private func removeOtherVersions() {
        let root = ParakeetPluginLocation.rootDirectory
        guard let entries = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        for entry in entries where entry.lastPathComponent != appVersion {
            try? FileManager.default.removeItem(at: entry)
        }
    }
}
