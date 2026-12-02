# How Murmur works

Murmur is a Swift package with four targets and no third-party Swift dependencies. The speech
recognizer, whisper.cpp, runs as a separate process that ships inside the app.

```
 hotkey (event tap) ──► state machine ──► microphone, 16 kHz ──► trimmed, boosted WAV
                                                                    │
      whisper-server on this Mac (model kept loaded) · Apple's speech recognition (macOS 26)
                         · Groq or OpenAI /audio/transcriptions
                                                                    │
               corrections · "scratch that", "new line", snippets  ─┤
                                                                    │
   fn: as said   ·   fn⌃: cleanup by a language model   ·   fn⌃⌥: Compose   ·   fn⇧: Edit
        │                       │ (raw text on failure)          │ streamed preview
        └──────────── paste (⌘V) or keystrokes ◄─────────────────┤
                                                                 └──► Library (Markdown files)

 Language models: Ollama or LM Studio on this Mac, found automatically, or Groq, OpenAI, Anthropic
```

## Targets

| Target | What it holds |
| --- | --- |
| [`MurmurCore`](../Sources/MurmurCore) | Everything that doesn't need a screen: the settings file and API keys, hotkey parsing, the hold, double-tap, hands-free and Esc state machine, audio and WAV handling, the Whisper, Apple and hosted transcription clients, the chat clients for cleanup, Compose, Edit and summaries, the dictation pipeline, meeting transcripts and summaries, the Library's files, Markdown, network rules and update checks. It builds and its tests run on Linux too. |
| [`Murmur`](../Sources/Murmur) | The macOS app: the event tap, the microphone and the call's audio, text insertion, the menu bar panel, the pill, the Compose panel, Library, Settings, Setup and the meeting window, the updater, and the screenshot tests. |
| [`MurmurWidgetViews`](../Sources/MurmurWidgetViews) | The widget's views and the shared design tokens (colors, type, text size), so the app can draw the widget in its screenshot tests. |
| [`MurmurWidgets`](../Sources/MurmurWidgets) | The desktop widget: a sandboxed WidgetKit extension, packaged into `Murmur.app/Contents/PlugIns`. |

Keeping the logic in `MurmurCore` is what makes most of Murmur testable without a Mac: the core's
tests run in a Linux container in CI, next to the macOS build.

## A dictation

1. **The hotkey.** An event tap watches only the hotkey's modifier (fn by default) until a
   dictation starts, so typing in other apps doesn't wake Murmur. A pure state machine in the core
   turns key events into actions: a hold records, a quick tap is ignored, a double-tap starts
   hands-free, fn with another key within 0.4 s is someone's shortcut, and Esc cancels. ⌃, ⌥ and ⇧
   held at any point pick the mode.
2. **Recording.** The microphone is recorded at 16 kHz. Recordings over about 20 seconds are cut at
   pauses and transcribed while you're still talking, each piece given the end of the last as
   context. Silence is trimmed, silent recordings are dropped, and quiet microphones are boosted.
3. **Transcription.** By default a `whisper-server` process keeps the model loaded and answers over
   a local port, so a dictation never waits for a model to load; it is stopped after a while
   without use. Apple's on-device speech recognition (macOS 26) and Groq or OpenAI's hosted Whisper
   are the alternatives.
4. **Text.** Corrections ("cloud code" → "Claude Code") apply to every engine, then spoken commands:
   "scratch that", "new line", snippets. Then the mode:
   - **dictate** types it as it is;
   - **clean** asks a small language model to remove filler words and fix punctuation, with a short
     timeout, and falls back to the raw text;
   - **compose** streams a larger model's writing into a preview panel, picking the form (message,
     email, bullets, document, prompt) from what you said and the app you're in, and saves the piece
     and the transcript to the Library the moment the transcript is ready;
   - **edit** copies the selection, rewrites it as asked, and replaces it.
5. **Typing it.** The text is pasted with ⌘V or typed as keystrokes. Murmur checks what has focus
   first: nothing goes into a password field, and a list or button gets the clipboard instead.

## Meeting Notes

The microphone and the call's audio are recorded side by side. The call's audio comes from a Core
Audio tap on macOS 14.2 and later, which also hears FaceTime and iPhone calls, and from
ScreenCaptureKit's audio before that. Each stream is cut into roughly 30-second pieces at pauses and
transcribed with timestamps, and the pieces are merged into one transcript labelled "Me" and
"Others". Lines from the microphone that repeat what the call said at the same moment are dropped,
since without headphones the mic hears the call too. The transcript is written to its Markdown file
as it grows, so a crash keeps it. When the meeting stops, a language model writes the summary,
decisions, action items and open questions; a long meeting is summarized part by part first, so it
fits a local model's context.

A call watcher notices when a call app starts using the microphone and offers, in a banner, to take
notes. It never starts recording on its own.

## Language models

Murmur looks for Ollama and LM Studio on their usual local ports and picks a model by job: a small
general model for cleanup, which runs on every dictation; the most capable model that fits in the
Mac's memory for Compose and Edit; the most capable model there is for summaries. With an API key,
`"auto"` uses the hosted provider instead. Plain `http://` is only allowed to servers on the Mac or
the local network.

## The widget

The widget runs sandboxed in its own process, so it can't read Murmur's files. Murmur writes a small
summary (today's and the week's word counts, the last meeting's title and first summary lines)
as `widget.json` in an app group container they share, and the widget reads it. The widget's
buttons open `murmur://` links, such as `murmur://meeting/start`, which the app handles. An app group
on macOS must be named after the signing team, so only Developer ID builds have one.

## Updates

The updater asks GitHub's API for the newest release (or pre-release, on the Beta channel), compares
versions, and downloads the release's zip in the background. Before it offers to restart, it checks
that the download came from GitHub over https, that the new app carries the release's version and
the same bundle ID, that it is signed by the same team through Apple's Developer ID chain, and that it
passes `codesign --verify` and Gatekeeper. The "What's New" list it
shows comes from the release notes, which come from [CHANGELOG.md](../CHANGELOG.md); see
[RELEASING.md](RELEASING.md).

## Who publishes a build

Nothing in the source names its publisher. `scripts/build-app.sh` takes the GitHub repository from
CI (`$GITHUB_REPOSITORY`) or from the clone's `origin` remote, and stamps it into the app's
Info.plist together with a bundle ID derived from its owner (`com.github.<owner>.murmur`). The app
reads both back: the updater looks for releases there, and Settings links to its privacy policy and
issues. A fork therefore builds, signs and updates under its own name without edits, and a build
with no GitHub remote simply has no updater.

## Testing

- **Unit tests** (`swift test`) cover the core: the state machine, settings parsing and comment-safe
  editing, audio chunking, transcript merging and filtering, prompts and model choice, Markdown,
  version comparison and release notes, network rules and more. CI runs them on macOS and on Linux.
- **Screenshot tests.** `Murmur --snapshots <folder>` opens every window and state (each Settings
  page, the Library, the live transcript, the menu bar panel in several states, every pill state,
  Compose, Setup, the call banners, each widget size, and the larger text sizes) with made-up data.
  It starts nothing: no hotkey, microphone, models or network. It saves each as a PNG with a
  `report.md`, and fails if any window drew nothing. CI runs it on macOS 26 and macOS 15 and keeps
  the images as the run's **screenshots-macos-26** and **screenshots-macos-15** artifacts.
- **Packaging checks** in CI: the Info.plists and entitlements, the architecture, the widget
  extension, the bundled whisper.cpp (Core ML linked, nothing outside macOS linked, a real
  transcription server answering on a tiny model), the disk image, and that two signed builds keep
  the same designated requirement.
- **Model hashes** in CI: `scripts/check-model-hashes.py` checks that every model and Core ML
  encoder in the catalog exists at the pinned Hugging Face revision with the SHA-256 the app
  verifies downloads against.
