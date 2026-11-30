# Verification of the screenshot-review fixes

Source: CI run `46537295470` for commit `6bd176e` (PR #30), artifacts `screenshots-macos-26` and
`screenshots-macos-15`. Each finding in `screenshots-review.md` was checked against the PNGs on both
OS versions. "26" and "15" are the macOS versions. The snapshot caveats from that review still apply:
inactive windows, gray prominent buttons, and always-on scroll bars.

**Summary:** 21 FIXED, 5 PARTLY, 2 NOT FIXED. The new **Larger** text size breaks the menu panel
(see New #1).

## High findings

| Finding | Verdict | What the screenshots show |
|---|---|---|
| Pill on 26: light glass, no waveform or working mark | **FIXED** | All 9 pills on 26 are now dark capsules, the same as on 15. The waveform shows in listening, clean-up and both hands-free pills. The 13-bar mark shows in transcribing and status. The green ✓ and yellow ⚠︎ read well on dark. |
| call-offer-stop: truncated buttons | **FIXED** | "Keep Recording" and "Stop and Summarize" are both shown in full on 26 and 15. "Don't Ask Again" is now a link under the message. |
| menu-meeting: footer pushed out | **PARTLY** | The footer (Library · Snippets · Words · Settings · Quit) is pinned and visible on both. The content above it still overflows: there is a scroll bar, and the "Murmur v0.3.1 is ready / Restart" banner is cut in half at the divider. |
| menu-attention: FixBanner and tile subtitle | **FIXED** | The banner shows all 3 lines ("…→ Open API Keys."). The tile now reads "Meeting / Writing the summary…" on two lines. |
| pill-clean-up: "Clean…" tag | **FIXED** | "Clean Up" is shown in full on both. |

## Medium findings

| Finding | Verdict | What the screenshots show |
|---|---|---|
| Tile heights (menu-*) | **FIXED** | "Meeting" fits on one line. The Dictation and Meeting/Recording tiles have the same height and baselines in all 4 menus on both OS versions. |
| setup: model options outside card | **FIXED** | The radio group and "Download and Use" are inside the "Download a speech model" card. |
| setup: gray radio discs (26) | **NOT FIXED** | The unselected radios are still solid gray discs on 26. On 15 they are hollow. |
| setup: commands as double-spaced text | **FIXED** | `brew install whisper-cpp`, `ollama serve` and `ollama pull qwen3:4b` are set in monospace. |
| library-writing: date wraps | **FIXED** | "Nov 30 at 11:13 PM" is on one line, and the year is dropped. |
| library-writing: greeting as title | **PARTLY** | The title and list row now read "Launch moves to the 14th". The body still starts with "Subject: Launch moves to the 14th", which duplicates the title. |
| library-writing: blank preview line | **FIXED** | "Running 5 min late, start without me!" wraps to 2 lines with no empty preview line. |
| library-writing: bullets joined | **FIXED** | It reads "Draft the invite · Confirm catering by Monday". |
| library-meetings: metadata wraps | **FIXED** | "Started · Length · Transcribed by" is on its own full-width line under the title. |
| settings-snippets layout | **PARTLY** | It has the same header card as the other tabs, a "When you say / Murmur types" header row, centered remove buttons and Add Snippet under the rows. On 15 the phrase field is still gray while the editor is white (on 26 both are white). |
| Settings sidebar search focus | **FIXED** in Settings | There is no focus ring on any Settings page. The same problem now shows in Library (New #4). |
| "–" vs a reason for Clean-up (15) | **FIXED** | 15 shows "not ready (speech isn't set up yet)". The different text from 26 is a data difference. |
| settings-about | **PARTLY** | Check for Updates sits under the Updates picker in the same card. The Copy Diagnostics caption is underneath and has no orphan. "Remove Murmur…" is in its own card but is still accent-blue like every other button, not red or destructive. |
| Header card heights | **FIXED** | General, Writing, Snippets and About all have the same card height (~115pt) and icon position. |

## Low findings

| Finding | Verdict | Note |
|---|---|---|
| how-to wrap width | **PARTLY** | Fewer wraps ("still your words." fits now). The text still wraps with ~60pt to spare: "↵ / puts it in.", "Tap fn again / to finish", "write / the summary". The key column is still ~30pt wider than "Double-tap fn". |
| settings-general sparkline, "Mac only.", key chips | **FIXED** | The dots are replaced by numbers. The caption fits on one line. Key chips are neutral gray, not button-tinted. |
| TODAY dots when empty | **FIXED** | It shows "Nothing dictated yet" with no dots. |
| library-empty | **FIXED** | It shows "No pieces yet" in the list column. The shortcut is now written out ("with ^ and ⌥"). |
| pill-done / pill-error contrast (26) | **FIXED** | Fixed by the dark pill. |
| Recording dot pulse | **FIXED** | It is solid red in both listening pills. |
| live-transcript pin | **FIXED** | It is a blue glyph on 26 and a bordered icon button on 15. |
| "Compose" vs "Writing" naming | **NOT FIXED** | Library says "Compose" and "Search Compose", and Settings says "Writing". |
| Detail action icons | **FIXED**, mostly | All icons are neutral gray, so the trash icon is no longer blue. `.help` can't be checked from a screenshot. |

## New issues, most important first

1. **menu-ready-larger (26 + 15): the panel doesn't grow with Larger text.** The window is
   442×350, shorter than the 445pt Default panel. It cuts off mid-way through the HintsGrid (the
   "fn^⌥ compose" row shows only its top pixels), and RECENT is hidden behind a scroll bar.
   Fix: don't hard-code the panel height. Size `MenuPanelView` from its ideal height with
   `.fixedSize(horizontal: false, vertical: true)`, capped at `NSScreen.main.visibleFrame.height`.
   At Larger, drop `HintsGrid` (as in the meeting state) before the panel scrolls.
2. **menu-meeting: the update banner is cut by the pinned footer** (see above). Fix: put
   `UpdateBanner` outside the `ScrollView` too, directly above the footer divider. Or hide
   `HintsGrid` while recording, so the content fits without scrolling.
3. **settings-general-larger (26): button labels don't scale.** "Change…" and "Turn Off" stay at
   Default size while the rows, chips and captions grow, so they look undersized. On 15 they scale.
   Fix: the 26 button style probably sets a fixed `.font(.system(size:))` or `.controlSize(.small)`.
   Use the scaled text style (`.font(Theme.font(.callout))`, or whatever the size setting drives)
   and keep `.controlSize(.regular)`.
4. **library-meetings (26 + 15): the "Search meetings" field shows a blue focus ring and caret**,
   the same problem fixed in Settings. Fix: `@FocusState` with `.defaultFocus` on the list, or
   `.focusEffectDisabled()` and clear focus on segment change.
5. **settings-about (15): the whisper warning shows raw Markdown backticks**: "Install it with
   \`brew install whisper-cpp\`, or set transcription.whisperCpp.binary." Fix: build the `Text`
   from `AttributedString(markdown:)` (or `Text(LocalizedStringKey(msg))`), so the code span renders
   in monospace, matching Setup.
6. **settings-snippets (15): the phrase field and the editor backgrounds differ.** Fix: use the same
   `.textFieldStyle(.plain)` plus a shared background/stroke for both, instead of the system
   rounded style on one.
7. **menu-attention (26 + 15): a scroll bar shows although everything fits** (on 15 it shows as a
   white strip at the right edge). Fix: `.scrollBounceBehavior(.basedOnSize)` and
   `.scrollIndicators(.automatic)`, or size the panel to the content (#1).
8. **library-empty: "said." is an orphan on its own line.** Fix: `.frame(maxWidth: 320)` on the
   message, or shorten it ("…kept here, with what you said.").

Looked right and unchanged: compose, compose-narrow, live-transcript(-warning), all five widgets,
settings-speech, settings-meetings, and the check-* calibration images.

## Fixes for the new issues (on `claude/screenshot-review`, to be checked in the next CI run)

1. + 2. + 7. `MenuPanel.swift`: `open()` measured `fittingSize` before SwiftUI had applied the
   new state or text size, so the panel kept the previous size (which is why menu-meeting scrolled
   and Larger came out 350pt tall). It now calls `fitContent()` once the panel is up, and re-measures
   on the next run-loop turn. `ViewThatFits` tries full → without HintsGrid → scrolling, and
   `UpdateBanner` is pinned above the footer, outside the scroll view.
3. `Design.swift` `TextSizedButtonStyle` (a `PrimitiveButtonStyle` that wraps `Button(configuration)`
   with the theme font and control size), applied to every Settings `Form`.
4. `LibraryWindow.swift`: `makeFirstResponder(nil)` after showing, and again on the next turn if a
   text field has taken focus.
5. `InlineMessage` renders inline Markdown when the text has backticks, so the commands show as code.
6. Snippets phrase field: plain field in the same box as the editor. Library empty state: the
   message is capped at 300pt wide.
