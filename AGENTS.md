# Notes for coding agents

Only what the checks can't catch. The rest is enforced by `swift test` (Linux and macOS),
`python3 scripts/check-repo.py`, `python3 scripts/check-links.py`, and CI's macOS build, screenshot
run and idle-CPU probe.

- Logic that doesn't need a screen goes in `Sources/MurmurCore`, with unit tests. The app,
  `Sources/Murmur`, compiles only on macOS: without a Mac, CI is the compiler, so check each API's
  signature, macOS 14 availability and actor isolation by reading before you push.
- Nothing runs while Murmur is idle: no polling, no repeating timer, no retry without backoff, no
  callback that can trigger itself again. Timers and animations run only while something is on
  screen or recording. CI can't see the hotkey's event taps, so this is on you there.
- A new window or visible state gets a case in `Sources/Murmur/Snapshots.swift`.
- A change people will notice gets a bullet in CHANGELOG.md under the next version. If it changes
  what people see or do, update docs/USAGE.md or docs/INSTALL.md.
- Comments say what the code does and why, in plain sentences.
