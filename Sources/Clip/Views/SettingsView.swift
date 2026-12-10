import ClipCore
import Combine
import KeyboardShortcuts
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }
            PrivacySettings().tabItem { Label("Privacy", systemImage: "hand.raised") }
            SnippetSettings().tabItem { Label("Snippets", systemImage: "text.quote") }
        }
        .padding(.top, 28)
        .frame(width: 620, height: 520)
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
                Text("Pinned clips and pinboards are always kept.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Startup") {
                Toggle("Open Clip at login", isOn: Binding(get: { settings.launchAtLogin }, set: { settings.launchAtLogin = $0 }))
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
            }
            Section("Capture") {
                Toggle("Pause capture", isOn: $settings.paused)
                Toggle("Find text in copied images", isOn: $settings.ocrEnabled)
                Toggle("Show passwords from password managers", isOn: $settings.captureSecrets)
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
            Section {
                Button("Clear History…", role: .destructive) { confirmClear = true }
                    .confirmationDialog("Clear clipboard history?", isPresented: $confirmClear) {
                        Button("Clear History", role: .destructive) { env.clearHistory() }
                    } message: {
                        Text("Pinned clips, pinboards, snippets and notes are kept.")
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
