# Final check of the UI from CI screenshots

Source: CI run `46538786050` for commit `5a982ad`, artifacts `screenshots-macos-26` and
`screenshots-macos-15`. "26" and "15" are the macOS versions. The earlier snapshot caveats still apply
(inactive windows, gray or dark prominent buttons, always-on scroll bars). Commit `17fc7bc` on this
branch came after `5a982ad`, so it is **not** in these screenshots. It adds `TextSizedButtonStyle`
for item 2 below.

## Checks asked for

| Screen | 26 | 15 |
|---|---|---|
| menu-ready | OK: whole panel and footer visible, no scroll bar, tiles the same height | OK |
| menu-meeting | OK: the update banner is whole above the footer, no scroll bar | OK |
| menu-attention | OK: no scroll bar, the 3-line banner is whole, tiles the same height | OK, and the white strip is gone |
| menu-empty | OK | OK |
| menu-ready-larger | OK: the panel is 493pt tall, nothing is cut, the footer is visible | OK |
| settings-general-larger | **Not fixed.** The capsules are taller, but "Change…" and "Turn Off" are the same width (~56px) as at Default, so the label text didn't grow. | OK: the buttons grow with the text |
| how-to | **Partly.** See item 1 below. | Same as 26 |
| settings-snippets | OK: both fields are white, with matching shape | OK: the field and the editor now match |
| settings-about | OK: Remove Murmur… is red, in its own card | OK: the whisper warning shows `brew install whisper-cpp` in monospace with no backticks. Remove is below the fold, so it can't be checked here. |
| library-writing | **Partly.** The body still starts with "Subject: Launch moves to the 14th", which repeats the title. | Same |
| library-meetings | OK: no focus ring or caret in Search | OK |
| library-empty | OK: no orphan word; "No pieces yet" is in the list column | OK |
| setup | **Not fixed.** The unselected radios are still solid gray discs. | OK: hollow radios |

## What is still wrong, most important first

1. **how-to: the descriptions don't use the card width (26 + 15).** "Hands-free: … Tap fn again /
   to finish" wraps at about 320pt with about 60pt free, and so do "…("make it shorter"). / It's
   replaced." and "…end of a sentence, / drops that one.". Each card sizes its key column to its own
   widest key, which is right inside a card, but the descriptions start at 3 different x positions
   (≈105, 157 and 125px), so the page looks unaligned. The cause is the `Grid` in
   `HowToCard`: `.fixedSize(horizontal: false, vertical: true)` on the description makes Grid measure
   it at its ideal width and not give it the leftover width. Fix: give the description
   `.layoutPriority(1)` and add `.gridColumnAlignment(.leading)` on the key cell. Or drop `Grid` for
   `HStack(alignment: .firstTextBaseline)` rows with the key cell at `.frame(width: keyWidth,
   alignment: .leading)`. Get `keyWidth` with a `PreferenceKey` that takes the max over **all** cards,
   so the 3 cards share one column.
2. **settings-general-larger (26): the button labels stay at Default size.** This should be fixed by
   `TextSizedButtonStyle` in `17fc7bc`, which puts `.themeFont(.body)` on each button. Confirm in that
   commit's CI run that the width of "Change…" grows, not only its height. If the label still
   doesn't grow, put the font on the label (`Button { … } label: { Text("Change…").themeFont(.body) }`),
   because the macOS 26 grouped `Form` replaces the font that is set on the `Button`.
3. **setup (26): the unselected radio buttons are solid gray discs.** They read as disabled. Use
   `.pickerStyle(.radioGroup)` without a custom tint or background on the rows, and check that no
   `.background(Theme.fill…)` or `.controlSize` change reaches the `Picker`. Otherwise draw the circle
   yourself: `Image(systemName: selected ? "largecircle.fill.circle" : "circle")`.
4. **library-writing: the subject line repeats the title.** When the piece is an Email and the first
   line starts with `Subject:`, take it out of the body and use it only as the title (or show it
   once, as a secondary "Subject" line in the meta row).
5. **setup, Optional section: confusing copy (26 + 15).** "run `ollama pull qwen3:4b` for cleanup and
   `ollama pull qwen3:4b` for compose. On an 8 GB Mac, qwen3:4b alone." gives the same command twice,
   and the last sentence has no verb. Either use the two different models, or say: "Run
   `ollama pull qwen3:4b`; it does both." Also, `brew` / `install whisper-cpp` in step 1 breaks inside
   the code span. Keep it on one line with `\u{00A0}` between words, or put the command on its own
   line.
6. **menu-ready-larger (26 + 15): the hints and footer barely scale.** The key chips, "dictate" /
   "clean up" and the footer labels stay near Default size while everything else is larger, so the
   bottom of the panel looks small. Apply `.themeFont(...)` to `HintsGrid` and to the footer button
   labels and icons (`.imageScale` from the text size).
7. **library-meetings (26 + 15): the strikethrough covers the "Sam:" owner** on a done action item.
   Apply `.strikethrough()` only to the task text, not to the bold name.
8. **setup: "Open Settings File" sits alone at the bottom right** with no heading, so it looks like
   the window's main action. Move it into the Optional section, under its text, as a `.link` button.

Looked right on both: the other menu states, all of Snippets, the About layout, Library meetings and
the empty state, Setup cards, and the HowTo header and footer.
