import AppKit
import ClipCore
import SwiftUI

enum ShelfTab: Hashable {
    case history, pinned, snippets
    case pinboard(Int64)
}

enum FocusField: Hashable {
    case search, composer, noteEditor, pinboardName, editor
}

/// The chips under the tabs: kinds of clip, then the user's tags.
enum ShelfFilter: Hashable {
    case all, text, images, links, code, files
    case tag(String)

    static let kindFilters: [ShelfFilter] = [.all, .text, .images, .links, .code, .files]

    var title: String {
        switch self {
        case .all: "All"
        case .text: "Text"
        case .images: "Images"
        case .links: "Links"
        case .code: "Code"
        case .files: "Files"
        case .tag(let t): t
        }
    }

    var kinds: Set<ClipKind>? {
        switch self {
        case .all, .tag: nil
        case .text: [.text, .email, .path, .color, .secret]
        case .images: [.image]
        case .links: [.link, .email]
        case .code: [.code, .shell]
        case .files: [.file]
        }
    }

    var tag: String? {
        if case .tag(let t) = self { return t }
        return nil
    }
}

/// The clip being edited: its title, tag, colour, note and (for text) its content.
struct ClipEditorState: Equatable {
    var clipID: Int64
    var kind: ClipKind
    var label: String
    var tag: String
    var colorName: String?
    var note: String
    var text: String
    var originalText: String
    /// Opened with "Add note…": the note field gets focus first.
    var focusNote: Bool
}

/// A password copied from a password manager. Kept in memory only, never written to disk.
struct SecretClip: Identifiable, Equatable {
    let id = UUID()
    var value: String
    var source: SourceApp
    var createdAt: Date
    var expiresAt: Date
}

/// One card on the shelf.
enum ShelfItem: Identifiable, Equatable {
    case clip(Clip)
    case secret(SecretClip)
    case snippet(Snippet)

    var id: String {
        switch self {
        case .clip(let c): "c\(c.id ?? 0)"
        case .secret(let s): "s\(s.id.uuidString)"
        case .snippet(let s): "n\(s.id ?? 0)"
        }
    }

    var clip: Clip? {
        if case .clip(let c) = self { return c }
        return nil
    }

    var kindLabel: String {
        switch self {
        case .clip(let c): c.displayTitle
        case .secret: "Password"
        case .snippet: "Snippet"
        }
    }

    var sourceName: String {
        switch self {
        case .clip(let c): c.sourceName ?? ""
        case .secret(let s): s.source.name ?? ""
        case .snippet(let s): s.useCount == 0 ? "Not used yet" : "Used \(s.useCount)×"
        }
    }

    var sourceBundleID: String? {
        switch self {
        case .clip(let c): c.sourceBundleID
        case .secret(let s): s.source.bundleID
        case .snippet: nil
        }
    }
}

struct ShelfAction: Identifiable {
    let title: String
    let run: () -> Void
    var id: String { title }
}

/// Everything the shelf shows and does. The panel controller turns its paste requests into keystrokes.
@MainActor
final class ShelfModel: ObservableObject {
    let db: AppDatabase
    let images: ImageStore
    let settings: AppSettings

    @Published private(set) var items: [ShelfItem] = []
    @Published private(set) var notes: [Note] = []
    @Published private(set) var pinboards: [Pinboard] = []
    @Published private(set) var recent: [Clip] = []
    @Published private(set) var secrets: [SecretClip] = []
    @Published private(set) var stack = PasteStack()
    @Published private(set) var now = Date()

    @Published private(set) var tags: [String] = []
    /// In the History tab, how many of the first items are pinned clips.
    @Published private(set) var pinnedCount = 0
    /// Removed by "Clear history" and still restorable.
    @Published private(set) var undoableClear: [Clip]?

    @Published var tab: ShelfTab = .history { didSet { if tab != oldValue { selectedID = nil; reload() } } }
    @Published var filter: ShelfFilter = .all { didSet { if filter != oldValue { selectedID = nil; reload() } } }
    @Published var query = "" { didSet { if query != oldValue { reload() } } }
    /// Set by ⌘K or "/": digits go into the search instead of pasting.
    @Published var searchMode = false
    @Published var previewOpen = false
    @Published var editor: ClipEditorState?
    @Published var selectedID: String?
    @Published var stackEnabled = false { didSet { if !stackEnabled { stack.clear() } } }
    @Published var status: String?
    @Published var draft = ""
    @Published var focusField: FocusField?
    @Published var newPinboardName: String?

    @Published private(set) var editingNoteID: Int64?
    @Published var noteBody = "" { didSet { if noteBody != oldValue { scheduleNoteSave() } } }

    /// Set by the panel controller.
    var onPaste: ((PastePayload, Clip?, Bool) -> Void)?
    var onDismiss: (() -> Void)?

    private var secretTimer: Timer?
    private var statusTask: Task<Void, Never>?
    private var noteSaveTask: Task<Void, Never>?
    private var undoTask: Task<Void, Never>?
    /// The open note's body as last written to the database.
    private var savedNoteBody = ""

    init(db: AppDatabase, images: ImageStore, settings: AppSettings) {
        self.db = db
        self.images = images
        self.settings = settings
        reload()
    }

    // MARK: Loading

    func reload() {
        do {
            pinboards = try db.pinboards()
            if case .pinboard(let id) = tab, !pinboards.contains(where: { $0.id == id }) {
                tab = .history
                return
            }
            tags = try db.tags()
            if let tag = filter.tag, !tags.contains(tag) { filter = .all; return }
            pinnedCount = 0
            switch tab {
            case .snippets:
                items = try db.snippets(matching: query).map(ShelfItem.snippet)
            case .history:
                // Pinned clips first, then the rest newest first.
                let pinned = try db.clips(in: .pinned, matching: query, kinds: filter.kinds, tag: filter.tag)
                let rest = try db.clips(in: .history, matching: query, kinds: filter.kinds, tag: filter.tag)
                    .filter { !$0.pinned }
                var list = pinned.map(ShelfItem.clip)
                pinnedCount = list.count
                if query.isEmpty, filter == .all {
                    list += secrets.reversed().map(ShelfItem.secret)
                }
                items = list + rest.map(ShelfItem.clip)
            case .pinned, .pinboard:
                let scope: ClipScope = if case .pinboard(let id) = tab { .pinboard(id) } else { .pinned }
                items = try db.clips(in: scope, matching: query, kinds: filter.kinds, tag: filter.tag).map(ShelfItem.clip)
            }
            notes = try db.notes(matching: query)
            recent = try db.clips(in: .history, limit: 6)
            if let editingNoteID, !notes.contains(where: { $0.id == editingNoteID }), query.isEmpty,
               (try? db.notes().contains(where: { $0.id == editingNoteID })) != true {
                self.editingNoteID = nil
            }
        } catch {
            flash("Couldn't read history: \(error.localizedDescription)")
        }
        if selectedID == nil || !items.contains(where: { $0.id == selectedID }) {
            selectedID = items.first?.id
        }
    }

    /// Called just before the shelf appears.
    func willShow(focus: FocusField?) {
        now = Date()
        if undoableClear == nil { status = nil }
        selectedID = nil
        searchMode = false
        previewOpen = false
        editor = nil
        reload()
        focusField = focus
    }

    var selected: ShelfItem? { items.first { $0.id == selectedID } }
    var selectedIndex: Int? { items.firstIndex { $0.id == selectedID } }

    /// Whether typing 1–9 pastes (just opened, nothing typed, not in search mode).
    var digitsPaste: Bool {
        settings.digitsPaste && query.isEmpty && !searchMode && editor == nil
            && (focusField == .search || focusField == nil)
    }

    func moveSelection(by delta: Int) {
        guard !items.isEmpty else { return }
        let current = selectedIndex ?? 0
        selectedID = items[min(max(current + delta, 0), items.count - 1)].id
    }

    func selectFirst() { selectedID = items.first?.id }
    func selectLast() { selectedID = items.last?.id }

    // MARK: Capture

    func didCapture(_ clip: Clip) {
        if stackEnabled, let id = clip.id { stack.push(id) }
        reload()
    }

    func addSecret(_ value: String, source: SourceApp) {
        let date = Date()
        secrets.removeAll { $0.value == value }
        secrets.append(SecretClip(value: value, source: source, createdAt: date,
                                  expiresAt: date.addingTimeInterval(TimeInterval(settings.secretLifetime))))
        startSecretTimer()
        reload()
    }

    func clearSecret(_ id: UUID) {
        secrets.removeAll { $0.id == id }
        reload()
    }

    private func startSecretTimer() {
        guard secretTimer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickSecrets() }
        }
        RunLoop.main.add(timer, forMode: .common)
        secretTimer = timer
    }

    private func tickSecrets() {
        now = Date()
        let before = secrets.count
        let expired = secrets.filter { $0.expiresAt <= now }
        secrets.removeAll { $0.expiresAt <= now }
        // An expired password still sitting on the clipboard is wiped from it too.
        let pasteboard = NSPasteboard.general
        if let current = pasteboard.string(forType: .string), expired.contains(where: { $0.value == current }) {
            pasteboard.clearContents()
        }
        if secrets.count != before { reload() }
        if secrets.isEmpty {
            secretTimer?.invalidate()
            secretTimer = nil
        }
    }

    // MARK: Paste

    /// Lists hold previews (long text cut, no formatted copy). This loads the whole clip.
    func full(_ clip: Clip) -> Clip {
        guard let id = clip.id, let loaded = try? db.clip(id: id) else { return clip }
        return loaded
    }

    func payload(for item: ShelfItem) -> PastePayload? {
        switch item {
        case .clip(let preview):
            let c = full(preview)
            switch c.kind {
            case .file: return .files(c.fileURLs)
            case .image: return c.imageName.map { .image(images.url(for: $0)) }
            case .secret: return .secret(c.text)
            default:
                let rich = c.richType.flatMap { type in c.richData.map { RichText(type: type, data: $0) } }
                return .text(c.text, rich: rich)
            }
        case .secret(let s): return .secret(s.value)
        case .snippet(let s): return .plain(s.body)
        }
    }

    /// `plain` pastes text without its formatting.
    func paste(_ item: ShelfItem, plain: Bool = false) {
        guard let payload = payload(for: item) else { return }
        if case .snippet(let s) = item, let id = s.id { try? db.recordSnippetUse(id: id) }
        if let id = item.clip?.id { stack.remove(id) }
        onPaste?(payload, item.clip, plain)
    }

    func pasteSelected(plain: Bool = false) {
        if let selected { paste(selected, plain: plain) }
    }

    func paste(at index: Int) {
        guard items.indices.contains(index) else { return }
        selectedID = items[index].id
        paste(items[index])
    }

    func pasteNote(_ note: Note) {
        onPaste?(.plain(note.body), nil, false)
    }

    /// Copies without pasting.
    func copyItem(_ item: ShelfItem) {
        guard let payload = payload(for: item) else { return }
        Paster.write(payload)
        if let id = item.clip?.id { try? db.recordUse(clipID: id) }
        flash("Copied")
        reload()
    }

    /// The next clip of the paste stack, removed from the queue.
    func popStack() -> Clip? {
        while let id = stack.popNext() {
            if let clip = try? db.clip(id: id) { return clip }
        }
        return nil
    }

    // MARK: Clip actions

    func actions(for item: ShelfItem?) -> [ShelfAction] {
        guard let item else { return [] }
        switch item {
        case .secret(let s):
            return [ShelfAction(title: "Clear now") { [weak self] in self?.clearSecret(s.id) }]
        case .snippet(let s):
            return [
                ShelfAction(title: "Copy") { [weak self] in self?.copy(s.body, label: "snippet") },
                ShelfAction(title: "Delete") { [weak self] in
                    if let id = s.id { try? self?.db.deleteSnippet(id: id) }
                    self?.reload()
                },
            ]
        case .clip(let c):
            var list: [ShelfAction] = []
            switch c.kind {
            case .secret:
                break
            case .text, .email, .path, .shell:
                if c.kind == .path {
                    let url = URL(fileURLWithPath: (c.text as NSString).expandingTildeInPath)
                    if FileManager.default.fileExists(atPath: url.path) {
                        list.append(ShelfAction(title: "Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) })
                    }
                }
                if c.kind == .email, let url = URL(string: "mailto:\(c.text)") {
                    list.append(ShelfAction(title: "Write email") { NSWorkspace.shared.open(url) })
                }
                if c.richType != nil {
                    list.append(ShelfAction(title: "Paste as plain text") { [weak self] in self?.paste(.clip(c), plain: true) })
                }
                list.append(ShelfAction(title: "Save as note") { [weak self] in self?.saveAsNote(c) })
                list.append(ShelfAction(title: "Save as snippet") { [weak self] in self?.saveAsSnippet(c) })
            case .link:
                list.append(ShelfAction(title: "Open") { if let url = URL(string: c.text) { NSWorkspace.shared.open(url) } })
                list.append(ShelfAction(title: "Copy as Markdown") { [weak self] in
                    let host = URL(string: c.text)?.host ?? c.text
                    self?.copy("[\(host)](\(c.text))", label: "Markdown link")
                })
            case .color:
                if let color = ColorValue(parsing: c.text) {
                    list.append(ShelfAction(title: "Copy RGB") { [weak self] in self?.copy(color.rgbString, label: "RGB") })
                    list.append(ShelfAction(title: "Copy HSL") { [weak self] in self?.copy(color.hslString, label: "HSL") })
                    list.append(ShelfAction(title: "Copy SwiftUI") { [weak self] in self?.copy(color.swiftUI, label: "SwiftUI color") })
                }
            case .code:
                if Self.prettyJSON(c.text) != nil || c.text.count >= AppDatabase.previewLength {
                    list.append(ShelfAction(title: "Format JSON") { [weak self] in
                        guard let self else { return }
                        if let pretty = Self.prettyJSON(self.full(c).text) {
                            self.copy(pretty, label: "formatted JSON")
                        } else {
                            self.flash("That isn't JSON")
                        }
                    })
                }
                list.append(ShelfAction(title: "Save as snippet") { [weak self] in self?.saveAsSnippet(c) })
            case .image:
                if let text = c.ocrText, !text.isEmpty {
                    list.append(ShelfAction(title: "Copy text in image") { [weak self] in self?.copy(text, label: "text from image") })
                }
                list.append(ShelfAction(title: "Save to Desktop") { [weak self] in self?.saveImageToDesktop(c) })
                list.append(ShelfAction(title: "Open in Preview") { [weak self] in
                    if let name = c.imageName, let url = self?.images.url(for: name) { NSWorkspace.shared.open(url) }
                })
            case .file:
                list.append(ShelfAction(title: "Open") { c.fileURLs.forEach { NSWorkspace.shared.open($0) } })
                list.append(ShelfAction(title: "Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting(c.fileURLs) })
            }
            if c.kind != .color {
                list.append(ShelfAction(title: c.pinned ? "Unpin" : "Pin") { [weak self] in self?.togglePin(c) })
            }
            return list
        }
    }

    func copy(_ text: String, label: String) {
        Paster.write(.plain(text))
        flash("Copied \(label)")
    }

    func togglePin(_ clip: Clip) {
        guard let id = clip.id else { return }
        try? db.setPinned(!clip.pinned, clipID: id)
        flash(clip.pinned ? "Unpinned" : "Pinned")
        reload()
    }

    func togglePinSelected() {
        if let clip = selected?.clip { togglePin(clip) }
    }

    func move(_ clip: Clip, toPinboard boardID: Int64?) {
        guard let id = clip.id else { return }
        try? db.setPinboard(boardID, clipID: id)
        let name = pinboards.first { $0.id == boardID }?.name
        flash(name.map { "Added to \($0)" } ?? "Removed from pinboard")
        reload()
    }

    func delete(_ item: ShelfItem) {
        if previewOpen, item.id == selectedID { previewOpen = false }
        switch item {
        case .clip(let c):
            guard let id = c.id else { return }
            if let name = try? db.deleteClip(id: id), !protectedImageNames.contains(name) {
                images.delete(name)
            }
            stack.remove(id)
        case .secret(let s):
            secrets.removeAll { $0.id == s.id }
        case .snippet(let s):
            if let id = s.id { try? db.deleteSnippet(id: id) }
        }
        reload()
    }

    func deleteSelected() {
        if let selected { delete(selected) }
    }

    /// Images still needed: by any clip, or by clips a pending "Clear history" may restore.
    var protectedImageNames: Set<String> {
        let used = (try? db.imageNamesInUse()) ?? Set((try? db.clips(in: .history, limit: .max).compactMap(\.imageName)) ?? [])
        return used.union(undoableClear?.compactMap(\.imageName) ?? [])
    }

    func saveAsSnippet(_ preview: Clip) {
        guard preview.kind != .secret else { return }
        let clip = full(preview)
        let title = String(clip.text.split(separator: "\n").first ?? "Snippet").prefix(48)
        _ = try? db.saveSnippet(Snippet(title: String(title), body: clip.text))
        flash("Saved to Snippets")
    }

    func saveAsNote(_ clip: Clip) {
        guard clip.kind != .secret else { return }
        _ = try? db.addNote(full(clip).text)
        flash("Saved to Quick notes")
        reload()
    }

    private func saveImageToDesktop(_ clip: Clip) {
        guard let name = clip.imageName else { return }
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let target = desktop.appendingPathComponent("Clip \(formatter.string(from: clip.createdAt)).png")
        do {
            try FileManager.default.copyItem(at: images.url(for: name), to: target)
            flash("Saved to Desktop")
        } catch {
            flash("Couldn't save: \(error.localizedDescription)")
        }
    }

    static func prettyJSON(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.first == "{" || trimmed.first == "[",
              let data = trimmed.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let pretty = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .withoutEscapingSlashes]),
              let string = String(data: pretty, encoding: .utf8), string != trimmed else { return nil }
        return string
    }

    // MARK: Details, preview, clear

    func setTag(_ tag: String?, for clip: Clip) {
        guard let id = clip.id else { return }
        try? db.updateDetails(clipID: id, label: clip.label, tag: tag, colorName: clip.colorName, note: clip.note)
        reload()
    }

    func setColor(_ color: ClipColor?, for clip: Clip) {
        guard let id = clip.id else { return }
        try? db.updateDetails(clipID: id, label: clip.label, tag: clip.tag, colorName: color?.rawValue, note: clip.note)
        reload()
    }

    /// Opens the editor for a clip's title, tag, colour, note and text.
    func edit(_ clip: Clip, focusNote: Bool = false) {
        guard let id = clip.id else { return }
        previewOpen = false
        selectedID = ShelfItem.clip(clip).id
        editor = ClipEditorState(
            clipID: id, kind: clip.kind, label: clip.label ?? "", tag: clip.tag ?? "",
            colorName: clip.colorName, note: clip.note ?? "", text: full(clip).text, originalText: full(clip).text,
            focusNote: focusNote)
        focusField = .editor
    }

    func editSelected() {
        if let clip = selected?.clip { edit(clip) }
    }

    func saveEditor() {
        guard let e = editor else { return }
        do {
            try db.updateDetails(clipID: e.clipID, label: e.label, tag: e.tag, colorName: e.colorName, note: e.note)
            if e.kind.isTextual, e.text != e.originalText,
               !e.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try db.updateText(clipID: e.clipID, text: e.text)
            }
            flash("Saved")
        } catch {
            flash("Couldn't save: \(error.localizedDescription)")
        }
        closeEditor()
    }

    func closeEditor() {
        editor = nil
        focusField = .search
        reload()
    }

    func togglePreview() {
        guard selected != nil else { return }
        previewOpen.toggle()
    }

    /// Clears unpinned history. It can be undone for a few seconds; images go after that.
    func clearHistory() {
        finishPendingClear()
        guard let removed = try? db.clearHistory() else { return }
        stack.clear()
        reload()
        guard !removed.isEmpty else {
            flash("History is already empty")
            return
        }
        undoableClear = removed
        let seconds = max(1, settings.clearUndoSeconds)
        status = "Cleared \(removed.count) clip\(removed.count == 1 ? "" : "s")"
        statusTask?.cancel()
        undoTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.finishPendingClear()
        }
    }

    func undoClear() {
        guard let removed = undoableClear else { return }
        undoTask?.cancel()
        undoableClear = nil
        try? db.restore(removed)
        status = nil
        flash("Restored \(removed.count) clip\(removed.count == 1 ? "" : "s")")
        reload()
    }

    /// Ends the undo window: deletes images no clip uses any more.
    private func finishPendingClear() {
        undoTask?.cancel()
        guard let removed = undoableClear else { return }
        undoableClear = nil
        if status?.hasPrefix("Cleared") == true { status = nil }
        let used = (try? db.imageNamesInUse()) ?? []
        for name in Set(removed.compactMap(\.imageName)).subtracting(used) { images.delete(name) }
    }

    // MARK: Pinboards

    func createPinboard() {
        let name = (newPinboardName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        newPinboardName = nil
        focusField = .search
        guard !name.isEmpty, let board = try? db.createPinboard(named: name), let id = board.id else { return }
        if let clip = selected?.clip, let clipID = clip.id { try? db.setPinboard(id, clipID: clipID) }
        tab = .pinboard(id)
        reload()
    }

    func deletePinboard(_ board: Pinboard) {
        guard let id = board.id else { return }
        try? db.deletePinboard(id: id)
        if tab == .pinboard(id) { tab = .history }
        reload()
    }

    // MARK: Notes

    func saveDraft() {
        guard (try? db.addNote(draft)) != nil else { return }
        draft = ""
        flash("Note saved")
        reload()
    }

    func appendChecklistLine() {
        if draft.isEmpty || draft.hasSuffix("\n") {
            draft += NoteText.uncheckedPrefix
        } else {
            draft += "\n" + NoteText.uncheckedPrefix
        }
        focusField = .composer
    }

    func insertSelectedClipIntoDraft() {
        guard let item = selected else { return }
        let text: String
        switch item {
        case .clip(let c):
            guard c.kind != .secret else { return }
            text = c.kind == .image ? (c.ocrText ?? "") : full(c).text
        case .snippet(let s): text = s.body
        case .secret: return
        }
        draft += (draft.isEmpty || draft.hasSuffix("\n") ? "" : "\n") + text
        focusField = .composer
    }

    func openNote(_ note: Note) {
        flushNoteSave()
        editingNoteID = note.id
        savedNoteBody = note.body
        noteBody = note.body
        noteSaveTask?.cancel()
        focusField = .noteEditor
    }

    func closeNote() {
        flushNoteSave()
        editingNoteID = nil
        focusField = .search
        reload()
    }

    var editingNote: Note? { notes.first { $0.id == editingNoteID } }

    func toggleChecklistItem(line: Int) {
        noteBody = NoteText.toggling(line: line, in: noteBody)
    }

    func toggleNotePin(_ note: Note) {
        guard let id = note.id else { return }
        try? db.setNotePinned(!note.pinned, id: id)
        reload()
    }

    func deleteNote(_ note: Note) {
        guard let id = note.id else { return }
        if editingNoteID == id {
            noteSaveTask?.cancel()
            editingNoteID = nil
        }
        try? db.deleteNote(id: id)
        flash("Note deleted")
        reload()
    }

    private func scheduleNoteSave() {
        guard editingNoteID != nil else { return }
        noteSaveTask?.cancel()
        noteSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.flushNoteSave()
        }
    }

    func flushNoteSave() {
        noteSaveTask?.cancel()
        guard let id = editingNoteID, noteBody != savedNoteBody else { return }
        if noteBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
        try? db.updateNote(id: id, body: noteBody)
        savedNoteBody = noteBody
        if let index = notes.firstIndex(where: { $0.id == id }) {
            notes[index].body = noteBody
        }
    }

    // MARK: Status

    func flash(_ message: String) {
        status = message
        statusTask?.cancel()
        statusTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            self?.status = nil
        }
    }

    // MARK: Dragging

    func dragProvider(for item: ShelfItem) -> NSItemProvider {
        switch item {
        case .clip(let c):
            switch c.kind {
            case .file: return c.fileURLs.first.flatMap { NSItemProvider(contentsOf: $0) } ?? NSItemProvider()
            case .image: return c.imageName.flatMap { NSItemProvider(contentsOf: images.url(for: $0)) } ?? NSItemProvider()
            case .secret: return NSItemProvider()
            default: return NSItemProvider(object: full(c).text as NSString)
            }
        case .snippet(let s): return NSItemProvider(object: s.body as NSString)
        case .secret: return NSItemProvider()
        }
    }
}
