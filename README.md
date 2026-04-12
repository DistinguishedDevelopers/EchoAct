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
