# Changelog

All notable changes to EchoAct are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org/).
Releases before 1.1.0 are listed on the [GitHub Releases](https://github.com/DistinguishedDevelopers/EchoAct/releases) page.

## [1.5.0] - 2026-12-28

### Added
- **Read aloud** — the quick action menu has *Read aloud* (R) and *Read slowly* (T) rows that speak the text with the
  system voice. The menu stays open so you can hear it again or slower. Settings → General → Read Aloud picks the voice
  (Enhanced and Premium voices sound best) and has a preview.
- **Local server** (Settings → Server, off by default) — other devices on your network can send audio to this Mac and
  get the text back from the selected speech engine. `POST /v1/audio/transcriptions` accepts a Whisper-style multipart
  upload or a raw audio body and needs an access token. The reply is `{"text": "..."}`, or plain text with
  `response_format=text`.

## [1.4.1] - 2026-12-21

### Changed
- Releases now include two downloads: a smaller **Apple Silicon** build and the **Universal** build for Intel Macs.
- The widget's audio levels fill its whole width.

## [1.4.0] - 2026-12-17

### Added
- **Live text for every local engine** — Apple Speech and Parakeet now show your words in the widget while you speak,
  like TinyASR. For these two the live text is a preview; the final text is produced when you stop. A new setting
  **Show live text while speaking** (Settings → Audio, on by default) turns it off.
- **Onboarding overview, progress and two new pages** — a first page explaining what EchoAct does, a step indicator on
  every page, a **Hotkeys** page (change the dictation hotkey, Push-to-talk vs Toggle explained, a try-it box) and a
  **Quick Actions** page.
- The quick action menu greys out custom actions that need an LLM provider until one is configured, and offers a link to
  Settings → Providers.

### Changed
- Onboarding recognizes Parakeet and TinyASR models that are already downloaded ("Use … (already downloaded)"), shows
  ready engines with a green outline, has a widget-style microphone test, and uses the same card layout on the
  translation page (tick to enable, click a card for its settings; Apple Translate Spanish → English by default).
- The widget's audio levels fill its full width.

### Fixed
- **Get Started** is enabled once a microphone and any speech engine are set up, and says why when it is disabled.

## [1.3.1] - 2026-12-16

### Changed
- **No longer sandboxed** — macOS does not show the Accessibility permission prompt to sandboxed apps, so auto-insert
  could not be enabled on a clean install. EchoAct now asks for Accessibility normally. Settings and history are kept in
  `~/Library/Application Support/EchoAct`; settings saved by 1.3.0 (which lived in the app's old sandbox container) are
  not carried over.
- **Onboarding** — choosing a speech engine no longer downloads or asks for permission by itself. Each engine has its own
  Enable / Download button, Parakeet downloads in the background (you can look at other engines meanwhile), engines you
  already set up stay ready when you switch back, and the test result is cleared when you switch engines. The window is
  taller and page icons sit beside the titles so the test fits without scrolling.
- The onboarding and Settings windows now come to the front when opened.

### Fixed
- The Accessibility and Microphone **Grant** buttons did nothing when macOS had already answered or no prompt was shown;
  they now open the matching System Settings pane when needed.
- A Parakeet failure during onboarding now shows the error with Retry instead of silently switching to Apple Speech.

### Added
- Parakeet downloads can be cancelled (stopping the large model download needs the 1.3.1 add-on, so it is offered once
  the add-on supports it).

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
