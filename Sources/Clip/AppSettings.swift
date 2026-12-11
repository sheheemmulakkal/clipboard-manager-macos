import AppKit
import ClipCore
import Foundation
import KeyboardShortcuts
import ServiceManagement

extension KeyboardShortcuts.Name {
    static let toggleShelf = Self("toggleShelf", default: .init(.v, modifiers: [.command, .shift]))
    static let pasteNextFromStack = Self("pasteNextFromStack", default: .init(.v, modifiers: [.command, .control]))
    static let newQuickNote = Self("newQuickNote", default: .init(.n, modifiers: [.command, .option, .shift]))
}

/// An app whose copies Clip never records.
struct IgnoredApp: Codable, Hashable, Identifiable {
    var bundleID: String
    var name: String
    var id: String { bundleID }

    /// Password managers and keychains, skipped out of the box.
    static let defaults = [
        IgnoredApp(bundleID: "com.apple.keychainaccess", name: "Keychain Access"),
        IgnoredApp(bundleID: "com.apple.Passwords", name: "Passwords"),
        IgnoredApp(bundleID: "com.1password.1password", name: "1Password"),
        IgnoredApp(bundleID: "com.agilebits.onepassword7", name: "1Password 7"),
        IgnoredApp(bundleID: "com.bitwarden.desktop", name: "Bitwarden"),
        IgnoredApp(bundleID: "org.keepassxc.keepassxc", name: "KeePassXC"),
        IgnoredApp(bundleID: "in.sinew.Enpass-Desktop", name: "Enpass"),
    ]
}

enum AppTheme: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

enum ShelfSize: String, CaseIterable, Identifiable {
    case compact, regular, tall
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var cardSize: CGSize {
        switch self {
        case .compact: CGSize(width: 172, height: 172)
        case .regular: CGSize(width: 184, height: 196)
        case .tall: CGSize(width: 208, height: 236)
        }
    }
    /// Top bar + filter chips + card row + action bar.
    var panelHeight: CGFloat { 60 + 40 + cardSize.height + 30 + 66 }
}

enum AccentChoice: String, CaseIterable, Identifiable {
    case amber, orange, red, pink, purple, blue, teal, green
    var id: String { rawValue }
    var hex: String {
        switch self {
        case .amber: "#F2B544"
        case .orange: "#F76B15"
        case .red: "#E5484D"
        case .pink: "#D6409F"
        case .purple: "#8E4EC6"
        case .blue: "#3E63DD"
        case .teal: "#12A594"
        case .green: "#30A46C"
        }
    }
}

/// User preferences, stored in UserDefaults.
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private let defaults = UserDefaults.standard
    /// Called after any setting that affects capture, retention or the shelf changes.
    var onChange: (() -> Void)?

    /// Maximum clips kept in history (pinned and pinboard clips don't count). 0 = unlimited.
    @Published var historyLimit: Int { didSet { save(historyLimit, "historyLimit") } }
    /// Days of history kept. 0 = forever.
    @Published var retentionDays: Int { didSet { save(retentionDays, "retentionDays") } }
    /// Show passwords copied from password managers, in memory only, for a short time.
    @Published var captureSecrets: Bool { didSet { save(captureSecrets, "captureSecrets") } }
    @Published var secretLifetime: Int { didSet { save(secretLifetime, "secretLifetime") } }
    @Published var ocrEnabled: Bool { didSet { save(ocrEnabled, "ocrEnabled") } }
    /// Save copied keys, tokens and passwords to history like other text (off: memory only).
    @Published var saveDetectedSecrets: Bool { didSet { save(saveDetectedSecrets, "saveDetectedSecrets") } }
    @Published var paused: Bool { didSet { save(paused, "paused") } }
    @Published var onboarded: Bool { didSet { save(onboarded, "onboarded") } }
    @Published var theme: String { didSet { save(theme, "theme") } }
    @Published var accent: String { didSet { save(accent, "accent") } }
    @Published var shelfSize: String { didSet { save(shelfSize, "shelfSize") } }
    @Published var showTimestamps: Bool { didSet { save(showTimestamps, "showTimestamps") } }
    /// Keep the shelf open when clicking elsewhere and after pasting.
    @Published var keepOpen: Bool { didSet { save(keepOpen, "keepOpen") } }
    /// Typing 1–9 pastes while the search is empty.
    @Published var digitsPaste: Bool { didSet { save(digitsPaste, "digitsPaste") } }
    @Published var maxTextKB: Int { didSet { save(maxTextKB, "maxTextKB") } }
    /// Longest image side recorded, in pixels. 0 = any size.
    @Published var maxImageSide: Int { didSet { save(maxImageSide, "maxImageSide") } }
    /// Seconds during which "Clear history" can be undone.
    @Published var clearUndoSeconds: Int { didSet { save(clearUndoSeconds, "clearUndoSeconds") } }
    @Published var ignoredApps: [IgnoredApp] {
        didSet {
            defaults.set(try? JSONEncoder().encode(ignoredApps), forKey: "ignoredApps")
            onChange?()
        }
    }

    private init() {
        defaults.register(defaults: [
            "historyLimit": 1000, "retentionDays": 0, "captureSecrets": true, "secretLifetime": 60,
            "ocrEnabled": true, "paused": false, "onboarded": false, "theme": AppTheme.system.rawValue,
            "accent": AccentChoice.amber.rawValue, "shelfSize": ShelfSize.regular.rawValue,
            "showTimestamps": true, "keepOpen": false, "digitsPaste": true, "maxTextKB": 1024,
            "maxImageSide": 8192, "clearUndoSeconds": 5, "saveDetectedSecrets": false,
        ])
        historyLimit = defaults.integer(forKey: "historyLimit")
        retentionDays = defaults.integer(forKey: "retentionDays")
        captureSecrets = defaults.bool(forKey: "captureSecrets")
        secretLifetime = defaults.integer(forKey: "secretLifetime")
        ocrEnabled = defaults.bool(forKey: "ocrEnabled")
        saveDetectedSecrets = defaults.bool(forKey: "saveDetectedSecrets")
        paused = defaults.bool(forKey: "paused")
        onboarded = defaults.bool(forKey: "onboarded")
        theme = defaults.string(forKey: "theme") ?? AppTheme.system.rawValue
        accent = defaults.string(forKey: "accent") ?? AccentChoice.amber.rawValue
        shelfSize = defaults.string(forKey: "shelfSize") ?? ShelfSize.regular.rawValue
        showTimestamps = defaults.bool(forKey: "showTimestamps")
        keepOpen = defaults.bool(forKey: "keepOpen")
        digitsPaste = defaults.bool(forKey: "digitsPaste")
        maxTextKB = defaults.integer(forKey: "maxTextKB")
        maxImageSide = defaults.integer(forKey: "maxImageSide")
        clearUndoSeconds = defaults.integer(forKey: "clearUndoSeconds")

        var apps: [IgnoredApp]
        if let data = defaults.data(forKey: "ignoredApps"), let saved = try? JSONDecoder().decode([IgnoredApp].self, from: data) {
            apps = saved
        } else {
            apps = []
        }
        // Add the password managers once, on top of whatever the user already chose.
        if !defaults.bool(forKey: "ignoredAppsSeeded2") {
            for app in IgnoredApp.defaults where !apps.contains(where: { $0.bundleID == app.bundleID }) {
                apps.append(app)
            }
            defaults.set(true, forKey: "ignoredAppsSeeded2")
            defaults.set(try? JSONEncoder().encode(apps), forKey: "ignoredApps")
        }
        ignoredApps = apps
    }

    var ignoredBundleIDs: Set<String> { Set(ignoredApps.map(\.bundleID)) }
    var appTheme: AppTheme { AppTheme(rawValue: theme) ?? .system }
    var size: ShelfSize { ShelfSize(rawValue: shelfSize) ?? .regular }
    var limits: IngestLimits {
        IngestLimits(maxTextBytes: max(1, maxTextKB) * 1024, maxImageSide: maxImageSide > 0 ? maxImageSide : .max)
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                Log.error("Launch at login change failed: \(error.localizedDescription)")
            }
        }
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
        onChange?()
    }
}
