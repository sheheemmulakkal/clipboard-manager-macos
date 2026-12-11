import Foundation
import GRDB

/// A JSON backup of everything Clip keeps: clips (images inline), pinboards, snippets and notes.
/// Passwords held in memory are never part of it.
public struct ClipArchive: Codable, Sendable {
    public struct ArchivedClip: Codable, Sendable {
        public var clip: Clip
        /// PNG bytes for image clips.
        public var image: Data?
        /// The pinboard's name, since ids differ between Macs.
        public var pinboardName: String?
    }

    public var format = "clip-archive"
    public var version = 1
    public var exportedAt: Date
    public var clips: [ArchivedClip]
    public var pinboards: [Pinboard]
    public var snippets: [Snippet]
    public var notes: [Note]

    public struct ImportResult: Equatable, Sendable {
        public var clips = 0
        public var snippets = 0
        public var notes = 0
        public var pinboards = 0
    }
}

extension AppDatabase {
    public func exportArchive(images: ImageStore, at date: Date = Date()) throws -> Data {
        let (clips, boards, snippets, notes) = try writer.read { db in
            (try Clip.order(Column("createdAt")).fetchAll(db), try Pinboard.fetchAll(db),
             try Snippet.fetchAll(db), try Note.fetchAll(db))
        }
        let boardNames = Dictionary(uniqueKeysWithValues: boards.compactMap { b in b.id.map { ($0, b.name) } })
        let archived = clips.map { clip in
            ClipArchive.ArchivedClip(
                clip: clip,
                image: clip.imageName.flatMap { try? Data(contentsOf: images.url(for: $0)) },
                pinboardName: clip.pinboardID.flatMap { boardNames[$0] })
        }
        let archive = ClipArchive(exportedAt: date, clips: archived, pinboards: boards, snippets: snippets, notes: notes)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        encoder.dataEncodingStrategy = .base64
        return try encoder.encode(archive)
    }

    /// Merges a backup into this database. Clips already present (same content) keep their
    /// local copy; pinboards are matched by name.
    @discardableResult
    public func importArchive(_ data: Data, images: ImageStore) throws -> ClipArchive.ImportResult {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        decoder.dataDecodingStrategy = .base64
        let archive = try decoder.decode(ClipArchive.self, from: data)
        guard archive.format == "clip-archive" else { throw CocoaError(.fileReadCorruptFile) }

        // Image clips need a valid name and their image; others in the file are skipped.
        let clips = archive.clips.filter { item in
            guard let name = item.clip.imageName else { return item.clip.kind != .image }
            return ImageStore.isValidName(name) && (item.image != nil || images.exists(name))
        }
        for item in clips {
            if let name = item.clip.imageName, let png = item.image, !images.exists(name) {
                try images.save(png, name: name)
            }
        }

        return try writer.write { db in
            var result = ClipArchive.ImportResult()
            var boardIDs: [String: Int64] = [:]
            for board in try Pinboard.fetchAll(db) { if let id = board.id { boardIDs[board.name] = id } }
            for board in archive.pinboards where boardIDs[board.name] == nil {
                var copy = Pinboard(name: board.name, colorHex: board.colorHex, createdAt: board.createdAt)
                try copy.insert(db)
                boardIDs[board.name] = copy.id
                result.pinboards += 1
            }
            for item in clips {
                var clip = item.clip
                clip.id = nil
                clip.pinboardID = item.pinboardName.flatMap { boardIDs[$0] }
                if try Clip.filter(Column("contentHash") == clip.contentHash).fetchCount(db) == 0 {
                    try clip.insert(db)
                    result.clips += 1
                }
            }
            let existingSnippets = Set(try Snippet.fetchAll(db).map { $0.title + "\u{0}" + $0.body })
            for snippet in archive.snippets where !existingSnippets.contains(snippet.title + "\u{0}" + snippet.body) {
                var copy = snippet
                copy.id = nil
                try copy.insert(db)
                result.snippets += 1
            }
            let existingNotes = Set(try Note.fetchAll(db).map(\.body))
            for note in archive.notes where !existingNotes.contains(note.body) {
                var copy = note
                copy.id = nil
                try copy.insert(db)
                result.notes += 1
            }
            return result
        }
    }
}
