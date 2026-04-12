# Govori Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build Govori, a native macOS menu bar voice dictation app using FluidAudio + Parakeet TDT v3 on Apple Silicon.

**Architecture:** AppKit shell + SwiftUI views. AppKit owns lifecycle, menu bar (NSStatusItem), floating panel (NSPanel), windows. SwiftUI renders all view content via NSHostingView. Service layer is UI-agnostic with @MainActor @Observable classes delegating heavy work to background actors. Swift 6 strict concurrency.

**Tech Stack:** Swift 6, AppKit, SwiftUI, FluidAudio (SPM), SwiftData, Carbon API (hotkeys), AVAudioEngine, NLLanguageRecognizer, Sparkle (updates), XcodeGen (project generation)

**Spec:** `docs/superpowers/specs/2026-03-17-govori-design.md`

**Project location:** `~/workspace/ai/Govori/`

---

## File Structure

```
Govori/
├── project.yml                          # XcodeGen project spec (SPM deps defined here)
├── Govori/
│   ├── App/
│   │   ├── AppDelegate.swift            # NSApplicationDelegate, app lifecycle
│   │   ├── AppCoordinator.swift         # Wires services, owns the pipeline
│   │   └── Info.plist                   # LSUIElement, permissions, bundle ID
│   ├── Models/
│   │   ├── AppState.swift               # TranscriptionState enum, Mode enum
│   │   ├── HotkeyBinding.swift          # Codable hotkey config
│   │   ├── LLMProviderConfig.swift      # Codable provider config
│   │   ├── CustomAction.swift           # Codable custom action
│   │   └── TranscriptionEntry.swift     # SwiftData @Model
│   ├── Services/
│   │   ├── SettingsService.swift        # UserDefaults + JSON config
│   │   ├── AudioCaptureService.swift    # AVAudioEngine wrapper
│   │   ├── TranscriptionActor.swift     # Actor wrapping FluidAudio
│   │   ├── TranscriptionService.swift   # @MainActor orchestrator
│   │   ├── HotkeyService.swift          # Carbon API hotkeys
│   │   ├── TextInsertionService.swift   # AXUIElement + CGEvent
│   │   ├── LLMProvider.swift            # Protocol definition
│   │   ├── OpenAICompatibleProvider.swift # OpenAI-compatible implementation
│   │   ├── LLMService.swift             # Provider management + processing
│   │   ├── HistoryService.swift         # SwiftData CRUD + FTS
│   │   └── PermissionService.swift      # Mic + Accessibility checks
│   ├── UI/
│   │   ├── MenuBar/
│   │   │   └── MenuBarController.swift  # NSStatusItem + menu
│   │   ├── Widget/
│   │   │   ├── WidgetPanelController.swift  # NSPanel management
│   │   │   ├── WidgetView.swift         # Main SwiftUI widget view
│   │   │   └── AudioLevelView.swift     # Waveform/level meter
│   │   ├── Settings/
│   │   │   ├── SettingsWindowController.swift
│   │   │   ├── SettingsView.swift       # Tab container
│   │   │   ├── GeneralSettingsView.swift
│   │   │   ├── HotkeySettingsView.swift
│   │   │   ├── HotkeyRecorderView.swift
│   │   │   ├── AudioSettingsView.swift
│   │   │   ├── LLMSettingsView.swift
│   │   │   ├── CustomActionsView.swift
│   │   │   └── AboutView.swift
│   │   ├── History/
│   │   │   ├── HistoryWindowController.swift
│   │   │   └── HistoryView.swift
│   │   └── Onboarding/
│   │       ├── OnboardingWindowController.swift
│   │       └── OnboardingView.swift
│   ├── Resources/
│   │   ├── Assets.xcassets              # App icon, menu bar icons
│   │   └── Govori.entitlements          # Audio input, hardened runtime
│   └── Utilities/
│       └── Constants.swift              # App-wide constants
├── GovoriTests/
│   ├── Models/
│   │   ├── CustomActionTests.swift
│   │   └── LLMProviderConfigTests.swift
│   ├── Services/
│   │   ├── SettingsServiceTests.swift
│   │   ├── HotkeyServiceTests.swift
│   │   ├── LLMServiceTests.swift
│   │   ├── HistoryServiceTests.swift
│   │   └── TextInsertionServiceTests.swift
│   └── Mocks/
│       ├── MockLLMProvider.swift
│       └── MockTranscriptionActor.swift
└── README.md
```

---

## Chunk 1: Project Foundation + Data Models + Settings

### Task 1: Create Xcode project via XcodeGen

**Files:**
- Create: `Govori/project.yml`
- Create: `Govori/Govori/App/Info.plist`
- Create: `Govori/Govori/Resources/Govori.entitlements`
- Create: `Govori/Govori/Resources/Assets.xcassets/Contents.json`

- [ ] **Step 1: Install XcodeGen if needed**

```bash
brew install xcodegen
```

- [ ] **Step 2: Create project directory structure**

```bash
mkdir -p ~/workspace/ai/Govori
cd ~/workspace/ai/Govori
mkdir -p Govori/{App,Models,Services,UI/{MenuBar,Widget,Settings,History,Onboarding},Resources/Assets.xcassets,Utilities}
mkdir -p GovoriTests/{Models,Services,Mocks}
```

- [ ] **Step 3: Create project.yml**

```yaml
name: Govori
options:
  bundleIdPrefix: com.govori
  deploymentTarget:
    macOS: "14.0"
  xcodeVersion: "16.0"
  minimumXcodeGenVersion: "2.38"

packages:
  FluidAudio:
    url: https://github.com/FluidInference/FluidAudio.git
    from: "0.12.0"
  Sparkle:
    url: https://github.com/sparkle-project/Sparkle.git
    from: "2.6.0"

targets:
  Govori:
    type: application
    platform: macOS
    sources:
      - Govori
    settings:
      base:
        SWIFT_VERSION: "6.0"
        SWIFT_STRICT_CONCURRENCY: complete
        PRODUCT_BUNDLE_IDENTIFIER: com.govori.app
        INFOPLIST_FILE: Govori/App/Info.plist
        CODE_SIGN_ENTITLEMENTS: Govori/Resources/Govori.entitlements
        ENABLE_HARDENED_RUNTIME: YES
        LD_RUNPATH_SEARCH_PATHS: "@executable_path/../Frameworks"
    dependencies:
      - package: FluidAudio
      - package: Sparkle
    info:
      path: Govori/App/Info.plist
      properties:
        LSUIElement: true
        CFBundleName: Govori
        CFBundleDisplayName: Govori
        NSMicrophoneUsageDescription: "Govori needs microphone access for voice dictation."
        NSAppleEventsUsageDescription: "Govori needs automation access for text insertion."

  GovoriTests:
    type: bundle.unit-test
    platform: macOS
    sources:
      - GovoriTests
    dependencies:
      - target: Govori
    settings:
      base:
        SWIFT_VERSION: "6.0"
```

- [ ] **Step 4: Create Info.plist**

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>LSUIElement</key>
    <true/>
    <key>CFBundleName</key>
    <string>Govori</string>
    <key>CFBundleDisplayName</key>
    <string>Govori</string>
    <key>CFBundleIdentifier</key>
    <string>com.govori.app</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>Govori needs microphone access for voice dictation.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>Govori needs automation access for text insertion.</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
```

- [ ] **Step 5: Create entitlements**

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.audio-input</key>
    <true/>
    <key>com.apple.security.device.audio-input</key>
    <true/>
    <key>com.apple.security.network.client</key>
    <true/>
    <key>com.apple.security.files.user-selected.read-only</key>
    <true/>
</dict>
</plist>
```

- [ ] **Step 6: Create Assets.xcassets/Contents.json**

```json
{
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
```

- [ ] **Step 7: Generate Xcode project and verify it opens**

```bash
cd ~/workspace/ai/Govori
xcodegen generate
open Govori.xcodeproj
```

- [ ] **Step 8: Initialize git and commit**

```bash
cd ~/workspace/ai/Govori
git init
echo ".DS_Store\n*.xcodeproj\nbuild/\n.build/\nDerivedData/" > .gitignore
git add -A
git commit -m "feat: initialize Govori Xcode project with XcodeGen"
```

---

### Task 2: Data Models

**Files:**
- Create: `Govori/Govori/Models/AppState.swift`
- Create: `Govori/Govori/Models/HotkeyBinding.swift`
- Create: `Govori/Govori/Models/LLMProviderConfig.swift`
- Create: `Govori/Govori/Models/CustomAction.swift`
- Create: `Govori/Govori/Models/TranscriptionEntry.swift`
- Create: `Govori/Govori/Utilities/Constants.swift`
- Test: `GovoriTests/Models/CustomActionTests.swift`
- Test: `GovoriTests/Models/LLMProviderConfigTests.swift`

- [ ] **Step 1: Write tests for data models**

```swift
// GovoriTests/Models/CustomActionTests.swift
import Testing
@testable import Govori

@Suite("CustomAction")
struct CustomActionTests {
    @Test("Prompt template replaces placeholders")
    func promptTemplateSubstitution() {
        let action = CustomAction(
            name: "Formal",
            hotkey: HotkeyBinding(keyCode: 18, modifiers: [.control]),
            activationMode: .pushToTalk,
            promptTemplate: "Make formal ({{language}}): {{transcription}}"
        )
        let result = action.renderedPrompt(transcription: "hello world", language: "English")
        #expect(result == "Make formal (English): hello world")
    }

    @Test("JSON round-trip encoding")
    func jsonRoundTrip() throws {
        let action = CustomAction(
            name: "Test",
            hotkey: HotkeyBinding(keyCode: 18, modifiers: [.control]),
            activationMode: .toggle,
            promptTemplate: "{{transcription}}"
        )
        let data = try JSONEncoder().encode(action)
        let decoded = try JSONDecoder().decode(CustomAction.self, from: data)
        #expect(decoded.name == action.name)
        #expect(decoded.activationMode == .toggle)
    }
}

// GovoriTests/Models/LLMProviderConfigTests.swift
import Testing
@testable import Govori

@Suite("LLMProviderConfig")
struct LLMProviderConfigTests {
    @Test("JSON round-trip encoding")
    func jsonRoundTrip() throws {
        let config = LLMProviderConfig(
            name: "OpenAI",
            baseURL: "https://api.openai.com/v1",
            apiKey: "sk-test",
            model: "gpt-4o"
        )
        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(LLMProviderConfig.self, from: data)
        #expect(decoded.name == "OpenAI")
        #expect(decoded.baseURL == "https://api.openai.com/v1")
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

```bash
cd ~/workspace/ai/Govori && xcodegen generate && xcodebuild test -scheme GovoriTests -destination 'platform=macOS' 2>&1 | tail -20
```
Expected: compilation errors — types don't exist yet.

- [ ] **Step 3: Implement AppState.swift**

```swift
// Govori/Govori/Models/AppState.swift
import Foundation
import AVFoundation

/// Wrapper to pass AVAudioPCMBuffer across actor boundaries under Swift 6 strict concurrency.
struct SendableAudioBuffer: @unchecked Sendable {
    let buffer: AVAudioPCMBuffer
}

enum TranscriptionState: Sendable {
    case idle
    case loading
    case ready
    case recording
    case processing
    case error(String)
}

enum TranscriptionMode: String, Codable, Sendable, CaseIterable {
    case dictation
    case translate
    case smartFix
    case custom
}

enum ActivationMode: String, Codable, Sendable {
    case pushToTalk
    case toggle
}
```

- [ ] **Step 4: Implement HotkeyBinding.swift**

```swift
// Govori/Govori/Models/HotkeyBinding.swift
import Foundation
import Carbon

struct KeyModifiers: OptionSet, Codable, Sendable {
    let rawValue: UInt32

    static let control = KeyModifiers(rawValue: UInt32(controlKey))
    static let option  = KeyModifiers(rawValue: UInt32(optionKey))
    static let command = KeyModifiers(rawValue: UInt32(cmdKey))
    static let shift   = KeyModifiers(rawValue: UInt32(shiftKey))
}

struct HotkeyBinding: Codable, Sendable {
    var keyCode: UInt32
    var modifiers: KeyModifiers

    var carbonModifiers: UInt32 { modifiers.rawValue }
}
```

- [ ] **Step 5: Implement LLMProviderConfig.swift**

```swift
// Govori/Govori/Models/LLMProviderConfig.swift
import Foundation

struct LLMProviderConfig: Codable, Sendable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var baseURL: String
    var apiKey: String
    var model: String
}
```

- [ ] **Step 6: Implement CustomAction.swift**

```swift
// Govori/Govori/Models/CustomAction.swift
import Foundation

struct CustomAction: Codable, Sendable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var hotkey: HotkeyBinding
    var activationMode: ActivationMode
    var promptTemplate: String
    var providerOverride: String?

    func renderedPrompt(transcription: String, language: String) -> String {
        promptTemplate
            .replacingOccurrences(of: "{{transcription}}", with: transcription)
            .replacingOccurrences(of: "{{language}}", with: language)
    }
}
```

- [ ] **Step 7: Implement TranscriptionEntry.swift**

```swift
// Govori/Govori/Models/TranscriptionEntry.swift
import Foundation
import SwiftData

@Model
final class TranscriptionEntry {
    var id: UUID
    var text: String
    var processedText: String?
    var mode: String  // TranscriptionMode.rawValue
    var customActionName: String?
    var language: String?
    var duration: TimeInterval
    var timestamp: Date

    init(
        text: String,
        processedText: String? = nil,
        mode: TranscriptionMode,
        customActionName: String? = nil,
        language: String? = nil,
        duration: TimeInterval
    ) {
        self.id = UUID()
        self.text = text
        self.processedText = processedText
        self.mode = mode.rawValue
        self.customActionName = customActionName
        self.language = language
        self.duration = duration
        self.timestamp = Date()
    }
}
```

- [ ] **Step 8: Implement Constants.swift**

```swift
// Govori/Govori/Utilities/Constants.swift
import Foundation

enum Constants {
    static let appSupportDirectory: URL = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Govori", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static let configFileURL = appSupportDirectory.appendingPathComponent("config.json")
    static let modelsDirectory = appSupportDirectory.appendingPathComponent("Models", isDirectory: true)

    static let defaultLLMTimeout: TimeInterval = 5.0
    static let streamingChunkInterval: TimeInterval = 0.320  // 320ms
}
```

- [ ] **Step 9: Run tests to verify they pass**

```bash
cd ~/workspace/ai/Govori && xcodegen generate && xcodebuild test -scheme GovoriTests -destination 'platform=macOS' 2>&1 | tail -20
```
Expected: PASS

- [ ] **Step 10: Commit**

```bash
cd ~/workspace/ai/Govori
git add -A
git commit -m "feat: add data models and constants"
```

---

### Task 3: SettingsService

**Files:**
- Create: `Govori/Govori/Services/SettingsService.swift`
- Test: `GovoriTests/Services/SettingsServiceTests.swift`

- [ ] **Step 1: Write tests**

```swift
// GovoriTests/Services/SettingsServiceTests.swift
import Testing
import Foundation
@testable import Govori

@Suite("SettingsService")
@MainActor
struct SettingsServiceTests {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    @Test("Default config is created when no file exists")
    func defaultConfig() throws {
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let configURL = tempDir.appendingPathComponent("config.json")
        let service = SettingsService(configURL: configURL)
        #expect(service.hotkeyBindings.count >= 3)  // dictation, translate, smartFix
        #expect(service.providers.isEmpty)
        #expect(service.customActions.isEmpty)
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
```

- [ ] **Step 2: Run tests to verify they fail**

```bash
xcodebuild test -scheme GovoriTests -destination 'platform=macOS' 2>&1 | grep -E "Test|error"
```

- [ ] **Step 3: Implement SettingsService**

```swift
// Govori/Govori/Services/SettingsService.swift
import Foundation
import SwiftUI

struct GovoriConfig: Codable {
    var hotkeyBindings: [String: HotkeyBindingConfig] = Self.defaultHotkeys
    var providers: [LLMProviderConfig] = []
    var customActions: [CustomAction] = []
    var defaultProviderName: String?
    var translationTargetLanguage: String = "English"

    struct HotkeyBindingConfig: Codable {
        var binding: HotkeyBinding
        var activationMode: ActivationMode
    }

    static let defaultHotkeys: [String: HotkeyBindingConfig] = [
        "dictation": HotkeyBindingConfig(
            binding: HotkeyBinding(keyCode: 18, modifiers: .control),  // Ctrl+1
            activationMode: .pushToTalk
        ),
        "translate": HotkeyBindingConfig(
            binding: HotkeyBinding(keyCode: 19, modifiers: .control),  // Ctrl+2
            activationMode: .pushToTalk
        ),
        "smartFix": HotkeyBindingConfig(
            binding: HotkeyBinding(keyCode: 20, modifiers: .control),  // Ctrl+3
            activationMode: .pushToTalk
        ),
    ]
}

@MainActor
@Observable
final class SettingsService {
    var hotkeyBindings: [String: GovoriConfig.HotkeyBindingConfig]
    var providers: [LLMProviderConfig]
    var customActions: [CustomAction]
    var defaultProviderName: String?
    var translationTargetLanguage: String

    // UserDefaults-backed preferences
    @ObservationIgnored @AppStorage("autoLaunch") var autoLaunch = false
    @ObservationIgnored @AppStorage("autoInsert") var autoInsert = true
    @ObservationIgnored @AppStorage("defaultMode") var defaultMode = TranscriptionMode.dictation.rawValue
    @ObservationIgnored @AppStorage("widgetVisible") var widgetVisible = true
    @ObservationIgnored @AppStorage("useStreaming") var useStreaming = false

    private let configURL: URL

    init(configURL: URL = Constants.configFileURL) {
        self.configURL = configURL
        let config = Self.loadConfig(from: configURL)
        self.hotkeyBindings = config.hotkeyBindings
        self.providers = config.providers
        self.customActions = config.customActions
        self.defaultProviderName = config.defaultProviderName
        self.translationTargetLanguage = config.translationTargetLanguage
    }

    func save() {
        let config = GovoriConfig(
            hotkeyBindings: hotkeyBindings,
            providers: providers,
            customActions: customActions,
            defaultProviderName: defaultProviderName,
            translationTargetLanguage: translationTargetLanguage
        )
        if let data = try? JSONEncoder().encode(config) {
            try? data.write(to: configURL, options: .atomic)
        }
    }

    private static func loadConfig(from url: URL) -> GovoriConfig {
        guard let data = try? Data(contentsOf: url),
              let config = try? JSONDecoder().decode(GovoriConfig.self, from: data)
        else {
            return GovoriConfig()
        }
        return config
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

```bash
xcodebuild test -scheme GovoriTests -destination 'platform=macOS' 2>&1 | grep -E "Test|PASS|FAIL"
```

- [ ] **Step 5: Commit**

```bash
cd ~/workspace/ai/Govori && git add -A && git commit -m "feat: add SettingsService with JSON config + UserDefaults"
```

---

### Task 4: AppDelegate + Basic Menu Bar (Skeleton)

**Files:**
- Create: `Govori/Govori/App/AppDelegate.swift`
- Create: `Govori/Govori/App/AppCoordinator.swift`
- Create: `Govori/Govori/UI/MenuBar/MenuBarController.swift`

- [ ] **Step 1: Implement AppDelegate**

```swift
// Govori/Govori/App/AppDelegate.swift
import AppKit

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var coordinator: AppCoordinator?

    func applicationDidFinishLaunching(_ notification: Notification) {
        coordinator = AppCoordinator()
        coordinator?.start()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false  // Menu bar app — never terminates from window close
    }
}
```

- [ ] **Step 2: Implement AppCoordinator (skeleton)**

```swift
// Govori/Govori/App/AppCoordinator.swift
import AppKit

@MainActor
final class AppCoordinator {
    let settings = SettingsService()
    private var menuBarController: MenuBarController?

    func start() {
        menuBarController = MenuBarController(coordinator: self)
    }
}
```

- [ ] **Step 3: Implement MenuBarController (skeleton)**

```swift
// Govori/Govori/UI/MenuBar/MenuBarController.swift
import AppKit

@MainActor
final class MenuBarController {
    private let statusItem: NSStatusItem
    private weak var coordinator: AppCoordinator?

    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        setupStatusItem()
        buildMenu()
    }

    private func setupStatusItem() {
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: "Govori")
        }
    }

    private func buildMenu() {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Govori", action: nil, keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
    }
}
```

- [ ] **Step 4: Build and run to verify menu bar icon appears**

```bash
cd ~/workspace/ai/Govori && xcodegen generate && xcodebuild build -scheme Govori -destination 'platform=macOS' 2>&1 | tail -5
```
Expected: BUILD SUCCEEDED. Running the app shows a mic icon in the menu bar.

- [ ] **Step 5: Commit**

```bash
cd ~/workspace/ai/Govori && git add -A && git commit -m "feat: add AppDelegate, AppCoordinator, and menu bar skeleton"
```

---

## Chunk 2: Core Services (Audio + Transcription + Hotkeys)

### Task 5: PermissionService

**Files:**
- Create: `Govori/Govori/Services/PermissionService.swift`

- [ ] **Step 1: Implement PermissionService**

```swift
// Govori/Govori/Services/PermissionService.swift
import AVFoundation
import AppKit

@MainActor
@Observable
final class PermissionService {
    var microphoneGranted = false
    var accessibilityGranted = false

    func checkAll() {
        checkMicrophone()
        checkAccessibility()
    }

    func requestMicrophone() async {
        microphoneGranted = await AVCaptureDevice.requestAccess(for: .audio)
    }

    func checkMicrophone() {
        microphoneGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    func checkAccessibility() {
        accessibilityGranted = AXIsProcessTrusted()
    }

    func promptAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
    }

    func openMicrophoneSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
    }

    func openAccessibilitySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}
```

- [ ] **Step 2: Commit**

```bash
cd ~/workspace/ai/Govori && git add -A && git commit -m "feat: add PermissionService for mic and accessibility checks"
```

---

### Task 6: AudioCaptureService

**Files:**
- Create: `Govori/Govori/Services/AudioCaptureService.swift`

- [ ] **Step 1: Implement AudioCaptureService**

```swift
// Govori/Govori/Services/AudioCaptureService.swift
import AVFoundation
import Observation

@MainActor
@Observable
final class AudioCaptureService {
    var isRecording = false
    var audioLevel: Float = 0
    var availableDevices: [AVCaptureDevice] = []

    private var engine: AVAudioEngine?
    private var bufferContinuation: AsyncStream<AVAudioPCMBuffer>.Continuation?
    private var accumulatedBuffers: [AVAudioPCMBuffer] = []
    private let desiredSampleRate: Double = 16000

    func refreshDevices() {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone],
            mediaType: .audio,
            position: .unspecified
        )
        availableDevices = discovery.devices
    }

    func startRecording() -> AsyncStream<AVAudioPCMBuffer> {
        let engine = AVAudioEngine()
        self.engine = engine
        self.accumulatedBuffers = []

        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)

        let (stream, continuation) = AsyncStream<AVAudioPCMBuffer>.makeStream()
        self.bufferContinuation = continuation

        inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            continuation.yield(buffer)
            // Update audio level on main actor
            let level = self?.calculateRMS(buffer: buffer) ?? 0
            Task { @MainActor [weak self] in
                self?.audioLevel = level
            }
        }

        do {
            try engine.start()
            isRecording = true
        } catch {
            print("AudioCaptureService: Failed to start engine: \(error)")
            continuation.finish()
        }

        return stream
    }

    func stopRecording() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        bufferContinuation?.finish()
        bufferContinuation = nil
        isRecording = false
        audioLevel = 0
    }

    private nonisolated func calculateRMS(buffer: AVAudioPCMBuffer) -> Float {
        guard let channelData = buffer.floatChannelData else { return 0 }
        let frames = Int(buffer.frameLength)
        var sum: Float = 0
        for i in 0..<frames {
            let sample = channelData[0][i]
            sum += sample * sample
        }
        return sqrt(sum / Float(max(frames, 1)))
    }
}
```

- [ ] **Step 2: Build to verify compilation**

```bash
cd ~/workspace/ai/Govori && xcodegen generate && xcodebuild build -scheme Govori -destination 'platform=macOS' 2>&1 | tail -5
```

- [ ] **Step 3: Commit**

```bash
cd ~/workspace/ai/Govori && git add -A && git commit -m "feat: add AudioCaptureService with AVAudioEngine"
```

---

### Task 7: TranscriptionActor + TranscriptionService

**Files:**
- Create: `Govori/Govori/Services/TranscriptionActor.swift`
- Create: `Govori/Govori/Services/TranscriptionService.swift`

- [ ] **Step 1: Implement TranscriptionActor**

```swift
// Govori/Govori/Services/TranscriptionActor.swift
import Foundation
import AVFoundation
import FluidAudio

actor TranscriptionActor {
    private var asrManager: AsrManager?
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

    func transcribe(buffer: AVAudioPCMBuffer) async throws -> String {
        guard let manager = asrManager else {
            throw TranscriptionError.modelNotLoaded
        }
        let result = try await manager.transcribe(buffer, source: .microphone)
        return result.text
    }

    func transcribe(samples: [Float]) async throws -> String {
        guard let manager = asrManager else {
            throw TranscriptionError.modelNotLoaded
        }
        let result = try await manager.transcribe(samples, source: .system)
        return result.text
    }
}

enum TranscriptionError: Error, LocalizedError {
    case modelNotLoaded
    case recordingEmpty

    var errorDescription: String? {
        switch self {
        case .modelNotLoaded: "Speech recognition model is not loaded yet."
        case .recordingEmpty: "No audio was recorded."
        }
    }
}
```

- [ ] **Step 2: Implement TranscriptionService**

```swift
// Govori/Govori/Services/TranscriptionService.swift
import Foundation
import AVFoundation
import NaturalLanguage

@MainActor
@Observable
final class TranscriptionService {
    var state: TranscriptionState = .idle
    var lastTranscription: String?
    var detectedLanguage: String?

    private let actor = TranscriptionActor()

    func loadModels(enableStreaming: Bool = false) async {
        state = .loading
        do {
            try await actor.loadModels(modelDir: Constants.modelsDirectory)
            if enableStreaming {
                try await actor.initializeStreaming(modelDir: Constants.modelsDirectory)
            }
            state = .ready
        } catch {
            state = .error("Failed to load models: \(error.localizedDescription)")
        }
    }

    func transcribe(buffers: [AVAudioPCMBuffer]) async -> String? {
        guard !buffers.isEmpty else { return nil }
        state = .processing

        do {
            // Merge buffers into one
            let merged = mergeBuffers(buffers)
            guard let buffer = merged else {
                state = .ready
                return nil
            }
            let text = try await actor.transcribe(buffer: buffer)
            lastTranscription = text
            detectedLanguage = detectLanguage(text)
            state = .ready
            return text
        } catch {
            state = .error(error.localizedDescription)
            return nil
        }
    }

    func transcribeFile(url: URL) async -> String? {
        state = .processing
        do {
            let converter = AudioConverter()
            let samples = try converter.resampleAudioFile(path: url.path)
            let text = try await actor.transcribe(samples: samples)
            lastTranscription = text
            detectedLanguage = detectLanguage(text)
            state = .ready
            return text
        } catch {
            state = .error(error.localizedDescription)
            return nil
        }
    }

    private func detectLanguage(_ text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        return recognizer.dominantLanguage?.rawValue
    }

    private func mergeBuffers(_ buffers: [AVAudioPCMBuffer]) -> AVAudioPCMBuffer? {
        guard let first = buffers.first, let format = buffers.first?.format else { return nil }
        let totalFrames = buffers.reduce(0) { $0 + $1.frameLength }
        guard let merged = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: totalFrames) else { return nil }
        merged.frameLength = totalFrames

        var offset: AVAudioFrameCount = 0
        for buffer in buffers {
            let frames = buffer.frameLength
            for ch in 0..<Int(format.channelCount) {
                guard let src = buffer.floatChannelData?[ch],
                      let dst = merged.floatChannelData?[ch] else { continue }
                dst.advanced(by: Int(offset)).update(from: src, count: Int(frames))
            }
            offset += frames
        }
        return merged
    }
}
```

- [ ] **Step 3: Build to verify compilation**

```bash
cd ~/workspace/ai/Govori && xcodegen generate && xcodebuild build -scheme Govori -destination 'platform=macOS' 2>&1 | tail -10
```
Expected: BUILD SUCCEEDED (or FluidAudio SPM dependency resolves and builds).

- [ ] **Step 4: Commit**

```bash
cd ~/workspace/ai/Govori && git add -A && git commit -m "feat: add TranscriptionActor and TranscriptionService with FluidAudio"
```

---

### Task 8: HotkeyService

**Files:**
- Create: `Govori/Govori/Services/HotkeyService.swift`

- [ ] **Step 1: Implement HotkeyService**

```swift
// Govori/Govori/Services/HotkeyService.swift
import Carbon
import AppKit

@MainActor
@Observable
final class HotkeyService {
    struct RegisteredHotkey {
        let id: UInt32
        let mode: String  // "dictation", "translate", "smartFix", or custom action ID
        let activationMode: ActivationMode
        var hotkeyRef: EventHotKeyRef?
    }

    var registeredHotkeys: [UInt32: RegisteredHotkey] = [:]
    var onHotkeyDown: ((String) -> Void)?
    var onHotkeyUp: ((String) -> Void)?

    private var nextID: UInt32 = 1
    private var eventHandler: EventHandlerRef?

    func registerHotkeys(from settings: SettingsService) {
        unregisterAll()

        for (mode, config) in settings.hotkeyBindings {
            register(mode: mode, binding: config.binding, activationMode: config.activationMode)
        }

        for action in settings.customActions {
            register(mode: action.id.uuidString, binding: action.hotkey, activationMode: action.activationMode)
        }

        installEventHandler()
    }

    func unregisterAll() {
        for (_, hotkey) in registeredHotkeys {
            if let ref = hotkey.hotkeyRef {
                UnregisterEventHotKey(ref)
            }
        }
        registeredHotkeys.removeAll()
        if let handler = eventHandler {
            RemoveEventHandler(handler)
            eventHandler = nil
        }
    }

    private func register(mode: String, binding: HotkeyBinding, activationMode: ActivationMode) {
        let id = nextID
        nextID += 1

        var hotkeyRef: EventHotKeyRef?
        let hotkeyID = EventHotKeyID(signature: OSType(0x474F5652), id: id)  // "GOVR"
        let status = RegisterEventHotKey(
            binding.keyCode,
            binding.carbonModifiers,
            hotkeyID,
            GetApplicationEventTarget(),
            0,
            &hotkeyRef
        )

        if status == noErr {
            registeredHotkeys[id] = RegisteredHotkey(
                id: id, mode: mode, activationMode: activationMode, hotkeyRef: hotkeyRef
            )
        }
    }

    private func installEventHandler() {
        var eventTypes = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]

        let this = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let userData, let event else { return OSStatus(eventNotHandledErr) }
                let service = Unmanaged<HotkeyService>.fromOpaque(userData).takeUnretainedValue()

                var hotkeyID = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                  EventParamType(typeEventHotKeyID), nil,
                                  MemoryLayout<EventHotKeyID>.size, nil, &hotkeyID)

                let eventKind = GetEventKind(event)
                Task { @MainActor in
                    guard let hotkey = service.registeredHotkeys[hotkeyID.id] else { return }
                    if eventKind == UInt32(kEventHotKeyPressed) {
                        service.onHotkeyDown?(hotkey.mode)
                    } else if eventKind == UInt32(kEventHotKeyReleased) {
                        if hotkey.activationMode == .pushToTalk {
                            service.onHotkeyUp?(hotkey.mode)
                        }
                    }
                }
                return noErr
            },
            eventTypes.count,
            &eventTypes,
            this,
            &eventHandler
        )
    }
}
```

- [ ] **Step 2: Build to verify compilation**

```bash
cd ~/workspace/ai/Govori && xcodegen generate && xcodebuild build -scheme Govori -destination 'platform=macOS' 2>&1 | tail -5
```

- [ ] **Step 3: Commit**

```bash
cd ~/workspace/ai/Govori && git add -A && git commit -m "feat: add HotkeyService with Carbon API registration"
```

---

## Chunk 3: Output Pipeline (Text Insertion + LLM + History)

### Task 9: TextInsertionService

**Files:**
- Create: `Govori/Govori/Services/TextInsertionService.swift`

- [ ] **Step 1: Implement TextInsertionService**

```swift
// Govori/Govori/Services/TextInsertionService.swift
import AppKit
import ApplicationServices

@MainActor
@Observable
final class TextInsertionService {
    var lastInsertionFailed = false

    func insert(text: String, autoInsert: Bool, accessibilityGranted: Bool) {
        copyToClipboard(text)

        if autoInsert && accessibilityGranted {
            simulatePaste()
            lastInsertionFailed = false
        } else {
            lastInsertionFailed = !autoInsert ? false : true
        }
    }

    private func copyToClipboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private func simulatePaste() {
        let source = CGEventSource(stateID: .hidSystemState)

        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: true)  // V key
        keyDown?.flags = .maskCommand
        keyDown?.post(tap: .cghidEventTap)

        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: false)
        keyUp?.flags = .maskCommand
        keyUp?.post(tap: .cghidEventTap)
    }
}
```

- [ ] **Step 2: Commit**

```bash
cd ~/workspace/ai/Govori && git add -A && git commit -m "feat: add TextInsertionService with clipboard + CGEvent paste"
```

---

### Task 10: LLM Provider Protocol + OpenAI-Compatible Implementation

**Files:**
- Create: `Govori/Govori/Services/LLMProvider.swift`
- Create: `Govori/Govori/Services/OpenAICompatibleProvider.swift`
- Create: `Govori/Govori/Services/LLMService.swift`
- Test: `GovoriTests/Services/LLMServiceTests.swift`
- Test: `GovoriTests/Mocks/MockLLMProvider.swift`

- [ ] **Step 1: Write tests**

```swift
// GovoriTests/Mocks/MockLLMProvider.swift
import Foundation
@testable import Govori

final class MockLLMProvider: LLMProvider, @unchecked Sendable {
    var responseToReturn = "processed text"
    var shouldFail = false

    func process(systemPrompt: String, userMessage: String) async throws -> String {
        if shouldFail { throw LLMError.requestFailed("Mock failure") }
        return responseToReturn
    }

    func testConnection() async throws -> Bool { !shouldFail }
}

// GovoriTests/Services/LLMServiceTests.swift
import Testing
import Foundation
@testable import Govori

@Suite("LLMService")
struct LLMServiceTests {
    @Test("Translation mode produces correct system prompt")
    func translationPrompt() async throws {
        let mock = MockLLMProvider()
        mock.responseToReturn = "Hello world"
        let service = await LLMService()
        await service.setProvider(mock)

        let result = try await service.process(
            text: "Привет мир",
            mode: .translate,
            language: "ru",
            targetLanguage: "English"
        )
        #expect(result == "Hello world")
    }

    @Test("Timeout falls back to raw text")
    func timeoutFallback() async throws {
        let mock = MockLLMProvider()
        mock.shouldFail = true
        let service = await LLMService()
        await service.setProvider(mock)

        let result = try await service.process(
            text: "original",
            mode: .translate,
            language: "ru",
            targetLanguage: "English"
        )
        #expect(result == "original")  // Fallback
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

- [ ] **Step 3: Implement LLMProvider protocol**

```swift
// Govori/Govori/Services/LLMProvider.swift
import Foundation

protocol LLMProvider: Sendable {
    func process(systemPrompt: String, userMessage: String) async throws -> String
    func testConnection() async throws -> Bool
}

enum LLMError: Error, LocalizedError {
    case requestFailed(String)
    case invalidResponse
    case timeout

    var errorDescription: String? {
        switch self {
        case .requestFailed(let msg): "LLM request failed: \(msg)"
        case .invalidResponse: "Invalid response from LLM provider."
        case .timeout: "LLM request timed out."
        }
    }
}
```

- [ ] **Step 4: Implement OpenAICompatibleProvider**

```swift
// Govori/Govori/Services/OpenAICompatibleProvider.swift
import Foundation

final class OpenAICompatibleProvider: LLMProvider {
    let config: LLMProviderConfig

    init(config: LLMProviderConfig) {
        self.config = config
    }

    func process(systemPrompt: String, userMessage: String) async throws -> String {
        let url = URL(string: "\(config.baseURL)/chat/completions")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")

        let body: [String: Any] = [
            "model": config.model,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userMessage],
            ],
            "temperature": 0.3,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw LLMError.requestFailed("HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        }

        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let choices = json?["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String
        else { throw LLMError.invalidResponse }

        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func testConnection() async throws -> Bool {
        let url = URL(string: "\(config.baseURL)/models")!
        var request = URLRequest(url: url)
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        let (_, response) = try await URLSession.shared.data(for: request)
        return (response as? HTTPURLResponse)?.statusCode == 200
    }
}
```

- [ ] **Step 5: Implement LLMService**

```swift
// Govori/Govori/Services/LLMService.swift
import Foundation

@MainActor
@Observable
final class LLMService {
    var lastError: String?
    private var provider: (any LLMProvider)?

    func setProvider(_ provider: any LLMProvider) {
        self.provider = provider
    }

    func configureProvider(from config: LLMProviderConfig) {
        self.provider = OpenAICompatibleProvider(config: config)
    }

    func process(
        text: String,
        mode: TranscriptionMode,
        language: String?,
        targetLanguage: String = "English",
        customAction: CustomAction? = nil
    ) async throws -> String {
        guard let provider else { return text }

        let systemPrompt: String
        switch mode {
        case .translate:
            systemPrompt = "You are a translator. Translate the following text to \(targetLanguage). Output only the translation, nothing else."
        case .smartFix:
            systemPrompt = "Fix the grammar and style of the following text. Preserve the original language. Output only the corrected text, nothing else."
        case .custom:
            guard let action = customAction else { return text }
            systemPrompt = action.renderedPrompt(transcription: text, language: language ?? "unknown")
            // For custom actions, the prompt IS the message, so we send it directly
            return await processWithFallback(provider: provider, systemPrompt: "You are a helpful assistant.", userMessage: systemPrompt, fallback: text)
        case .dictation:
            return text  // No LLM processing needed
        }

        return await processWithFallback(provider: provider, systemPrompt: systemPrompt, userMessage: text, fallback: text)
    }

    private func processWithFallback(provider: any LLMProvider, systemPrompt: String, userMessage: String, fallback: String) async -> String {
        do {
            return try await withThrowingTaskGroup(of: String.self) { group in
                group.addTask {
                    try await provider.process(systemPrompt: systemPrompt, userMessage: userMessage)
                }
                group.addTask {
                    try await Task.sleep(for: .seconds(Constants.defaultLLMTimeout))
                    throw LLMError.timeout
                }
                guard let result = try await group.next() else { return fallback }
                group.cancelAll()
                return result
            }
        } catch {
            lastError = error.localizedDescription
            return fallback
        }
    }
}
```

- [ ] **Step 6: Run tests to verify they pass**

```bash
cd ~/workspace/ai/Govori && xcodegen generate && xcodebuild test -scheme GovoriTests -destination 'platform=macOS' 2>&1 | grep -E "Test|PASS|FAIL"
```

- [ ] **Step 7: Commit**

```bash
cd ~/workspace/ai/Govori && git add -A && git commit -m "feat: add LLM provider protocol, OpenAI implementation, and LLMService"
```

---

### Task 11: HistoryService

**Files:**
- Create: `Govori/Govori/Services/HistoryService.swift`
- Test: `GovoriTests/Services/HistoryServiceTests.swift`

- [ ] **Step 1: Write tests**

```swift
// GovoriTests/Services/HistoryServiceTests.swift
import Testing
import Foundation
import SwiftData
@testable import Govori

@Suite("HistoryService")
struct HistoryServiceTests {
    @Test("Save and retrieve entry")
    func saveAndRetrieve() async throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: TranscriptionEntry.self, configurations: config)
        let service = await HistoryService(container: container)

        await service.save(
            text: "hello world",
            processedText: nil,
            mode: .dictation,
            language: "en",
            duration: 2.5
        )

        let entries = await service.fetchAll()
        #expect(entries.count == 1)
        #expect(entries[0].text == "hello world")
    }

    @Test("Search finds matching entries")
    func search() async throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: TranscriptionEntry.self, configurations: config)
        let service = await HistoryService(container: container)

        await service.save(text: "hello world", processedText: nil, mode: .dictation, language: "en", duration: 1)
        await service.save(text: "goodbye world", processedText: nil, mode: .dictation, language: "en", duration: 1)

        let results = await service.search(query: "hello")
        #expect(results.count == 1)
        #expect(results[0].text == "hello world")
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

- [ ] **Step 3: Implement HistoryService**

```swift
// Govori/Govori/Services/HistoryService.swift
import Foundation
import SwiftData

@MainActor
@Observable
final class HistoryService {
    private let container: ModelContainer
    private var context: ModelContext

    init(container: ModelContainer? = nil) {
        if let container {
            self.container = container
        } else {
            self.container = try! ModelContainer(for: TranscriptionEntry.self)
        }
        self.context = ModelContext(self.container)
    }

    func save(
        text: String,
        processedText: String?,
        mode: TranscriptionMode,
        customActionName: String? = nil,
        language: String?,
        duration: TimeInterval
    ) {
        let entry = TranscriptionEntry(
            text: text,
            processedText: processedText,
            mode: mode,
            customActionName: customActionName,
            language: language,
            duration: duration
        )
        context.insert(entry)
        try? context.save()
    }

    func fetchAll(limit: Int? = nil) -> [TranscriptionEntry] {
        var descriptor = FetchDescriptor<TranscriptionEntry>(
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)]
        )
        if let limit { descriptor.fetchLimit = limit }
        return (try? context.fetch(descriptor)) ?? []
    }

    func search(query: String) -> [TranscriptionEntry] {
        let predicate = #Predicate<TranscriptionEntry> {
            $0.text.localizedStandardContains(query) ||
            ($0.processedText?.localizedStandardContains(query) ?? false)
        }
        let descriptor = FetchDescriptor<TranscriptionEntry>(
            predicate: predicate,
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    func fetchFiltered(mode: TranscriptionMode? = nil, language: String? = nil, from: Date? = nil, to: Date? = nil) -> [TranscriptionEntry] {
        let modeRaw = mode?.rawValue
        let predicate = #Predicate<TranscriptionEntry> { entry in
            (modeRaw == nil || entry.mode == modeRaw!) &&
            (language == nil || entry.language == language!) &&
            (from == nil || entry.timestamp >= from!) &&
            (to == nil || entry.timestamp <= to!)
        }
        let descriptor = FetchDescriptor<TranscriptionEntry>(
            predicate: predicate,
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    func delete(_ entry: TranscriptionEntry) {
        context.delete(entry)
        try? context.save()
    }

    func exportJSON(entries: [TranscriptionEntry]) -> Data? {
        let items = entries.map { [
            "text": $0.text,
            "processedText": $0.processedText ?? "",
            "mode": $0.mode,
            "language": $0.language ?? "",
            "duration": String($0.duration),
            "timestamp": ISO8601DateFormatter().string(from: $0.timestamp),
        ] }
        return try? JSONSerialization.data(withJSONObject: items, options: .prettyPrinted)
    }

    func exportCSV(entries: [TranscriptionEntry]) -> String {
        var csv = "timestamp,mode,language,duration,text,processedText\n"
        let formatter = ISO8601DateFormatter()
        for e in entries {
            let text = e.text.replacingOccurrences(of: "\"", with: "\"\"")
            let processed = (e.processedText ?? "").replacingOccurrences(of: "\"", with: "\"\"")
            csv += "\"\(formatter.string(from: e.timestamp))\",\"\(e.mode)\",\"\(e.language ?? "")\",\(e.duration),\"\(text)\",\"\(processed)\"\n"
        }
        return csv
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

```bash
cd ~/workspace/ai/Govori && xcodegen generate && xcodebuild test -scheme GovoriTests -destination 'platform=macOS' 2>&1 | grep -E "Test|PASS|FAIL"
```

- [ ] **Step 5: Commit**

```bash
cd ~/workspace/ai/Govori && git add -A && git commit -m "feat: add HistoryService with SwiftData, search, and export"
```

---

## Chunk 4: Wire Pipeline + Menu Bar + Floating Widget

### Task 12: Wire AppCoordinator Pipeline

**Files:**
- Modify: `Govori/Govori/App/AppCoordinator.swift`

- [ ] **Step 1: Wire all services together in AppCoordinator**

```swift
// Govori/Govori/App/AppCoordinator.swift
import AppKit
import AVFoundation

@MainActor
final class AppCoordinator {
    let settings = SettingsService()
    let permissions = PermissionService()
    let audio = AudioCaptureService()
    let transcription = TranscriptionService()
    let hotkeys = HotkeyService()
    let textInsertion = TextInsertionService()
    let llm = LLMService()
    let history = HistoryService()

    private var menuBarController: MenuBarController?
    private var widgetController: WidgetPanelController?
    private var recordingTask: Task<Void, Never>?
    private var audioBuffers: [AVAudioPCMBuffer] = []
    private var recordingStartTime: Date?
    private var activeMode: String?
    private var toggleRecordingActive: [String: Bool] = [:]

    func start() {
        menuBarController = MenuBarController(coordinator: self)
        widgetController = WidgetPanelController(coordinator: self)

        // Configure LLM provider
        if let providerName = settings.defaultProviderName,
           let config = settings.providers.first(where: { $0.name == providerName }) {
            llm.configureProvider(from: config)
        }

        // Register hotkeys
        hotkeys.onHotkeyDown = { [weak self] mode in self?.handleHotkeyDown(mode: mode) }
        hotkeys.onHotkeyUp = { [weak self] mode in self?.handleHotkeyUp(mode: mode) }
        hotkeys.registerHotkeys(from: settings)

        // Check permissions
        permissions.checkAll()

        // Load models (with streaming if enabled)
        Task { await transcription.loadModels(enableStreaming: settings.useStreaming) }
    }

    func handleHotkeyDown(mode: String) {
        // Determine activation mode
        let activationMode: ActivationMode
        if let binding = settings.hotkeyBindings[mode] {
            activationMode = binding.activationMode
        } else if let action = settings.customActions.first(where: { $0.id.uuidString == mode }) {
            activationMode = action.activationMode
        } else { return }

        if activationMode == .toggle {
            let isActive = toggleRecordingActive[mode] ?? false
            if isActive {
                toggleRecordingActive[mode] = false
                stopAndProcess(mode: mode)
            } else {
                toggleRecordingActive[mode] = true
                startRecording(mode: mode)
            }
        } else {
            // Push-to-talk: start on down
            startRecording(mode: mode)
        }
    }

    func handleHotkeyUp(mode: String) {
        // Push-to-talk: stop on up
        stopAndProcess(mode: mode)
    }

    private func startRecording(mode: String) {
        guard case .ready = transcription.state else { return }
        guard permissions.microphoneGranted else {
            permissions.openMicrophoneSettings()
            return
        }

        activeMode = mode
        audioBuffers = []
        recordingStartTime = Date()
        transcription.state = .recording

        let stream = audio.startRecording()
        recordingTask = Task {
            for await buffer in stream {
                audioBuffers.append(buffer)
            }
        }
    }

    private func stopAndProcess(mode: String) {
        guard audio.isRecording else { return }
        audio.stopRecording()
        recordingTask?.cancel()

        let buffers = audioBuffers
        let duration = Date().timeIntervalSince(recordingStartTime ?? Date())
        let resolvedMode = resolveMode(mode)

        Task {
            guard let text = await transcription.transcribe(buffers: buffers) else { return }

            // LLM post-processing
            let customAction = settings.customActions.first { $0.id.uuidString == mode }
            let processedText = try? await llm.process(
                text: text,
                mode: resolvedMode,
                language: transcription.detectedLanguage,
                targetLanguage: settings.translationTargetLanguage,
                customAction: customAction
            )

            let finalText = processedText ?? text

            // Insert text
            textInsertion.insert(
                text: finalText,
                autoInsert: settings.autoInsert,
                accessibilityGranted: permissions.accessibilityGranted
            )

            // Save to history
            history.save(
                text: text,
                processedText: resolvedMode == .dictation ? nil : processedText,
                mode: resolvedMode,
                customActionName: customAction?.name,
                language: transcription.detectedLanguage,
                duration: duration
            )
        }
    }

    private func resolveMode(_ mode: String) -> TranscriptionMode {
        switch mode {
        case "dictation": .dictation
        case "translate": .translate
        case "smartFix": .smartFix
        default: .custom
        }
    }
}
```

- [ ] **Step 2: Build to verify compilation**

```bash
cd ~/workspace/ai/Govori && xcodegen generate && xcodebuild build -scheme Govori -destination 'platform=macOS' 2>&1 | tail -5
```

- [ ] **Step 3: Commit**

```bash
cd ~/workspace/ai/Govori && git add -A && git commit -m "feat: wire full pipeline in AppCoordinator"
```

---

### Task 13: Full Menu Bar

**Files:**
- Modify: `Govori/Govori/UI/MenuBar/MenuBarController.swift`

- [ ] **Step 1: Implement full menu bar with mode selection and controls**

```swift
// Govori/Govori/UI/MenuBar/MenuBarController.swift
import AppKit

@MainActor
final class MenuBarController {
    private let statusItem: NSStatusItem
    private weak var coordinator: AppCoordinator?

    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        setupStatusItem()
        buildMenu()
    }

    func updateIcon(for state: TranscriptionState) {
        let symbolName: String
        switch state {
        case .recording: symbolName = "mic.circle.fill"
        case .processing: symbolName = "brain"
        case .loading: symbolName = "arrow.down.circle"
        case .error: symbolName = "exclamationmark.triangle"
        default: symbolName = "mic.fill"
        }
        statusItem.button?.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Govori")
    }

    func buildMenu() {
        guard let coordinator else { return }
        let menu = NSMenu()

        // Mode selector
        let modes: [(String, String)] = [
            ("dictation", "Dictation"),
            ("translate", "Translate"),
            ("smartFix", "Smart Fix"),
        ]
        for (key, title) in modes {
            let item = NSMenuItem(title: title, action: #selector(selectMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = key
            item.state = coordinator.settings.defaultMode == key ? .on : .off
            menu.addItem(item)
        }

        // Custom actions
        if !coordinator.settings.customActions.isEmpty {
            menu.addItem(.separator())
            for action in coordinator.settings.customActions {
                let item = NSMenuItem(title: action.name, action: #selector(selectMode(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = action.id.uuidString
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())

        // Recent transcriptions
        let recent = coordinator.history.fetchAll(limit: 5)
        if !recent.isEmpty {
            let headerItem = NSMenuItem(title: "Recent", action: nil, keyEquivalent: "")
            headerItem.isEnabled = false
            menu.addItem(headerItem)
            for entry in recent {
                let preview = String(entry.text.prefix(50)) + (entry.text.count > 50 ? "..." : "")
                let item = NSMenuItem(title: preview, action: #selector(copyRecent(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = entry.text
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }

        // Actions
        let transcribeItem = NSMenuItem(title: "Transcribe File...", action: #selector(transcribeFile), keyEquivalent: "")
        transcribeItem.target = self
        menu.addItem(transcribeItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Settings...", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let historyItem = NSMenuItem(title: "History", action: #selector(openHistory), keyEquivalent: "")
        historyItem.target = self
        menu.addItem(historyItem)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Govori", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        statusItem.menu = menu
    }

    @objc private func selectMode(_ sender: NSMenuItem) {
        guard let mode = sender.representedObject as? String else { return }
        coordinator?.settings.defaultMode = mode
        buildMenu()
    }

    @objc private func copyRecent(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc private func transcribeFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .movie]
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                guard let text = await self?.coordinator?.transcription.transcribeFile(url: url) else { return }
                // Show result in an alert with copy button
                let alert = NSAlert()
                alert.messageText = "Transcription Complete"
                alert.informativeText = String(text.prefix(500)) + (text.count > 500 ? "..." : "")
                alert.addButton(withTitle: "Copy to Clipboard")
                alert.addButton(withTitle: "Close")
                if alert.runModal() == .alertFirstButtonReturn {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
            }
        }
    }

    @objc private func openSettings() {
        // Will be implemented in Settings UI task
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func openHistory() {
        // Will be implemented in History UI task
        NSApp.activate(ignoringOtherApps: true)
    }

    private func setupStatusItem() {
        statusItem.button?.image = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: "Govori")
    }
}
```

- [ ] **Step 2: Build and verify**

```bash
cd ~/workspace/ai/Govori && xcodegen generate && xcodebuild build -scheme Govori -destination 'platform=macOS' 2>&1 | tail -5
```

- [ ] **Step 3: Commit**

```bash
cd ~/workspace/ai/Govori && git add -A && git commit -m "feat: implement full menu bar with modes, recent items, and actions"
```

---

### Task 14: Floating Widget

**Files:**
- Create: `Govori/Govori/UI/Widget/WidgetPanelController.swift`
- Create: `Govori/Govori/UI/Widget/WidgetView.swift`
- Create: `Govori/Govori/UI/Widget/AudioLevelView.swift`

- [ ] **Step 1: Implement AudioLevelView**

```swift
// Govori/Govori/UI/Widget/AudioLevelView.swift
import SwiftUI

struct AudioLevelView: View {
    let level: Float
    let barCount = 20

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<barCount, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1)
                    .fill(barColor(index: i))
                    .frame(width: 3, height: barHeight(index: i))
            }
        }
        .frame(height: 20)
        .animation(.linear(duration: 0.05), value: level)
    }

    private func barHeight(index: Int) -> CGFloat {
        let threshold = Float(index) / Float(barCount)
        let active = level > threshold
        return active ? CGFloat(8 + 12 * (Float(index) / Float(barCount))) : 4
    }

    private func barColor(index: Int) -> Color {
        let normalized = Float(index) / Float(barCount)
        if normalized < 0.6 { return .green }
        if normalized < 0.8 { return .yellow }
        return .red
    }
}
```

- [ ] **Step 2: Implement WidgetView**

```swift
// Govori/Govori/UI/Widget/WidgetView.swift
import SwiftUI

struct WidgetView: View {
    let state: TranscriptionState
    let audioLevel: Float
    let lastText: String?
    let isExpanded: Bool
    let onCopy: () -> Void
    let onReInsert: () -> Void
    let onToggleExpand: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Status bar
            HStack {
                statusIcon
                Text(statusText)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(action: onToggleExpand) {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10))
                }
                .buttonStyle(.plain)
            }

            // Audio level during recording
            if case .recording = state {
                AudioLevelView(level: audioLevel)
            }

            // Transcription result (expanded)
            if isExpanded, let text = lastText {
                Text(text)
                    .font(.system(size: 12))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(10)

                HStack(spacing: 12) {
                    Button("Copy", action: onCopy)
                    Button("Re-insert", action: onReInsert)
                }
                .font(.system(size: 11))
                .buttonStyle(.plain)
                .foregroundStyle(.accentColor)
            } else if !isExpanded, let text = lastText {
                Text(text)
                    .font(.system(size: 11))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(width: 280)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch state {
        case .recording:
            Image(systemName: "mic.circle.fill")
                .foregroundStyle(.red)
                .symbolEffect(.pulse)
        case .processing:
            ProgressView()
                .scaleEffect(0.6)
        case .error:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
        default:
            Image(systemName: "mic.fill")
                .foregroundStyle(.secondary)
        }
    }

    private var statusText: String {
        switch state {
        case .idle: "Idle"
        case .loading: "Loading model..."
        case .ready: "Ready"
        case .recording: "Recording..."
        case .processing: "Processing..."
        case .error(let msg): msg
        }
    }
}
```

- [ ] **Step 3: Implement WidgetPanelController**

```swift
// Govori/Govori/UI/Widget/WidgetPanelController.swift
import AppKit
import SwiftUI

@MainActor
final class WidgetPanelController {
    private var panel: NSPanel?
    private weak var coordinator: AppCoordinator?
    private var isExpanded = false

    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        if coordinator.settings.widgetVisible {
            showPanel()
        }
    }

    func showPanel() {
        guard panel == nil else { return }

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 280, height: 80),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isMovableByWindowBackground = true
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary]

        updateContent(panel: panel)

        // Restore position or default to top-right
        let screen = NSScreen.main?.visibleFrame ?? .zero
        let x = screen.maxX - 300
        let y = screen.maxY - 100
        panel.setFrameOrigin(NSPoint(x: x, y: y))

        panel.orderFrontRegardless()
        self.panel = panel
    }

    func hidePanel() {
        panel?.close()
        panel = nil
    }

    func updateContent(panel: NSPanel? = nil) {
        guard let coordinator, let target = panel ?? self.panel else { return }
        let view = WidgetView(
            state: coordinator.transcription.state,
            audioLevel: coordinator.audio.audioLevel,
            lastText: coordinator.transcription.lastTranscription,
            isExpanded: isExpanded,
            onCopy: { [weak self] in self?.copyLastText() },
            onReInsert: { [weak self] in self?.reInsertLastText() },
            onToggleExpand: { [weak self] in self?.toggleExpand() }
        )
        target.contentView = NSHostingView(rootView: view)
    }

    private func copyLastText() {
        guard let text = coordinator?.transcription.lastTranscription else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func reInsertLastText() {
        guard let text = coordinator?.transcription.lastTranscription,
              let coordinator else { return }
        coordinator.textInsertion.insert(
            text: text,
            autoInsert: true,
            accessibilityGranted: coordinator.permissions.accessibilityGranted
        )
    }

    private func toggleExpand() {
        isExpanded.toggle()
        updateContent()
    }
}
```

- [ ] **Step 4: Build and verify**

```bash
cd ~/workspace/ai/Govori && xcodegen generate && xcodebuild build -scheme Govori -destination 'platform=macOS' 2>&1 | tail -5
```

- [ ] **Step 5: Commit**

```bash
cd ~/workspace/ai/Govori && git add -A && git commit -m "feat: add floating widget with status, audio level, and transcription display"
```

---

## Chunk 5: Settings UI + History UI + Onboarding

### Task 15: Settings Window

**Files:**
- Create: `Govori/Govori/UI/Settings/SettingsWindowController.swift`
- Create: `Govori/Govori/UI/Settings/SettingsView.swift`
- Create: `Govori/Govori/UI/Settings/GeneralSettingsView.swift`
- Create: `Govori/Govori/UI/Settings/HotkeySettingsView.swift`
- Create: `Govori/Govori/UI/Settings/HotkeyRecorderView.swift`
- Create: `Govori/Govori/UI/Settings/AudioSettingsView.swift`
- Create: `Govori/Govori/UI/Settings/LLMSettingsView.swift`
- Create: `Govori/Govori/UI/Settings/CustomActionsView.swift`
- Create: `Govori/Govori/UI/Settings/AboutView.swift`

- [ ] **Step 1: Implement SettingsWindowController**

```swift
// Govori/Govori/UI/Settings/SettingsWindowController.swift
import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController {
    private var window: NSWindow?
    private weak var coordinator: AppCoordinator?

    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
    }

    func show() {
        if let window, window.isVisible {
            window.makeKeyAndOrderFront(nil)
            return
        }

        guard let coordinator else { return }
        let view = SettingsView(
            settings: coordinator.settings,
            permissions: coordinator.permissions,
            audio: coordinator.audio,
            transcription: coordinator.transcription
        )

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 550, height: 450),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Govori Settings"
        window.contentView = NSHostingView(rootView: view)
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window

        NSApp.activate(ignoringOtherApps: true)
    }
}
```

- [ ] **Step 2: Implement SettingsView (tab container)**

```swift
// Govori/Govori/UI/Settings/SettingsView.swift
import SwiftUI

struct SettingsView: View {
    @Bindable var settings: SettingsService
    var permissions: PermissionService
    var audio: AudioCaptureService
    var transcription: TranscriptionService

    var body: some View {
        TabView {
            GeneralSettingsView(settings: settings)
                .tabItem { Label("General", systemImage: "gear") }
            HotkeySettingsView(settings: settings)
                .tabItem { Label("Hotkeys", systemImage: "keyboard") }
            AudioSettingsView(audio: audio)
                .tabItem { Label("Audio", systemImage: "mic") }
            LLMSettingsView(settings: settings)
                .tabItem { Label("LLM Providers", systemImage: "brain") }
            CustomActionsView(settings: settings)
                .tabItem { Label("Custom Actions", systemImage: "bolt") }
            AboutView(transcription: transcription)
                .tabItem { Label("About", systemImage: "info.circle") }
        }
        .frame(minWidth: 500, minHeight: 400)
        .padding()
    }
}
```

- [ ] **Step 3: Implement GeneralSettingsView**

```swift
// Govori/Govori/UI/Settings/GeneralSettingsView.swift
import SwiftUI
import ServiceManagement

struct GeneralSettingsView: View {
    @Bindable var settings: SettingsService

    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Launch at login", isOn: $settings.autoLaunch)
                    .onChange(of: settings.autoLaunch) { _, newValue in
                        if newValue {
                            try? SMAppService.mainApp.register()
                        } else {
                            try? SMAppService.mainApp.unregister()
                        }
                    }
            }

            Section("Text Insertion") {
                Toggle("Auto-insert at cursor", isOn: $settings.autoInsert)
                Text("When disabled, text is only copied to clipboard.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Transcription") {
                Toggle("Use streaming mode", isOn: $settings.useStreaming)
                Text("Streaming shows live partial results but has slightly lower accuracy.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Translation") {
                TextField("Target language", text: $settings.translationTargetLanguage)
            }

            Section("Widget") {
                Toggle("Show floating widget", isOn: $settings.widgetVisible)
            }
        }
        .formStyle(.grouped)
    }
}
```

- [ ] **Step 4: Implement HotkeyRecorderView**

```swift
// Govori/Govori/UI/Settings/HotkeyRecorderView.swift
import SwiftUI
import Carbon

struct HotkeyRecorderView: View {
    @Binding var binding: HotkeyBinding
    @State private var isRecording = false

    var body: some View {
        Button(action: { isRecording.toggle() }) {
            Text(isRecording ? "Press keys..." : displayString)
                .frame(minWidth: 120)
                .padding(.vertical, 4)
                .padding(.horizontal, 8)
                .background(isRecording ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.1))
                .cornerRadius(6)
        }
        .buttonStyle(.plain)
        .onKeyPress { keyPress in
            guard isRecording else { return .ignored }
            // Map SwiftUI key press to Carbon key code
            // This is a simplified version — full implementation needs NSEvent monitoring
            isRecording = false
            return .handled
        }
    }

    private var displayString: String {
        var parts: [String] = []
        if binding.modifiers.contains(.control) { parts.append("^") }
        if binding.modifiers.contains(.option) { parts.append("\u{2325}") }
        if binding.modifiers.contains(.shift) { parts.append("\u{21E7}") }
        if binding.modifiers.contains(.command) { parts.append("\u{2318}") }
        parts.append(keyCodeToString(binding.keyCode))
        return parts.joined()
    }

    private func keyCodeToString(_ code: UInt32) -> String {
        let mapping: [UInt32: String] = [
            18: "1", 19: "2", 20: "3", 21: "4", 23: "5",
            22: "6", 26: "7", 28: "8", 25: "9", 29: "0",
            0: "A", 11: "B", 8: "C", 2: "D", 14: "E",
            3: "F", 5: "G", 4: "H", 34: "I", 38: "J",
        ]
        return mapping[code] ?? "Key\(code)"
    }
}
```

- [ ] **Step 5: Implement HotkeySettingsView**

```swift
// Govori/Govori/UI/Settings/HotkeySettingsView.swift
import SwiftUI

struct HotkeySettingsView: View {
    @Bindable var settings: SettingsService

    var body: some View {
        Form {
            Section("Built-in Modes") {
                ForEach(["dictation", "translate", "smartFix"], id: \.self) { mode in
                    if var config = settings.hotkeyBindings[mode] {
                        HStack {
                            Text(modeName(mode))
                                .frame(width: 100, alignment: .leading)
                            HotkeyRecorderView(binding: Binding(
                                get: { config.binding },
                                set: { newBinding in
                                    config.binding = newBinding
                                    settings.hotkeyBindings[mode] = config
                                    settings.save()
                                }
                            ))
                            Picker("", selection: Binding(
                                get: { config.activationMode },
                                set: { newMode in
                                    config.activationMode = newMode
                                    settings.hotkeyBindings[mode] = config
                                    settings.save()
                                }
                            )) {
                                Text("Push-to-talk").tag(ActivationMode.pushToTalk)
                                Text("Toggle").tag(ActivationMode.toggle)
                            }
                            .frame(width: 140)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func modeName(_ mode: String) -> String {
        switch mode {
        case "dictation": "Dictation"
        case "translate": "Translate"
        case "smartFix": "Smart Fix"
        default: mode
        }
    }
}
```

- [ ] **Step 6: Implement AudioSettingsView**

```swift
// Govori/Govori/UI/Settings/AudioSettingsView.swift
import SwiftUI
import AVFoundation

struct AudioSettingsView: View {
    var audio: AudioCaptureService

    var body: some View {
        Form {
            Section("Microphone") {
                Picker("Input Device", selection: .constant("default")) {
                    Text("System Default").tag("default")
                    ForEach(audio.availableDevices, id: \.uniqueID) { device in
                        Text(device.localizedName).tag(device.uniqueID)
                    }
                }

                HStack {
                    Text("Level")
                    AudioLevelView(level: audio.audioLevel)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { audio.refreshDevices() }
    }
}
```

- [ ] **Step 7: Implement LLMSettingsView**

```swift
// Govori/Govori/UI/Settings/LLMSettingsView.swift
import SwiftUI

struct LLMSettingsView: View {
    @Bindable var settings: SettingsService
    @State private var editingProvider: LLMProviderConfig?
    @State private var isAdding = false

    var body: some View {
        Form {
            Section("Providers") {
                ForEach(settings.providers) { provider in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(provider.name).font(.headline)
                            Text(provider.baseURL).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if settings.defaultProviderName == provider.name {
                            Text("Default").font(.caption).foregroundStyle(.green)
                        }
                        Button("Edit") { editingProvider = provider }
                        Button("Default") { settings.defaultProviderName = provider.name; settings.save() }
                    }
                }
                .onDelete { indices in
                    settings.providers.remove(atOffsets: indices)
                    settings.save()
                }

                Button("Add Provider") { isAdding = true }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $isAdding) {
            ProviderEditSheet(provider: LLMProviderConfig(name: "", baseURL: "https://api.openai.com/v1", apiKey: "", model: "gpt-4o")) { newProvider in
                settings.providers.append(newProvider)
                settings.save()
                isAdding = false
            }
        }
        .sheet(item: $editingProvider) { provider in
            ProviderEditSheet(provider: provider) { updated in
                if let idx = settings.providers.firstIndex(where: { $0.id == updated.id }) {
                    settings.providers[idx] = updated
                    settings.save()
                }
                editingProvider = nil
            }
        }
    }
}

struct ProviderEditSheet: View {
    @State var provider: LLMProviderConfig
    let onSave: (LLMProviderConfig) -> Void
    @Environment(\.dismiss) var dismiss

    var body: some View {
        Form {
            TextField("Name", text: $provider.name)
            TextField("Base URL", text: $provider.baseURL)
            SecureField("API Key", text: $provider.apiKey)
            TextField("Model", text: $provider.model)
        }
        .padding()
        .frame(width: 400)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Save") { onSave(provider) } }
        }
    }
}
```

- [ ] **Step 8: Implement CustomActionsView**

```swift
// Govori/Govori/UI/Settings/CustomActionsView.swift
import SwiftUI

struct CustomActionsView: View {
    @Bindable var settings: SettingsService
    @State private var isAdding = false

    var body: some View {
        Form {
            Section("Custom Actions") {
                ForEach(settings.customActions) { action in
                    VStack(alignment: .leading) {
                        Text(action.name).font(.headline)
                        Text(action.promptTemplate)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                .onDelete { indices in
                    settings.customActions.remove(atOffsets: indices)
                    settings.save()
                }

                Button("Add Action") { isAdding = true }
            }

            Section("Placeholders") {
                Text("Use {{transcription}} for the transcribed text and {{language}} for the detected language.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $isAdding) {
            ActionEditSheet { action in
                settings.customActions.append(action)
                settings.save()
                isAdding = false
            }
        }
    }
}

struct ActionEditSheet: View {
    @State private var name = ""
    @State private var promptTemplate = ""
    @State private var activationMode = ActivationMode.pushToTalk
    let onSave: (CustomAction) -> Void
    @Environment(\.dismiss) var dismiss

    var body: some View {
        Form {
            TextField("Name", text: $name)
            Picker("Activation", selection: $activationMode) {
                Text("Push-to-talk").tag(ActivationMode.pushToTalk)
                Text("Toggle").tag(ActivationMode.toggle)
            }
            TextEditor(text: $promptTemplate)
                .frame(height: 100)
                .font(.system(.body, design: .monospaced))
        }
        .padding()
        .frame(width: 450, height: 300)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    let action = CustomAction(
                        name: name,
                        hotkey: HotkeyBinding(keyCode: 0, modifiers: .control),
                        activationMode: activationMode,
                        promptTemplate: promptTemplate
                    )
                    onSave(action)
                }
                .disabled(name.isEmpty || promptTemplate.isEmpty)
            }
        }
    }
}
```

- [ ] **Step 9: Implement AboutView**

```swift
// Govori/Govori/UI/Settings/AboutView.swift
import SwiftUI

struct AboutView: View {
    var transcription: TranscriptionService

    var body: some View {
        Form {
            Section("Govori") {
                LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0")
                LabeledContent("Build", value: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1")
            }

            Section("Speech Model") {
                LabeledContent("Model", value: "Parakeet TDT v3 (0.6B)")
                LabeledContent("Engine", value: "FluidAudio (CoreML / Neural Engine)")

                switch transcription.state {
                case .loading:
                    HStack {
                        Text("Downloading model...")
                        ProgressView()
                    }
                case .error(let msg):
                    HStack {
                        Text(msg).foregroundStyle(.red)
                        Button("Retry") {
                            Task { await transcription.loadModels() }
                        }
                    }
                default:
                    LabeledContent("Status", value: "Ready")
                }
            }

            Section {
                Button("Check for Updates") {
                    // Sparkle integration will go here
                }
            }
        }
        .formStyle(.grouped)
    }
}
```

- [ ] **Step 10: Build and verify**

```bash
cd ~/workspace/ai/Govori && xcodegen generate && xcodebuild build -scheme Govori -destination 'platform=macOS' 2>&1 | tail -5
```

- [ ] **Step 11: Commit**

```bash
cd ~/workspace/ai/Govori && git add -A && git commit -m "feat: add Settings window with all tabs"
```

---

### Task 16: History Window

**Files:**
- Create: `Govori/Govori/UI/History/HistoryWindowController.swift`
- Create: `Govori/Govori/UI/History/HistoryView.swift`

- [ ] **Step 1: Implement HistoryView**

```swift
// Govori/Govori/UI/History/HistoryView.swift
import SwiftUI

struct HistoryView: View {
    var history: HistoryService
    var textInsertion: TextInsertionService
    var accessibilityGranted: Bool

    @State private var searchText = ""
    @State private var modeFilter: TranscriptionMode?
    @State private var entries: [TranscriptionEntry] = []

    var body: some View {
        VStack(spacing: 0) {
            // Search and filters
            HStack {
                Image(systemName: "magnifyingglass")
                TextField("Search transcriptions...", text: $searchText)
                    .textFieldStyle(.plain)
                Picker("Mode", selection: $modeFilter) {
                    Text("All").tag(nil as TranscriptionMode?)
                    ForEach(TranscriptionMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue.capitalized).tag(mode as TranscriptionMode?)
                    }
                }
                .frame(width: 120)

                Menu("Export") {
                    Button("JSON") { exportJSON() }
                    Button("CSV") { exportCSV() }
                    Button("Plain Text") { exportText() }
                }
            }
            .padding()

            Divider()

            // Entry list
            List(entries, id: \.id) { entry in
                HistoryEntryRow(entry: entry)
                    .contextMenu {
                        Button("Copy") { copyEntry(entry) }
                        Button("Re-insert") { reInsert(entry) }
                        Divider()
                        Button("Delete", role: .destructive) {
                            history.delete(entry)
                            refresh()
                        }
                    }
                    .onTapGesture(count: 2) { reInsert(entry) }
                    .onTapGesture(count: 1) { copyEntry(entry) }
            }
        }
        .frame(minWidth: 500, minHeight: 400)
        .onAppear { refresh() }
        .onChange(of: searchText) { _, _ in refresh() }
        .onChange(of: modeFilter) { _, _ in refresh() }
    }

    private func refresh() {
        if searchText.isEmpty {
            entries = history.fetchFiltered(mode: modeFilter)
        } else {
            entries = history.search(query: searchText)
        }
    }

    private func copyEntry(_ entry: TranscriptionEntry) {
        let text = entry.processedText ?? entry.text
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func reInsert(_ entry: TranscriptionEntry) {
        let text = entry.processedText ?? entry.text
        textInsertion.insert(text: text, autoInsert: true, accessibilityGranted: accessibilityGranted)
    }

    private func exportJSON() {
        guard let data = history.exportJSON(entries: entries) else { return }
        saveToFile(data: data, extension: "json")
    }

    private func exportCSV() {
        let csv = history.exportCSV(entries: entries)
        guard let data = csv.data(using: .utf8) else { return }
        saveToFile(data: data, extension: "csv")
    }

    private func exportText() {
        let text = entries.map { $0.processedText ?? $0.text }.joined(separator: "\n\n---\n\n")
        guard let data = text.data(using: .utf8) else { return }
        saveToFile(data: data, extension: "txt")
    }

    private func saveToFile(data: Data, extension ext: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.data]
        panel.nameFieldStringValue = "govori-export.\(ext)"
        panel.begin { response in
            if response == .OK, let url = panel.url {
                try? data.write(to: url)
            }
        }
    }
}

struct HistoryEntryRow: View {
    let entry: TranscriptionEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(entry.mode.capitalized)
                    .font(.caption)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(modeColor.opacity(0.2))
                    .cornerRadius(4)
                if let lang = entry.language {
                    Text(lang)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(entry.timestamp, style: .relative)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(entry.processedText ?? entry.text)
                .lineLimit(3)
                .font(.system(size: 13))
        }
        .padding(.vertical, 4)
    }

    private var modeColor: Color {
        switch TranscriptionMode(rawValue: entry.mode) {
        case .dictation: .blue
        case .translate: .green
        case .smartFix: .orange
        case .custom: .purple
        case .none: .gray
        }
    }
}
```

- [ ] **Step 2: Implement HistoryWindowController**

```swift
// Govori/Govori/UI/History/HistoryWindowController.swift
import AppKit
import SwiftUI

@MainActor
final class HistoryWindowController {
    private var window: NSWindow?
    private weak var coordinator: AppCoordinator?

    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
    }

    func show() {
        if let window, window.isVisible {
            window.makeKeyAndOrderFront(nil)
            return
        }

        guard let coordinator else { return }
        let view = HistoryView(
            history: coordinator.history,
            textInsertion: coordinator.textInsertion,
            accessibilityGranted: coordinator.permissions.accessibilityGranted
        )

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 500),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Govori History"
        window.contentView = NSHostingView(rootView: view)
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window

        NSApp.activate(ignoringOtherApps: true)
    }
}
```

- [ ] **Step 3: Wire settings and history windows into AppCoordinator and MenuBarController**

Update `AppCoordinator` to add:
```swift
private var settingsController: SettingsWindowController?
private var historyController: HistoryWindowController?

// In start():
settingsController = SettingsWindowController(coordinator: self)
historyController = HistoryWindowController(coordinator: self)

func showSettings() { settingsController?.show() }
func showHistory() { historyController?.show() }
```

Update `MenuBarController.openSettings()` and `openHistory()` to call coordinator methods.

- [ ] **Step 4: Build and verify**

```bash
cd ~/workspace/ai/Govori && xcodegen generate && xcodebuild build -scheme Govori -destination 'platform=macOS' 2>&1 | tail -5
```

- [ ] **Step 5: Commit**

```bash
cd ~/workspace/ai/Govori && git add -A && git commit -m "feat: add History window with search, filter, and export"
```

---

### Task 17: Onboarding

**Files:**
- Create: `Govori/Govori/UI/Onboarding/OnboardingWindowController.swift`
- Create: `Govori/Govori/UI/Onboarding/OnboardingView.swift`

- [ ] **Step 1: Implement OnboardingView**

```swift
// Govori/Govori/UI/Onboarding/OnboardingView.swift
import SwiftUI

struct OnboardingView: View {
    var permissions: PermissionService
    var transcription: TranscriptionService
    let onComplete: () -> Void

    @State private var step = 0

    var body: some View {
        VStack(spacing: 24) {
            Text("Welcome to Govori")
                .font(.largeTitle.bold())

            TabView(selection: $step) {
                // Step 0: Microphone
                VStack(spacing: 16) {
                    Image(systemName: "mic.circle.fill")
                        .font(.system(size: 60))
                        .foregroundStyle(.blue)
                    Text("Microphone Access")
                        .font(.title2)
                    Text("Govori needs microphone access to transcribe your voice.")
                        .multilineTextAlignment(.center)

                    if permissions.microphoneGranted {
                        Label("Granted", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Button("Grant Access") {
                            Task { await permissions.requestMicrophone() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .tag(0)

                // Step 1: Accessibility
                VStack(spacing: 16) {
                    Image(systemName: "accessibility")
                        .font(.system(size: 60))
                        .foregroundStyle(.blue)
                    Text("Accessibility Access")
                        .font(.title2)
                    Text("Required for auto-inserting text at your cursor. Without this, text will be copied to clipboard only.")
                        .multilineTextAlignment(.center)

                    if permissions.accessibilityGranted {
                        Label("Granted", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Button("Open System Settings") {
                            permissions.promptAccessibility()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .tag(1)

                // Step 2: Model download
                VStack(spacing: 16) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 60))
                        .foregroundStyle(.blue)
                    Text("Speech Model")
                        .font(.title2)

                    switch transcription.state {
                    case .loading:
                        ProgressView("Downloading Parakeet TDT v3...")
                    case .ready:
                        Label("Model ready", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    case .error(let msg):
                        Text(msg).foregroundStyle(.red)
                        Button("Retry") {
                            Task { await transcription.loadModels() }
                        }
                    default:
                        Button("Download Model") {
                            Task { await transcription.loadModels() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .tag(2)
            }
            .tabViewStyle(.automatic)
            .frame(height: 250)

            HStack {
                if step > 0 {
                    Button("Back") { step -= 1 }
                }
                Spacer()
                if step < 2 {
                    Button("Next") { step += 1 }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("Get Started") { onComplete() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!canComplete)
                }
            }
        }
        .padding(32)
        .frame(width: 500, height: 450)
    }

    private var canComplete: Bool {
        permissions.microphoneGranted && transcription.state == .ready
    }
}
```

- [ ] **Step 2: Implement OnboardingWindowController**

```swift
// Govori/Govori/UI/Onboarding/OnboardingWindowController.swift
import AppKit
import SwiftUI

@MainActor
final class OnboardingWindowController {
    private var window: NSWindow?

    func show(permissions: PermissionService, transcription: TranscriptionService, onComplete: @escaping () -> Void) {
        let view = OnboardingView(
            permissions: permissions,
            transcription: transcription,
            onComplete: { [weak self] in
                self?.window?.close()
                self?.window = nil
                UserDefaults.standard.set(true, forKey: "onboardingCompleted")
                onComplete()
            }
        )

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 450),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Welcome to Govori"
        window.contentView = NSHostingView(rootView: view)
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window

        NSApp.activate(ignoringOtherApps: true)
    }
}
```

- [ ] **Step 3: Wire onboarding into AppCoordinator.start()**

Add to `AppCoordinator`:
```swift
private var onboardingController: OnboardingWindowController?

// In start(), before loading models:
if !UserDefaults.standard.bool(forKey: "onboardingCompleted") {
    onboardingController = OnboardingWindowController()
    onboardingController?.show(permissions: permissions, transcription: transcription) { [weak self] in
        self?.onboardingController = nil
    }
} else {
    permissions.checkAll()
    Task { await transcription.loadModels() }
}
```

- [ ] **Step 4: Build and verify**

```bash
cd ~/workspace/ai/Govori && xcodegen generate && xcodebuild build -scheme Govori -destination 'platform=macOS' 2>&1 | tail -5
```

- [ ] **Step 5: Commit**

```bash
cd ~/workspace/ai/Govori && git add -A && git commit -m "feat: add onboarding flow with permissions and model download"
```

---

## Chunk 6: Streaming Mode + File Transcription + Polish

### Task 18: Streaming Transcription

**Files:**
- Modify: `Govori/Govori/Services/TranscriptionActor.swift`
- Modify: `Govori/Govori/Services/TranscriptionService.swift`
- Modify: `Govori/Govori/App/AppCoordinator.swift`

- [ ] **Step 1: Add streaming support to TranscriptionActor**

Add to `TranscriptionActor`:
```swift
private var streamingManager: StreamingEouAsrManager?

func initializeStreaming(modelDir: URL) async throws {
    let config = StreamingEouAsrManager.Configuration(
        chunkSize: .ms320,
        eouDebounceMs: 300
    )
    let manager = StreamingEouAsrManager(configuration: config)
    try await manager.loadModels(modelDir: modelDir)
    self.streamingManager = manager
}

func processStreamingChunk(_ buffer: AVAudioPCMBuffer) async throws -> String? {
    guard let manager = streamingManager else { return nil }
    let partial = try await manager.process(audioBuffer: buffer)
    return partial
}

func finishStreaming() async throws -> String {
    guard let manager = streamingManager else { throw TranscriptionError.modelNotLoaded }
    let result = try await manager.finish()
    manager.reset()
    return result
}
```

- [ ] **Step 2: Add streaming orchestration to TranscriptionService**

Add to `TranscriptionService`:
```swift
var partialText: String?

func processStreamingChunk(_ buffer: AVAudioPCMBuffer) async {
    if let partial = try? await actor.processStreamingChunk(buffer) {
        partialText = partial
    }
}

func finishStreaming() async -> String? {
    state = .processing
    do {
        let text = try await actor.finishStreaming()
        lastTranscription = text
        detectedLanguage = detectLanguage(text)
        partialText = nil
        state = .ready
        return text
    } catch {
        state = .error(error.localizedDescription)
        return nil
    }
}
```

- [ ] **Step 3: Add streaming path to AppCoordinator**

In `startRecording`, branch on `settings.useStreaming`:
```swift
if settings.useStreaming {
    recordingTask = Task {
        for await buffer in stream {
            await transcription.processStreamingChunk(buffer)
        }
    }
} else {
    recordingTask = Task {
        for await buffer in stream {
            audioBuffers.append(buffer)
        }
    }
}
```

In `stopAndProcess`, branch similarly:
```swift
if settings.useStreaming {
    guard let text = await transcription.finishStreaming() else { return }
    // ... LLM + insert + history (same as batch)
} else {
    guard let text = await transcription.transcribe(buffers: buffers) else { return }
    // ... LLM + insert + history
}
```

- [ ] **Step 4: Build and verify**

```bash
cd ~/workspace/ai/Govori && xcodegen generate && xcodebuild build -scheme Govori -destination 'platform=macOS' 2>&1 | tail -5
```

- [ ] **Step 5: Commit**

```bash
cd ~/workspace/ai/Govori && git add -A && git commit -m "feat: add streaming transcription mode"
```

---

### Task 19: File Drag-and-Drop on Widget

**Files:**
- Modify: `Govori/Govori/UI/Widget/WidgetPanelController.swift`
- Modify: `Govori/Govori/UI/Widget/WidgetView.swift`

- [ ] **Step 1: Add drop delegate to WidgetView**

```swift
// Add to WidgetView
.onDrop(of: [.audio, .movie, .fileURL], isTargeted: nil) { providers in
    guard let provider = providers.first else { return false }
    _ = provider.loadObject(ofClass: URL.self) { url, _ in
        guard let url else { return }
        Task { @MainActor in
            onFileDrop?(url)
        }
    }
    return true
}
```

Add `onFileDrop: ((URL) -> Void)?` to `WidgetView` parameters.

- [ ] **Step 2: Wire file drop in WidgetPanelController**

Pass the handler when creating `WidgetView`:
```swift
onFileDrop: { [weak self] url in
    Task {
        _ = await self?.coordinator?.transcription.transcribeFile(url: url)
    }
}
```

- [ ] **Step 3: Build and verify**

```bash
cd ~/workspace/ai/Govori && xcodegen generate && xcodebuild build -scheme Govori -destination 'platform=macOS' 2>&1 | tail -5
```

- [ ] **Step 4: Commit**

```bash
cd ~/workspace/ai/Govori && git add -A && git commit -m "feat: add file drag-and-drop to floating widget"
```

---

### Task 20: Widget Reactivity + Menu Bar State Updates

**Files:**
- Modify: `Govori/Govori/App/AppCoordinator.swift`
- Modify: `Govori/Govori/UI/Widget/WidgetPanelController.swift`

- [ ] **Step 1: Add observation tracking for state changes**

Refactor `WidgetPanelController` to create the `NSHostingView` once with direct references to `@Observable` services. The SwiftUI `WidgetView` should accept the coordinator's services as parameters and observe them via `@Observable` — SwiftUI will automatically re-render when `@Observable` properties change. Remove the `updateContent()` method and replace with a one-time setup:

```swift
// In WidgetPanelController.showPanel(), create hosting view once:
let view = WidgetView(
    transcription: coordinator.transcription,
    audio: coordinator.audio,
    // ... other observed services
)
panel.contentView = NSHostingView(rootView: view)
```

For menu bar icon updates, use `withObservationTracking` in a loop:
```swift
Task { @MainActor [weak self] in
    while !Task.isCancelled {
        guard let self else { break }
        withObservationTracking {
            _ = self.transcription.state
        } onChange: {
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.menuBarController?.updateIcon(for: self.transcription.state)
            }
        }
        try? await Task.sleep(for: .seconds(60))  // Fallback; onChange triggers immediately
    }
}
```

This approach lets SwiftUI handle widget updates natively (no polling) and only uses observation tracking for the non-SwiftUI menu bar icon.

- [ ] **Step 2: Build and run full integration test manually**

```bash
cd ~/workspace/ai/Govori && xcodegen generate && xcodebuild build -scheme Govori -destination 'platform=macOS' 2>&1 | tail -5
```

Run the app, verify:
1. Menu bar icon appears
2. Floating widget shows "Loading model..."
3. After model loads, widget shows "Ready"
4. Ctrl+1 triggers recording (if permissions granted)
5. Settings window opens from menu

- [ ] **Step 3: Commit**

```bash
cd ~/workspace/ai/Govori && git add -A && git commit -m "feat: add reactive UI updates for widget and menu bar"
```

---

### Task 21: Final Integration + README

**Files:**
- Create: `Govori/README.md`

- [ ] **Step 1: Write README**

```markdown
# Govori

Native macOS voice dictation app for Apple Silicon. Uses FluidAudio with Parakeet TDT v3 for on-device speech-to-text via CoreML/Neural Engine.

## Requirements

- macOS 14+ (Sonoma)
- Apple Silicon (M1/M2/M3/M4)
- Xcode 16+
- XcodeGen (`brew install xcodegen`)

## Build & Run

    xcodegen generate
    open Govori.xcodeproj
    # Build and run from Xcode (Cmd+R)

## Features

- Push-to-talk and toggle hotkeys for dictation
- Translation and grammar correction via pluggable LLM providers
- Custom actions with user-defined LLM prompts
- Floating always-on-top widget with live status
- Searchable transcription history with export
- Streaming and batch transcription modes
- File transcription via drag-and-drop

## Default Hotkeys

| Mode | Hotkey |
|------|--------|
| Dictation | Ctrl+1 |
| Translate | Ctrl+2 |
| Smart Fix | Ctrl+3 |

## License

MIT
```

- [ ] **Step 2: Run all tests**

```bash
cd ~/workspace/ai/Govori && xcodegen generate && xcodebuild test -scheme GovoriTests -destination 'platform=macOS' 2>&1 | tail -20
```

- [ ] **Step 3: Commit**

```bash
cd ~/workspace/ai/Govori && git add -A && git commit -m "feat: add README and finalize initial implementation"
```
