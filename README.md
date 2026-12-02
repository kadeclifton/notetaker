# Murmur

Private dictation and meeting notes for the Mac, on your Mac. Hold a key, talk, let go: your words
appear at the cursor in whatever app you're using.

[![CI](../../actions/workflows/ci.yml/badge.svg)](../../actions/workflows/ci.yml)
[![Download](https://img.shields.io/badge/download-latest_release-6c5ce7)](../../releases/latest)
![macOS 14 or later on Apple Silicon](https://img.shields.io/badge/macOS-14%2B%2C_Apple_Silicon-555)
[![License: MIT](https://img.shields.io/badge/license-MIT-2b7bb9)](LICENSE)

**[Download Murmur for Mac](../../releases/latest)** · [Install guide](docs/INSTALL.md) ·
[User guide](docs/USAGE.md) · [Privacy](PRIVACY.md)

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/dark/menu-ready.png"><img src="docs/images/menu-ready.png" alt="Murmur's menu bar panel: dictation and meeting tiles, today's words, the mode keys and recent dictations" width="340"></picture>
  &nbsp;&nbsp;
  <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/dark/widget-medium.png"><img src="docs/images/widget-medium.png" alt="The desktop widget: today's words and time saved, and the last meeting's summary" width="344"></picture>
</p>
<p align="center">
  <img src="docs/images/pill-hands-free-words.png" alt="The pill under the menu bar while dictating hands-free, with the words as they are heard" width="568">
</p>

## What it does

- **Dictate anywhere.** Hold `fn`, talk, let go, and the text is typed where your cursor is.
  Double-tap for hands-free. Esc cancels. Murmur never types into password fields.
- **Clean up or compose.** Add `⌃` and filler words go and punctuation is fixed. Add `⌃⌥` and a
  bigger model turns a ramble into a finished message, email, list, document or AI prompt, in a
  preview you can edit before it goes in.
- **Edit by voice.** Select text, hold `fn⇧` and say what to change: "make this shorter", "more
  friendly", "translate to Spanish".
- **Meeting Notes.** Records your microphone and the call's audio (Zoom, Meet, Teams, FaceTime,
  anything that plays on your Mac), transcribes as it goes, and writes a summary, decisions, action
  items and the transcript as Markdown. It offers to take notes when a call begins; the offer never
  starts recording by itself.
- **Local first.** whisper.cpp ships inside the app and uses the GPU or the Neural Engine; on macOS 26
  Apple's own speech recognition works too. Cleanup, Compose and summaries use Ollama or LM Studio
  on your Mac. Groq, OpenAI and Anthropic are optional, with your own keys. No accounts, no telemetry.
- **Out of the way.** A menu bar panel like Control Center, a small pill under the menu bar while
  you talk, a desktop widget, and a Library of everything Compose wrote and every meeting. It works
  from the keyboard and with VoiceOver, and follows Increase Contrast and its own Text Size setting.

<table>
  <tr>
    <td width="50%"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/dark/compose.png"><img src="docs/images/compose.png" alt="Compose: a spoken ramble written up as an email, with style chips and a preview to edit" width="420"></picture><br><sub><b>Compose</b> turns what you said into a finished email, message or list, in a preview you can edit.</sub></td>
    <td width="50%"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/dark/live-transcript.png"><img src="docs/images/live-transcript.png" alt="The live meeting transcript, with the recording clock and each speaker's turns" width="340"></picture><br><sub><b>Meeting Notes</b> transcribes the call as it goes, you on the right, everyone else on the left.</sub></td>
  </tr>
  <tr>
    <td width="50%"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/dark/library-meetings.png"><img src="docs/images/library-meetings.png" alt="The Library: a meeting's summary, decisions, action items and transcript" width="420"></picture><br><sub>The <b>Library</b> keeps every meeting's summary, decisions and action items, and everything Compose wrote.</sub></td>
    <td width="50%"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/dark/call-offer.png"><img src="docs/images/call-offer.png" alt="The banner that offers to take notes when a call starts" width="340"></picture><br><sub>When a call starts, Murmur <b>offers</b> to take notes. It never starts recording by itself.</sub></td>
  </tr>
</table>

Screenshots come from the app's own screenshot tests (`scripts/update-screenshots.sh`), in your
theme's appearance.

## How it's built

Murmur is a Swift package with no third-party Swift dependencies.

- **A core you can test anywhere.** `MurmurCore` holds the logic and no UI: settings, the hotkey
  state machine, audio and WAV handling, the Whisper and language model clients, the dictation
  pipeline, meeting transcripts and summaries, Markdown, and update checks. It builds and its unit
  tests run on Linux as well as macOS.
- **A thin native app around it.** `Murmur` is the AppKit and SwiftUI app: the event tap, the
  microphone and the call's audio (a Core Audio tap on macOS 14.2 and later), text insertion, the
  panel, the pill and the windows. `MurmurWidgets` is a sandboxed WidgetKit extension that shares
  its views with the app's screenshot tests.
- **Every change goes through CI.** Unit tests on macOS and in a Linux container. Screenshot tests
  that open every window and state with sample data on macOS 26 and macOS 15 and fail if any of
  them draws nothing. Checks of the bundle, the widget extension, the entitlements and the
  architecture. whisper.cpp built from a pinned commit with Core ML and Metal, checked to link only
  system libraries, and run end to end on a small model. A check that two signed builds keep the
  same code requirement, which is what keeps macOS permissions across rebuilds. A link check of
  these docs.
- **Releases from a tag.** Pushing a version tag builds the app, signs it with a Developer ID and the
  hardened runtime, notarizes and staples the app and the disk image, writes the release notes from
  [CHANGELOG.md](CHANGELOG.md), and publishes them with SHA-256 checksums.
- **A careful updater.** Murmur downloads a new release in the background and installs it only if
  it came from GitHub over https, carries the release's version and the same bundle ID, is signed by
  the same team through Apple's Developer ID chain, and passes `codesign --verify` and Gatekeeper.
  Speech models are checked against pinned SHA-256 hashes.
- **Easy on a laptop, easy to read.** Murmur doesn't keep waking up in the background while you're
  not dictating, and it frees the speech model's memory when idle. Every text color meets WCAG AA
  contrast in light and dark.

[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) goes through the pieces and how a dictation and a
meeting flow through them.

## How it was made

Murmur was designed and built by directing Claude Code agents. Features, reviews and fixes were
described in plain language. Reviews of the code, the interface and the docs ran in parallel, and
so did the work that followed from them. Every change went through the CI above, including the
screenshot tests on two macOS versions, before it was merged.

## Build from source

You need an Apple Silicon Mac with macOS 14 or later and Xcode 16 or later. Xcode 26 adds Liquid
Glass, Apple's speech engine and the layered app icon. The core also builds on Linux with Swift 6.

```sh
swift build
swift test                      # the core's unit tests; they run on Linux too
scripts/build-whisper.sh        # optional: whisper.cpp with Core ML inside the app (brew install cmake)
scripts/setup-signing.sh        # optional, once: keeps macOS permissions across rebuilds
scripts/build-app.sh --install  # builds build/Murmur.app, installs it and opens it
```

[CONTRIBUTING.md](CONTRIBUTING.md) covers the screenshot tests, signing, the build settings and how
to send a change.

## Limitations

- Apple Silicon only: whisper.cpp is too slow on Intel Macs for dictation to feel instant.
- macOS 14 or later. Apple's speech engine and Liquid Glass need macOS 26. Recording a call's audio
  directly needs macOS 14.2; before that Murmur uses screen capture's audio.
- Meeting Notes tells you apart from everyone else on the call ("Me" and "Others"), not the other
  people from each other. The summary uses names when people say them.
- The two fastest speech models understand English only; other languages use the most accurate one.
- Cleanup, Compose, Edit and summaries need a language model: Ollama or LM Studio on your Mac, or an
  API key. Plain dictation needs neither.
- The desktop widget shows numbers only in builds signed with a Developer ID, because the app and
  the widget share them through an app group tied to the signing team.

## Documentation

- [docs/INSTALL.md](docs/INSTALL.md): install the app and finish setup.
- [docs/USAGE.md](docs/USAGE.md): everything it does, permissions, local models and troubleshooting.
- [docs/CONFIGURATION.md](docs/CONFIGURATION.md): the settings file and API keys.
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): how it works inside.
- [docs/RELEASING.md](docs/RELEASING.md): tags, signing, notarization and the updater.
- [CONTRIBUTING.md](CONTRIBUTING.md), [PRIVACY.md](PRIVACY.md), [SECURITY.md](SECURITY.md),
  [CHANGELOG.md](CHANGELOG.md).

## Acknowledgements

Murmur ships [whisper.cpp](https://github.com/ggml-org/whisper.cpp) inside the app and downloads
OpenAI's Whisper models in its format from Hugging Face. It works with
[Ollama](https://ollama.com) and [LM Studio](https://lmstudio.ai) for local language models, and
its disk image is laid out with [create-dmg](https://github.com/create-dmg/create-dmg).
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) has the licenses of the code inside the app.

## License

[MIT](LICENSE)
