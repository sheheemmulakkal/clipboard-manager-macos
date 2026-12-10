import AppKit
import ClipCore
import KeyboardShortcuts
import SwiftUI

/// Wires the pieces together: database, clipboard monitor, shelf, hotkeys and windows.
@MainActor
final class AppEnvironment: ObservableObject {
    static let shared = AppEnvironment()

    let settings = AppSettings.shared
    let dataDirectory: URL
    let db: AppDatabase
    let images: ImageStore
    let ingestor: ClipIngestor
    let monitor = ClipboardMonitor()
    let model: ShelfModel
    let shelf: ShelfController

    private var pruneTimer: Timer?
    private var settingsWindow: NSWindow?
    private var welcomeWindow: NSWindow?

    private init() {
        dataDirectory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Clip", isDirectory: true)
        do {
            db = try AppDatabase.onDisk(at: dataDirectory.appendingPathComponent("clip.sqlite"))
            images = try ImageStore(directory: dataDirectory.appendingPathComponent("Images", isDirectory: true))
        } catch {
            fatalError("Clip couldn't open its data folder at \(dataDirectory.path): \(error)")
        }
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

        prune()
        let timer = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.prune() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pruneTimer = timer

        if !settings.onboarded || !Paster.isTrusted {
            showWelcome()
        }
    }

    private func applySettings() {
        monitor.isPaused = settings.paused
        monitor.ignoredBundleIDs = settings.ignoredBundleIDs
        objectWillChange.send()
    }

    // MARK: Capture

    private func handle(_ capture: PasteboardCapture, source: SourceApp) {
        if capture.isConcealed {
            guard settings.captureSecrets, case .text(let value) = capture.content else { return }
            model.addSecret(value, source: source)
            return
        }
        do {
            let clip = try ingestor.ingest(capture.content, source: source)
            model.didCapture(clip)
            if clip.kind == .image, clip.ocrText == nil, settings.ocrEnabled, let id = clip.id, let name = clip.imageName {
                recognizeText(clipID: id, imageName: name)
            }
            if settings.historyLimit > 0, (clip.id ?? 0) % 25 == 0 { prune() }
        } catch {
            NSLog("Clip: couldn't save clip: \(error.localizedDescription)")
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
            removed.forEach(images.delete)
            if !removed.isEmpty { model.reload() }
        }
    }

    func clearHistory() {
        if let removed = try? db.clearHistory() {
            removed.forEach(images.delete)
        }
        model.reload()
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
            settingsWindow = makeWindow(title: "Clip Settings", size: NSSize(width: 620, height: 520),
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
