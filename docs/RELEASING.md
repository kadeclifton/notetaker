# Releasing

Pushing a version tag builds, signs, notarizes and publishes Murmur
(`.github/workflows/release.yml`).

## A release

1. Make sure [CHANGELOG.md](../CHANGELOG.md) has a section for the version. The release notes are
   that section followed by [INSTALL.md](INSTALL.md); `python3 scripts/release-notes.py v0.3.1`
   prints them.
2. Tag and push: `git tag v0.3.1 && git push origin v0.3.1`.

A tag with a suffix, like `v0.3.1-beta.1`, is published as a pre-release, offered only to Macs on
the Beta update channel. Test it, then tag `v0.3.1` for everyone.

## Signing and notarization

With an Apple Developer account, releases are signed with your Developer ID and notarized, so they
open without warnings and keep their permissions across updates. Set up once:

1. Xcode → Settings → Accounts → your Apple ID → **Manage Certificates** → **+** → **Developer ID
   Application**.
2. Keychain Access → My Certificates → right-click it → **Export** as `.p12` with a password. Keep
   the file outside the repository.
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

## The bundle ID

macOS keys permissions, settings and the widget's app group to the bundle ID, and the updater only
installs a download with the same one. It is derived from the repository's owner. If the
repository might change owners, add a repository **variable** (not a secret) `MURMUR_BUNDLE_ID`
with the current value first: changing the bundle ID of a released app strands every installed copy
on its old version.

## By hand, now and then

- Dependabot doesn't track whisper.cpp (pinned in `scripts/build-whisper.sh`, whose header says how
  to move it), Homebrew's create-dmg or the Swift container image. When whisper.cpp moves, check
  [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md) against its licenses.
- GitHub doesn't read the social preview from the repository: upload
  `Resources/social-preview.png` (from `scripts/make-social-preview.py`) in Settings → General.
