# Screenshot design review

Source: CI run `46533142277` for commit `d7b0210` (PR #30), artifacts `screenshots-macos-26` and
`screenshots-macos-15`. All 38 PNGs on each OS were opened. "26" and "15" mean the macOS version.
Ordered most important first. Data differences between the runners (e.g. whisper installed on 26
and not on 15) are not counted as problems.

Snapshot artifacts to ignore: the "Call" / "Widget" / "Compose" title bars come from the snapshot
host window. Most windows are captured inactive, so `.borderedProminent` buttons (Compose "Insert",
call banner "Take Notes") render gray. The always-visible scroll bars are probably the runner's
"show scroll bars: always" setting (no trackpad attached).

## High

### pill-listening, pill-clean-up, pill-hands-free-*, pill-transcribing, pill-status (26)
- **Problem:** on macOS 26 the pill is a light glass capsule, and the live waveform and the 13-bar
  "thinking" mark are invisible. The space is drawn, but the pixels are pure background (checked:
  RGB 250,250,250 across the bar area). "Listening" shows an empty gap before the timer, and
  "Transcribing" / "Writing the summary…" have a blank left inset. On 15 the same pill is dark and
  the bars show. So the pill's most important feedback (it hears you) is missing on 26, and the
  pill looks different on the two OS versions.
- **Fix:** in `Pill.swift`, `Waveform` and `ThinkingBars` fill the Canvas with `.foreground`, and
  under `.glassEffect` that resolves to nothing visible. Fill with an explicit shading instead,
  e.g. `context.fill(path, with: .color(Color(nsColor: .labelColor)))`, or use `.style(.primary)`
  for the shading. Also decide on one look: `PillSurface.frosted` forces
  `.environment(\.colorScheme, .dark)` on 15 only. Either apply the same environment on the 26
  branch (`.glassEffect(.regular.tint(.black.opacity(0.5)), in: Capsule())` plus dark scheme) or
  drop it on 15.

### call-offer-stop (26 + 15)
- **Problem:** both action buttons are truncated: "Keep Reco…" and "Stop and S…" (15: "Stop and…").
  This is the main decision in the banner, and the user can't read it.
- **Fix:** `CallOffer.swift` button row (~l.267–275): `.fixedSize()` on both buttons, and move
  "Don't Ask Again" off that row (to its own line below, or into the ✕ button's menu) so the two
  real choices get the width. Alternatively shorten the labels to "Keep Going" / "Stop & Summarize".

### menu-meeting (26 + 15)
- **Problem:** with the Live Transcript row and the update banner, the panel's content is taller
  than the panel. A scroll bar appears (the window widens 340 → 357 on 26), and the footer
  (Library · Snippets · Words · Settings · Quit) is pushed out of view. Quit and Settings are
  unreachable without scrolling, and the "Restart" banner sits at the cut edge.
- **Fix:** in `MenuPanelView`, keep `Divider()` + `MenuFooter` outside whatever scrolls (pin them
  at the bottom), and/or make room. For example, hide `HintsGrid` while a meeting is recording, or
  show `RecentList` with 2 rows when `state.update != .none`. Better still, let the panel grow to
  the screen's `visibleFrame` before scrolling.

### menu-attention (26 + 15)
- **Problem:** the orange FixBanner cuts the actual instruction: "Check it in Settings → About →
  Open A…". The truncated half is the part the user needs. The meeting tile subtitle also
  truncates ("Writing the s…").
- **Fix:** `FixBanner` (`MenuPanel.swift:150`) uses `.lineLimit(2)`. Use `.lineLimit(3)` with
  `.fixedSize(horizontal: false, vertical: true)`, or shorten the message at the source ("Groq
  didn't accept the API key. Open Settings → About."). For `MeetingTile` (l.253), allow 2 lines
  or use a shorter busy status ("Summarizing…").

### pill-clean-up (26 + 15)
- **Problem:** the mode tag reads "Clean…", so the pill truncates its own one-word badge while
  there is plenty of room.
- **Fix:** `ModeTag` (`Pill.swift:516`): add `.fixedSize()` and `.lineLimit(1)` to the `Text`, so
  the HStack compresses the spacer instead of the badge.

## Medium

### menu-ready, menu-meeting, menu-attention, menu-empty
- **Problem:** "Meeting Notes" wraps to two lines while "Dictation" fits on one. The two tiles end
  up different heights (left ≈50pt, right ≈66pt) with mismatched title baselines.
- **Fix:** `MeetingTile` (l.242/252): `.lineLimit(1).minimumScaleFactor(0.9)` on the title, or
  call it "Meeting". Give both tiles `.frame(maxHeight: .infinity)` inside the HStack with
  `.fixedSize(horizontal: false, vertical: true)` on the HStack, so they always match.

### setup (26 + 15)
- **Problem 1:** the three model radio options and "Download and Use" hang outside, below the
  highlighted "Download a speech model" card. The card looks finished and the options look
  orphaned.
- **Fix:** move the `Picker(.radioGroup)` and the button inside that step's card `VStack`, like
  "Install whisper.cpp" holds its buttons.
- **Problem 2 (26):** unselected radio buttons render as solid gray discs, so they read as
  disabled.
- **Fix:** probably the inactive-window look plus glass. Verify in a key window. If it persists,
  render the choices as rows with an `Image(systemName: selected ? "largecircle.fill.circle" : "circle")`.
- **Problem 3:** commands are set off only by double spaces ("runs  brew install whisper-cpp  (a
  minute…)", "run  ollama pull qwen3:4b  for cleanup"). They read as typos.
- **Fix:** render them as code, with `.font(.system(.callout, design: .monospaced))` on an
  `AttributedString` run, or as a small chip (`Theme.Radius.small`, `Color.primary.opacity(0.06)`).

### library-writing (26 + 15)
- **Problem 1:** the detail metadata date wraps to two lines: "Nov 30, 2026 at / 10:47 PM".
- **Fix:** `.lineLimit(1).fixedSize()` on each meta item, and a shorter format
  (`.dateTime.month(.abbreviated).day().hour().minute()`; drop the year when it is this year).
- **Problem 2:** the title is "Hi Sam," (the greeting), not the subject. The body starts with
  "Subject: Launch moves to the 14th", and the list preview repeats "Hi Sam, …".
- **Fix:** when the text starts with `Subject:`, use that line as the title and drop it from the
  preview and body.
- **Problem 3:** the "Running 5 min late, start without…" row has an empty line between the title
  and the tags (the preview duplicates the title and is blanked), so rows have uneven heights.
- **Fix:** when the preview equals the title, let the title take `.lineLimit(2)` and omit the
  preview `Text` entirely rather than rendering it empty.
- **Problem 4:** the bullets preview joins items with no separator: "Draft the invite Confirm
  catering by Monday". Join with " · ".

### library-meetings (26 + 15)
- **Problem:** "Started: today · Length: 25 min · Transcribed by: whisper.cpp" wraps at ~600pt,
  with the last value alone on line 2, although the detail pane is ~500pt wider. The metadata
  shares an HStack with the five toolbar icons.
- **Fix:** put the icons in an HStack with the title only, and give the metadata its own full-width
  row (`.frame(maxWidth: .infinity, alignment: .leading)`).

### settings-snippets (26 + 15)
- **Problem:** this page breaks the Settings pattern. The header card is shorter than on the other
  pages (icon and title ~10pt higher). The intro paragraph sits right under it with no section
  spacing. The rows are not in a card and have no column labels (what is "my email" vs
  "name@example.com"?). The minus buttons are tiny and top-aligned. On 26 each `TextEditor` shows an
  always-on scroll track that looks like a gray bar. On 15 the phrase field is white while the
  editor is gray. The middle of the page is empty, with Add/Save pinned far below.
- **Fix:** `SnippetsTab`: use the same page header view and section spacing as the other tabs. Wrap
  the rows in the same card container with a header row ("Say" / "Insert"), `.scrollContentBackground(.hidden)`
  plus a matching background on the `TextEditor`, `.scrollIndicators(.never)` for short snippets,
  and center the remove button vertically. Put "Add Snippet" directly under the last row, not at
  the bottom of the window.

### settings-* (26 + 15)
- **Problem:** after the first tab, the sidebar Search field holds keyboard focus (blue focus ring,
  caret) on every page. It looks like an active state the user didn't choose.
- **Fix:** `.focusable(false)` / `@FocusState` reset on tab change, or `.defaultFocus` on the list.

### settings-writing, setup (15)
- **Problem:** the Clean-up model shows "–" on 15 but "off (no API key or small local model)" on 26.
  The same state gets two different strings.
- **Fix:** use the same status string on both; never show a bare dash for a state that has a reason.

### settings-about (26 + 15)
- **Problem:** "Remove Murmur…" has the same tinted style as harmless buttons. "Copy Diagnostics"'
  side caption wraps to an orphan ("no / API keys."). "Check for Updates" is separated from the
  "Updates" channel picker by a divider, though they belong together.
- **Fix:** `Button("Remove Murmur…", role: .destructive)` with `.tint(.red)`. Put captions under
  buttons (VStack) instead of beside them. Put Check for Updates in the trailing slot of the
  Updates row.

### settings-* header cards
- **Problem:** the hero card height differs by page (About ≈130pt, General ≈115pt, Snippets ≈95pt),
  so the content below jumps when switching tabs.
- **Fix:** one fixed icon size (e.g. 40pt) and a fixed card height in the shared header view.

## Low

- **how-to:** descriptions wrap at ~270pt although the card has ~80pt more ("still / your words.",
  "goes / in instead."). The key column is wider than the widest chip. Use a `Grid` whose first
  column fits its content, and `.frame(maxWidth: .infinity, alignment: .leading)` on descriptions.
- **settings-general:** the 7-day dot sparkline is nearly invisible at 2–3pt. "Mac only." wraps as an
  orphan. On 26 the hotkey chip ("fn", "⌃⌥V") has the same tinted capsule as the Change…/Turn Off
  buttons, so it reads as a button. Give key chips a neutral `Color.primary.opacity(0.08)`
  background, like the menu's HintsGrid.
- **menu-attention, menu-empty:** with nothing dictated, the TODAY card still shows a row of 7
  dots that reads as a page indicator. Hide `WeekBars` when the week is all zero.
- **library-empty:** the empty-state shortcut is set as "fn^⌥" glyphs run together. Use the key
  chip view. The left list column is completely blank. Put a one-line "No pieces yet" there, or
  hide the search field while empty.
- **pill-done, pill-error (26):** a light-green check and a yellow ⚠︎ on white glass have weak
  contrast. They are fine on 15's dark pill. They will be fine again if the pill goes dark (see
  High #1); otherwise use `.orange` and `.green` with `.symbolRenderingMode(.multicolor)`.
- **pill-listening:** the red recording dot was captured at the dim end of its pulse (pale pink on
  26, brown on 15). Keep the pulse but don't fade below ~60% opacity.
- **live-transcript:** the pin button is a thin gray glyph next to a solid red Stop, easy to miss.
  Use `.secondary` at 13pt or a bordered icon button.
- **library-*:** the segment is called "Compose" and Settings calls the same thing "Writing", while
  the search says "Search writing". Pick one name.
- **library-writing / meetings:** the 4–5 detail action icons are unlabeled and all accent-blue,
  trash included. Make the trash icon `.secondary`, or red on hover, and make sure each has `.help`.

## Look right

- **live-transcript, live-transcript-warning:** clear header and bubbles, and a good warning banner.
  Consistent across OS.
- **menu-ready, menu-empty:** apart from the tile-height issue, the hierarchy, spacing and footer
  are good.
- **compose, compose-narrow:** a clean layout. The style chips fit at 480pt, and the actions are
  well grouped.
- **how-to:** apart from the wrap width, it is well structured, and "Got It" is clearly primary.
- **call-offer:** reads well. Only the stop variant has the truncation problem.
- **settings-general, -speech, -meetings:** consistent rows, captions and toggles. The 26/15 parity
  is good.
- **widget-small, widget-small-recording, widget-medium, widget-medium-recording,
  widget-not-ready:** strong hierarchy, and identical on both OS versions.
- **pill-hands-free-words, pill-message, pill-error (15), pill-done (15)** look right.
- **check-text, check-empty, check-blurred-sidebar:** the calibration images behave as intended.
