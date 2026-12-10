import AppKit
import ClipCore
import KeyboardShortcuts
import SwiftUI

@main
struct ClipApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ObservedObject private var settings = AppSettings.shared

    var body: some Scene {
        MenuBarExtra {
            MenuBarContent(env: AppEnvironment.shared, model: AppEnvironment.shared.model, settings: settings)
        } label: {
            Image(systemName: settings.paused ? "clipboard" : "doc.on.clipboard")
                .accessibilityLabel("Clip")
        }
        .menuBarExtraStyle(.menu)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppEnvironment.shared.start()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated {
            AppEnvironment.shared.shelf.show()
        }
        return false
    }
}

struct MenuBarContent: View {
    let env: AppEnvironment
    @ObservedObject var model: ShelfModel
    @ObservedObject var settings: AppSettings

    var body: some View {
        Button("Open Shelf") { env.shelf.show() }
            .globalKeyboardShortcut(.toggleShelf)
        Button("New Quick Note") { env.shelf.show(focus: .composer) }
            .globalKeyboardShortcut(.newQuickNote)

        Divider()

        if model.recent.isEmpty {
            Text("Copy something to start your history")
        } else {
            Section("Recent — click to copy") {
                ForEach(model.recent.prefix(6)) { clip in
                    Button(menuTitle(for: clip)) { env.copyFromMenu(clip) }
                }
            }
        }

        Divider()

        Toggle("Pause Capture", isOn: $settings.paused)
        Toggle(model.stackEnabled ? "Paste Stack (\(model.stack.count) queued)" : "Paste Stack", isOn: $model.stackEnabled)
        if model.stackEnabled {
            Button("Paste Next from Stack") { env.pasteNextFromStack() }
                .globalKeyboardShortcut(.pasteNextFromStack)
                .disabled(model.stack.isEmpty)
        }

        Divider()

        Button("Settings…") { env.openSettings() }
            .keyboardShortcut(",")
        Button("Quit Clip") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private func menuTitle(for clip: Clip) -> String {
        let base: String
        switch clip.kind {
        case .image: base = "Image" + (clip.sourceName.map { " from \($0)" } ?? "")
        case .file: base = clip.text
        default: base = clip.text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        }
        return base.count > 48 ? String(base.prefix(47)) + "…" : base
    }
}
