# Security

## Reporting a problem

Please report security issues privately: on this repository's **Security** tab, choose **Report a
vulnerability**. Don't open a public issue for them. You'll get a reply within a few days, and a fix
is released through the in-app updater.

Only the latest release gets fixes.

## How Murmur protects you

- Releases are signed with a Developer ID and notarized by Apple. Each release lists the SHA-256
  checksums of its downloads.
- The updater installs only a download that comes from GitHub over https, carries the release's
  own version (newer than the one running), has the same bundle ID, is signed by the same developer
  (Team ID) through Apple's Developer ID chain, and passes `codesign --verify` and Gatekeeper
  (`spctl`).
- Speech models and Core ML encoders are downloaded from a fixed revision and checked against their
  SHA-256 before use.
- The whisper.cpp built into the app comes from a pinned commit, and is built before the release's
  signing key is on the build machine.
- API keys live in `~/.config/murmur/.env`, which Murmur keeps readable only by you, and are sent
  only to the provider they belong to.
- Plain `http://` is used only for servers on your Mac or local network (Ollama, LM Studio).
- There is no telemetry. See [PRIVACY.md](PRIVACY.md).

## Links that start a meeting

Murmur handles `murmur://` links, which is how the desktop widget's buttons work. Any app or web page
can open them, including `murmur://meeting/start`, which starts Meeting Notes. Web browsers usually
ask before a page opens another app; other apps on your Mac don't need to. When a meeting starts this way, the live transcript window
opens and macOS shows its recording indicator in the menu bar, so it can't record unnoticed; stop it
from that window, the menu bar panel or ⌃⌥M. The other links only open Murmur's windows or stop a
meeting.
