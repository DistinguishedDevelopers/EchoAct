import Foundation
import FluidAudio

/// SPIKE: proves the library loads in the sandboxed, hardened-runtime host and that FluidAudio is linked in.
/// Returns a malloc'ed C string the caller must free.
@_cdecl("echoact_plugin_probe")
public func echoactPluginProbe() -> UnsafeMutablePointer<CChar>? {
    // Touch FluidAudio types so the linker really keeps them.
    let manager = AsrManager(config: .default)
    let text = "ParakeetPlugin loaded; FluidAudio manager: \(type(of: manager))"
    return strdup(text)
}
