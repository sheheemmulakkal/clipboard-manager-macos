import ClipCore
import Combine
import KeyboardShortcuts
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }
            AppearanceSettings().tabItem { Label("Appearance", systemImage: "paintbrush") }
            PrivacySettings().tabItem { Label("Privacy", systemImage: "hand.raised") }
            SnippetSettings().tabItem { Label("Snippets", systemImage: "text.quote") }
        }
        .padding(.top, 28)
        .frame(width: 640, height: 580)
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @EnvironmentObject var settings: AppSettings
    @State private var trusted = Paster.isTrusted
    private let timer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section("Shortcuts") {
                KeyboardShortcuts.Recorder("Open the shelf", name: .toggleShelf)
                KeyboardShortcuts.Recorder("New quick note", name: .newQuickNote)
                KeyboardShortcuts.Recorder("Paste next from stack", name: .pasteNextFromStack)
                Text("⇧⌘V is also “Paste and Match Style” in many apps. Pick another shortcut if you use that.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("History") {
                Picker("Keep up to", selection: $settings.historyLimit) {
                    Text("200 clips").tag(200)
                    Text("500 clips").tag(500)
                    Text("1,000 clips").tag(1000)
                    Text("5,000 clips").tag(5000)
                    Text("Unlimited").tag(0)
                }
                Picker("Forget clips after", selection: $settings.retentionDays) {
                    Text("Never").tag(0)
                    Text("1 day").tag(1)
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                    Text("90 days").tag(90)
                }
                Picker("Skip text larger than", selection: $settings.maxTextKB) {
                    Text("256 KB").tag(256)
                    Text("1 MB").tag(1024)
                    Text("5 MB").tag(5120)
                    Text("20 MB").tag(20480)
                }
                Picker("Skip images larger than", selection: $settings.maxImageSide) {
                    Text("4K (3840 px)").tag(3840)
                    Text("8K (8192 px)").tag(8192)
                    Text("Any size").tag(0)
                }
                Picker("Undo “Clear History” for", selection: $settings.clearUndoSeconds) {
                    Text("5 seconds").tag(5)
                    Text("10 seconds").tag(10)
                    Text("30 seconds").tag(30)
                }
                Text("Pinned clips and pinboards are always kept. Copying something again moves it to the front.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Shelf") {
                Toggle("Type 1–9 to paste right after opening", isOn: $settings.digitsPaste)
                Toggle("Keep the shelf open after pasting", isOn: $settings.keepOpen)
                Text("⌥1–9 pastes at any time. ⌘K or / searches instead, so digits go into the search.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Startup") {
                Toggle("Open Clip at login", isOn: Binding(get: { settings.launchAtLogin }, set: { settings.launchAtLogin = $0 }))
            }
            Section("Command line") {
                LabeledContent("Install") {
                    Button("Copy Command") {
                        let exe = Bundle.main.executableURL?.path ?? "/Applications/Clip.app/Contents/MacOS/Clip"
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("mkdir -p ~/.local/bin && ln -sf '\(exe)' ~/.local/bin/clip", forType: .string)
                        NSPasteboard.general.setString("1", forType: PasteboardReader.ownType)
                    }
                }
                Text("Paste it in Terminal, then use clip toggle, clip pause, clip list -n 5, clip note \"…\". Links like clip://toggle work from Shortcuts and launchers.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Pasting") {
                HStack {
                    Image(systemName: trusted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(trusted ? .green : .orange)
                    Text(trusted ? "Clip can paste into other apps." : "Allow Accessibility so Clip can paste for you. Until then, clips are copied and you press ⌘V.")
                    Spacer()
                    if !trusted {
                        Button("Open Settings") {
                            Paster.requestTrust()
                            Paster.openAccessibilitySettings()
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onReceive(timer) { _ in trusted = Paster.isTrusted }
    }
}

// MARK: - Appearance

private struct AppearanceSettings: View {
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        Form {
            Section("Look") {
                Picker("Theme", selection: $settings.theme) {
                    ForEach(AppTheme.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                LabeledContent("Accent") {
                    HStack(spacing: 8) {
                        ForEach(AccentChoice.allCases) { choice in
                            Button { settings.accent = choice.rawValue } label: {
                                Circle().fill(Color(hex: choice.hex)).frame(width: 20, height: 20)
                                    .overlay(Circle().strokeBorder(settings.accent == choice.rawValue ? Color.primary : .clear, lineWidth: 2).padding(-3))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(choice.rawValue.capitalized)
                            .accessibilityAddTraits(settings.accent == choice.rawValue ? .isSelected : [])
                        }
                    }
                }
            }
            Section("Shelf") {
                Picker("Card size", selection: $settings.shelfSize) {
                    ForEach(ShelfSize.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                Toggle("Show when each clip was copied", isOn: $settings.showTimestamps)
                Text("The shelf opens on the screen under the pointer.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Privacy

private struct PrivacySettings: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var env: AppEnvironment
    @State private var confirmClear = false

    var body: some View {
        Form {
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Everything stays on this Mac").fontWeight(.semibold)
                        Text("Clip never syncs, uploads or sends your clips or notes anywhere. Text in images is read on this Mac.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "lock.shield").foregroundStyle(Color.clipAccent)
                }
                Button("Show Data Folder in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([env.dataDirectory])
                }
                Text("History and images are readable only by your user account.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Capture") {
                Toggle("Pause capture", isOn: $settings.paused)
                Toggle("Find text in copied images", isOn: $settings.ocrEnabled)
                Toggle("Show passwords from password managers", isOn: $settings.captureSecrets)
                Toggle("Save keys and tokens to history", isOn: $settings.saveDetectedSecrets)
                Text("Off: copies that look like API keys, private keys or passwords are treated like password-manager copies: hidden, kept in memory only, and forgotten.")
                    .font(.caption).foregroundStyle(.secondary)
                if settings.captureSecrets {
                    Picker("Forget them after", selection: $settings.secretLifetime) {
                        Text("30 seconds").tag(30)
                        Text("1 minute").tag(60)
                        Text("2 minutes").tag(120)
                    }
                    Text("Passwords are held in memory only, shown hidden, and never written to disk.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Ignore these apps") {
                if settings.ignoredApps.isEmpty {
                    Text("Clip records copies from every app.").foregroundStyle(.secondary)
                }
                ForEach(settings.ignoredApps) { app in
                    HStack {
                        if let icon = IconCache.appIcon(bundleID: app.bundleID) {
                            Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                        }
                        Text(app.name)
                        Spacer()
                        Button("Remove") { settings.ignoredApps.removeAll { $0.id == app.id } }
                            .buttonStyle(.borderless)
                    }
                }
                Button("Add App…", action: addApp)
            }
            Section("Backup") {
                HStack {
                    Button("Export History…") { env.exportArchive() }
                    Button("Import History…") { env.importArchive() }
                }
                Text("A JSON file on this Mac, for moving to a new Mac. Passwords held in memory are never included. The file isn't encrypted.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Button("Clear History…", role: .destructive) { confirmClear = true }
                    .confirmationDialog("Clear clipboard history?", isPresented: $confirmClear) {
                        Button("Clear History", role: .destructive) { env.clearHistory() }
                    } message: {
                        Text("Pinned clips, pinboards, snippets and notes are kept. You can undo from the shelf for a few seconds.")
                    }
            }
        }
        .formStyle(.grouped)
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
                  !settings.ignoredApps.contains(where: { $0.bundleID == id }) else { continue }
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            settings.ignoredApps.append(IgnoredApp(bundleID: id, name: name))
        }
    }
}

// MARK: - Snippets

private struct SnippetSettings: View {
    @EnvironmentObject var env: AppEnvironment
    @State private var snippets: [Snippet] = []
    @State private var selection: Int64?
    @State private var title = ""
    @State private var body_ = ""

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(snippets, selection: $selection) { snippet in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(snippet.title).lineLimit(1)
                        Text(snippet.useCount == 0 ? "Not used yet" : "Used \(snippet.useCount)×")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .tag(snippet.id ?? -1)
                }
                HStack {
                    Button { add() } label: { Image(systemName: "plus") }.accessibilityLabel("Add snippet")
                    Button { remove() } label: { Image(systemName: "minus") }
                        .accessibilityLabel("Delete snippet").disabled(selection == nil)
                    Spacer()
                }
                .buttonStyle(.borderless)
                .padding(8)
            }
            .frame(width: 200)
            Divider()
            if selection != nil {
                VStack(alignment: .leading, spacing: 10) {
                    TextField("Title", text: $title).textFieldStyle(.roundedBorder)
                    TextEditor(text: $body_)
                        .font(.system(size: 13, design: .monospaced))
                        .border(Color.primary.opacity(0.1))
                    HStack {
                        Text("Snippets show in the shelf’s Snippets tab.").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Save") { save() }.keyboardShortcut("s")
                    }
                }
                .padding()
            } else {
                Text("Select a snippet, or add one with +.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear(perform: load)
        .onChange(of: selection) { _, id in
            let s = snippets.first { $0.id == id }
            title = s?.title ?? ""
            body_ = s?.body ?? ""
        }
    }

    private func load() {
        snippets = (try? env.db.snippets()) ?? []
    }

    private func add() {
        if let s = try? env.db.saveSnippet(Snippet(title: "New snippet", body: "")) {
            load()
            selection = s.id
        }
    }

    private func save() {
        guard var s = snippets.first(where: { $0.id == selection }) else { return }
        s.title = title.isEmpty ? "Untitled" : title
        s.body = body_
        _ = try? env.db.saveSnippet(s)
        load()
        env.model.reload()
    }

    private func remove() {
        guard let id = selection else { return }
        try? env.db.deleteSnippet(id: id)
        selection = nil
        load()
        env.model.reload()
    }
}
