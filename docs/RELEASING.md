# Releasing

What only a person can do: the rest is `.github/workflows/release.yml` and the checks.

## Publish a version

`git tag v0.3.1 && git push origin v0.3.1`. A tag with a suffix, like `v0.3.1-beta.1`, is
published as a pre-release for Macs on the Beta update channel.

## Set up signing once

With an Apple Developer account, releases are signed with your Developer ID and notarized:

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

Without them, releases are ad-hoc signed: people need the `xattr` step in
[INSTALL.md](INSTALL.md), the updater only links to new releases, and the widget shows no numbers.

## Before the repository changes owners

The bundle ID is derived from the owner, and changing it strands every installed copy on its old
version. Add a repository **variable** (not a secret) `MURMUR_BUNDLE_ID` with the current value
first.

## The social preview

GitHub doesn't read it from the repository: upload `Resources/social-preview.png` in Settings →
General → Social preview.
