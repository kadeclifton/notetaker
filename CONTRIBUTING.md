# Contributing

Thanks for looking. Murmur has one maintainer, so small, focused pull requests are the easiest to
take. For anything bigger than a fix, open an issue first so we can agree on the shape. Security
problems go through [SECURITY.md](SECURITY.md), not an issue.

## Build and run

You need an Apple Silicon Mac with macOS 14 or later and Xcode 16 or later (Xcode 26 for Liquid
Glass, Apple's speech engine and the layered app icon).

```sh
swift build
swift test                      # the core's unit tests
scripts/build-app.sh            # build/Murmur.app
scripts/build-app.sh --install  # ...and install it in /Applications (or ~/Applications) and open it
```

`swift run Murmur` also works, unbundled: macOS then gives the permissions to your terminal app,
and there is no launch at login, widget or updater.

**Local speech recognition.** `brew install cmake && scripts/build-whisper.sh` builds whisper.cpp
with Core ML and Metal into `build/whisper`, and `build-app.sh` puts it inside the app. Without it,
Murmur uses Homebrew's (`brew install whisper-cpp`), without the Neural Engine option. The setup
window downloads a speech model, or run `scripts/download-model.sh`.

**The core on Linux.** `MurmurCore` has no UI and its tests run anywhere Swift does, which is how CI
runs them:

```sh
docker run --rm -v "$PWD":/src -w /src swift:6.1-noble swift test
```

**Logs** go to the unified log: `log stream --predicate 'process == "Murmur"'`.

## Keep permissions across rebuilds

macOS ties Accessibility, Input Monitoring and audio recording permissions to the app's code
signature. An ad-hoc build gets a new signature every time, so after a rebuild System Settings still
shows Murmur switched on but the switch no longer applies. Fix it once:

```sh
scripts/setup-signing.sh        # creates a "Murmur Dev" certificate; asks for your password once
scripts/build-app.sh --install  # now signed with it
```

Grant the permissions one last time; later rebuilds keep them. The certificate stays on your Mac, can
only sign code, and can be deleted in Keychain Access. If macOS asks whether `codesign` may use the
key during a build, choose **Always Allow**.

Without the certificate, `build-app.sh --install` clears Murmur's old permission entries each time
so macOS asks again cleanly. To do that by hand:

```sh
ID="$(plutil -extract CFBundleIdentifier raw /Applications/Murmur.app/Contents/Info.plist)"
for service in Accessibility ListenEvent ScreenCapture AudioCapture; do tccutil reset "$service" "$ID"; done
```

## Build settings

`scripts/build-app.sh` reads these from the environment. You rarely need any of them.

| Variable | Effect |
| --- | --- |
| `CODESIGN_IDENTITY` | The certificate to sign with, or `-` for ad-hoc. Default: a Developer ID if you have one, else "Murmur Dev", else ad-hoc. |
| `MURMUR_REPOSITORY` | The GitHub repository (`owner/name`) the app takes updates from and links to. Default: CI's repository, else this clone's `origin` remote. `""` builds an app with no updater. |
| `MURMUR_BUNDLE_ID` | The bundle ID. Default: `com.github.<owner>.murmur` from the repository, or `local.murmur` without one. |
| `MURMUR_VERSION`, `MURMUR_BUILD` | The version (a tag like `v0.3.1`) and build number. Default: the newest version tag in the clone. |
| `MURMUR_REQUIRE_WHISPER` | `1` fails the build when whisper.cpp hasn't been built. |

`scripts/build-whisper.sh` takes `WHISPER_CPP_VERSION` and `WHISPER_CPP_COMMIT`, and the app itself
reads `MURMUR_HOME` to move its settings folder.

## Screenshot tests

```sh
scripts/build-app.sh
build/Murmur.app/Contents/MacOS/Murmur --snapshots /tmp/shots
```

This opens every window and state with made-up data, starts nothing (no hotkey, microphone, models
or network), saves each as a PNG with a `report.md`, and exits with 1 if any of them drew nothing.
CI runs it on macOS 26 and macOS 15 for every pull request and keeps the images as the run's
artifacts. A new window or state belongs in `Sources/Murmur/Snapshots.swift`.
`scripts/update-screenshots.sh` copies the ones the docs show into `docs/images`.

## Where things go

[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) explains the pieces. In short: logic that doesn't need
a screen goes in `Sources/MurmurCore` with a unit test, and the macOS app around it in
`Sources/Murmur`. The publisher is never written into the source: links to the repository are
relative in the docs and come from `AppIdentity` in the app.

## Sending a change

- `swift test` passes, and for UI changes the screenshot tests do too.
- Comments say what the code does and why, in plain sentences.
- A change people will notice gets a bullet in [CHANGELOG.md](CHANGELOG.md) under the next version,
  starting with a short bold lead: the app shows those leads as What's New before it updates.
- If it changes what people see or do, update [docs/USAGE.md](docs/USAGE.md) or
  [docs/INSTALL.md](docs/INSTALL.md) to match.

CI also checks the links in every Markdown file (`python3 scripts/check-links.py`). Links to the
repository's own GitHub pages are relative, like `../../releases/latest` from the root.

By contributing you agree that your contribution is licensed under the [MIT License](LICENSE).
