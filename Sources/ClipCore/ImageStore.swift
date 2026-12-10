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

    public func url(for name: String) -> URL { directory.appendingPathComponent(name + ".png") }
    public func thumbnailURL(for name: String) -> URL { directory.appendingPathComponent(name + "_t.png") }
    public func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: url(for: name).path) }

    public func save(_ data: Data, name: String) throws {
        guard let rep = NSBitmapImageRep(data: data), let png = rep.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try png.write(to: url(for: name), options: .atomic)
        if let thumb = Self.thumbnail(of: rep) {
            try thumb.write(to: thumbnailURL(for: name), options: .atomic)
        }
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
