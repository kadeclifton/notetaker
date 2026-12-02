# Releasing

Pushing a version tag builds Murmur on GitHub's macOS runners and publishes it as a release
(`.github/workflows/release.yml`).

## A release

1. Add a section for the version to [CHANGELOG.md](../CHANGELOG.md), newest first, with one bullet
   per change that starts with a short bold lead:

   ```markdown
   ## 0.3.1

   - **Copy Summary in the panel.** One click copies the meeting's summary and action items.
   ```

   The release notes are that section followed by [INSTALL.md](INSTALL.md), and the app shows the
   bold leads as **What's New** before it updates. `python3 scripts/release-notes.py v0.3.1` prints
   the notes. The workflow refuses a release tag whose version has no section.
2. Tag and push:

   ```sh
   git tag v0.3.1
   git push origin v0.3.1
   ```

**Betas.** A tag with a suffix, like `v0.3.1-beta.1`, is published as a pre-release. Only Macs with
**Settings → About → Updates** set to **Beta** are offered it; the download link and everyone else
stay on the last release. A beta uses its version's changelog section if there is one. Test it, then
tag `v0.3.1` for everyone.

## What a release contains

- `Murmur-vX.dmg`: a disk image that opens as a window with the app and an Applications folder to
  drag it onto, for first installs.
- `Murmur-vX.zip`: the app, which the in-app updater installs from.
- `SHA256SUMS`: the checksums of both.

Both are Apple Silicon, macOS 14 or later, with whisper.cpp inside. The workflow:

1. checks the changelog and runs the unit tests;
2. builds whisper.cpp from the commit pinned in `scripts/build-whisper.sh`, and installs create-dmg;
3. only then imports the Developer ID certificate, so no third-party code runs with a signing key
   within reach;
4. builds and signs the app with the hardened runtime, notarizes and staples it, and checks the
   signature, entitlements, app group, version and Gatekeeper's verdict;
5. makes, signs, notarizes and staples the disk image, writes the checksums, and publishes.

The signing identity and Team ID are masked in the run's log.

## Signing and notarization

With an Apple Developer account, releases are signed with your Developer ID and notarized, so they
open without warnings and keep their permissions across updates. Set up once:

1. Xcode → Settings → Accounts → your Apple ID → **Manage Certificates** → **+** → **Developer ID
   Application**.
2. Keychain Access → My Certificates → right-click it → **Export** as `.p12` with a password. Keep
   the file outside the repository (`.gitignore` ignores `*.p12` in case).
3. appleid.apple.com → Sign-In and Security → **App-Specific Passwords** → create one.
4. In the repository's Settings → Secrets and variables → Actions, add these secrets:

   | Secret | Value |
   | --- | --- |
   | `DEVELOPER_ID_P12` | The `.p12`, base64: `base64 -i cert.p12 \| pbcopy` |
   | `DEVELOPER_ID_P12_PASSWORD` | Its password |
   | `APPLE_ID` | Your developer account's Apple ID |
   | `APPLE_APP_PASSWORD` | The app-specific password |
   | `APPLE_TEAM_ID` | Your 10-character Team ID (developer.apple.com → Membership) |

Without the secrets, releases are ad-hoc signed: they work, but people need the `xattr` step in
[INSTALL.md](INSTALL.md), the updater only links to new releases, and the widget shows no numbers.
`scripts/build-app.sh` also signs with a Developer ID certificate when one is in your keychain, so
local builds match releases; `scripts/notarize.sh` and `scripts/make-dmg.sh` work locally too.

## The bundle ID

macOS keys permissions, settings and the widget's app group to the bundle ID, and the updater only
installs a download with the same one. `scripts/build-app.sh` derives it from the repository's
owner: `com.github.<owner>.murmur`. If the repository might change owners, pin it: add a repository
**variable** (not a secret) `MURMUR_BUNDLE_ID` with the current value, and the release workflow
passes it to the build. Changing the bundle ID of a released app strands every installed copy on
its old version.

## Updating whisper.cpp

`scripts/build-whisper.sh` pins a whisper.cpp tag and its commit. To move to a new version, change
both values there (the script's header says how to look the commit up), check
[THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md) against the new version's licenses, and let CI
build and test it. Dependabot doesn't track whisper.cpp, Homebrew's create-dmg or the Swift
container image, so check those by hand now and then.

## Images

The app icon, the disk image's background and the repository's social preview are drawn by scripts,
from the same bar heights the app uses (`Sources/MurmurCore/Brand.swift`):

```sh
pip install -r scripts/requirements.txt
python3 scripts/make-icon.py              # Resources/AppIcon.icns, AppIcon.png and AppIcon.icon
python3 scripts/make-dmg-background.py    # Resources/dmg-background.png and @2x
python3 scripts/make-social-preview.py    # Resources/social-preview.png
```

GitHub doesn't read the social preview from the repository: upload `Resources/social-preview.png`
in the repository's Settings → General → Social preview.

`scripts/update-screenshots.sh` refreshes the screenshots in `docs/images` from the app's own
screenshot tests, in your Mac's current appearance.
