# Plan: Make FluidAudio an Optional Download

## Goal
Ship a slim app binary that works out of the box with Apple Speech. Users who want advanced FluidAudio transcription can download it on demand.

## Current State
- FluidAudio is a static SPM dependency (~10-20MB compiled code + transitive deps)
- The ML model (~600MB) is already downloaded at runtime via `AsrModels.downloadAndLoad()`
- Only 2 files import FluidAudio: `TranscriptionActor.swift`, `TranscriptionService.swift`
- Apple Speech fallback already exists and works
- `TranscriptionService` already has engine-switching via `activeEngine`

## Architecture: Dynamic Framework Plugin

### Step 1: Define a plugin protocol in the main app
Create `Govori/Models/SpeechEnginePlugin.swift`:
```swift
protocol SpeechEnginePlugin {
    func loadModels() async throws
    var isLoaded: Bool { get }
    func transcribe(samples: [Float]) async throws -> String
    func transcribe(buffer: AVAudioPCMBuffer) async throws -> String
}
```

### Step 2: Create a separate framework target
- New target: `FluidAudioPlugin.framework` (dynamic framework)
- This target depends on the FluidAudio SPM package
- It exports a single class `FluidAudioEngine: NSObject, SpeechEnginePlugin`
- Contains the current `TranscriptionActor` logic
- Also includes `AudioConverter` usage for resampling

### Step 3: Remove FluidAudio from main app target
- Main app target no longer links FluidAudio
- `TranscriptionService` uses the protocol instead of direct FluidAudio types
- `import FluidAudio` removed from main app files

### Step 4: Runtime plugin loading
```swift
// In TranscriptionService or a new PluginManager:
let pluginURL = Constants.pluginsDirectory
    .appendingPathComponent("FluidAudioPlugin.framework")

if let bundle = Bundle(url: pluginURL), bundle.load(),
   let pluginClass = bundle.principalClass as? SpeechEnginePlugin.Type {
    fluidAudioEngine = pluginClass.init()
}
```

### Step 5: Download mechanism
- Host the signed `.framework` bundle on S3/CDN (or GitHub Releases)
- Settings UI: "Download FluidAudio Engine" button with progress bar
- Download to `~/Library/Application Support/Govori/Plugins/`
- Verify code signature after download before loading

### Step 6: Update Settings UI
- Audio Settings: show which engine is active
- If FluidAudio not installed: show download button + size estimate
- If installed: show version, option to remove
- Option to choose preferred engine (Apple Speech vs FluidAudio)

## Code Signing
- Add `com.apple.security.cs.disable-library-validation` to entitlements
  (allows loading frameworks not embedded in the app bundle)
- Sign the plugin framework with the same Developer ID
- Verify signature at load time with `SecStaticCodeCheckValidity`

## Files to Modify
1. `Govori/Models/SpeechEnginePlugin.swift` - NEW: protocol definition
2. `Govori/Services/TranscriptionService.swift` - use protocol, remove `import FluidAudio`
3. `Govori/Services/TranscriptionActor.swift` - move into plugin framework
4. `Govori/Services/PluginManager.swift` - NEW: download + load logic
5. `Govori/UI/Settings/AudioSettingsView.swift` - download UI
6. `Govori/Resources/Govori.entitlements` - add library validation entitlement
7. `project.yml` - add FluidAudioPlugin framework target, remove FluidAudio from main target

## Size Impact Estimate
- Current app binary: ~18MB
- After removing FluidAudio: ~5-8MB (removing FluidAudio, swift-transformers, swift-nio, swift-crypto, etc.)
- Plugin framework download: ~15-20MB
- Model download: ~600MB (unchanged, already separate)

## Risks & Considerations
- Swift ABI stability: protocol conformance across dynamic boundaries works on macOS 14+ (Swift 5.9+)
- Framework updates: need a versioning/update mechanism for the plugin
- Sparkle could potentially handle plugin updates too
- If Apple Speech is good enough for most users, this significantly improves first-launch experience
