import AppKit
import ClipCore
import SwiftUI

/// A floating panel that takes keyboard input without activating Clip, so the app the user
/// was typing in stays frontmost and receives the paste.
final class ShelfPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 400),
                   styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Shows and hides the shelf, handles its keyboard, and performs pastes.
@MainActor
final class ShelfController: NSObject, NSWindowDelegate {
    let model: ShelfModel
    private let db: AppDatabase
    private var panel: ShelfPanel?
    private var keyMonitor: Any?
    private var isHiding = false

    init(model: ShelfModel, db: AppDatabase) {
        self.model = model
        self.db = db
        super.init()
        model.onPaste = { [weak self] payload, clip, plain in self?.paste(payload, clip: clip, plain: plain) }
        model.onDismiss = { [weak self] in self?.hide() }
    }

    var isVisible: Bool { panel?.isVisible == true && !isHiding }

    func toggle() {
        isVisible ? hide() : show()
    }

    func show(focus: FocusField? = .search) {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        model.willShow(focus: focus)

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let width = min(visible.width - 32, 1480)
        let height = min(AppSettings.shared.size.panelHeight, visible.height - 24)
        let target = NSRect(x: visible.midX - width / 2, y: visible.minY + 12, width: width, height: height)

        isHiding = false
        if !panel.isVisible {
            panel.setFrame(target.offsetBy(dx: 0, dy: -18), display: false)
            panel.alphaValue = 0
        }
        panel.orderFrontRegardless()
        panel.makeKey()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(target, display: true)
            panel.animator().alphaValue = 1
        }
        panel.invalidateShadow()
        installKeyMonitor()
    }

    func hide() {
        guard let panel, panel.isVisible, !isHiding else { return }
        isHiding = true
        model.flushNoteSave()
        removeKeyMonitor()
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isHiding else { return }
                panel.orderOut(nil)
                self.isHiding = false
            }
        })
    }

    private func makePanel() -> ShelfPanel {
        let panel = ShelfPanel()
        let host = NSHostingView(rootView: ShelfRootView(model: model))
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        panel.delegate = self
        return panel
    }

    // MARK: Pasting

    /// Hides the shelf, writes the clip, then types ⌘V into the app underneath. With "keep open"
    /// on, the shelf comes back afterwards without taking the keyboard.
    func paste(_ payload: PastePayload, clip: Clip?, plain: Bool = false) {
        let wasVisible = isVisible
        if wasVisible {
            panel?.orderOut(nil)
            isHiding = false
            removeKeyMonitor()
            model.flushNoteSave()
        }
        if let id = clip?.id { try? db.recordUse(clipID: id) }
        if !Paster.paste(payload, plain: plain) {
            model.flash("Copied — allow Accessibility so Clip can paste for you")
        }
        model.reload()
        if wasVisible, AppSettings.shared.keepOpen {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, let panel = self.panel else { return }
                panel.orderFrontRegardless()
                self.installKeyMonitor()
            }
        }
    }

    // MARK: NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let panel = self.panel, !panel.isKeyWindow, !AppSettings.shared.keepOpen else { return }
            // A menu or sheet of our own doesn't count as leaving the shelf.
            if let key = NSApp.keyWindow, key.parent === panel || key.sheetParent === panel { return }
            self.hide()
        }
    }

    // MARK: Keyboard

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            return self.handle(event) ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    private enum Key {
        static let escape: UInt16 = 53, left: UInt16 = 123, right: UInt16 = 124
        static let `return`: UInt16 = 36, enter: UInt16 = 76, delete: UInt16 = 51
        static let forwardDelete: UInt16 = 117, home: UInt16 = 115, end: UInt16 = 119, space: UInt16 = 49
    }

    /// Returns true when the shelf used the key.
    private func handle(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let command = mods.contains(.command)

        let option = mods.contains(.option)
        let shift = mods.contains(.shift)
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        // The clip editor: keys belong to its fields; Esc cancels, ⌘↵ saves.
        if model.editor != nil {
            if event.keyCode == Key.escape { model.closeEditor(); return true }
            if command, event.keyCode == Key.return || event.keyCode == Key.enter { model.saveEditor(); return true }
            return false
        }

        // While writing a note, keys belong to the text; Esc steps out.
        switch model.focusField {
        case .composer, .noteEditor, .pinboardName, .editor:
            if event.keyCode == Key.escape {
                if model.focusField == .pinboardName { model.newPinboardName = nil }
                if model.focusField == .noteEditor { model.closeNote() } else { model.focusField = .search }
                return true
            }
            return false
        case .search, .none:
            break
        }

        // ⌥1–9 pastes at any time; 1–9 alone right after opening, before anything is typed.
        if let digit = Int(chars), (1...9).contains(digit), event.keyCode != Key.space {
            if option || command || (mods.isDisjoint(with: [.control, .shift]) && model.digitsPaste) {
                model.paste(at: digit - 1)
                return true
            }
        }

        switch event.keyCode {
        case Key.escape:
            if model.previewOpen { model.previewOpen = false }
            else if model.editingNoteID != nil { model.closeNote() }
            else if !model.query.isEmpty { model.query = "" }
            else if model.searchMode { model.searchMode = false }
            else { hide() }
            return true
        case Key.left where !command:
            model.moveSelection(by: -1)
            return true
        case Key.right where !command:
            model.moveSelection(by: 1)
            return true
        case Key.home:
            model.selectFirst()
            return true
        case Key.end:
            model.selectLast()
            return true
        case Key.space where model.query.isEmpty && mods.isEmpty:
            model.togglePreview()
            return true
        case Key.return, Key.enter:
            if command { return false }
            model.pasteSelected(plain: shift || option)
            return true
        case Key.delete where command && model.query.isEmpty:
            model.deleteSelected()
            return true
        case Key.forwardDelete where model.query.isEmpty:
            model.deleteSelected()
            return true
        default:
            break
        }

        if chars == "/", mods.isEmpty, model.query.isEmpty, !model.searchMode {
            model.searchMode = true
            model.focusField = .search
            return true
        }

        guard command else { return false }
        switch chars {
        case "f", "k":
            model.searchMode = true
            model.focusField = .search
            return true
        case "e": model.editSelected(); return true
        case "y": model.togglePreview(); return true
        case "n": model.focusField = .composer; return true
        case "p": model.togglePinSelected(); return true
        case "c":
            // ⌘C on the shelf copies the selected clip without pasting.
            if let item = model.selected, model.focusField != .search || model.query.isEmpty {
                model.copyItem(item)
                return true
            }
            return false
        case ",": AppEnvironment.shared.openSettings(); return true
        default: return false
        }
    }
}
