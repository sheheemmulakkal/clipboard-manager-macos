import AppKit
import Foundation
import Vision

/// Copied images, kept as PNG files with a small thumbnail beside each.
public final class ImageStore: Sendable {
    public let directory: URL
    public static let thumbnailSide: CGFloat = 480

    public init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public func url(for name: String) -> URL { directory.appendingPathComponent(Self.safe(name) + ".png") }
    public func thumbnailURL(for name: String) -> URL { directory.appendingPathComponent(Self.safe(name) + "_t.png") }

    /// Stored names are hashes; this keeps any other name (say, from an imported file) inside the folder.
    public static func isValidName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 64 && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    private static func safe(_ name: String) -> String {
        isValidName(name) ? name : "invalid-" + ContentHash.of(Data(name.utf8)).prefix(16)
    }
    public func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: url(for: name).path) }

    @discardableResult
    public func save(_ data: Data, name: String) throws -> CGSize {
        guard let rep = NSBitmapImageRep(data: data) else { throw CocoaError(.fileWriteUnknown) }
        return try save(rep, name: name)
    }

    /// Writes the image and its thumbnail, private to the user. Returns its pixel size.
    @discardableResult
    public func save(_ rep: NSBitmapImageRep, name: String) throws -> CGSize {
        guard let png = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: url(for: name), options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url(for: name).path)
        if let thumb = Self.thumbnail(of: rep) {
            try thumb.write(to: thumbnailURL(for: name), options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: thumbnailURL(for: name).path)
        }
        return CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
    }

    /// Names of every stored image (without extension), thumbnails excluded.
    public func storedNames() -> Set<String> {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return Set(files.filter { $0.hasSuffix(".png") && !$0.hasSuffix("_t.png") }.map { String($0.dropLast(4)) })
    }

    /// Deletes stored images no clip refers to any more. Returns how many were removed.
    @discardableResult
    public func removeOrphans(keeping used: Set<String>) -> Int {
        let orphans = storedNames().subtracting(used)
        orphans.forEach(delete)
        return orphans.count
    }

    /// Pixel size of the stored image.
    public func pixelSize(of name: String) -> CGSize? {
        guard let rep = NSImageRep(contentsOf: url(for: name)) else { return nil }
        return CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
    }

    public func delete(_ name: String) {
        try? FileManager.default.removeItem(at: url(for: name))
        try? FileManager.default.removeItem(at: thumbnailURL(for: name))
    }

    private static func thumbnail(of rep: NSBitmapImageRep) -> Data? {
        let w = CGFloat(rep.pixelsWide), h = CGFloat(rep.pixelsHigh)
        guard w > 0, h > 0 else { return nil }
        let scale = min(1, thumbnailSide / max(w, h))
        let size = NSSize(width: (w * scale).rounded(), height: (h * scale).rounded())
        guard let out = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
        NSGraphicsContext.current?.imageInterpolation = .high
        rep.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        return out.representation(using: .png, properties: [:])
    }
}

/// Finds text inside images, on this Mac, with Apple's Vision framework.
public enum OCRService {
    public static func recognizeText(at url: URL) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                let handler = VNImageRequestHandler(url: url)
                do {
                    try handler.perform([request])
                    let text = (request.results ?? [])
                        .compactMap { $0.topCandidates(1).first?.string }
                        .joined(separator: "\n")
                    continuation.resume(returning: text.isEmpty ? nil : text)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
