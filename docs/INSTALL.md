# Installing Murmur

Hold a key, talk, let go: your words appear wherever you're typing. Everything runs on your Mac.

**You need:** a Mac with Apple Silicon (M1 or newer) on macOS 14 Sonoma or later. About 5 minutes the
first time, mostly waiting on the speech model download. Nothing else to install: the speech
recognizer (whisper.cpp) comes inside Murmur, so there's no Homebrew or Terminal step.

## 1. Install Murmur

1. Download **Murmur-….dmg** from the release page (under **Assets**) and double-click it.
2. A window opens: drag the **Murmur** icon onto the **Applications** folder next to it.
3. Close the window, and eject the "Murmur" disk in Finder's sidebar (or drag it to the Trash).
4. Open Murmur from Applications (or ⌘Space, "Murmur"). macOS may ask once whether to open an app
   downloaded from the internet; click **Open**.

   Only if macOS says it "can't be opened" or "is damaged" (a release that isn't notarized): run
   this in Terminal, then open it again.

   ```sh
   xattr -dr com.apple.quarantine /Applications/Murmur.app
   ```

5. Murmur's wave appears in the menu bar (there is no Dock icon), and a setup window opens.

## 2. Finish setup

The setup window walks you through the rest, with a button for each step:

- **Download a speech model.** "Balanced" is right for most Macs, 8 GB ones included. "Fastest"
  is a little quicker for short messages and makes more mistakes. "Most accurate" is best with
  names, jargon and other languages, and slower on an Air.
- **Allow the microphone.**
- **Allow Accessibility**, so Murmur can paste into other apps.
- **Allow Input Monitoring**, so Murmur can see the fn key. Then click **Restart Murmur**.
- **Try it**: click in the box, hold fn and say something. When your words appear, you're set; if
  not, the window says what went wrong.

Also set System Settings → Keyboard → **Press 🌐 key to: Do Nothing**, so macOS doesn't react to fn too.

## Using it

- **Hold fn**, talk, let go: exactly what you said is typed where your cursor is.
- **Hold fn⌃** (fn + control) to clean it up: no "um"s, proper punctuation.
- **Hold fn⌃⌥** (fn + control + option) to **Compose**: ramble it out, and a panel writes it up as a
  message, email, bullets and so on. Say "as bullet points" or "make it an email" to steer it, or
  pick a style in the panel. Press Return to insert it.
- **Select text and hold fn⇧** (fn + shift), then say what to change: "make this shorter", "more
  friendly", "translate to Spanish". The selection is replaced.
- **Double-tap fn** for hands-free; tap fn again to finish. **Esc** cancels.
- Say **"new line"** or **"new paragraph"** to break lines, and **"scratch that"** on its own to undo
  the last dictation.
- **⌃⌥V** types your last dictation again, anywhere. **⌃⌥M** starts Meeting Notes; press it again to
  stop and write the summary.
- **Click Murmur's bars** in the menu bar for its panel: dictation on or off, the **Meeting** tile,
  today's words, your recent dictations to copy again, and the Library, Snippets, Words and
  Settings. The arrow keys move through it and Return presses the highlighted item.
- **Meeting Notes** records a call and writes notes. It asks for Screen & System Audio Recording
  the first time, to hear the other people. When a call starts in Zoom, Teams, FaceTime, Slack or a
  browser, Murmur offers to take notes; it never starts on its own. Every meeting and everything
  Compose writes is in the **Library** (⌘L in the panel).
- **The widget**: right-click your desktop → **Edit Widgets…**, search for Murmur, and drag it out.
- **Settings…** (⌘, in the panel) has the hotkey, microphone, speech model and language, the
  Neural Engine, vocabulary and corrections, snippets, meeting options, and **Text Size** (General)
  to make everything in Murmur larger. Type in the search field at the top of its sidebar to find a
  setting.
- **Settings… → About → How to Use Murmur** shows all the keys on one page, and **Copy Diagnostics**
  copies what a bug report needs, never anything you dictated or your API keys.
- **Remove Murmur…** (Settings… → About) takes Murmur and everything it stored off your Mac. Your
  Library and meeting notes stay.

## Updating

When a new version is out, Murmur downloads it in the background and checks it comes from the same
developer. Then the menu bar panel shows **Murmur vX is ready** with a **Restart** button, and the
line under it says what's new: click Restart and Murmur installs it and restarts. Settings, models,
the Library and permissions carry over. **Settings… → About → Check for Updates** looks right away,
and **Updates: Release or Beta** (same place) gets new versions before everyone else. (You can also
download the new zip yourself and replace Murmur in Applications.)

If Murmur stops reacting to fn after an update, macOS is holding on to the old permission: open
**Settings… → About → Setup…**, click **Reset Murmur's Permissions and Ask Again**, and allow them.

## Optional: cleanup (fn⌃), Compose (fn⌃⌥) and Edit (fn⇧)

These need a language model. Plain fn works without any of this. On a Mac with 16 GB or more:

```sh
brew install ollama
brew services start ollama
ollama pull qwen3:4b     # cleanup
ollama pull qwen3:8b     # Compose and Edit (with 32 GB or more: qwen3:30b)
```

Murmur finds them automatically; the setup window and Settings… → Writing suggest the right Compose
model for your Mac. On an 8 GB Mac, pull only `qwen3:4b`; Compose will use it too, just a bit less
polished. An API key for Groq, OpenAI or Anthropic works instead (Settings… → About → Open API Keys).
