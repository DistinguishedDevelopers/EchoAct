# Changelog

All notable changes to EchoAct are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org/).
Releases before 1.1.0 are listed on the [GitHub Releases](https://github.com/DistinguishedDevelopers/EchoAct/releases) page.

## [1.3.0] - 2026-12-15

### Changed
- **Smaller app** — the Parakeet engine (FluidAudio) is no longer built into EchoAct. It is a separate add-on that is
  downloaded the first time you pick Parakeet (about 6 MB, then the speech models). The download is checked against a
  SHA-256 checksum and must be signed by the same developer as the app. Other engines are unaffected.

## [1.2.0] - 2026-12-15

### Added
- **Hide to screen edge** — when idle, the floating widget slides to the nearest side of the screen and leaves a small
  tab with just the status icon. Move the mouse onto the tab and it slides back out; it also comes out by itself when
  you start dictating or text arrives. Can be turned off in Settings → General → Widget.
- **Custom widget icons** — choose your own idle and recording icons (any emoji or an SF Symbol name), with a few
  presets. Leave empty for the default microphone.
- **Restore my clipboard after pasting** — new option in Settings → General (off by default). After EchoAct pastes
  dictated text, your previous clipboard (text, images, files, rich text) is put back, unless you copied something new
  in the meantime. Applies to dictation, the widget's and History's re-insert.

### Fixed
- The floating widget could not be dragged around the screen on recent macOS versions. The panel now starts the
  window drag itself, so dragging works again (clicks on the widget are unaffected).
- Custom LLM provider configuration is now actually used when processing actions (previously the provider was always
  rebuilt from settings).

### Internal
- Prompt placeholder substitution lives in one place (`PromptRenderer`).
- The unit test target compiles and passes again (33 tests).

## [1.1.0] - 2026-12-15

### Added
- **TinyASR speech engine** — a fourth local engine next to Parakeet, Apple Speech and API providers, powered by
  [tinyasr](https://github.com/dkaraush/tinyasr): tiny models (~35 MB), 75 languages, runs on the CPU on both
  a universal (arm64 + x86_64) library. Models are downloaded on first use. (Only tested on Apple Silicon so far.)
- **Live streaming** — with TinyASR the floating widget shows the text as you speak; releasing the hotkey finishes
  the result almost instantly. Falls back to a normal full-recording pass if streaming yields nothing.
- **Paragraph breaks** — long dictations get paragraph breaks at topic changes (can be turned off).
- **Language selection** — choose the language bundle (e.g. English + Russian + Ukrainian) and optionally restrict
  recognition to specific languages (e.g. `en,ru`) so similar languages are not mixed up.
- **Onboarding** — TinyASR can be selected and set up (language bundle, language restriction, paragraph breaks,
  download progress and a test recording) on the speech engine step; the step is now scrollable and the window taller.
- Settings → Audio: TinyASR engine option with the same controls.

### Changed
- TinyASR integration lives in a separate, reusable Swift package,
  [TinyASR-Swift](https://github.com/DistinguishedDevelopers/TinyASR-Swift), consumed by EchoAct as a regular
  Swift Package Manager dependency (1.0.0).
- Build number is now 2.

### Licensing
- TinyASR and its models are licensed GPL-3.0-or-later. Builds of EchoAct that include TinyASR are therefore
  distributed under GPL-3.0-or-later terms; see the README.

[1.1.0]: https://github.com/DistinguishedDevelopers/EchoAct/compare/v1.0.1...v1.1.0
