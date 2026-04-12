# Govori — Native macOS Voice Dictation App

## Overview

Govori is a native macOS menu bar app for voice dictation on Apple Silicon. It uses [FluidAudio](https://github.com/FluidInference/FluidAudio) (Swift SDK, available via SPM and CocoaPods) with pre-converted CoreML models of Parakeet TDT v3 (0.6B) from [HuggingFace](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml) for on-device speech-to-text on the Apple Neural Engine. Post-processing (translation, grammar fix, custom actions) is handled by pluggable LLM providers.

**Target:** macOS 14+ (Sonoma), Apple Silicon. Distributed as a notarized .dmg.

## Architecture

**Approach:** AppKit shell + SwiftUI views. AppKit owns app lifecycle, menu bar (`NSStatusItem`), floating panel (`NSPanel`), and window management. All view content rendered in SwiftUI via `NSHostingView`. Core logic lives in a UI-agnostic service layer.

**App identity:** Bundle ID `com.govori.app`. `LSUIElement = true` (no dock icon, menu bar agent only).

### Concurrency Model

Swift 6 strict concurrency. Services use structured concurrency with explicit isolation:

- **`@MainActor`**: All UI-facing state (`TranscriptionService.state`, widget updates, menu bar updates). SwiftUI views observe these properties directly.
- **Audio thread**: `AVAudioEngine` delivers buffers on its own real-time thread. The tap callback does minimal work — appends to a lock-free ring buffer or sends to an `AsyncStream`.
- **ML inference actor**: A dedicated `actor TranscriptionActor` wraps FluidAudio calls (`AsrManager.transcribe`, `StreamingEouAsrManager.process`). Isolates ANE/CPU-bound work from the main thread.
- **Network tasks**: LLM API calls use Swift `async/await` with `Task` groups. Timeout via `Task.sleep` + cancellation.
- **Text insertion**: `CGEvent` posting must happen from a thread with a run loop. Use `DispatchQueue.main` for keystroke simulation.

### Service Layer

All services are `@MainActor @Observable` classes (UI state) delegating heavy work to background actors/tasks:

- **TranscriptionService** — Owns FluidAudio's `AsrManager` (batch) and `StreamingEouAsrManager` (streaming). Manages model download, loading, and inference via `TranscriptionActor`. States: `.idle`, `.loading`, `.ready`, `.recording`, `.processing`, `.error`.
- **AudioCaptureService** — Wraps `AVAudioEngine`. Manages mic selection, delivers `AVAudioPCMBuffer` chunks via `AsyncStream`. Handles microphone permission requests and denial (see Permissions section).
- **HotkeyService** — Registers global hotkeys via Carbon API (`RegisterEventHotKey`). Supports two user-configured activation modes per hotkey: push-to-talk (key-down starts, key-up stops) and toggle (key-down toggles). The mode is a per-hotkey setting, not auto-detected.
- **LLMService** — Pluggable provider protocol (`LLMProvider`). Built-in implementations: OpenAI-compatible (works with OpenAI, Anthropic, Ollama, any OpenAI-compatible endpoint). User configures provider name, base URL, API key, and model name. Handles translation, smart fix, and custom actions.
- **TextInsertionService** — Pastes text at cursor via Accessibility API (`AXUIElement`) with clipboard fallback (`NSPasteboard` + synthetic Cmd+V via `CGEvent`). Both methods require Accessibility permission.
- **HistoryService** — Persistent storage via SwiftData (SQLite). Full-text search via SQLite FTS.
- **SettingsService** — `UserDefaults` for atomic preferences, JSON config file (written atomically via `Data.write(options: .atomic)`) for complex structured data (providers, custom actions, hotkey bindings).

### Data Flow

**Batch mode:**
```
Hotkey press → AudioCaptureService starts recording, buffers accumulate
Hotkey release/toggle → AudioCaptureService stops
  → TranscriptionActor runs AsrManager.transcribe(buffer)
  → Optional: LLMService processes text (translate/fix/custom action)
  → TextInsertionService pastes result at cursor
  → HistoryService saves entry
  → UI updates (widget shows result, menu bar icon returns to idle)
```

**Streaming mode:**
```
Hotkey press → AudioCaptureService starts recording
  → AudioCaptureService emits 320ms chunks via AsyncStream
  → TranscriptionActor feeds chunks to StreamingEouAsrManager
  → Partial results published to UI (widget shows live text, replacing previous partial)
  → EOU callback fires → segment finalized, appended to transcript
Hotkey release/toggle → AudioCaptureService stops
  → StreamingEouAsrManager.finish() returns final text
  → Optional: LLMService processes full text
  → TextInsertionService pastes result
  → HistoryService saves entry
```

**File transcription:**
```
User selects file via menu bar "Transcribe File..." or drops file onto widget
  → FluidAudio AudioConverter resamples to 16kHz mono Float32
  → TranscriptionActor runs AsrManager.transcribe(samples)
  → Result displayed in a sheet attached to the Settings/History window (or a temporary NSWindow if neither is open)
  → Copy button available, entry saved to history
```

## UI Components

### Menu Bar (`NSStatusItem`)

- Animated icon states: idle, recording, processing
- Dropdown menu: current mode selector (Dictation/Translate/Smart Fix/Custom), recent transcriptions (last 5), quick settings toggles (push-to-talk vs toggle, auto-insert on/off), Open Settings, Open History, Transcribe File..., Quit

### Floating Widget (`NSPanel`)

- Always-on-top panel (`NSPanel` with `.floating` level, `NSNonactivatingPanelMask` — does not steal focus)
- Displays: current state (ready/recording/processing), live waveform or level meter during recording, latest transcription text with copy/edit/re-insert buttons
- In streaming mode: shows live partial transcription text, updated on each partial result (replaces previous partial, appends finalized segments)
- Draggable, remembers position, can be hidden via menu bar toggle
- Compact state: status icon + one line. Expanded state: full text with action buttons.
- File drag-and-drop target: accepts audio/video files for transcription

### Settings Window (`NSWindow` + SwiftUI)

Tabs:
- **General:** auto-launch at login, insertion method (auto-insert vs clipboard), default mode, language preference, floating widget visibility, batch vs streaming transcription
- **Hotkeys:** visual key recorder per mode. Per-hotkey activation mode (push-to-talk or toggle). Conflict detection warns about collisions with other Govori hotkeys.
- **Audio:** mic selector from `AVAudioEngine`, input level monitor, noise gate threshold
- **LLM Providers:** add/edit providers (name, base URL, API key, model name). OpenAI-compatible protocol covers OpenAI, Anthropic, Ollama, etc. Set default provider. Test connection button.
- **Custom Actions:** define actions with: display name, hotkey binding, activation mode, LLM prompt template (with `{{transcription}}` and `{{language}}` placeholders), optional provider override (defaults to the default provider). Actions appear in the menu bar mode selector and can be triggered via their hotkey.
- **About:** version, model info, model download status, check for updates

### History Window (`NSWindow` + SwiftUI)

- Searchable list of all transcriptions
- Filter by date range, mode, language
- Each entry: text, timestamp, mode, duration, detected language
- Click to copy, double-click to re-insert
- Bulk export: plain text, JSON, CSV

## Hotkey System

Carbon API (`RegisterEventHotKey`) for global hotkeys — works even when app is not focused, immune to Secure Event Input.

Two activation modes, configured per hotkey in settings (not auto-detected):
- **Push-to-talk:** key-down starts recording, key-up stops and triggers transcription
- **Toggle:** first key-down starts, second key-down stops

Default hotkeys:

| Mode | Default Hotkey | Default Activation |
|------|---------------|-------------------|
| Dictation | `Ctrl+1` | Push-to-talk |
| Translate | `Ctrl+2` | Push-to-talk |
| Smart Fix | `Ctrl+3` | Push-to-talk |
| Custom 1-N | User-defined | User-defined |

Key recorder in settings: click "Record", press desired combo, UI displays captured keys, user confirms. Conflict detection warns if combo is already assigned to another Govori action.

## Transcription Pipeline

### Model Lifecycle

- First launch: `AsrModels.downloadAndLoad(version: .v3)` downloads pre-converted CoreML models from HuggingFace (~600MB-1GB). Download is managed by FluidAudio with progress callbacks displayed in the floating widget and menu bar tooltip.
- If download fails (network error), app retries on next launch. User can trigger manual retry from Settings > About. App remains functional for file transcription if models were partially cached.
- Models cached in `~/Library/Application Support/Govori/Models/`. Subsequent loads ~162ms warm (FluidAudio benchmarks on Apple Silicon).
- App state `.loading` until models ready. Hotkeys registered but show "Model loading..." notification if triggered early.

### Batch Mode (Default)

1. Audio captured as `AVAudioPCMBuffer` chunks, accumulated in memory
2. On recording stop, full buffer passed to `AsrManager.transcribe(buffer, source: .microphone)`
3. ~110x real-time on Apple Silicon (FluidAudio benchmark on M4 Pro — 1 min audio in ~0.5s)
4. Result text passed to LLM pipeline if mode requires it

### Streaming Mode (Optional)

1. `StreamingEouAsrManager` receives 320ms chunks via `AsyncStream`
2. Partial results pushed to `@MainActor` state, displayed in floating widget (replacing previous partial text, appending finalized segments)
3. End-of-utterance detection (300ms debounce) auto-finalizes segments
4. Higher WER (~5% vs ~2%) but provides live feedback
5. User toggles between batch/streaming in Settings > General

### Language Detection

Parakeet TDT v3 supports 25 European languages with automatic detection — the model implicitly detects the spoken language. The detected language is not explicitly returned by FluidAudio but can be inferred by running a lightweight language ID on the output text (e.g., `NLLanguageRecognizer`). This is stored in `TranscriptionEntry.language` for history filtering.

### LLM Post-Processing

1. Raw transcription → LLM provider with mode-specific system prompt
2. Translation: system prompt instructs translation to target language (configurable in settings)
3. Smart Fix: grammar/style correction, preserve original language
4. Custom Action: user's prompt template with `{{transcription}}` and `{{language}}` replaced
5. Timeout + fallback: if LLM call fails or times out (5s default), insert raw transcription, show warning icon in widget, log error

### File Transcription

- Open via menu bar "Transcribe File..." (file picker) or drag-and-drop onto floating widget
- FluidAudio's `AudioConverter` resamples to 16kHz mono Float32
- Batch transcription via `AsrManager.transcribe(samples, source: .system)`
- Result shown in a sheet with copy button, saved to history

## Custom Actions

A custom action is a user-defined text processing pipeline triggered by a dedicated hotkey. Stored in JSON config as an array:

```json
{
  "customActions": [
    {
      "id": "uuid-string",
      "name": "Make Formal",
      "hotkey": { "keyCode": 21, "modifiers": ["control"] },
      "activationMode": "pushToTalk",
      "promptTemplate": "Rewrite the following transcription in a formal tone, preserving the original language ({{language}}):\n\n{{transcription}}",
      "providerOverride": null
    }
  ]
}
```

- `{{transcription}}` — replaced with raw transcription text
- `{{language}}` — replaced with detected language (e.g., "English", "Russian")
- `providerOverride` — if null, uses the default LLM provider; otherwise references a provider by name
- Custom actions appear alongside built-in modes in the menu bar dropdown and can be selected as the active mode

## Data & Persistence

### SwiftData (SQLite) for History

```
TranscriptionEntry:
  - id: UUID
  - text: String (raw transcription)
  - processedText: String? (after LLM processing)
  - mode: enum (dictation, translate, smartFix, custom)
  - customActionName: String?
  - language: String? (detected via NLLanguageRecognizer)
  - duration: TimeInterval (recording length)
  - timestamp: Date
```

Full-text search via SQLite FTS on `text` and `processedText`.

### UserDefaults

Atomic preferences: auto-launch, insertion method, default mode, widget visibility, widget position, streaming vs batch. SwiftUI `@AppStorage` binds directly.

### JSON Config (`~/Library/Application Support/Govori/config.json`)

Complex structured data: LLM provider configs, custom actions, hotkey bindings. Written atomically via `Data.write(options: .atomic)`.

### Model Cache

`~/Library/Application Support/Govori/Models/` — FluidAudio manages download and caching via `AsrModels.downloadAndLoad()`.

## Permissions & Error Handling

### Microphone

- Requested via `AVCaptureDevice.requestAccess(for: .audio)` during onboarding.
- If denied: app shows persistent banner in widget "Microphone access required" with a button to open System Settings > Privacy > Microphone. Hotkeys are registered but recording attempts show an error notification.
- If revoked after initial grant: same banner appears on next recording attempt.

### Accessibility

- Required for text insertion (both `AXUIElement` and `CGEvent` methods).
- Checked via `AXIsProcessTrusted()`. During onboarding, prompt with `kAXTrustedCheckOptionPrompt`.
- If denied: transcription still works, but text goes to clipboard only. Widget shows "Accessibility required for auto-insert" with System Settings link. User can still copy from widget manually.
- If revoked: detected on next insertion attempt, falls back to clipboard-only with notification.

### Model Download

- Progress shown in widget during download.
- Network failure: retry button in Settings > About. App shows "Models not loaded" state.
- Disk space: FluidAudio handles download; if it fails due to space, error surfaced to user.

## Distribution & System Integration

### Auto-Launch

`SMAppService.mainApp.register()` — modern ServiceManagement API.

### Distribution

- Notarized `.dmg` with drag-to-Applications installer
- Sparkle framework for auto-updates
- GitHub Releases as update feed

### First-Run Experience

1. Onboarding window: grant mic permission, grant accessibility, model download progress
2. Once models loaded, floating widget appears with "Press Ctrl+1 to dictate" hint
3. Menu bar icon transitions from gray (loading) to active color

### Code Signing

Developer ID certificate. Hardened runtime enabled.
