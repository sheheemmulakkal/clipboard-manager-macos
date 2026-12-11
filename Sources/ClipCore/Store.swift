import Foundation
import GRDB

/// Which clips a shelf tab shows.
public enum ClipScope: Hashable, Sendable {
    case history
    case pinned
    case pinboard(Int64)
}

/// A clip about to be saved, before it has an id.
public struct ClipDraft: Sendable {
    public var kind: ClipKind
    public var text: String
    public var filePaths: String?
    public var imageName: String?
    public var source: SourceApp
    public var contentHash: String
    public var date: Date
    public var rich: RichText?
    public var pixelSize: (Int, Int)?

    public init(kind: ClipKind, text: String, filePaths: String? = nil, imageName: String? = nil,
                source: SourceApp, contentHash: String, date: Date = Date()) {
        self.kind = kind
        self.text = text
        self.filePaths = filePaths
        self.imageName = imageName
        self.source = source
        self.contentHash = contentHash
        self.date = date
    }
}

// MARK: - Clips

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

extension AppDatabase {
    /// Characters of text loaded for list previews.
    public static let previewLength = 4000

    /// Saves a capture. Copying the same content again moves the existing clip to the front
    /// instead of adding a duplicate.
    @discardableResult
    public func saveClip(_ draft: ClipDraft) throws -> Clip {
        try writer.write { db in
            if var existing = try Clip.filter(Column("contentHash") == draft.contentHash).fetchOne(db) {
                existing.createdAt = draft.date
                existing.sourceBundleID = draft.source.bundleID ?? existing.sourceBundleID
                existing.sourceName = draft.source.name ?? existing.sourceName
                // The new copy's formatting (or lack of it) wins.
                existing.richType = draft.rich?.type
                existing.richData = draft.rich?.data
                try existing.update(db)
                return existing
            }
            var clip = Clip(
                kind: draft.kind, text: draft.text, filePaths: draft.filePaths, imageName: draft.imageName,
                sourceBundleID: draft.source.bundleID, sourceName: draft.source.name,
                contentHash: draft.contentHash, createdAt: draft.date,
                richType: draft.rich?.type, richData: draft.rich?.data,
                pixelWidth: draft.pixelSize?.0, pixelHeight: draft.pixelSize?.1
            )
            try clip.insert(db)
            return clip
        }
    }

    /// Newest first. `query` matches word prefixes in the text, text found in images, the source app,
    /// and the clip's label, tag and note. `kinds` and `tag` narrow the result further.
    public func clips(in scope: ClipScope, matching query: String = "", kinds: Set<ClipKind>? = nil,
                      tag: String? = nil, limit: Int = 300) throws -> [Clip] {
        try writer.read { db in
            // Lists show previews: long text is cut and formatted copies are left out.
            // Use `clip(id:)` for the full clip before pasting or editing.
            var sql = """
                SELECT clip.id, clip.kind, substr(clip.text, 1, \(Self.previewLength)) AS text, clip.ocrText,
                       clip.filePaths, clip.imageName, clip.sourceBundleID, clip.sourceName, clip.contentHash,
                       clip.createdAt, clip.pinned, clip.pinboardID, clip.useCount, clip.label, clip.tag,
                       clip.colorName, clip.note, clip.richType, NULL AS richData, clip.pixelWidth, clip.pixelHeight
                FROM clip
                """
            var arguments: [(any DatabaseValueConvertible)?] = []
            var conditions: [String] = []
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                guard let pattern = FTS5Pattern(matchingAllPrefixesIn: trimmed) else { return [] }
                sql += " JOIN clip_ft ON clip_ft.rowid = clip.id AND clip_ft MATCH ?"
                arguments.append(pattern)
            }
            switch scope {
            case .history:
                break
            case .pinned:
                conditions.append("clip.pinned = 1")
            case .pinboard(let id):
                conditions.append("clip.pinboardID = ?")
                arguments.append(id)
            }
            if let kinds, !kinds.isEmpty {
                conditions.append("clip.kind IN (\(Array(repeating: "?", count: kinds.count).joined(separator: ",")))")
                arguments += kinds.map(\.rawValue).sorted()
            }
            if let tag {
                conditions.append("clip.tag = ?")
                arguments.append(tag)
            }
            if !conditions.isEmpty {
                sql += " WHERE " + conditions.joined(separator: " AND ")
            }
            sql += " ORDER BY clip.createdAt DESC LIMIT ?"
            arguments.append(limit)
            return try Clip.fetchAll(db, sql: sql, arguments: StatementArguments(arguments))
        }
    }

    /// Sets the user's label, tag, colour and note on a clip. Blank strings clear them.
    public func updateDetails(clipID: Int64, label: String?, tag: String?, colorName: String?, note: String?) throws {
        func clean(_ s: String?) -> String? {
            guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
            return t
        }
        try writer.write { db in
            try db.execute(sql: "UPDATE clip SET label = ?, tag = ?, colorName = ?, note = ? WHERE id = ?",
                           arguments: [clean(label), clean(tag), clean(colorName), clean(note), clipID])
        }
    }

    /// Replaces a text clip's content. Re-classifies it and drops its formatted copy, which no
    /// longer matches. If the new text equals another clip, that duplicate is removed.
    public func updateText(clipID: Int64, text: String) throws {
        try writer.write { db in
            guard var clip = try Clip.fetchOne(db, key: clipID), clip.kind.isTextual else { return }
            let hash = ContentHash.of("t", text)
            // A clip that already has this text is merged in: its pin, pinboard and details
            // carry over where this clip has none, so nothing the user kept is lost.
            if let other = try Clip.filter(Column("contentHash") == hash && Column("id") != clipID).fetchOne(db) {
                clip.pinned = clip.pinned || other.pinned
                clip.pinboardID = clip.pinboardID ?? other.pinboardID
                clip.label = clip.label ?? other.label
                clip.tag = clip.tag ?? other.tag
                clip.colorName = clip.colorName ?? other.colorName
                clip.note = [clip.note, other.note].compactMap { $0 }.joined(separator: "\n\n").nilIfEmpty
                clip.useCount += other.useCount
                _ = try other.delete(db)
            }
            clip.text = text
            clip.kind = ContentClassifier.classify(text)
            clip.contentHash = hash
            clip.richType = nil
            clip.richData = nil
            try clip.update(db)
        }
    }

    /// Tags in use, most used first.
    public func tags() throws -> [String] {
        try writer.read { db in
            try String.fetchAll(db, sql: """
                SELECT tag FROM clip WHERE tag IS NOT NULL GROUP BY tag ORDER BY COUNT(*) DESC, tag
                """)
        }
    }

    /// Puts back clips removed by `clearHistory`, for undo. Clips whose content was copied
    /// again in the meantime are skipped.
    public func restore(_ clips: [Clip]) throws {
        try writer.write { db in
            for var clip in clips {
                try clip.insert(db, onConflict: .ignore)
            }
        }
    }

    /// Image names referenced by any clip.
    public func imageNamesInUse() throws -> Set<String> {
        try writer.read { db in
            Set(try String.fetchAll(db, sql: "SELECT imageName FROM clip WHERE imageName IS NOT NULL"))
        }
    }

    public func clip(id: Int64) throws -> Clip? {
        try writer.read { db in try Clip.fetchOne(db, key: id) }
    }

    public func setPinned(_ pinned: Bool, clipID: Int64) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE clip SET pinned = ? WHERE id = ?", arguments: [pinned, clipID])
        }
    }

    public func setPinboard(_ pinboardID: Int64?, clipID: Int64) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE clip SET pinboardID = ? WHERE id = ?", arguments: [pinboardID, clipID])
        }
    }

    public func updateOCR(_ text: String?, clipID: Int64) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE clip SET ocrText = ? WHERE id = ?", arguments: [text, clipID])
        }
    }

    /// Pasting a clip moves it to the front, as copying it again would.
    public func recordUse(clipID: Int64, at date: Date = Date()) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE clip SET useCount = useCount + 1, createdAt = ? WHERE id = ?",
                           arguments: [date, clipID])
        }
    }

    /// Deletes a clip. Returns the name of its stored image, if any, so the caller can remove the file.
    @discardableResult
    public func deleteClip(id: Int64) throws -> String? {
        try writer.write { db in
            let clip = try Clip.fetchOne(db, key: id)
            _ = try Clip.deleteOne(db, key: id)
            return clip?.imageName
        }
    }

    /// Removes history beyond `maxCount` clips and older than `maxAge`. Pinned clips and clips on a
    /// pinboard are never removed. Returns stored image names that are no longer used.
    @discardableResult
    public func prune(maxCount: Int?, maxAge: TimeInterval?, now: Date = Date()) throws -> [String] {
        try writer.write { db in
            var victims: [Clip] = []
            let loose = "pinned = 0 AND pinboardID IS NULL"
            if let maxAge {
                victims += try Clip.fetchAll(db, sql: "SELECT * FROM clip WHERE \(loose) AND createdAt < ?",
                                             arguments: [now.addingTimeInterval(-maxAge)])
            }
            if let maxCount {
                victims += try Clip.fetchAll(db, sql: """
                    SELECT * FROM clip WHERE \(loose) ORDER BY createdAt DESC LIMIT -1 OFFSET ?
                    """, arguments: [max(0, maxCount)])
            }
            let ids = Set(victims.compactMap(\.id))
            guard !ids.isEmpty else { return [] }
            _ = try Clip.deleteAll(db, keys: Array(ids))
            return Array(Set(victims.compactMap(\.imageName)))
        }
    }

    /// Clears history, keeping pinned clips and pinboard clips. Returns the removed clips, so the
    /// caller can offer undo (`restore`) and delete their images afterwards.
    @discardableResult
    public func clearHistory() throws -> [Clip] {
        try writer.write { db in
            let victims = try Clip.fetchAll(db, sql: "SELECT * FROM clip WHERE pinned = 0 AND pinboardID IS NULL")
            _ = try Clip.deleteAll(db, keys: victims.compactMap(\.id))
            return victims
        }
    }

    public func clipCount() throws -> Int {
        try writer.read { db in try Clip.fetchCount(db) }
    }
}

// MARK: - Pinboards

extension AppDatabase {
    public func pinboards() throws -> [Pinboard] {
        try writer.read { db in try Pinboard.order(Column("createdAt")).fetchAll(db) }
    }

    @discardableResult
    public func createPinboard(named name: String) throws -> Pinboard {
        try writer.write { db in
            let count = try Pinboard.fetchCount(db)
            var board = Pinboard(name: name, colorHex: Pinboard.palette[count % Pinboard.palette.count])
            try board.insert(db)
            return board
        }
    }

    public func renamePinboard(id: Int64, to name: String) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE pinboard SET name = ? WHERE id = ?", arguments: [name, id])
        }
    }

    /// Deletes the pinboard; its clips stay in history.
    public func deletePinboard(id: Int64) throws {
        try writer.write { db in _ = try Pinboard.deleteOne(db, key: id) }
    }
}

// MARK: - Snippets

extension AppDatabase {
    public func snippets(matching query: String = "") throws -> [Snippet] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let all = try writer.read { db in
            try Snippet.order(Column("useCount").desc, Column("createdAt").desc).fetchAll(db)
        }
        guard !q.isEmpty else { return all }
        return all.filter { ($0.title + " " + $0.body).lowercased().contains(q) }
    }

    @discardableResult
    public func saveSnippet(_ snippet: Snippet) throws -> Snippet {
        try writer.write { db in
            var copy = snippet
            try copy.save(db)
            return copy
        }
    }

    public func deleteSnippet(id: Int64) throws {
        try writer.write { db in _ = try Snippet.deleteOne(db, key: id) }
    }

    public func recordSnippetUse(id: Int64) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE snippet SET useCount = useCount + 1 WHERE id = ?", arguments: [id])
        }
    }
}

// MARK: - Notes

extension AppDatabase {
    /// Pinned notes first, then the most recently edited.
    public func notes(matching query: String = "") throws -> [Note] {
        try writer.read { db in
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return try Note.order(Column("pinned").desc, Column("updatedAt").desc).fetchAll(db)
            }
            guard let pattern = FTS5Pattern(matchingAllPrefixesIn: trimmed) else { return [] }
            return try Note.fetchAll(db, sql: """
                SELECT note.* FROM note JOIN note_ft ON note_ft.rowid = note.id AND note_ft MATCH ?
                ORDER BY note.pinned DESC, note.updatedAt DESC
                """, arguments: [pattern])
        }
    }

    /// Adds a note, unless the text is blank.
    @discardableResult
    public func addNote(_ body: String, at date: Date = Date()) throws -> Note? {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return try writer.write { db in
            var note = Note(body: trimmed, createdAt: date, updatedAt: date)
            try note.insert(db)
            return note
        }
    }

    public func updateNote(id: Int64, body: String, at date: Date = Date()) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE note SET body = ?, updatedAt = ? WHERE id = ?", arguments: [body, date, id])
        }
    }

    public func setNotePinned(_ pinned: Bool, id: Int64) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE note SET pinned = ? WHERE id = ?", arguments: [pinned, id])
        }
    }

    public func deleteNote(id: Int64) throws {
        try writer.write { db in _ = try Note.deleteOne(db, key: id) }
    }

    public func note(id: Int64) throws -> Note? {
        try writer.read { db in try Note.fetchOne(db, key: id) }
    }
}
