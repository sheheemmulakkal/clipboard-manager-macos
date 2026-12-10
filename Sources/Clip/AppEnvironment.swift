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
            MainActor.assumeIsolated {
                if let url, let command = ClipCommand.from(url: url) { AppEnvironment.shared.run(command) }
            }
        }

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

    /// Carries out a command from the command line or a clip:// link.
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
        task.arguments = ["-c", "sleep 0.6; /usr/bin/open \"$0\"", path]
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
        do {
            let clip = try ingestor.ingest(capture.content, source: source, rich: capture.rich, limits: settings.limits)
            model.didCapture(clip)
            if clip.kind == .image, clip.ocrText == nil, settings.ocrEnabled, let id = clip.id, let name = clip.imageName {
                recognizeText(clipID: id, imageName: name)
            }
            if settings.historyLimit > 0, (clip.id ?? 0) % 25 == 0 { prune() }
        } catch IngestError.tooLarge {
            Log.info("Skipped a copy over the size limit from \(source.bundleID ?? "unknown app")")
            model.flash("Skipped a copy over the size limit")
        } catch {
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
            let used = (try? db.imageNamesInUse()) ?? []
            Set(removed).subtracting(used).forEach(images.delete)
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
        do {
            let data = try db.exportArchive(images: images)
            try data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            Notifier.post(title: "History exported", body: url.lastPathComponent)
        } catch {
            alert("Couldn't export history", error)
        }
    }

    func importArchive() {
        shelf.hide()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let result = try db.importArchive(try Data(contentsOf: url), images: images)
            AppDatabase.restrictPermissions(of: dataDirectory)
            model.reload()
            let summary = "Added \(result.clips) clips, \(result.notes) notes, \(result.snippets) snippets and \(result.pinboards) pinboards."
            let done = NSAlert()
            done.messageText = "History imported"
            done.informativeText = summary
            done.runModal()
        } catch {
            alert("Couldn't import that file", error)
        }
    }

    private func alert(_ title: String, _ error: Error) {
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

/// Passes commands from `Clip <command>` to the running app.
enum CommandRelay {
    static let notification = Notification.Name("app.clip.command")

    static func send(_ url: URL) {
        DistributedNotificationCenter.default().postNotificationName(
            notification, object: nil, userInfo: ["url": url.absoluteString], deliverImmediately: true)
    }
}
