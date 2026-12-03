# Configuration

Most of Murmur is set in its Settings window. Everything else is in a settings file you can edit.
[USAGE.md](USAGE.md) describes what each feature does.

## The settings file

`~/.config/murmur/config.json`, created with a comment above every key on first launch. Open it
from **Settings → About → Open Settings File**, edit it, then click **Reload Settings** next to it.

- It is JSON with comments: `//` comments and trailing commas are fine.
- Delete a key to get its default back. Keys you don't set use the defaults below.
- Changes you make in the Settings window are written into the same file, keeping your comments.
- `MURMUR_HOME` (an environment variable) moves the whole folder, models and API keys included.

## API keys

`~/.config/murmur/.env`, created readable only by you from **Settings → About → Open API Keys**.
[.env.example](../.env.example) lists every key. With no keys, transcription runs on your Mac and
cleanup, Compose and summaries use Ollama or LM Studio if one is running.

| Key | Used for |
| --- | --- |
| `GROQ_API_KEY` | Whisper transcription, and cleanup, Compose, Edit and summaries |
| `OPENAI_API_KEY` | The same, with OpenAI |
| `ANTHROPIC_API_KEY` | Cleanup, Compose, Edit and summaries |
| `CLEANUP_API_KEY` | A `"custom"` provider's server, if it wants a key |

## Keys

### Hotkey and modes

| Key | Default | What it does |
| --- | --- | --- |
| `hotkey` | `"fn"` | A modifier on its own (`"fn"`, `"rightOption"`, `"rightCommand"`, `"rightControl"`, `"rightShift"`, `"leftOption"`, …) or a shortcut (`"ctrl+option+space"`, `"cmd+shift+d"`, `"f13"`). |
| `modes.hotkey` | `"dictate"` | The hotkey alone: `"dictate"`, `"clean"` or `"compose"`. |
| `modes.withControl` | `"clean"` | The hotkey with ⌃. |
| `modes.withControlOption` | `"compose"` | The hotkey with ⌃⌥. |
| `modes.withShift` | `"edit"` | The hotkey with ⇧, on selected text. |
| `handsFree.maxMinutes` | `5` | Stop a recording after this many minutes (Compose has its own limit). |
| `handsFree.onTimeLimit` | `"transcribe"` | What happens at the limit: `"transcribe"` or `"discard"`. |
| `timing.tapMaxMs`, `timing.doubleTapWindowMs`, `timing.chordGuardMs` | `250`, `350`, `400` | What counts as a tap, a double-tap, and a shortcut rather than dictation. |

The modes apply to a modifier hotkey. A shortcut hotkey does what `modes.hotkey` says.

### Transcription

| Key | Default | What it does |
| --- | --- | --- |
| `transcription.engine` | `"auto"` | `"auto"` (Groq, then OpenAI if a key is set, else whisper.cpp), `"local"`, `"apple"` (macOS 26), `"groq"` or `"openai"`. |
| `transcription.language` | `"en"` | An ISO code like `"de"`, or `"auto"` to detect. |
| `transcription.vocabulary` | `[]` | Names and jargon passed to Whisper as a hint, e.g. `["Kubernetes"]`. |
| `transcription.corrections` | `[]` | Always write one thing as another, e.g. `[{"heard": "cloud code", "write": "Claude Code"}]`. Works with every engine. |
| `transcription.whisperCpp.model` | `"models/ggml-small.en.bin"` | The Whisper model; relative paths are inside the settings folder. |
| `transcription.whisperCpp.binary` | `""` | Empty: the whisper.cpp inside Murmur, else Homebrew's. |
| `transcription.whisperCpp.keepModelLoaded` | `true` | Keep a background `whisper-server` with the model loaded. `false` runs `whisper-cli` for each dictation (slower, less memory). |
| `transcription.whisperCpp.unloadAfterMinutes` | `15` | Free the model after this many idle minutes; `0` keeps it loaded. |
| `transcription.whisperCpp.threads`, `serverPort` | `0`, `47813` | CPU threads (`0`: automatic) and the local server's port. At the default, each macOS user gets their own port (47813 plus their user ID's last three digits), so two people signed in at once never share a server. |
| `transcription.groqModel`, `openaiModel` | `"whisper-large-v3-turbo"`, `"whisper-1"` | The hosted Whisper models. |
| `transcription.timeoutSeconds` | `60` | How long to wait for a transcription. |

### Cleanup, Compose and Edit

| Key | Default | What it does |
| --- | --- | --- |
| `cleanup.enabled` | `true` | `false` makes "clean" work like "dictate". |
| `cleanup.provider` | `"auto"` | `"auto"` (the first of Groq, OpenAI and Anthropic with a key, else Ollama or LM Studio), `"local"`, `"groq"`, `"openai"`, `"anthropic"` or `"custom"`. |
| `cleanup.model` | `""` | Empty: a small local model, or the provider's default. |
| `cleanup.baseURL` | `""` | For `"custom"`: any OpenAI-compatible server. Plain `http://` only works for servers on your Mac or local network. |
| `cleanup.timeoutSeconds` | `10` | After this, the raw transcript is typed. |
| `cleanup.extraInstructions` | `""` | Added to the prompt, e.g. `"Use British spelling."` |
| `compose.provider`, `compose.model` | `"auto"`, `""` | Same choices as cleanup. Empty model: the most capable local model that fits this Mac. Edit uses it too. |
| `compose.defaultStyle` | `"auto"` | `"auto"`, `"message"`, `"email"`, `"bullets"`, `"document"` or `"prompt"`. |
| `compose.maxMinutes`, `compose.timeoutSeconds` | `15`, `180` | The longest Compose recording, and how long to wait for the writing. |
| `compose.folder` | `"~/Documents/Murmur Library"` | Where Compose pieces are saved. |
| `compose.extraInstructions` | `""` | Added to the Compose prompt. |

### Typing, feedback and updates

| Key | Default | What it does |
| --- | --- | --- |
| `insertion.method` | `"paste"` | `"paste"` (clipboard and ⌘V) or `"type"` (keystrokes). |
| `insertion.restoreClipboard` | `false` | `true` puts your previous clipboard back after inserting. |
| `insertion.restoreDelayMs` | `500` | How long to wait before restoring it. |
| `insertion.pasteLastShortcut` | `"ctrl+option+v"` | Type your last dictation again from anywhere. `""` turns it off. |
| `feedback.sounds`, `feedback.pill` | `true`, `true` | The start and stop sounds, and the pill under the menu bar. |
| `updates.checkAutomatically` | `true` | Look for a new release at launch and every six hours. |
| `updates.betaUpdates` | `false` | Also offer pre-releases. |
| `updates.repository` | `""` | Where releases come from, `"owner/name"`. Empty: the repository this copy was built from. |

### Meeting Notes

| Key | Default | What it does |
| --- | --- | --- |
| `meeting.folder` | `"~/Documents/Murmur Meetings"` | Where meeting notes are saved. |
| `meeting.shortcut` | `"ctrl+option+m"` | Start or stop from anywhere. `""` turns it off. |
| `meeting.captureSystemAudio` | `true` | Also record the call's audio. `false`: your microphone only. |
| `meeting.summarize` | `true` | Write a summary when the meeting ends. |
| `meeting.summaryProvider`, `summaryModel` | `"auto"`, `""` | Same choices as `cleanup.provider`. Empty model: the most capable one you have. |
| `meeting.summaryTimeoutSeconds` | `600` | How long to wait for a summary. |
| `meeting.chunkSeconds`, `maxHours` | `30`, `4` | Transcribe in pieces of about this length; stop after this long. |
| `meeting.offerWhenCallStarts`, `offerToStopWhenCallEnds` | `true`, `true` | The banners that offer to start and stop. |

### Snippets

`snippets` is a list like `[{ "say": "my address", "insert": "1 Infinite Loop, Cupertino" }]`.
Settings → Snippets edits it for you.

## Fully offline

```jsonc
"transcription": { "engine": "local" },   // or "apple" on macOS 26
"cleanup": { "provider": "local" },       // Ollama or LM Studio; or "enabled": false
"compose": { "provider": "local" },
"meeting": { "summaryProvider": "local" }
```

With this, nothing you say leaves your Mac even when API keys are set. The only network requests
left are the update check (turn it off with `updates.checkAutomatically`) and model downloads you
start. See [PRIVACY.md](../PRIVACY.md).
