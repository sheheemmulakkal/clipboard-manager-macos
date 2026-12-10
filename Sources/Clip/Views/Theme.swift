import AppKit
import ClipCore
import SwiftUI

extension Color {
    /// Clip's one accent: warm amber unless the user picked another.
    static var clipAccent: Color {
        let choice = UserDefaults.standard.string(forKey: "accent").flatMap(AccentChoice.init(rawValue:)) ?? .amber
        return Color(hex: choice.hex)
    }

    init(_ value: ColorValue) {
        self.init(.sRGB, red: Double(value.red) / 255, green: Double(value.green) / 255,
                  blue: Double(value.blue) / 255, opacity: value.alpha)
    }

    init(hex: String) {
        let value = ColorValue(parsing: hex) ?? ColorValue(red: 128, green: 128, blue: 128)
        self.init(value)
    }
}

/// Filled amber button: the main action.
struct AccentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color(red: 0.11, green: 0.11, blue: 0.12))
            .padding(.horizontal, 16)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.clipAccent.opacity(configuration.isPressed ? 0.8 : 1)))
            .contentShape(Rectangle())
    }
}

/// Quiet tinted button: secondary actions.
struct SoftButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(configuration.isPressed ? 0.12 : 0.06)))
            .contentShape(Rectangle())
    }
}

/// Behind-window blur for the shelf.
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
    }
}

/// Small caches so cards don't hit the disk or Launch Services on every redraw.
@MainActor
enum IconCache {
    private static var apps: [String: NSImage] = [:]
    private static let thumbnails = NSCache<NSString, NSImage>()

    static func appIcon(bundleID: String?) -> NSImage? {
        guard let bundleID else { return nil }
        if let cached = apps[bundleID] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        apps[bundleID] = icon
        return icon
    }

    static func thumbnail(_ name: String, store: ImageStore) -> NSImage? {
        if let cached = thumbnails.object(forKey: name as NSString) { return cached }
        let url = FileManager.default.fileExists(atPath: store.thumbnailURL(for: name).path)
            ? store.thumbnailURL(for: name) : store.url(for: name)
        guard let image = NSImage(contentsOf: url) else { return nil }
        thumbnails.setObject(image, forKey: name as NSString)
        return image
    }
}

/// A steady colour per tag, from the clip colour palette.
enum TagStyle {
    static func color(for tag: String) -> Color {
        let fixed: [String: ClipColor] = ["Work": .blue, "Personal": .green, "Security": .red, "Ideas": .purple, "Snippets": .orange]
        if let c = fixed[tag] { return Color(hex: c.hex) }
        let sum = tag.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        let all = ClipColor.allCases
        return Color(hex: all[sum % all.count].hex)
    }
}

enum RelativeTime {
    static func string(from date: Date, now: Date = Date()) -> String {
        let seconds = now.timeIntervalSince(date)
        switch seconds {
        case ..<60: return "Just now"
        case ..<3600: return "\(Int(seconds / 60)) min ago"
        case ..<86_400: return "\(Int(seconds / 3600)) hr ago"
        default:
            if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
            let days = Int(seconds / 86_400)
            if days < 7 { return "\(days) days ago" }
            if Calendar.current.isDate(date, equalTo: now, toGranularity: .year) {
                return date.formatted(.dateTime.month(.abbreviated).day())
            }
            return date.formatted(.dateTime.month(.abbreviated).day().year())
        }
    }

    static func countdown(to date: Date, now: Date) -> String {
        let s = max(0, Int(date.timeIntervalSince(now).rounded()))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
