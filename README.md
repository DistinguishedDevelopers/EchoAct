<div align="center">
  <img src="Govori/EchoActLogo.icon/Assets/EchoActLogo.png" width="120" alt="EchoAct Logo" />
  <h1>EchoAct</h1>
  <p>On-device voice dictation for macOS — fast, private, and powerful.</p>

  [![Download](https://img.shields.io/github/v/release/DistinguishedDevelopers/EchoAct?label=Download&style=for-the-badge&logo=apple&color=0057b8)](https://github.com/DistinguishedDevelopers/EchoAct/releases/latest)
  ![Platform](https://img.shields.io/badge/macOS-14%2B-black?style=for-the-badge&logo=apple)
  ![Apple Silicon](https://img.shields.io/badge/Apple_Silicon-required-black?style=for-the-badge)
  ![License](https://img.shields.io/badge/license-MIT-blue?style=for-the-badge)
</div>

---

EchoAct is a native macOS menu bar app that transcribes your voice directly on your device using [FluidAudio](https://github.com/DistinguishedDevelopers/FluidAudio) with the Parakeet TDT model running on the Neural Engine. No audio ever leaves your Mac.

## Features

- **Push-to-talk & toggle** — start dictating with a hotkey, stop when you're done
- **Custom actions** — define your own LLM prompts to fix grammar, translate, summarize, or anything else
- **On-device Apple Translation** — translate dictated text without an internet connection (macOS 26+)
- **LLM providers** — connect OpenAI, Ollama, or any OpenAI-compatible API
- **Floating widget** — always-on-top status panel with live audio levels
- **Quick action panel** — apply actions to selected text on the fly
- **Transcription history** — searchable log of everything you've dictated, with export
- **File transcription** — drag and drop an audio file to transcribe it

## Default Hotkeys

| Action | Hotkey |
|--------|--------|
| Dictate | `Ctrl 1` |
| Translate | `Ctrl 2` |
| Smart Fix | `Ctrl 3` |

All hotkeys are fully customizable in Settings.

## Requirements

- macOS 14 Sonoma or later
- Apple Silicon (M1 or newer)

## Building from Source

```bash
brew install xcodegen
xcodegen generate
open EchoAct.xcodeproj
```

Then build and run with `Cmd+R` in Xcode.

## License

MIT
