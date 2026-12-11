# Changelog

## 1.0.0 — 2026-12-11

First public release.

- Bottom shelf (⇧⌘V) with history, pinned clips, snippets and pinboards; filter chips by kind and tag.
- Clip kinds: text, links, emails, paths, shell commands, code, colours, keys/tokens, images, screenshots and files.
- Large histories stay fast: lists load previews only, and images are processed off the main thread.
- Titles, tags, colours and searchable notes on clips; editor (⌘E); Space preview.
- Quick notes and checklists beside the shelf.
- Search across clips, notes, tags and text inside images (on-device OCR).
- Paste stack, digit paste (1–9 / ⌥1–9), paste as plain text, rich text kept.
- Undoable Clear History; size limits; history count and age limits; JSON export and import.
- Command line (`clip toggle`, `clip list`, …) and `clip://` links.
- Privacy: local-only, no network use; files readable only by you; password-manager copies and anything that looks like a key, token or password are held in memory only, hidden, and wiped from the clipboard when they expire (keys and tokens can be saved to history in Settings); password managers ignored by default.
- Commands from the command line carry a private per-launch token; `clip://` links that pause, clear or quit ask first.
- Recovers from a damaged database; cleans up unused image files; log at ~/Library/Logs/Clip.
