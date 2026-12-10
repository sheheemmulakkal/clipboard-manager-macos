import Foundation

/// A small log file at ~/Library/Logs/Clip/clip.log; the previous run's is kept as clip.log.1.
/// Clip never logs clipboard contents.
enum Log {
    static let directory = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Logs/Clip", isDirectory: true)
    static let url = directory.appendingPathComponent("clip.log")

    private static let queue = DispatchQueue(label: "app.clip.log")
    nonisolated(unsafe) private static var handle: FileHandle?

    /// Starts a new log for this run, keeping the previous one.
    static func start() {
        queue.sync {
            let fm = FileManager.default
            try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
            let previous = directory.appendingPathComponent("clip.log.1")
            try? fm.removeItem(at: previous)
            try? fm.moveItem(at: url, to: previous)
            fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
            handle = try? FileHandle(forWritingTo: url)
        }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        info("Clip \(version) started on macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
    }

    static func info(_ message: String) { write("INFO", message) }
    static func error(_ message: String) { write("ERROR", message) }

    private static func write(_ level: String, _ message: String) {
        let line = "\(Date().formatted(.iso8601)) \(level) \(message)\n"
        queue.async {
            handle?.write(Data(line.utf8))
        }
        if level == "ERROR" { NSLog("Clip: %@", message) }
    }
}
