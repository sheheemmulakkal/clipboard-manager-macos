import AppKit
import ApplicationServices
import ClipCore

/// What gets written to the pasteboard when a clip is pasted or copied.
enum PastePayload {
    /// Text, with its formatted copy (RTF or HTML) when it had one.
    case text(String, rich: RichText?)
    case secret(String)
    case files([URL])
    case image(URL)

    static func plain(_ string: String) -> PastePayload { .text(string, rich: nil) }
}

/// Writes to the pasteboard and types ⌘V into the frontmost app.
@MainActor
enum Paster {
    /// Puts `payload` on the general pasteboard, marked as Clip's own so it isn't recorded again.
    /// `plain` drops the formatted copy, so the text takes the style of where it lands.
    static func write(_ payload: PastePayload, plain: Bool = false) {
        let pb = NSPasteboard.general
        pb.clearContents()
        switch payload {
        case .text(let string, let rich):
            pb.setString(string, forType: .string)
            if !plain, let rich {
                pb.setData(rich.data, forType: NSPasteboard.PasteboardType(rich.type))
            }
        case .secret(let string):
            pb.setString(string, forType: .string)
            pb.setString("", forType: PasteboardReader.concealedType)
        case .files(let urls):
            pb.writeObjects(urls as [NSURL])
        case .image(let url):
            if let image = NSImage(contentsOf: url) {
                pb.writeObjects([image])
            }
        }
        pb.setString("1", forType: PasteboardReader.ownType)
    }

    static var isTrusted: Bool { AXIsProcessTrusted() }
    private static var askedForTrust = false

    /// Shows the system prompt that sends the user to Accessibility settings.
    static func requestTrust() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Sends ⌘V to whichever app is frontmost. Needs Accessibility access.
    static func sendPasteKeystroke() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let vKey: CGKeyCode = 9
        let down = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    /// Writes the payload, then pastes it into the frontmost app after a short beat, so the
    /// shelf has gone and focus is back where the user was typing.
    /// Returns false when Accessibility access is missing (the payload is still copied).
    @discardableResult
    static func paste(_ payload: PastePayload, plain: Bool = false) -> Bool {
        write(payload, plain: plain)
        guard isTrusted else {
            // Ask once per launch; after that the shelf just says the clip was copied.
            if !askedForTrust {
                askedForTrust = true
                requestTrust()
            }
            return false
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            sendPasteKeystroke()
        }
        return true
    }
}
