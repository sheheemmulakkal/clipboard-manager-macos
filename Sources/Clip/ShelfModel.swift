import AppKit
import ClipCore
import SwiftUI

enum ShelfTab: Hashable {
    case history, pinned, snippets
    case pinboard(Int64)
}

enum FocusField: Hashable {
    case search, composer, noteEditor, pinboardName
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
        case .clip(let c): c.kind.label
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

    @Published var tab: ShelfTab = .history { didSet { if tab != oldValue { selectedID = nil; reload() } } }
    @Published var query = "" { didSet { if query != oldValue { reload() } } }
    @Published var selectedID: String?
    @Published var stackEnabled = false { didSet { if !stackEnabled { stack.clear() } } }
    @Published var status: String?
    @Published var draft = ""
    @Published var focusField: FocusField?
    @Published var newPinboardName: String?

    @Published private(set) var editingNoteID: Int64?
    @Published var noteBody = "" { didSet { if noteBody != oldValue { scheduleNoteSave() } } }

    /// Set by the panel controller.
    var onPaste: ((PastePayload, Clip?) -> Void)?
    var onDismiss: (() -> Void)?

    private var secretTimer: Timer?
    private var statusTask: Task<Void, Never>?
    private var noteSaveTask: Task<Void, Never>?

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
            switch tab {
            case .snippets:
                items = try db.snippets(matching: query).map(ShelfItem.snippet)
            case .history, .pinned, .pinboard:
                let scope: ClipScope = switch tab {
                case .pinned: .pinned
                case .pinboard(let id): .pinboard(id)
                default: .history
                }
                var list = try db.clips(in: scope, matching: query).map(ShelfItem.clip)
                if tab == .history, query.isEmpty {
                    list = secrets.reversed().map(ShelfItem.secret) + list
                }
                items = list
            }
            notes = try db.notes(matching: query)
            recent = try db.clips(in: .history, limit: 6)
            if let editingNoteID, !notes.contains(where: { $0.id == editingNoteID }), query.isEmpty {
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
        status = nil
        selectedID = nil
        reload()
        focusField = focus
    }

    var selected: ShelfItem? { items.first { $0.id == selectedID } }

    func moveSelection(by delta: Int) {
        guard !items.isEmpty else { return }
        let current = items.firstIndex { $0.id == selectedID } ?? 0
        selectedID = items[min(max(current + delta, 0), items.count - 1)].id
    }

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
        secrets.removeAll { $0.expiresAt <= now }
        if secrets.count != before { reload() }
        if secrets.isEmpty {
            secretTimer?.invalidate()
            secretTimer = nil
        }
    }

    // MARK: Paste

    func payload(for item: ShelfItem) -> PastePayload? {
        switch item {
        case .clip(let c):
            switch c.kind {
            case .file: return .files(c.fileURLs)
            case .image: return c.imageName.map { .image(images.url(for: $0)) }
            default: return .text(c.text)
            }
        case .secret(let s): return .secret(s.value)
        case .snippet(let s): return .text(s.body)
        }
    }

    func paste(_ item: ShelfItem) {
        guard let payload = payload(for: item) else { return }
        if case .snippet(let s) = item, let id = s.id { try? db.recordSnippetUse(id: id) }
        if let id = item.clip?.id { stack.remove(id) }
        onPaste?(payload, item.clip)
    }

    func pasteSelected() {
        if let selected { paste(selected) }
    }

    func paste(at index: Int) {
        guard items.indices.contains(index) else { return }
        selectedID = items[index].id
        paste(items[index])
    }

    func pasteNote(_ note: Note) {
        onPaste?(.text(note.body), nil)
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
            case .text:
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
                if let pretty = Self.prettyJSON(c.text) {
                    list.append(ShelfAction(title: "Format JSON") { [weak self] in self?.copy(pretty, label: "formatted JSON") })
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
        Paster.write(.text(text))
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
        switch item {
        case .clip(let c):
            guard let id = c.id else { return }
            if let name = try? db.deleteClip(id: id) { images.delete(name) }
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

    func saveAsSnippet(_ clip: Clip) {
        let title = String(clip.text.split(separator: "\n").first ?? "Snippet").prefix(48)
        _ = try? db.saveSnippet(Snippet(title: String(title), body: clip.text))
        flash("Saved to Snippets")
    }

    func saveAsNote(_ clip: Clip) {
        _ = try? db.addNote(clip.text)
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
        case .clip(let c): text = c.kind == .image ? (c.ocrText ?? "") : c.text
        case .snippet(let s): text = s.body
        case .secret: return
        }
        draft += (draft.isEmpty || draft.hasSuffix("\n") ? "" : "\n") + text
        focusField = .composer
    }

    func openNote(_ note: Note) {
        flushNoteSave()
        editingNoteID = note.id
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
        guard let id = editingNoteID, let note = notes.first(where: { $0.id == id }), note.body != noteBody else { return }
        if noteBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
        try? db.updateNote(id: id, body: noteBody)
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
            default: return NSItemProvider(object: c.text as NSString)
            }
        case .snippet(let s): return NSItemProvider(object: s.body as NSString)
        case .secret: return NSItemProvider()
        }
    }
}
