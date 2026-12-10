import AppKit
import Foundation

/// Watches the general pasteboard. macOS has no change notification, so this checks
/// `changeCount` on a short timer, as every clipboard manager does.
@MainActor
public final class ClipboardMonitor {
    public var onCapture: ((PasteboardCapture, SourceApp) -> Void)?
    public var isPaused = false
    public var ignoredBundleIDs: Set<String> = []

    private let pasteboard: NSPasteboard
    private var lastChangeCount: Int
    private var timer: Timer?

    /// Set CLIP_DEBUG=1 to log every clipboard change.
    static let debug = ProcessInfo.processInfo.environment["CLIP_DEBUG"] == "1"

    public init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
        self.lastChangeCount = pasteboard.changeCount
    }

    public func start(interval: TimeInterval = 0.3) {
        stop()
        if Self.debug { NSLog("Clip monitor: started, changeCount \(pasteboard.changeCount), paused \(isPaused)") }
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer.tolerance = interval / 3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    public func poll() {
        let count = pasteboard.changeCount
        if Self.debug, count != lastChangeCount { NSLog("Clip monitor: changeCount \(lastChangeCount) -> \(count), types: \(pasteboard.types ?? [])") }
        guard count != lastChangeCount else { return }
        lastChangeCount = count
        guard !isPaused else { return }

        let app = NSWorkspace.shared.frontmostApplication
        if let id = app?.bundleIdentifier, ignoredBundleIDs.contains(id) { return }
        guard let capture = PasteboardReader.read(pasteboard) else { return }
        onCapture?(capture, SourceApp(bundleID: app?.bundleIdentifier, name: app?.localizedName))
    }
}

/// Clips queued for pasting one after another, oldest first.
public struct PasteStack: Equatable, Sendable {
    public private(set) var ids: [Int64] = []

    public init() {}

    public var isEmpty: Bool { ids.isEmpty }
    public var count: Int { ids.count }

    public mutating func push(_ id: Int64) {
        ids.removeAll { $0 == id }
        ids.append(id)
    }

    public mutating func popNext() -> Int64? {
        ids.isEmpty ? nil : ids.removeFirst()
    }

    public mutating func remove(_ id: Int64) {
        ids.removeAll { $0 == id }
    }

    public mutating func clear() { ids.removeAll() }

    /// 1-based position in the queue, for the numbered badge on a card.
    public func position(of id: Int64) -> Int? {
        ids.firstIndex(of: id).map { $0 + 1 }
    }
}
