import AppKit
import ClipCore
import SwiftUI

/// One card on the shelf.
struct ClipCardView: View {
    let item: ShelfItem
    let index: Int
    let isSelected: Bool
    let stackPosition: Int?
    let now: Date
    let images: ImageStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 14)
                .padding(.top, 12)
            content
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
            footer
                .padding(.horizontal, 14)
                .padding(.bottom, 11)
        }
        .frame(width: 184, height: 196)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(isSelected ? Color.clipAccent : Color.primary.opacity(0.08), lineWidth: isSelected ? 2 : 1))
        .shadow(color: .black.opacity(isSelected ? 0.16 : 0.05), radius: isSelected ? 14 : 3, y: isSelected ? 8 : 1)
        .offset(y: isSelected ? -4 : 0)
        .animation(.easeOut(duration: 0.15), value: isSelected)
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    // MARK: Parts

    private var header: some View {
        HStack(spacing: 6) {
            if let icon = IconCache.appIcon(bundleID: item.sourceBundleID) {
                Image(nsImage: icon).resizable().frame(width: 15, height: 15)
            }
            Text(item.kindLabel).font(.system(size: 11.5, weight: .semibold))
            Text(item.sourceName).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 2)
            if let stackPosition {
                Text("\(stackPosition)")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(Color(red: 0.11, green: 0.11, blue: 0.12))
                    .frame(minWidth: 18, minHeight: 18)
                    .background(Circle().fill(Color.clipAccent))
                    .accessibilityLabel("Paste stack position \(stackPosition)")
            } else if item.clip?.pinned == true {
                Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch item {
        case .clip(let clip):
            switch clip.kind {
            case .text:
                Text(clip.text).font(.system(size: 13)).lineSpacing(2).lineLimit(6)
            case .code:
                Text(clip.text)
                    .font(.system(size: 11, design: .monospaced))
                    .lineLimit(7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
            case .link:
                LinkContent(text: clip.text)
            case .color:
                ColorContent(text: clip.text)
            case .image:
                ImageContent(clip: clip, images: images)
            case .file:
                FileContent(clip: clip)
            }
        case .secret(let secret):
            VStack(alignment: .leading, spacing: 10) {
                Text("••••••••").font(.system(size: 20, weight: .medium, design: .monospaced)).tracking(3)
                Text("Hidden. Clears itself in \(RelativeTime.countdown(to: secret.expiresAt, now: now)), never saved to disk.")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).lineSpacing(1)
            }
        case .snippet(let snippet):
            VStack(alignment: .leading, spacing: 6) {
                Text(snippet.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(snippet.body).font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(5)
            }
        }
    }

    private var footer: some View {
        HStack {
            Text(timeText)
            Spacer()
            if index < 9 { Text("⌘\(index + 1)").fontWeight(.semibold) }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
    }

    private var timeText: String {
        switch item {
        case .clip(let c): RelativeTime.string(from: c.createdAt, now: now)
        case .secret(let s): RelativeTime.string(from: s.createdAt, now: now)
        case .snippet: "Snippet"
        }
    }

    private var accessibilityText: String {
        switch item {
        case .clip(let c):
            let body = c.kind == .image ? (c.ocrText.map { "image with text \($0)" } ?? "image") : c.text
            return "\(c.kind.label) from \(c.sourceName ?? "unknown app"): \(body)"
        case .secret: return "Hidden password"
        case .snippet(let s): return "Snippet \(s.title)"
        }
    }
}

private struct LinkContent: View {
    let text: String

    var body: some View {
        let url = URL(string: text)
        let host = (url?.host ?? text).replacingOccurrences(of: "www.", with: "")
        VStack(alignment: .leading, spacing: 8) {
            Text(String(host.prefix(1)).uppercased())
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color(nsColor: .windowBackgroundColor))
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary))
            Text(host).font(.system(size: 13.5, weight: .semibold)).lineLimit(2)
            Text(text).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
        }
    }
}

private struct ColorContent: View {
    let text: String

    var body: some View {
        let value = ColorValue(parsing: text)
        VStack(alignment: .leading, spacing: 8) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(value.map { Color($0) } ?? .gray)
                .frame(height: 78)
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.08)))
            Text(value?.hex ?? text).font(.system(size: 12.5, weight: .semibold, design: .monospaced))
            if let value {
                Text(value.rgbString).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
            }
        }
    }
}

private struct ImageContent: View {
    let clip: Clip
    let images: ImageStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let name = clip.imageName, let image = IconCache.thumbnail(name, store: images) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(maxWidth: .infinity)
                    .frame(height: 86)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)).frame(height: 86)
            }
            if let text = clip.ocrText, !text.isEmpty {
                Text("Text found: “\(text.replacingOccurrences(of: "\n", with: " "))”")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2)
            } else if clip.ocrText == nil {
                Text("Reading text…").font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
        }
    }
}

private struct FileContent: View {
    let clip: Clip

    var body: some View {
        let urls = clip.fileURLs
        HStack(alignment: .top, spacing: 12) {
            if let first = urls.first {
                Image(nsImage: NSWorkspace.shared.icon(forFile: first.path))
                    .resizable().frame(width: 42, height: 42)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(urls.first?.lastPathComponent ?? clip.text)
                    .font(.system(size: 13, weight: .semibold)).lineLimit(3).truncationMode(.middle)
                Text(urls.count > 1 ? "and \(urls.count - 1) more" : (urls.first?.deletingLastPathComponent().lastPathComponent ?? ""))
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}
