<div align="center">
  <img src="Govori/EchoActLogo.icon/Assets/EchoActLogo.png" width="120" alt="EchoAct Logo" />
  <h1>EchoAct</h1>
  <p>On-device voice dictation for macOS — fast, private, and powerful.</p>

  [![Download](https://img.shields.io/github/v/release/DistinguishedDevelopers/EchoAct?label=Download&style=for-the-badge&logo=apple&color=0057b8)](https://github.com/DistinguishedDevelopers/EchoAct/releases/latest)
  ![Platform](https://img.shields.io/badge/macOS-14%2B-black?style=for-the-badge&logo=apple)
  ![License](https://img.shields.io/badge/license-MIT-blue?style=for-the-badge)
</div>

---

EchoAct is a native macOS menu bar app that transcribes your voice directly on your device. No audio ever leaves your Mac.

## Speech Engines

| Engine | Backend | Requires |
|--------|---------|----------|
| **Parakeet TDT v3** | [FluidAudio](https://github.com/FluidInference/FluidAudio) on Neural Engine | Apple Silicon |
| **Apple Speech** | Built-in SFSpeechRecognizer | Any Mac |
| **TinyASR** | [tinyasr](https://github.com/dkaraush/tinyasr) via [TinyASR-Swift](https://github.com/DistinguishedDevelopers/TinyASR-Swift) on the CPU — live text while you speak, paragraph breaks, 75 languages, ~35 MB model | Apple Silicon (Intel build included, untested) |
| **API Provider** | OpenAI Whisper, AssemblyAI, or compatible | Internet |

## Features

- **Push-to-talk & toggle** — start dictating with a hotkey, stop when you're done
- **Multiple speech engines** — Parakeet TDT v3 via [FluidAudio](https://github.com/FluidInference/FluidAudio) (Neural Engine, downloaded on demand as a small add-on), Apple Speech (built-in), TinyASR (tiny, 75 languages, live streaming), or a remote API
- **Live transcription** — the widget shows your words as you speak with every local engine (TinyASR, Apple Speech, Parakeet); TinyASR also adds automatic paragraph breaks. For Apple Speech and Parakeet the live text is a preview and the final text is produced when you stop
- **Custom actions** — define your own LLM prompts to fix grammar, translate, summarize, or anything else
- **On-device Apple Translation** — translate dictated text without an internet connection (requires macOS 26+)
- **LLM providers** — connect OpenAI, Ollama, or any OpenAI-compatible API
- **Floating widget** — always-on-top status panel with live audio levels; hides to the screen edge when idle and slides back when you start dictating, with your own idle/recording icons (any emoji or SF Symbol)
- **Quick action panel** — apply actions to selected text on the fly
- **Clipboard-friendly pasting** — optionally restores whatever you had copied after EchoAct pastes your text
- **Transcription history** — searchable log of everything you've dictated, with export

## Default Hotkeys

| Action | Hotkey |
|--------|--------|
| Dictate | `Ctrl 1` |
| Apple Translate (on-device) | `Ctrl Shift 2` |
| Quick Action | `Ctrl 4` |
| Quick Clipboard | `Ctrl 5` |

All hotkeys are fully customizable in Settings.

## Requirements

- macOS 14 Sonoma or later
- Apple Silicon required for Parakeet TDT (Apple Speech engine works on Intel too)
- Two downloads: **Apple Silicon** (smaller, M1 and later) and **Universal** (also runs on Intel Macs)

## Building from Source

```bash
brew install xcodegen
xcodegen generate
open EchoAct.xcodeproj
```

Then build and run with `Cmd+R` in Xcode.

## License

EchoAct's own source code is MIT licensed. The TinyASR engine ([tinyasr](https://github.com/dkaraush/tinyasr) and
its models) is licensed **GPL-3.0-or-later**, so builds of EchoAct that include it are distributed under
GPL-3.0-or-later terms. The source is available in this repository.
