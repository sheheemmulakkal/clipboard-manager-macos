import Foundation
import GRDB

/// The app's SQLite database: clips, pinboards, snippets and notes, with full-text search.
public final class AppDatabase: Sendable {
    public let writer: any DatabaseWriter

    public init(_ writer: any DatabaseWriter) throws {
        self.writer = writer
        try Self.migrator.migrate(writer)
    }

    /// The database in `~/Library/Application Support/Clip/`.
    public static func onDisk(at url: URL) throws -> AppDatabase {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var config = Configuration()
        config.foreignKeysEnabled = true
        let pool = try DatabasePool(path: url.path, configuration: config)
        return try AppDatabase(pool)
    }

    /// A fresh database in memory, for tests and previews.
    public static func inMemory() throws -> AppDatabase {
        var config = Configuration()
        config.foreignKeysEnabled = true
        return try AppDatabase(DatabaseQueue(configuration: config))
    }

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()

        migrator.registerMigration("v1") { db in
            try db.create(table: "pinboard") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("name", .text).notNull()
                t.column("colorHex", .text).notNull()
                t.column("createdAt", .datetime).notNull()
            }

            try db.create(table: "clip") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("kind", .text).notNull()
                t.column("text", .text).notNull()
                t.column("ocrText", .text)
                t.column("filePaths", .text)
                t.column("imageName", .text)
                t.column("sourceBundleID", .text)
                t.column("sourceName", .text)
                t.column("contentHash", .text).notNull().unique()
                t.column("createdAt", .datetime).notNull().indexed()
                t.column("pinned", .boolean).notNull().defaults(to: false)
                t.column("pinboardID", .integer).references("pinboard", onDelete: .setNull)
                t.column("useCount", .integer).notNull().defaults(to: 0)
            }
            try db.create(virtualTable: "clip_ft", using: FTS5()) { t in
                t.synchronize(withTable: "clip")
                t.tokenizer = .unicode61()
                t.column("text")
                t.column("ocrText")
                t.column("sourceName")
            }

            try db.create(table: "snippet") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("title", .text).notNull()
                t.column("body", .text).notNull()
                t.column("useCount", .integer).notNull().defaults(to: 0)
                t.column("createdAt", .datetime).notNull()
            }

            try db.create(table: "note") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("body", .text).notNull()
                t.column("pinned", .boolean).notNull().defaults(to: false)
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull().indexed()
            }
            try db.create(virtualTable: "note_ft", using: FTS5()) { t in
                t.synchronize(withTable: "note")
                t.tokenizer = .unicode61()
                t.column("body")
            }
        }

        // Labels, tags, colours, notes on clips; formatted text; image sizes.
        migrator.registerMigration("v2") { db in
            try db.alter(table: "clip") { t in
                t.add(column: "label", .text)
                t.add(column: "tag", .text)
                t.add(column: "colorName", .text)
                t.add(column: "note", .text)
                t.add(column: "richType", .text)
                t.add(column: "richData", .blob)
                t.add(column: "pixelWidth", .integer)
                t.add(column: "pixelHeight", .integer)
            }
            try db.dropFTS5SynchronizationTriggers(forTable: "clip_ft")
            try db.drop(table: "clip_ft")
            try db.create(virtualTable: "clip_ft", using: FTS5()) { t in
                t.synchronize(withTable: "clip")
                t.tokenizer = .unicode61()
                t.column("text")
                t.column("ocrText")
                t.column("sourceName")
                t.column("label")
                t.column("tag")
                t.column("note")
            }
        }

        migrator.registerMigration("v3") { db in
            try db.create(index: "clip_on_pinned", on: "clip", columns: ["pinned", "createdAt"], ifNotExists: true)
            try db.create(index: "clip_on_tag", on: "clip", columns: ["tag"], ifNotExists: true)
            try db.create(index: "clip_on_createdAt", on: "clip", columns: ["createdAt"], ifNotExists: true)
        }

        return migrator
    }

    /// Makes the data folder and its files private to the user (0700 / 0600).
    public static func restrictPermissions(of directory: URL) {
        let fm = FileManager.default
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let items = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        for item in items {
            let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            try? fm.setAttributes([.posixPermissions: isDir ? 0o700 : 0o600], ofItemAtPath: item.path)
        }
    }
}
