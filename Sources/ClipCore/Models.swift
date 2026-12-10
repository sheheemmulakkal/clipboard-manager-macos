import Foundation
import GRDB

/// What a clip holds. Decided once, when the clip is captured.
public enum ClipKind: String, Codable, CaseIterable, Sendable {
    case text, link, color, code, image, file

    public var label: String {
        switch self {
        case .text: "Text"
        case .link: "Link"
        case .color: "Color"
        case .code: "Code"
        case .image: "Image"
        case .file: "File"
        }
    }
}

/// One item of clipboard history.
public struct Clip: Identifiable, Hashable, Codable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "clip"

    public var id: Int64?
    public var kind: ClipKind
    /// The text for text-like kinds; file names for files; empty for images.
    public var text: String
    /// Text recognised inside an image (searchable).
    public var ocrText: String?
    /// Newline-separated absolute paths, for `.file`.
    public var filePaths: String?
    /// File name (without extension) of the stored image, for `.image`.
    public var imageName: String?
    public var sourceBundleID: String?
    public var sourceName: String?
    public var contentHash: String
    public var createdAt: Date
    public var pinned: Bool
    public var pinboardID: Int64?
    public var useCount: Int

    public init(
        id: Int64? = nil, kind: ClipKind, text: String, ocrText: String? = nil,
        filePaths: String? = nil, imageName: String? = nil,
        sourceBundleID: String? = nil, sourceName: String? = nil,
        contentHash: String, createdAt: Date = Date(), pinned: Bool = false,
        pinboardID: Int64? = nil, useCount: Int = 0
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.ocrText = ocrText
        self.filePaths = filePaths
        self.imageName = imageName
        self.sourceBundleID = sourceBundleID
        self.sourceName = sourceName
        self.contentHash = contentHash
        self.createdAt = createdAt
        self.pinned = pinned
        self.pinboardID = pinboardID
        self.useCount = useCount
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    public var fileURLs: [URL] {
        (filePaths ?? "")
            .split(separator: "\n")
            .map { URL(fileURLWithPath: String($0)) }
    }

    /// Whether the clip has survived as more than history: pinned or on a pinboard.
    public var isKept: Bool { pinned || pinboardID != nil }
}

/// A named collection of clips, shown as its own tab.
public struct Pinboard: Identifiable, Hashable, Codable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "pinboard"

    public var id: Int64?
    public var name: String
    public var colorHex: String
    public var createdAt: Date

    public init(id: Int64? = nil, name: String, colorHex: String, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.createdAt = createdAt
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    /// Calm colours offered to new pinboards, in turn.
    public static let palette = ["#7FA7F0", "#E58F6B", "#8CC7A1", "#C79BE0", "#E3B95A", "#E88FA8"]
}

/// Reusable text the user saved on purpose.
public struct Snippet: Identifiable, Hashable, Codable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "snippet"

    public var id: Int64?
    public var title: String
    public var body: String
    public var useCount: Int
    public var createdAt: Date

    public init(id: Int64? = nil, title: String, body: String, useCount: Int = 0, createdAt: Date = Date()) {
        self.id = id
        self.title = title
        self.body = body
        self.useCount = useCount
        self.createdAt = createdAt
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}

/// A quick note. The first line is its title; `- [ ]` / `- [x]` lines are a checklist.
public struct Note: Identifiable, Hashable, Codable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "note"

    public var id: Int64?
    public var body: String
    public var pinned: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: Int64? = nil, body: String, pinned: Bool = false, createdAt: Date = Date(), updatedAt: Date = Date()) {
        self.id = id
        self.body = body
        self.pinned = pinned
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    public var title: String { NoteText.title(of: body) }
    public var preview: String { NoteText.preview(of: body) }
    public var progress: NoteText.Progress? { NoteText.progress(of: body) }
}

/// Where a capture came from.
public struct SourceApp: Sendable, Equatable {
    public var bundleID: String?
    public var name: String?

    public init(bundleID: String?, name: String?) {
        self.bundleID = bundleID
        self.name = name
    }

    public static let unknown = SourceApp(bundleID: nil, name: nil)
}
