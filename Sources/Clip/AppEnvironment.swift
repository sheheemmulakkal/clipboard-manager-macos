import AppKit
import ClipCore
import KeyboardShortcuts
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

/// Wires the pieces together: database, clipboard monitor, shelf, hotkeys, commands and windows.
@MainActor
final class AppEnvironment: ObservableObject {
    static let shared = AppEnvironment()

    nonisolated static let dataDirectory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Clip", isDirectory: true)
    nonisolated static var databaseURL: URL { dataDirectory.appendingPathComponent("clip.sqlite") }

    let settings = AppSettings.shared
    let dataDirectory = AppEnvironment.dataDirectory
    let db: AppDatabase
    let images: ImageStore
    let ingestor: ClipIngestor
    let monitor = ClipboardMonitor()
    let model: ShelfModel
    let shelf: ShelfController

    private var pruneTimer: Timer?
    private var settingsWindow: NSWindow?
    private var welcomeWindow: NSWindow?
    /// Something to tell the user once the app is up (e.g. the database was rebuilt).
    private var startupNotice: String?

    private init() {
        Log.start()
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.dataDirectory, withIntermediateDirectories: true)
        var notice: String?
        do {
            db = try AppDatabase.onDisk(at: Self.databaseURL)
        } catch {
            // A damaged database is set aside (not deleted) and Clip starts with a fresh one.
            Log.error("Database could not be opened: \(error)")
            let stamp = Date().formatted(.iso8601).replacingOccurrences(of: ":", with: "-")
            for suffix in ["", "-wal", "-shm"] {
                let url = URL(fileURLWithPath: Self.databaseURL.path + suffix)
                try? fm.moveItem(at: url, to: URL(fileURLWithPath: url.path + ".damaged-\(stamp)"))
            }
            do {
                db = try AppDatabase.onDisk(at: Self.databaseURL)
                notice = "Clip's history file was damaged, so it was set aside and a new one started. The old file is in Clip's data folder."
            } catch {
                Log.error("Fresh database failed too: \(error)")
                db = try! AppDatabase.inMemory()
                notice = "Clip couldn't open its data folder, so history won't be kept after quitting. See ~/Library/Logs/Clip."
            }
        }
        do {
            images = try ImageStore(directory: Self.dataDirectory.appendingPathComponent("Images", isDirectory: true))
        } catch {
            Log.error("Image folder failed: \(error)")
            images = try! ImageStore(directory: fm.temporaryDirectory.appendingPathComponent("Clip-Images"))
            notice = notice ?? "Clip couldn't open its image folder. Copied images won't be kept."
        }
        startupNotice = notice
        AppDatabase.restrictPermissions(of: Self.dataDirectory)
        ingestor = ClipIngestor(database: db, images: images)
        model = ShelfModel(db: db, images: images, settings: settings)
        shelf = ShelfController(model: model, db: db)
    }

    func start() {
        applySettings()
        settings.onChange = { [weak self] in self?.applySettings() }

        monitor.onCapture = { [weak self] capture, source in self?.handle(capture, source: source) }
        monitor.start()

        KeyboardShortcuts.onKeyUp(for: .toggleShelf) { [weak self] in self?.shelf.toggle() }
        KeyboardShortcuts.onKeyUp(for: .pasteNextFromStack) { [weak self] in self?.pasteNextFromStack() }
        KeyboardShortcuts.onKeyUp(for: .newQuickNote) { [weak self] in self?.shelf.show(focus: .composer) }

        // Commands from `Clip <command>` run in a second process.
        DistributedNotificationCenter.default().addObserver(
            forName: CommandRelay.notification, object: nil, queue: .main
        ) { note in
            let url = (note.userInfo?["url"] as? String).flatMap(URL.init(string:))
            let token = note.userInfo?["token"] as? String
            MainActor.assumeIsolated {
                // Only processes that can read the user's private token file may send commands.
                guard token == CommandRelay.currentToken, let url, let command = ClipCommand.from(url: url) else {
                    Log.info("Ignored a command without a valid token")
                    return
                }
                AppEnvironment.shared.run(command)
            }
        }

        CommandRelay.makeToken(in: dataDirectory)
        prune()
        removeOrphanImages()
        let timer = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.prune() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pruneTimer = timer

        if let startupNotice { Notifier.post(title: "Clip", body: startupNotice) }

        if !settings.onboarded || !Paster.isTrusted {
            showWelcome()
        }
    }

    private func applySettings() {
        monitor.isPaused = settings.paused
        monitor.ignoredBundleIDs = settings.ignoredBundleIDs
        NSApp.appearance = settings.appTheme.appearance
        objectWillChange.send()
    }

    // MARK: Commands

    /// A clip:// link can come from any app or web page, so commands that stop recording,
    /// clear history or quit ask first.
    func runFromLink(_ command: ClipCommand) {
        let question: String? = switch command {
        case .pause, .togglePause: "Pause clipboard recording?"
        case .clear: "Clear clipboard history?"
        case .quit: "Quit Clip?"
        case .reload: "Restart Clip?"
        default: nil
        }
        if let question {
            NSApp.activate()
            let alert = NSAlert()
            alert.messageText = question
            alert.informativeText = "Another app asked Clip to do this through a clip:// link."
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        run(command)
    }

    /// Carries out a command from the command line or a confirmed clip:// link.
    func run(_ command: ClipCommand) {
        Log.info("Command: \(command.urlPath ?? "?")")
        switch command {
        case .show: shelf.show()
        case .toggle: shelf.toggle()
        case .pause: settings.paused = true
        case .resume: settings.paused = false
        case .togglePause: settings.paused.toggle()
        case .clear: model.clearHistory()
        case .note(let text):
            if (try? db.addNote(text)) != nil {
                model.reload()
                Notifier.post(title: "Note saved", body: "Added to Quick notes.")
            }
        case .quit: NSApp.terminate(nil)
        case .reload: relaunch()
        case .start, .list, .help, .version: break
        }
    }

    private func relaunch() {
        let path = Bundle.main.bundlePath
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.1; done; /usr/bin/open \"$0\"",
                          path, String(ProcessInfo.processInfo.processIdentifier)]
        try? task.run()
        NSApp.terminate(nil)
    }

    // MARK: Capture

    private func handle(_ capture: PasteboardCapture, source: SourceApp) {
        if capture.isConcealed {
            guard settings.captureSecrets, case .text(let value) = capture.content else { return }
            model.addSecret(value, source: source)
            return
        }
        var source = source
        if case .image = capture.content,
           !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.screencaptureui").isEmpty {
            // ⌃⌘⇧3/4 copies through the screenshot tool, while another app is still frontmost.
            source = SourceApp(bundleID: "com.apple.screencaptureui", name: "Screenshot")
        }
        // Keys, tokens and passwords are treated like password-manager copies: held in memory,
        // hidden, forgotten after a while, never written to disk (unless the user opts in).
        if case .text(let text) = capture.content, !settings.saveDetectedSecrets,
           text.utf8.count <= settings.limits.maxTextBytes, ContentClassifier.classify(text) == .secret {
            if settings.captureSecrets { model.addSecret(text, source: source) }
            return
        }

        // Hashing, decoding and writing images is slow: do it off the main thread, in order.
        let ingestor = self.ingestor
        let limits = settings.limits
        let ocr = settings.ocrEnabled
        let captured = capture
        let from = source
        Self.ingestQueue.async {
            let result = Result { try ingestor.ingest(captured.content, source: from, rich: captured.rich, limits: limits) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    AppEnvironment.shared.finishIngest(result, source: from, ocr: ocr)
                }
            }
        }
    }

    private static let ingestQueue = DispatchQueue(label: "app.clip.ingest", qos: .userInitiated)

    private func finishIngest(_ result: Result<Clip, Error>, source: SourceApp, ocr: Bool) {
        switch result {
        case .success(let clip):
            model.didCapture(clip)
            if clip.kind == .image, clip.ocrText == nil, ocr, let id = clip.id, let name = clip.imageName {
                recognizeText(clipID: id, imageName: name)
            }
            if settings.historyLimit > 0, (clip.id ?? 0) % 25 == 0 { prune() }
        case .failure(IngestError.tooLarge):
            Log.info("Skipped a copy over the size limit from \(source.bundleID ?? "unknown app")")
            model.flash("Skipped a copy over the size limit")
        case .failure(let error):
            Log.error("Couldn't save clip: \(error.localizedDescription)")
        }
    }

    private func recognizeText(clipID: Int64, imageName: String) {
        let url = images.url(for: imageName)
        Task { [weak self] in
            let text = await OCRService.recognizeText(at: url)
            guard let self else { return }
            try? self.db.updateOCR(text ?? "", clipID: clipID)
            self.model.reload()
        }
    }

    func prune() {
        let limit = settings.historyLimit > 0 ? settings.historyLimit : nil
        let age = settings.retentionDays > 0 ? TimeInterval(settings.retentionDays) * 86_400 : nil
        guard limit != nil || age != nil else { return }
        if let removed = try? db.prune(maxCount: limit, maxAge: age) {
            Set(removed).subtracting(model.protectedImageNames).forEach(images.delete)
            if !removed.isEmpty { model.reload() }
        }
    }

    /// Image files left behind by a crash or an older version.
    private func removeOrphanImages() {
        guard let used = try? db.imageNamesInUse() else { return }
        let removed = images.removeOrphans(keeping: used)
        if removed > 0 { Log.info("Removed \(removed) unused image file(s)") }
    }

    func clearHistory() {
        model.clearHistory()
    }

    // MARK: Export and import

    func exportArchive() {
        shelf.hide()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Clip history \(Date().formatted(.iso8601.year().month().day())).json"
        panel.message = "The file holds your clips, notes and snippets unencrypted. Keep it somewhere private."
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let db = self.db, images = self.images
        Task.detached(priority: .userInitiated) {
            do {
                let data = try db.exportArchive(images: images)
                try data.write(to: url, options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                await MainActor.run { Notifier.post(title: "History exported", body: url.lastPathComponent) }
            } catch {
                await MainActor.run { AppEnvironment.shared.alert("Couldn't export history", error) }
            }
        }
    }

    func importArchive() {
        shelf.hide()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let db = self.db, images = self.images, folder = dataDirectory
        Task.detached(priority: .userInitiated) {
            do {
                let result = try db.importArchive(try Data(contentsOf: url), images: images)
                AppDatabase.restrictPermissions(of: folder)
                await MainActor.run {
                    AppEnvironment.shared.model.reload()
                    let done = NSAlert()
                    done.messageText = "History imported"
                    done.informativeText = "Added \(result.clips) clips, \(result.notes) notes, \(result.snippets) snippets and \(result.pinboards) pinboards."
                    done.runModal()
                }
            } catch {
                await MainActor.run { AppEnvironment.shared.alert("Couldn't import that file", error) }
            }
        }
    }

    func alert(_ title: String, _ error: Error) {
        Log.error("\(title): \(error)")
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.runModal()
    }

    // MARK: Paste stack and menu

    func pasteNextFromStack() {
        guard let clip = model.popStack(), let payload = model.payload(for: .clip(clip)) else {
            NSSound.beep()
            return
        }
        shelf.paste(payload, clip: clip)
    }

    /// Copies a clip from the menu bar menu (no paste: the menu has taken focus).
    func copyFromMenu(_ clip: Clip) {
        guard let payload = model.payload(for: .clip(clip)) else { return }
        Paster.write(payload)
        if let id = clip.id { try? db.recordUse(clipID: id) }
        model.reload()
    }

    // MARK: Windows

    func openSettings() {
        shelf.hide()
        if settingsWindow == nil {
            settingsWindow = makeWindow(title: "Clip Settings", size: NSSize(width: 640, height: 580),
                                        content: SettingsView().environmentObject(self).environmentObject(settings))
        }
        present(settingsWindow)
    }

    func showWelcome() {
        if welcomeWindow == nil {
            welcomeWindow = makeWindow(title: "Welcome to Clip", size: NSSize(width: 520, height: 560),
                                       content: WelcomeView { [weak self] in
                                           self?.settings.onboarded = true
                                           self?.welcomeWindow?.close()
                                       })
        }
        present(welcomeWindow)
    }

    private func present(_ window: NSWindow?) {
        guard let window else { return }
        if !window.isVisible { window.center() }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow<Content: View>(title: String, size: NSSize, content: Content) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = title
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: content)
        window.setContentSize(size)
        return window
    }
}

/// Desktop notifications for things the user should know about (errors, exports).
/// Never used for clipboard contents.
@MainActor
enum Notifier {
    static func post(title: String, body: String) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }
}

/// Passes commands from `Clip <command>` to the running app. Each launch writes a random token
/// to a file only the user can read; commands must carry it.
enum CommandRelay {
    static let notification = Notification.Name("app.clip.command")
    nonisolated(unsafe) private(set) static var currentToken: String?

    static func tokenURL(in folder: URL) -> URL { folder.appendingPathComponent("command-token") }

    static func makeToken(in folder: URL) {
        let token = UUID().uuidString + UUID().uuidString
        let url = tokenURL(in: folder)
        try? FileManager.default.removeItem(at: url)
        FileManager.default.createFile(atPath: url.path, contents: Data(token.utf8), attributes: [.posixPermissions: 0o600])
        currentToken = token
    }

    static func send(_ url: URL, folder: URL) {
        let token = (try? String(contentsOf: tokenURL(in: folder), encoding: .utf8)) ?? ""
        DistributedNotificationCenter.default().postNotificationName(
            notification, object: nil, userInfo: ["url": url.absoluteString, "token": token], deliverImmediately: true)
    }
}
