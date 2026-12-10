import Foundation
import GRDB

/// What a clip holds. Decided once, when the clip is captured.
public enum ClipKind: String, Codable, CaseIterable, Sendable {
    case text, link, email, path, shell, code, color, secret, image, file

    public var label: String {
        switch self {
        case .text: "Text"
        case .link: "Link"
        case .email: "Email"
        case .path: "Path"
        case .shell: "Shell"
        case .code: "Code"
        case .color: "Color"
        case .secret: "Secret"
        case .image: "Image"
        case .file: "File"
        }
    }

    /// Kinds whose content is text the user can edit and paste as text.
    public var isTextual: Bool { self != .image && self != .file }
}

/// The eight colours a clip can be tinted with.
public enum ClipColor: String, Codable, CaseIterable, Sendable {
    case red, orange, yellow, green, teal, blue, purple, pink

    public var hex: String {
        switch self {
        case .red: "#E5484D"
        case .orange: "#F76B15"
        case .yellow: "#F2B544"
        case .green: "#30A46C"
        case .teal: "#12A594"
        case .blue: "#3E63DD"
        case .purple: "#8E4EC6"
        case .pink: "#D6409F"
        }
    }

    public var name: String { rawValue.capitalized }
}

/// Labels offered before the user has made any of their own.
public enum ClipTags {
    public static let suggested = ["Work", "Personal", "Security", "Ideas", "Snippets"]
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
    /// A title the user gave the clip.
    public var label: String?
    /// One tag, shown as a pill and offered as a filter.
    public var tag: String?
    /// Tint colour, a `ClipColor` raw value.
    public var colorName: String?
    /// Longer text the user attached (searchable).
    public var note: String?
    /// The formatted version of copied text: its pasteboard type (RTF or HTML) and bytes.
    public var richType: String?
    public var richData: Data?
    public var pixelWidth: Int?
    public var pixelHeight: Int?

    public init(
        id: Int64? = nil, kind: ClipKind, text: String, ocrText: String? = nil,
        filePaths: String? = nil, imageName: String? = nil,
        sourceBundleID: String? = nil, sourceName: String? = nil,
        contentHash: String, createdAt: Date = Date(), pinned: Bool = false,
        pinboardID: Int64? = nil, useCount: Int = 0,
        label: String? = nil, tag: String? = nil, colorName: String? = nil, note: String? = nil,
        richType: String? = nil, richData: Data? = nil, pixelWidth: Int? = nil, pixelHeight: Int? = nil
    ) {
        self.label = label
        self.tag = tag
        self.colorName = colorName
        self.note = note
        self.richType = richType
        self.richData = richData
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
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

    public var color: ClipColor? { colorName.flatMap(ClipColor.init(rawValue:)) }

    /// Screenshots come from macOS's screenshot tools.
    public var isScreenshot: Bool {
        kind == .image && (sourceBundleID?.hasPrefix("com.apple.screencapture") == true
            || sourceBundleID == "com.apple.screenshot.launcher")
    }

    /// The user's label, or the kind ("Screenshot" for screenshots).
    public var displayTitle: String {
        if let label, !label.trimmingCharacters(in: .whitespaces).isEmpty { return label }
        return isScreenshot ? "Screenshot" : kind.label
    }

    /// "2880 × 1800 · PNG" for images.
    public var dimensionsText: String? {
        guard let pixelWidth, let pixelHeight else { return nil }
        return "\(pixelWidth) × \(pixelHeight) · PNG"
    }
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
