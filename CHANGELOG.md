# Changelog

What changed in each Murmur release. Betas of a version carry its list as it grows. Older releases
are on the [releases page](../../releases).

## 0.3.5

- **Quicker after you let go.** Every request to the speech model used to run it twice over the
  audio, once just to work out a language that was already set. Now it runs once, which saves
  0.1 to 1 second on every dictation and every meeting piece. The model also starts up faster.
- **Cleaner text.** No more stray spaces inside words or before full stops ("Kub ernetes", "the
  store ."). "Thank you." and similar words that the model invents from silence or a fan are
  dropped, and so are repeated loops. A real "thank you" stays. Long dictations break at your real
  pauses rather than mid-sentence. Trimming silence works in noisy rooms too. Quiet recordings are
  no longer turned up before transcribing: measured on real speech, that made the model invent
  words from background noise and didn't make it any more accurate.
- **Cleanup keeps your words.** Clean up now knows your vocabulary and corrections. If it drops one
  of them or changes too many words, Murmur types what you said instead and tells you why.
- **Meeting notes keep the thread.** Each piece of a meeting is transcribed knowing what that person
  said just before, so names and sentences carry across the cuts.
- **Keeps listening when the mic changes.** A dictation that loses its microphone (AirPods
  connecting, a USB mic unplugged) carries on with the current one. In a meeting, call audio is
  rebuilt when the device playing it goes away.
- **Nothing left running.** The meeting window stops animating once the meeting is over. A stray fn
  press no longer reloads the speech model for good. The permission retry backs off instead of
  running every 2 seconds. The menu bar icon only redraws when it changes. Sleep, screen lock and
  switching users drop a recording in progress. A failed meeting start lets go of the mic and call
  audio. Only one speech server ever runs, it restarts if it hangs, and each macOS user gets their
  own.
- **"Balanced" is the default on every Mac,** 8 GB ones included: it's much more accurate than
  "Fastest" for little extra time.

## 0.3.4

- **The battery drain is fixed at its real cause.** Murmur listens to the keyboard in two parts,
  and switches the second one (for keys pressed with the hotkey) off while it isn't needed. macOS
  answers that with a "switched off" notice, and Murmur answered the notice by switching it off
  again, endlessly: about 40% of a CPU core, plus work for the window server, all day. Murmur now
  only switches a listener when it actually needs to change, and turns one back on at most once a
  second, so even if macOS keeps switching it off (as Secure Keyboard Entry can), it can't spin.

## 0.3.3

- **Murmur uses next to no power again while you aren't dictating.** Since 0.3.0 the hidden pill
  kept its working animation running from launch until your first dictation, and the menu bar
  panel could do the same after closing while Murmur was busy: about 40% of a CPU core, all the
  time. Every looping animation (the working bars, the recording lights, the typing dots and the
  spinners) now stops whenever its window is off screen.

## 0.3.2

- **Time saved, at your typing speed.** Set how many words a minute you type in Settings → General,
  and the time saved in Settings, the menu bar panel and the widget is measured against your own
  speed instead of a fixed 40.

## 0.3.1

- **Safer updates.** Murmur installs an update only if it is signed through Apple's Developer ID
  chain by the same developer and carries the release's own version, and cleans up after itself.
  Speech models and Neural Engine encoders are checked against published SHA-256 hashes before
  they are used.
- **Quick presses keep every word.** Pressing the hotkey again right after letting go no longer
  cuts the end off the first dictation.
- **Meeting notes are never lost quietly.** If the notes can't be saved, Murmur says so, and it
  warns when the call's audio has stopped arriving.
- **Settings changes don't interrupt you.** Changing feedback, meeting or update settings no
  longer cancels a dictation that is still being transcribed.
- **Remove Murmur only removes Murmur.** With a custom settings folder it deletes Murmur's own
  files and nothing else, and it also clears the widget's data. The API keys file is kept
  readable only by you.
- **Small fixes.** The live transcript keeps up while its window is minimized, a call banner you
  hovered closes on its own, the Launch at Login switch updates at once, Return and Space work on
  the panel's buttons from the keyboard, and Paste Last Again explains when the cursor is in a
  password field.
- **Easier to read.** The Compose styles, the pill's mode tag and the widget meet WCAG AA contrast,
  more of the pill follows Text Size, and every animation respects Reduce Motion. The Library calls
  Compose's pieces "Writing", like Settings does.

## 0.3.0

- **A new menu bar panel.** Click Murmur's bars for a panel like Control Center: Murmur's state,
  switches for Dictation and Meeting Notes (with the meeting's live clock), today's words and your
  week, the keys for each mode, recent dictations to copy again, and Library, Snippets, Words,
  Settings and Quit along the bottom. It opens instantly and never takes you out of the app you are
  typing in. Right-click for a short classic menu.
- **A cleaner offer to take notes.** When a call starts, a banner slides in at the top right with
  the call app's own icon; it stays while your pointer is on it. The offer to stop when a call ends
  looks the same.
- **The meeting window shows what matters.** A big live clock, a pin to keep it on top beside the
  call, and any problem with the recording (like call audio stopping) right in the window.
- **Murmur's colors everywhere.** The violet and blue of its icon now run through the pill,
  Compose, Settings, Setup and the widget, instead of the system purple.
- **Change the paste-last and meeting shortcuts in Settings.** Click Change… and press the keys, or
  Turn Off. No more editing the settings file.
- **Accurate to the second.** The meeting clock in the menu bar ticks every second instead of
  jumping by two, and How to Use shows your actual shortcuts and modes.
- **Lighter drawing.** The pill's waveform and the working animation are each drawn in one pass,
  and Compose has style chips, a caret while it writes, and shortcuts for every button.
- **Easier to read, in light and dark.** Every color used for text now meets the WCAG AA contrast
  standard: the blue on buttons, warnings in orange, errors in red, and the gray of details (the
  system's own gray falls short in light mode). Small print is a point larger.
- **Works from the keyboard.** The panel's tiles and rows, the Compose styles and the banner's
  close button show a focus ring when you move to them with Tab (with Keyboard navigation on in
  System Settings), and everything you can click lights up under the pointer.
- **Says when there is nothing yet, or when it is busy.** Empty Recent, Vocabulary and Corrections
  lists explain themselves; Check for Updates shows Checking…; a meeting that is starting or
  writing its summary shows a spinner in the panel; problems show with an icon in their color.
- **Text size.** Settings → General → Text Size makes everything in Murmur larger (Large or
  Larger): its windows, the menu bar panel, the pill and the call banner, at once.
- **Arrow keys in the menu bar panel.** ↑ ↓ ← → move through it like a menu and Return or Space
  presses the highlighted item, without turning on Keyboard navigation.
- **Stronger with Increase Contrast.** With Increase Contrast on (System Settings → Accessibility
  → Display), every text color, outline, fill and focus ring gets stronger.
- **The pill and the widget read clearly on any wallpaper.** Their secondary text no longer uses
  the system gray, which can fall to 3:1.
- **A big Library opens at once.** It reads your files in the background and shows Loading… instead
  of an empty list meanwhile.
- **Polished from a review of every screen.** The pill is the same dark capsule on every macOS,
  and its waveform shows on macOS 26 too. The stop-notes banner's buttons no longer cut off, the
  panel's footer stays in reach on short screens, and its two tiles match. Settings pages share one
  header, Snippets has labeled columns, About groups updates. Setup keeps the model choice in its
  step and shows commands as code. The Library titles emails by their subject, and Live
  Transcript's pin is easier to see.
- **Fits any size.** The panel scrolls on a short screen, Compose's styles scroll sideways in a
  narrow window, and Settings' numbers stack when the window is small. VoiceOver announces the
  call banner, which never takes focus.

## 0.2.8

- **Much lighter on battery in the background.** Murmur no longer wakes up every second while you
  are not dictating, and typing in other apps no longer wakes it at all: it watches only the fn
  key until you start dictating. During a call it stops checking every 2 seconds once it has
  offered to take notes, and while it records the meeting itself.
- **Tip:** for dictation itself, Apple's engine (Settings → Speech, macOS 26) or **Use the Neural
  Engine** with Whisper use far less power than Whisper on the GPU.

## 0.2.7

- **Settings opens properly again.** In 0.2.5 and 0.2.6 the Settings window could come up blank; it is back
  to a sidebar that always draws, still searchable and resizable.
- **A nicer menu.** The menu bar menu opens with a card showing Murmur's state, today's words and
  time saved, and key caps for what each key combination does, and every item has an icon.
- **Quicker meetings.** Meeting Notes start and stop the mic and the call's audio together, and
  no longer wait to look for Ollama or LM Studio before recording. With Groq, OpenAI or Apple's
  engine, your words and the call's are transcribed side by side, and a long meeting's summary is
  written several parts at a time by a hosted model.

## 0.2.6

- The same app as 0.2.5: it was tagged from the wrong commit. Its changes are in 0.2.7.

## 0.2.5

- **Apple's speech recognition.** On macOS 26, Settings → Speech → Speech recognition → Apple uses
  the engine built into macOS: nothing to download, no memory used while idle, and long dictations
  show their words in the pill as you talk. Whisper stays the default.
- **Fix a Word.** Tell Murmur to always write something it keeps getting wrong the way it should be,
  like "cloud code" → "Claude Code". Recent → Fix a Word…, or Settings → Speech → Corrections.
- **Language.** Settings → Speech picks English, auto-detect, or another language.
- **Never types into password fields.** The words stay on the clipboard instead, hidden from
  clipboard managers and kept out of Recent.
- **A desktop widget.** Add Murmur to your desktop or Notification Center: today's words and the
  time they saved, your week as bars, and your last meeting's highlights, with Start Notes and
  Stop & Summarize buttons.
- **A new pill.** Liquid Glass on macOS 26 (frosted glass before that), a live waveform of your
  voice, smooth resizing as words come in, and a check mark with the word count when your text goes in.
- **Settings, redesigned.** A searchable sidebar with colored icons, a header on every page, and a
  window you can resize.
- **Library and meetings, redesigned.** Lists grouped by day with previews, meeting notes with real
  headings, bullets and check boxes, and transcripts as chat bubbles: yours on the right, everyone
  else's on the left, in the Live Transcript too.

## 0.2.4

- **One place for settings.** The menu's More submenu is gone: pill position, launch at login,
  Setup, How to Use, the settings and API key files, updates and Copy Diagnostics are all in
  Settings…, which also lists anything that needs fixing.

## 0.2.3

- **Meeting Notes hear FaceTime.** The call's audio now comes straight from macOS, so FaceTime and
  iPhone calls taken on your Mac are in the notes, and your mic keeps recording when the call app
  takes it over. macOS asks once to let Murmur record system audio.
- **No more made-up "Thank you."** Quiet stretches no longer turn into filler, and the notes say
  when your mic or the call stayed silent instead of summarising nothing.
- **Meeting Notes shortcut.** ⌃⌥M starts and stops Meeting Notes from anywhere
  (`meeting.shortcut` in the settings file).
- **Copy Summary.** One click copies a meeting's summary and action items, ready to paste into a
  message or an email. In the Library and the live transcript.
- **What's new, before you update.** The menu lists what a new version brings next to Restart to
  Update.
- **Updates: Release or Beta.** Settings → About picks tested releases, or new versions first.
- **Free memory when idle.** Settings → Speech picks how long the speech model stays loaded after
  you stop dictating (15 minutes by default).
- **A clearer Settings window.** A sidebar names every page instead of icons in the title bar.
- **Try it in setup.** Setup ends with a box to dictate into, and says what went wrong if nothing
  appears.
- **Recent errors in Copy Diagnostics.** The last 20 error messages, never anything you dictated,
  for bug reports.
- **Remove Murmur…** Settings → About takes Murmur and everything it stored off your Mac. Your
  Library and meeting notes stay.
- **VoiceOver.** The pill announces Listening and Transcribing, and icon-only buttons are labelled.
