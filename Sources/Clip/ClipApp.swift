import AppKit
import ClipCore
import KeyboardShortcuts
import SwiftUI

@main
struct ClipApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ObservedObject private var settings = AppSettings.shared

    init() {
        CommandLineEntry.handle()
    }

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

/// `Clip <command>`: prints help, version or history here, and hands everything else to the
/// running app. Runs before any window or capture starts.
enum CommandLineEntry {
    /// A command to run once this (first) instance has started, e.g. `Clip pause` when Clip wasn't running.
    nonisolated(unsafe) static var pending: ClipCommand?

    static func handle() {
        let command: ClipCommand
        switch ClipCommand.parse(Array(CommandLine.arguments.dropFirst())) {
        case .success(let c): command = c
        case .failure(let error):
            FileHandle.standardError.write(Data("Clip: \(error)\n".utf8))
            exit(2)
        }

        switch command {
        case .help:
            print(ClipCommand.usage)
            exit(0)
        case .version:
            print("Clip \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")")
            exit(0)
        case .list(let limit):
            do {
                let db = try AppDatabase.onDisk(at: AppEnvironment.databaseURL)
                print(ClipCommand.formatList(try db.clips(in: .history, limit: limit), limit: limit), terminator: "")
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("Clip: couldn't read history: \(error.localizedDescription)\n".utf8))
                exit(1)
            }
        default:
            break
        }

        // One Clip at a time: a second launch hands its command to the first and leaves.
        let me = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "app.clip.Clip")
            .filter { $0.processIdentifier != me && !$0.isTerminated }
        if !others.isEmpty {
            CommandRelay.send((command == .start ? ClipCommand.show : command).url!, folder: AppEnvironment.dataDirectory)
            exit(0)
        }

        switch command {
        case .quit, .reload:
            FileHandle.standardError.write(Data("Clip isn't running.\n".utf8))
            exit(1)
        case .start:
            break
        default:
            pending = command
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppEnvironment.shared.start()
            if let command = CommandLineEntry.pending {
                CommandLineEntry.pending = nil
                AppEnvironment.shared.run(command)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated {
            AppEnvironment.shared.shelf.show()
        }
        return false
    }

    /// clip://show, clip://toggle, clip://pause, clip://note?text=… (for Shortcuts, Raycast, scripts).
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            for url in urls {
                if let command = ClipCommand.from(url: url) { AppEnvironment.shared.runFromLink(command) }
            }
        }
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
        Toggle("Keep Shelf Open", isOn: $settings.keepOpen)
        Toggle(model.stackEnabled ? "Paste Stack (\(model.stack.count) queued)" : "Paste Stack", isOn: $model.stackEnabled)
        if model.stackEnabled {
            Button("Paste Next from Stack") { env.pasteNextFromStack() }
                .globalKeyboardShortcut(.pasteNextFromStack)
                .disabled(model.stack.isEmpty)
        }
        Button("Clear History") {
            env.clearHistory()
            env.shelf.show()
        }

        Divider()

        Menu("More") {
            Button("Export History…") { env.exportArchive() }
            Button("Import History…") { env.importArchive() }
            Divider()
            Button("Show Data Folder") { NSWorkspace.shared.activateFileViewerSelecting([env.dataDirectory]) }
            Button("Show Log") { NSWorkspace.shared.activateFileViewerSelecting([Log.url]) }
            Button("Restart Clip") { env.run(.reload) }
        }
        Button("Settings…") { env.openSettings() }
            .keyboardShortcut(",")
        Button("Quit Clip") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private func menuTitle(for clip: Clip) -> String {
        let base: String
        switch clip.kind {
        case .image: base = clip.displayTitle + (clip.sourceName.map { " from \($0)" } ?? "")
        case .file: base = clip.text
        case .secret: base = (clip.label ?? "Secret") + " " + ClipCardView.masked(clip.text)
        default:
            base = clip.label ?? clip.text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        }
        return base.count > 48 ? String(base.prefix(47)) + "…" : base
    }
}
