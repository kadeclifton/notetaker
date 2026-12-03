# Using Murmur

Everything Murmur does, in one place. [INSTALL.md](INSTALL.md) gets it running;
[CONFIGURATION.md](CONFIGURATION.md) covers the settings file. In the app, **Settings… → About →
How to Use Murmur** shows the keys with your own hotkey and shortcuts.

## Permissions

macOS asks for four permissions. Murmur needs the first three; the fourth is for Meeting Notes
only. When one is missing, the menu bar panel shows an orange **Finish setting up Murmur** banner
that opens the setup window.

| Permission | Where | Why |
| --- | --- | --- |
| **Microphone** | System Settings → Privacy & Security → Microphone | Record your voice while the hotkey is held. macOS asks on first use. |
| **Input Monitoring** | System Settings → Privacy & Security → Input Monitoring | See the hotkey and Esc while other apps have focus. Murmur only listens for those keys; nothing is logged or stored. |
| **Accessibility** | System Settings → Privacy & Security → Accessibility | Send ⌘V (or keystrokes) into the focused app. Also needed if your hotkey is a shortcut like `ctrl+option+space`, so Murmur can stop it from typing a space. |
| **Screen & System Audio Recording** | System Settings → Privacy & Security → Screen & System Audio Recording | Meeting Notes only: record the call's audio, what the other people say. macOS asks the first time you start Meeting Notes; on macOS 14.2 and later Murmur appears under **System Audio Recording Only**. Murmur records audio only and never saves the screen. Not needed if you turn off **Record the call's audio** in Settings → Meetings. |

After granting **Input Monitoring** or **Accessibility**, quit and reopen Murmur (the setup window
has a **Restart Murmur** button): macOS often applies these only to a freshly started app.

### The fn / Globe key

If your hotkey is `fn` (the default), stop macOS from reacting to it too: System Settings →
Keyboard → **Press 🌐 key to: Do Nothing**. Also check that Keyboard → Dictation's shortcut isn't a
press of fn.

## The menu bar panel

Click Murmur's bars in the menu bar. A panel opens under them, like Control Center, without taking
you out of the app you were typing in. Esc or a click anywhere else closes it. Right-click (or
Control-click) the bars for a short menu: Dictation, Library, Settings and Quit.

- **At the top**: Murmur's state (Ready, Listening, Working, Recording, Off, Set Up or Needs
  Attention) and, in orange, anything that needs fixing. Click it to open Setup or Settings.
- **Dictation** (⌘E): turns dictation on or off and shows the key to hold.
- **Meeting** (⌘M here, ⌃⌥M anywhere): starts Meeting Notes. While it records, the tile shows the
  meeting's clock and stops it, and **Live Transcript** and any problem with the recording appear
  under it.
- **Today**: the words you dictated today and the time they saved, with your week as bars, and key
  caps for what each key combination does.
- **Recent**: your last three dictations and Compose pieces. Click one to copy it again. They are
  kept in memory only. **Undo Last** sends ⌘Z to the app the last one went into.
- **Murmur vX is ready · Restart** appears when a new release has downloaded in the background.
  Click the line under it to read what's new.
- Along the bottom: **Library** (⌘L), **Snippets** and **Words** (each opens a short menu),
  **Settings** (⌘,) and **Quit** (⌘Q).

The arrow keys move through the panel like a menu, and Return or Space presses the highlighted item.
With Keyboard navigation on in System Settings, Tab works too.

## Settings

**Settings…** (⌘, in the panel) is one window with a searchable sidebar:

- **General**: the hotkey, whether plain fn cleans up too, the paste-last shortcut, your dictation
  this week and the time it saved (set **Your typing speed** to how fast you type, so the time saved
  is yours; it starts at 40 words a minute), **Text Size** (Default, Large or Larger: every Murmur window,
  the panel, the pill and the call banner at once), launch at login, sounds, and the pill.
- **Speech**: the microphone, the speech engine and language, the speech model, the Neural Engine,
  when to free the model's memory, how long the last dictation took, vocabulary and corrections.
- **Writing**: which models clean up, compose and summarize, how long Ollama keeps the cleanup
  model loaded, the Compose model, and the Library.
- **Snippets**: phrases and the text they type.
- **Meetings**: the offers when a call starts and ends, recording the call's audio, summaries, and
  the start-or-stop shortcut.
- **About**: the version and updates, Copy Diagnostics, How to Use, Setup, the settings and API key
  files, anything that needs fixing, and Remove Murmur.

Everything else is in the settings file: see [CONFIGURATION.md](CONFIGURATION.md).

## Hold, talk, let go

| Do this | Result |
| --- | --- |
| Hold fn, talk, release | Types exactly what you said (no language model, fastest) |
| Hold fn⌃, talk, release | Types it cleaned up: no "um"s, fixed punctuation, your words |
| Hold fn⌃⌥, talk, release | Compose: a panel writes it up; ⏎ inserts it, Esc closes |
| Select text, hold fn⇧, say what to change | Edit: the selection is rewritten and replaced (uses the Compose model) |
| ⌃⌥V anywhere | Types your last dictation again |
| ⌃⌥M anywhere | Starts Meeting Notes; press again to stop and write the summary |
| Double-tap the hotkey | Hands-free: keeps recording with nothing held (the pill shows 🔒 Hands-free) |
| Tap the hotkey during hands-free | Stops, transcribes, types |
| Esc while recording | Throws the recording away |
| Esc while the pill says "Transcribing" | Cancels; nothing is typed |
| A single quick tap | Nothing (it's ignored) |
| fn and another key within 0.4 s (fn+←, say) | Treated as a normal shortcut; nothing is recorded |

⌃ and ⌥ count whenever they are held with fn during the recording, so you can start talking and add
them after. The pill shows the mode (**Clean Up** or **Compose**). Double-tapping works in every
mode; for hands-free Compose, hold ⌃⌥ during either tap. Hands-free stops by itself after 5 minutes,
Compose after 15. The modes apply to a modifier hotkey like fn; a shortcut hotkey such as
`ctrl+option+space` does what `modes.hotkey` says (dictate, unless you change it). Settings → General changes the hotkey (click **Change…** and
press it), whether plain fn cleans up too, and the paste-last shortcut; Settings → Meetings changes
the meeting shortcut.

While you talk:

- Say **"new line"** or **"new paragraph"** to break lines.
- Say **"scratch that"** on its own to undo the last dictation (Murmur presses ⌘Z in that app). End
  a sentence with "scratch that" and nothing from it is typed.
- Say a **snippet**'s phrase on its own ("my address") and its saved text is typed instead.

Where the text goes: Murmur pastes it (⌘V) and leaves it on the clipboard so you can paste it again,
unless you set `insertion.restoreClipboard`. When a control that can't take text has focus (a Finder
list, a button), the text stays on the clipboard and the pill says so. Anything uncertain, including
browsers and Electron apps that report no focused element, gets the paste as usual. In a password
field nothing is typed: the words stay on the clipboard, hidden from clipboard managers, and out of
Recent.

The **pill** under the menu bar shows that Murmur is listening, the mode, a live waveform, a
countdown near the hands-free limit, then a check mark with the word count. Drag it anywhere (it
remembers) or pick a spot in Settings → General.

## Compose

Hold **fn⌃⌥** and talk it through however it comes out: false starts, "wait, no", tangents. Let go,
and a panel writes it as you watch. It keeps every fact, name and number, drops the thinking out
loud, puts it in order, and keeps your voice.

The **style** adapts:

1. **Say it**: "…as bullet points", "make this an email to Sam", "write it as a prompt".
2. **Pick it** in the panel: Auto, Message, Email, Bullets, Document, AI Prompt. It rewrites at once.
3. **From the app**: Slack or Messages → message, Mail or Gmail → email, Notes or Notion → document,
   ChatGPT, Claude, Cursor or Terminal → AI prompt. In a browser it goes by the page title.
4. Otherwise **Auto** picks the form that fits. `compose.defaultStyle` changes the fallback.

In the panel: **Insert** (⏎) puts it where your cursor was, **Copy**, **Try Again** for another
take, **Edit** (⌘E) to change it first, and **What I said** shows the transcript. Hold fn to dictate
into the editor too.

**Which model.** Compose only runs when you ask, so it uses the most capable local model that fits
in your Mac's memory (up to 60% of it), not the small cleanup model: with 32 GB or more `qwen3:30b`
(a fast mixture-of-experts model, about 19 GB), 24 GB → `qwen3:14b`, 16 GB → `qwen3:8b`, 8 GB →
`qwen3:4b`. Settings → Writing suggests the one to pull, and its **Compose model** picker overrides
the choice. Murmur starts loading the model the moment you press ⌃⌥, while you are still talking.
With a Groq, OpenAI or Anthropic key, `"provider": "auto"` uses that instead; set
`"provider": "local"` under `compose` to keep it on your Mac. The automatic choice skips "thinking"
models when another fits, since they spend 20 to 40 seconds reasoning first.

## Library

**Library** (⌘L in the panel) keeps every Compose piece with what you said, and every meeting's
notes, grouped by day, newest first, with search. Compose saves the moment the transcript is ready,
so a ramble is never lost even if you close the panel. Edit a piece there and it is saved. The files
are plain Markdown, so Spotlight finds them too:

- Compose: `~/Documents/Murmur Library` (`compose.folder`)
- Meetings: `~/Documents/Murmur Meetings` (`meeting.folder`)

## Meeting Notes

1. Click the **Meeting** tile in the menu bar panel (or press ⌃⌥M anywhere). The menu bar icon
   becomes a filled pill with the meeting's clock beside it.
2. Have your meeting. Dictation still works at the same time. **Live Transcript** in the panel
   shows the transcript as it's written, with a pin to keep it on top beside the call.
3. Click the tile again (now **Recording**), or press ⌃⌥M. Murmur transcribes the last bit, writes
   the summary and opens the notes, saved as `~/Documents/Murmur Meetings/2026-09-23 1530 Meeting.md`.

When Zoom, Teams, FaceTime, Slack or a browser starts using the microphone, a banner offers to take
notes (saying yes also opens the live transcript), and when the call ends, another offers to stop
and write the summary. Neither starts or stops anything on its own; turn them off in Settings →
Meetings.

What's in the file:

- **Summary, Decisions, Action items, Open questions**, written by your local model (or an API
  model, see `meeting.summaryProvider`).
- **Transcript**, with timestamps and who spoke: **Me** is your microphone and **Others** is the
  call's audio. Murmur can't tell the other people apart, but the summary uses names when people say
  them.

The transcript is written to the file about every 30 seconds while the meeting runs, so a crash or
a quit keeps everything up to that point. Quitting mid-meeting saves the transcript without a
summary. **Copy Summary**, in the Library and the live transcript, copies the summary and action
items, ready to paste into a message.

**Headphones help.** Without them your mic also hears the call. Murmur drops lines from "Me" that
repeat what "Others" said at the same moment, but headphones give the cleanest transcript.

**Consent.** Recording people may require their permission where you or they live. Tell people
you're taking notes.

## Snippets and words

- **Snippets** (panel → Snippets, or Settings → Snippets): say a phrase like "my email" on its own
  and saved text is typed instead. Or click one in the Snippets menu to type it where you are.
- **Vocabulary** (panel → Words → Add a Word…, or Settings → Speech): names and jargon passed to
  Whisper as a hint (`transcription.vocabulary`).
- **Fix a Word** (panel → Words → Fix a Word…, or Settings → Speech → Corrections): when Murmur
  keeps writing something wrong ("cloud code"), say what it should be ("Claude Code") and it's fixed
  in every dictation and meeting from then on (`transcription.corrections`). Corrections work with
  every speech engine.

## Speech recognition

**Settings → Speech → Speech recognition** picks the engine:

- **Automatic** (the default): Groq if `GROQ_API_KEY` is set, then OpenAI if `OPENAI_API_KEY` is
  set, otherwise Whisper on your Mac.
- **Whisper on this Mac**: whisper.cpp, shipped inside Murmur, fully offline.
- **Apple, built into macOS** (macOS 26): on your Mac, nothing to download, no memory used while
  idle, and long dictations show their words in the pill as you talk. Vocabulary is Whisper-only.

**Language** picks English, auto-detect or another language. With Whisper, the **Speech model**
picker switches between the three models the setup window offers, and **Last dictation** shows how
long the last one took on your Mac:

| Model | Size | Best for |
| --- | --- | --- |
| Fastest (`base.en`) | 142 MB | short messages, when speed matters more than accuracy |
| Balanced (`small.en`) | 466 MB | most Macs; the default |
| Most accurate (`large-v3-turbo-q5_0`) | 547 MB | names, jargon, accents, other languages; Pro and Max chips |

Fastest and Balanced understand English only, so another language uses Most accurate.

**Speed.** Murmur keeps `whisper-server` running in the background with the model loaded, so a
dictation only waits for the transcription itself. Recordings longer than about 20 seconds are
transcribed in pieces while you talk (cut at pauses, each piece given the end of the last as
context), so letting go only leaves the last piece. Silence before the first word and after the
last is trimmed, and silent recordings are dropped, since Whisper tends to invent text ("Thanks for
watching!") for silence. Phrases under four words skip cleanup. The very first transcription after
installing is slow while macOS compiles Whisper's GPU code once.

**Free memory when idle** (Settings → Speech): the model is let go after 15 minutes without
dictation, or 5, 30 or never, and loads again the moment you press the hotkey, while you talk.

**Use the Neural Engine** (Settings → Speech) downloads the model's Core ML encoder (40 MB to
1.2 GB). whisper.cpp then runs the encoder on the Neural Engine and the rest on the GPU: it mostly
frees the GPU and saves battery; speed is similar. macOS prepares the encoder the first time it
loads, which can take a few minutes for the large model. Turn it off to delete the encoder. A
Homebrew whisper.cpp is built without Core ML, so the option only appears when Murmur uses its own.

**Microphone** (Settings → Speech) picks which mic to use, which helps in clamshell mode with a
webcam or display mic. A silent recording names the mic it listened to, and quiet mics are boosted
(up to +26 dB).

## Local models (no API keys)

Murmur looks for [Ollama](https://ollama.com) (port 11434) and [LM Studio](https://lmstudio.ai)'s
local server (port 1234) at launch and whenever you open the panel. **Settings → Writing** shows what
it found and which model cleans up, composes and writes meeting summaries; **Look for Ollama or LM
Studio Again** checks now.

Cleanup runs on every dictation, so it only picks a **small general model** (about 8B parameters or
less, not a code model), smallest first: Qwen 3, Qwen 2.5, Llama 3.2, Llama 3.1, Gemma, Mistral,
Phi. If you only have big or code models (say `qwen3-coder:30b`), cleanup stays off and dictation
stays fast. Meeting summaries run once per meeting, so they use the most capable model you have.

With no API keys, `"provider": "auto"` already uses the local model for cleanup, Compose and meeting
summaries. To use it even when you have keys, set `"provider": "local"` under `cleanup` and
`compose`, and `"summaryProvider": "local"` under `meeting`. For LM Studio, start its server:
Developer tab → **Start Server**, with a model loaded.

**Keeping the model loaded.** Ollama unloads a model after 5 idle minutes, and the next dictation
then waits a few seconds while it loads again. When cleanup runs on Ollama, **Settings → Writing →
Keep <model> loaded** offers 5 minutes, 30 minutes (Murmur's default), 1 hour, 4 hours or always.
Murmur also loads the model at launch. A 4B model takes about 3 GB of memory while it stays loaded.

Rough guide on Apple Silicon: a 3–4B model (`ollama pull qwen3:4b`) cleans up a dictation in about
a second; a 14B or larger model writes noticeably better meeting summaries.

```sh
brew install ollama && brew services start ollama
ollama pull qwen3:4b     # cleanup
ollama pull qwen3:8b     # Compose and summaries (with 32 GB or more: qwen3:30b)
```

## API keys

Choose **Settings → About → Open API Keys**. It creates `~/.config/murmur/.env`, readable only by
you; fill in what you have, then click **Reload Settings** next to it.

```sh
GROQ_API_KEY=gsk_...         # fast Whisper transcription, cleanup, Compose, Edit, summaries
OPENAI_API_KEY=sk-...        # the same, with OpenAI
ANTHROPIC_API_KEY=sk-ant-... # cleanup, Compose, Edit and summaries (not transcription)
```

[.env.example](../.env.example) has the full list. If cleanup fails or no model is available, the
raw transcript is typed, so nothing is lost.

## Updates

Murmur checks GitHub for a new release shortly after launch and every six hours, downloads it in
the background and verifies it. The panel then shows **Murmur vX is ready** with a **Restart**
button. **Settings → About** has **Check for Updates**, the list of what's new, and **Updates:
Release or Beta** (Beta gets new versions first). Builds not signed with a Developer ID, such as your
own, get a link to the release page instead.

## Troubleshooting

- **Murmur still asks for a permission that System Settings shows as on.** The switch belongs to an
  older build of Murmur. Open **Settings → About → Setup…**, click **Reset Murmur's Permissions and
  Ask Again**, and allow them. Building from source? See "Keep permissions across rebuilds" in
  [CONTRIBUTING.md](../CONTRIBUTING.md).
- **Nothing happens when I hold fn.** Check Input Monitoring, then quit and reopen Murmur. Check that
  the 🌐 key is set to "Do Nothing". Try another hotkey in Settings → General to rule out fn.
- **The pill shows but no text appears.** Grant Accessibility and restart Murmur. The transcript is
  also on the clipboard; press ⌘V yourself.
- **"whisper-cli not found".** A build without the bundled whisper.cpp: build it in with
  `scripts/build-whisper.sh`, `brew install whisper-cpp`, or set `transcription.whisperCpp.binary`.
- **"Whisper model not found".** Pick a model in Settings → Speech, or run
  `scripts/download-model.sh`.
- **Nothing is typed into a password field.** By design: the words stay on the clipboard.
- **Meeting notes only have "Me".** Grant Screen & System Audio Recording (on macOS 14.2 and later,
  the System Audio Recording Only list), then quit and reopen Murmur. The notes say at the top when
  the call's audio or your mic stayed silent for the whole meeting.
- **"No summary: no language model was found".** Start Ollama (`ollama serve`) or LM Studio's
  server, or add an API key. Settings → Writing → **Meeting summaries** shows what will be used.
- **whisper-server problems.** Its log is `~/.config/murmur/whisper-server.log`. Set
  `whisperCpp.keepModelLoaded` to `false` to run `whisper-cli` for each dictation instead.
- **Reporting a bug.** Settings → About → **Copy Diagnostics** copies your settings, status and
  recent errors, never anything you dictated or your API keys. It does name your microphone.
