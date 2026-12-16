import Foundation
import Darwin

/// SPIKE (temporary): checks whether the sandboxed, hardened-runtime app can load a separately signed library.
/// If `<Application Support>/PluginSpike/libParakeetPlugin.dylib` exists at launch, it is dlopen'ed and probed;
/// the outcome is written to `<Application Support>/PluginSpike/result.txt`.
enum PluginSpike {
    /// Fire-and-wait report to the spike server (the container is not readable from outside).
    private static func report(_ text: String) {
        guard let url = URL(string: "http://127.0.0.1:47831/report") else { return }
        var post = URLRequest(url: url)
        post.httpMethod = "POST"
        post.httpBody = Data(text.utf8)
        post.timeoutInterval = 2
        let sent = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: post) { _, _, _ in sent.signal() }.resume()
        sent.wait()
    }

    static func runIfRequested() {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let dir = support.appendingPathComponent("PluginSpike", isDirectory: true)
        let lib = dir.appendingPathComponent("libParakeetPlugin.dylib")

        // Download like the real feature would (the sandboxed app writes the file itself). Silently skip if no spike server.
        guard let url = URL(string: "http://127.0.0.1:47831/plugin.dylib") else { return }
        var request = URLRequest(url: url)
        request.timeoutInterval = 2
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var downloaded: Data?
        URLSession.shared.dataTask(with: request) { data, response, _ in
            if (response as? HTTPURLResponse)?.statusCode == 200 { downloaded = data }
            done.signal()
        }.resume()
        done.wait()
        guard let data = downloaded else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: lib)
        report("stage: downloaded \(data.count) bytes")
        do { try data.write(to: lib) } catch { report("stage: write FAILED \(error)"); return }
        report("stage: written; quarantine after write: \(quarantineValue(lib) ?? "none")")

        // Mode from the spike server: "clear" = remove the quarantine flag ourselves before loading.
        if let modeURL = URL(string: "http://127.0.0.1:47831/mode"),
           let (modeData, _) = try? syncFetch(modeURL),
           String(decoding: modeData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == "clear" {
            let rc = removexattr(lib.path, "com.apple.quarantine", 0)
            report("stage: removexattr quarantine rc=\(rc) errno=\(rc == 0 ? 0 : errno); now: \(quarantineValue(lib) ?? "none")")
        }
        report("stage: calling dlopen")

        var lines = ["lib: \(lib.path)", "downloaded bytes: \(data.count)"]
        if let q = quarantineValue(lib) { lines.append("quarantine xattr: \(q)") } else { lines.append("quarantine xattr: none") }

        if let handle = dlopen(lib.path, RTLD_NOW | RTLD_LOCAL) {
            lines.append("dlopen: OK")
            if let sym = dlsym(handle, "echoact_plugin_probe") {
                typealias Probe = @convention(c) () -> UnsafeMutablePointer<CChar>?
                let probe = unsafeBitCast(sym, to: Probe.self)
                if let cstr = probe() {
                    lines.append("probe: \(String(cString: cstr))")
                    free(cstr)
                } else {
                    lines.append("probe: returned nil")
                }
            } else {
                lines.append("dlsym: FAILED \(String(cString: dlerror()))")
            }
        } else {
            lines.append("dlopen: FAILED \(String(cString: dlerror()))")
        }
        let text = lines.joined(separator: "\n") + "\n"
        print("🔌 PluginSpike:\n\(text)")
        report("RESULT:\n" + text)
    }

    private static func syncFetch(_ url: URL) throws -> (Data, URLResponse) {
        var request = URLRequest(url: url)
        request.timeoutInterval = 2
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: (Data, URLResponse)?
        URLSession.shared.dataTask(with: request) { data, response, _ in
            if let data, let response { result = (data, response) }
            done.signal()
        }.resume()
        done.wait()
        guard let result else { throw URLError(.cannotConnectToHost) }
        return result
    }

    private static func quarantineValue(_ url: URL) -> String? {
        let size = getxattr(url.path, "com.apple.quarantine", nil, 0, 0, 0)
        guard size > 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: size)
        let n = getxattr(url.path, "com.apple.quarantine", &buf, size, 0, 0)
        return n > 0 ? String(decoding: buf.prefix(n), as: UTF8.self) : nil
    }
}
