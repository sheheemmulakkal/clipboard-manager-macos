# Clip

A quiet, local-only clipboard manager for macOS 14+: a bottom shelf of clips with quick notes beside it.

- **Shelf** (⇧⌘V), opened on the screen under the pointer: history (pinned first, then recent), pinned, snippets and pinboards as tabs, with filter chips (All, Text, Images, Links, Code, Files and your tags). Drag cards into any app.
- **Clip types**: text, links, emails, paths, shell commands, code, colours, keys/tokens (shown masked), images and screenshots (with size) and files, each with its own look and actions.
- **Organise**: give a clip a title, a tag and one of eight colours, and attach a searchable note (⌘E, or right-click). Copying something again moves it to the front and keeps all of that.
- **Quick notes**: notes and checklists beside your clips (⌘N in the shelf, ⌥⇧⌘N anywhere).
- **Search** across clips, titles, tags, notes and text inside copied images (on-device OCR).
- **Paste stack**: queue several copies and paste them in order (⌃⌘V).
- **Formatting**: rich text keeps its style when pasted; ⇧↵ pastes as plain text.
- **Privacy**: everything stays on this Mac, with no sync or upload. Data files are readable only by your account. Passwords from password managers, and copies that look like API keys, private keys or passwords, are shown hidden, held in memory only, forgotten after a minute and wiped from the clipboard. (Keys and tokens can be saved to history in Settings → Privacy.) Password managers (1Password, Bitwarden, KeePassXC, Passwords, Keychain Access, Enpass) are ignored by default; add any app.
- **Limits**: skip text over 1 MB and images over 8K (both adjustable); keep N clips or N days; pinned clips are never removed.
- **Clear history** can be undone for a few seconds. Export and import history as JSON for a new Mac.
- **Appearance**: system, light or dark; eight accent colours; three card sizes; timestamps on or off; keep-open pin.

### Keys in the shelf

| Key | Does |
| --- | --- |
| 1–9 | Paste that card, right after opening (before you type) |
| ⌥1–9 / ⌘1–9 | Paste that card at any time |
| ←/→, Home/End | Move the selection |
| ↵ / ⇧↵ | Paste / paste as plain text |
| Space or ⌘Y | Preview the whole clip |
| ⌘E | Edit title, tag, colour, note and text |
| ⌘P | Pin or unpin |
| ⌘C | Copy without pasting |
| ⌦ or ⌘⌫ | Delete |
| ⌘K, ⌘F or / | Search (digits then type into the search) |
| ⌘N | New quick note |
| Esc | Close the preview, clear the search, then close the shelf |

### Command line and links

`Clip` takes the same commands as the Linux Clipboard Manager. Settings → General → Command line copies an install command that links `~/.local/bin/clip`.

```
clip show | toggle | pause | resume | toggle-pause | clear | quit | reload
clip note "call the bank"
clip list -n 5
```

`list` reads the history directly; the rest go to the running app, carrying a private token that only your account can read. `clip://` links that pause, clear, restart or quit ask before acting, since any app or web page can open a link. The same commands work as links (`clip://toggle`, `clip://note?text=…`) from Shortcuts, Raycast or scripts. Only one Clip runs at a time: a second launch hands its command to the first.

## Install

1. Download `Clip-<version>.dmg` from Releases, open it and drag Clip to Applications.
2. Open Clip. macOS says it can't check Clip for malicious software, because Clip isn't notarized by Apple (that needs a paid developer account). Click **Done**, then go to System Settings → Privacy & Security, scroll down and click **Open Anyway** next to Clip. You only do this once.
   You can check the download first: `shasum -a 256 Clip-<version>.dmg` should match the `.sha256` file in the release.
3. Clip lives in the menu bar (no Dock icon). Allow **Accessibility** when asked (System Settings → Privacy & Security → Accessibility), so Clip can paste for you. Without it, Clip copies the clip and you press ⌘V. Updates are signed with the same certificate, so the permission carries over.

Requires macOS 14 or later. Clip makes no network connections.

## Uninstall

Quit Clip from its menu, delete `/Applications/Clip.app`, then remove its data:

```sh
rm -rf ~/Library/Application\ Support/Clip ~/Library/Logs/Clip
defaults delete app.clip.Clip
tccutil reset Accessibility app.clip.Clip
```

## Build

Requires Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
xcodegen generate
xcodebuild -project Clip.xcodeproj -scheme Clip -derivedDataPath build/dd build
open build/dd/Build/Products/Debug/Clip.app
```

Run the tests with `xcodebuild -project Clip.xcodeproj -scheme Clip -derivedDataPath build/dd test`.

Clip needs **Accessibility** access to press ⌘V for you. Local builds are ad-hoc signed, so macOS treats every rebuild as a new app and the permission has to be granted again. To avoid that, create a self-signed code-signing certificate named `Clip Local Signing` (Keychain Access → Certificate Assistant → Create a Certificate…, type Code Signing) and build with `scripts/build.sh`, which signs with it.

## Release

`scripts/release.sh` tests, builds the Release configuration, signs it, and writes `dist/Clip-<version>.dmg` and `.zip`, each with a SHA-256 file. Bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml`, add a CHANGELOG entry and commit first.

**Without an Apple Developer account** (the default), it signs with your own certificate:

1. Once: Keychain Access → Certificate Assistant → Create a Certificate… Name `Clip Local Signing`, Identity Type **Self-Signed Root**, Certificate Type **Code Signing**.
2. Back it up: in Keychain Access, right-click the certificate → Export, as a password-protected `.p12`, stored somewhere safe and never in this repo. Every release must be signed with this same certificate; with a new one, everyone has to grant Accessibility again.
3. `scripts/release.sh`

**With an Apple Developer account**, it uses Developer ID and notarizes, so there's no warning on first open:

```sh
xcrun notarytool store-credentials clip-notary --apple-id YOU@example.com --team-id TEAMID
DEVELOPER_ID="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE=clip-notary scripts/release.sh
```

Moving from the local certificate to Developer ID changes the signature, so users grant Accessibility once more.

CI (`.github/workflows/ci.yml`) builds and tests every push.

## Layout

- `Sources/ClipCore`: models, SQLite store (GRDB + FTS5), content classifier, clipboard monitor, image store and OCR.
- `Sources/Clip`: the menu bar app, shelf panel, SwiftUI views, settings and onboarding.
- `Tests/ClipCoreTests`: unit tests for the core.
