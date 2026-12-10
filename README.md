# Clip

A quiet, local-only clipboard manager for macOS 14+: a bottom shelf of clips with quick notes beside it.

- **Shelf** (⇧⌘V): history, pinned, snippets and pinboards as tabs; ←/→ to choose, ↵ or ⌘1–9 to paste, drag cards into any app.
- **Quick notes**: jot notes and checklists beside your clips (⌘N in the shelf, ⌥⇧⌘N anywhere).
- **Search** across clips, notes and text found inside copied images (Vision OCR, on-device).
- **Paste stack**: queue several copies and paste them in order (⌃⌘V).
- **Privacy**: everything stays on this Mac, with no sync or upload. Passwords from password managers are shown hidden, held in memory only and forgotten after a minute. Apps can be ignored.

## Build

Requires Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
xcodegen generate
xcodebuild -project Clip.xcodeproj -scheme Clip -derivedDataPath build/dd build
open build/dd/Build/Products/Debug/Clip.app
```

Run the tests with `xcodebuild -project Clip.xcodeproj -scheme Clip -derivedDataPath build/dd test`.

Clip needs **Accessibility** access to press ⌘V for you (System Settings → Privacy & Security → Accessibility). Builds are ad-hoc signed, so macOS may ask again after a rebuild.

Set `CLIP_DEBUG=1` to log every clipboard change. Data lives in `~/Library/Application Support/Clip`.

## Layout

- `Sources/ClipCore`: models, SQLite store (GRDB + FTS5), content classifier, clipboard monitor, image store and OCR.
- `Sources/Clip`: the menu bar app, shelf panel, SwiftUI views, settings and onboarding.
- `Tests/ClipCoreTests`: unit tests for the core.
