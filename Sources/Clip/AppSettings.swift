import AppKit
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
}

/// User preferences, stored in UserDefaults.
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private let defaults = UserDefaults.standard
    /// Called after any setting that affects capture or retention changes.
    var onChange: (() -> Void)?

    /// Maximum clips kept in history (pinned and pinboard clips don't count). 0 = unlimited.
    @Published var historyLimit: Int { didSet { save(historyLimit, "historyLimit") } }
    /// Days of history kept. 0 = forever.
    @Published var retentionDays: Int { didSet { save(retentionDays, "retentionDays") } }
    /// Show passwords copied from password managers, in memory only, for a short time.
    @Published var captureSecrets: Bool { didSet { save(captureSecrets, "captureSecrets") } }
    @Published var secretLifetime: Int { didSet { save(secretLifetime, "secretLifetime") } }
    @Published var ocrEnabled: Bool { didSet { save(ocrEnabled, "ocrEnabled") } }
    @Published var paused: Bool { didSet { save(paused, "paused") } }
    @Published var onboarded: Bool { didSet { save(onboarded, "onboarded") } }
    @Published var ignoredApps: [IgnoredApp] {
        didSet {
            defaults.set(try? JSONEncoder().encode(ignoredApps), forKey: "ignoredApps")
            onChange?()
        }
    }

    private init() {
        defaults.register(defaults: [
            "historyLimit": 1000,
            "retentionDays": 0,
            "captureSecrets": true,
            "secretLifetime": 60,
            "ocrEnabled": true,
            "paused": false,
            "onboarded": false,
        ])
        historyLimit = defaults.integer(forKey: "historyLimit")
        retentionDays = defaults.integer(forKey: "retentionDays")
        captureSecrets = defaults.bool(forKey: "captureSecrets")
        secretLifetime = defaults.integer(forKey: "secretLifetime")
        ocrEnabled = defaults.bool(forKey: "ocrEnabled")
        paused = defaults.bool(forKey: "paused")
        onboarded = defaults.bool(forKey: "onboarded")
        if let data = defaults.data(forKey: "ignoredApps"),
           let apps = try? JSONDecoder().decode([IgnoredApp].self, from: data) {
            ignoredApps = apps
        } else {
            ignoredApps = [IgnoredApp(bundleID: "com.apple.keychainaccess", name: "Keychain Access")]
        }
    }

    var ignoredBundleIDs: Set<String> { Set(ignoredApps.map(\.bundleID)) }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("Clip: launch at login change failed: \(error.localizedDescription)")
            }
        }
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
        onChange?()
    }
}
