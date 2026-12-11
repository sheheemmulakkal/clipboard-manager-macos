import AppKit
import ClipCore
import SwiftUI

/// Space / ⌘Y: the whole clip — long text, the full image, every file.
struct PreviewView: View {
    let item: ShelfItem
    @ObservedObject var model: ShelfModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if let icon = IconCache.appIcon(bundleID: item.sourceBundleID) {
                    Image(nsImage: icon).resizable().frame(width: 16, height: 16)
                }
                Text(item.kindLabel).font(.system(size: 13, weight: .semibold))
                if let tag = item.clip?.tag { TagPill(tag: tag) }
                Text(details).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                if let clip = item.clip {
                    Button("Edit") { model.edit(clip) }.buttonStyle(SoftButtonStyle())
                }
                Button("Paste  ↵") { model.pasteSelected() }.buttonStyle(AccentButtonStyle())
                Button { model.previewOpen = false } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close preview")
            }
            .padding(.horizontal, 18)
            .frame(height: 56)
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if let note = item.clip?.note {
                Divider()
                Label(note, systemImage: "pencil.line")
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                    .padding(.horizontal, 18).padding(.vertical, 8)
            }
        }
        .background(VisualEffectBackground(material: .popover))
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.6))
    }

    private var details: String {
        switch item {
        case .clip(let c):
            var parts = [c.sourceName, RelativeTime.string(from: c.createdAt, now: model.now)]
            if let d = c.dimensionsText { parts.insert(d, at: 0) }
            if c.kind.isTextual {
                parts.insert("\(model.full(c).text.count.formatted()) characters", at: 0)
            }
            if c.useCount > 0 { parts.append("pasted \(c.useCount)×") }
            return parts.compactMap { $0 }.joined(separator: " · ")
        case .secret(let s): return "Clears in \(RelativeTime.countdown(to: s.expiresAt, now: model.now)) · never saved"
        case .snippet(let s): return s.title
        }
    }

    @ViewBuilder
    private var content: some View {
        switch item {
        case .clip(let preview):
            let clip = model.full(preview)
            switch clip.kind {
            case .image:
                if let name = clip.imageName, let image = NSImage(contentsOf: model.images.url(for: name)) {
                    HStack(alignment: .top, spacing: 16) {
                        Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        if let text = clip.ocrText, !text.isEmpty {
                            ScrollView {
                                Text(text).font(.system(size: 12)).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(width: 280)
                        }
                    }
                    .padding(14)
                }
            case .file:
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(clip.fileURLs, id: \.self) { url in
                            HStack {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 24, height: 24)
                                Text(url.path).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                            }
                        }
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            case .color:
                if let value = ColorValue(parsing: clip.text) {
                    HStack(spacing: 18) {
                        RoundedRectangle(cornerRadius: 12).fill(Color(value)).frame(width: 160)
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.1)))
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach([value.hex, value.rgbString, value.hslString, value.swiftUI], id: \.self) {
                                Text($0).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
                            }
                        }
                        Spacer()
                    }
                    .padding(18)
                }
            default:
                TextScroll(text: clip.text, monospaced: [.code, .shell, .path].contains(clip.kind) || clip.kind == .secret)
            }
        case .secret:
            Text("Passwords from password managers stay hidden. Paste it, or let it clear itself.")
                .font(.system(size: 13)).foregroundStyle(.secondary).padding(18)
        case .snippet(let s):
            TextScroll(text: s.body, monospaced: false)
        }
    }
}

private struct TextScroll: View {
    let text: String
    let monospaced: Bool

    var body: some View {
        ScrollView {
            // Very long clips are cut for display only; the whole text still pastes.
            Text(text.count > 100_000 ? String(text.prefix(100_000)) + "\n…" : text)
                .font(.system(size: monospaced ? 12 : 13, design: monospaced ? .monospaced : .default))
                .lineSpacing(3)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
        }
    }
}

/// ⌘E: title, tag, colour, note and (for text) the content itself.
struct ClipEditorView: View {
    @ObservedObject var model: ShelfModel
    var focus: FocusState<FocusField?>.Binding
    @FocusState private var noteFocused: Bool

    var body: some View {
        if let state = model.editor {
            let binding = Binding<ClipEditorState>(get: { model.editor ?? state }, set: { model.editor = $0 })
            VStack(spacing: 0) {
                HStack {
                    Text("Edit clip").font(.system(size: 14, weight: .semibold))
                    Text(state.kind.label).font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel") { model.closeEditor() }.buttonStyle(SoftButtonStyle())
                    Button("Save  ⌘↵") { model.saveEditor() }.buttonStyle(AccentButtonStyle())
                }
                .padding(.horizontal, 18)
                .frame(height: 56)
                Divider()
                HStack(alignment: .top, spacing: 18) {
                    VStack(alignment: .leading, spacing: 10) {
                        field("Title") {
                            TextField(state.kind.label, text: binding.label)
                                .textFieldStyle(.roundedBorder)
                                .focused(focus, equals: .editor)
                        }
                        field("Tag") {
                            TextField("None", text: binding.tag).textFieldStyle(.roundedBorder)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 5) {
                                    ForEach(Array(Set(model.tags + ClipTags.suggested)).sorted(), id: \.self) { tag in
                                        Button { model.editor?.tag = state.tag == tag ? "" : tag } label: {
                                            TagPill(tag: tag)
                                                .overlay(Capsule().strokeBorder(state.tag == tag ? TagStyle.color(for: tag) : .clear))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                        field("Color") {
                            HStack(spacing: 7) {
                                swatch(nil, isOn: state.colorName == nil)
                                ForEach(ClipColor.allCases, id: \.self) { swatch($0, isOn: state.colorName == $0.rawValue) }
                            }
                        }
                    }
                    .frame(width: 270)
                    VStack(alignment: .leading, spacing: 10) {
                        if state.kind.isTextual {
                            field("Text") {
                                TextEditor(text: binding.text)
                                    .font(.system(size: 12, design: [.code, .shell, .path].contains(state.kind) ? .monospaced : .default))
                                    .scrollContentBackground(.hidden)
                                    .padding(6)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                            }
                        }
                        field("Note") {
                            TextEditor(text: binding.note)
                                .font(.system(size: 12))
                                .scrollContentBackground(.hidden)
                                .padding(6)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                                .focused($noteFocused)
                                .frame(maxHeight: state.kind.isTextual ? 70 : .infinity)
                        }
                    }
                }
                .padding(18)
            }
            .background(VisualEffectBackground(material: .popover))
            .background(Color(nsColor: .windowBackgroundColor).opacity(0.6))
            .onAppear {
                if state.focusNote {
                    DispatchQueue.main.async { noteFocused = true }
                }
            }
        }
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            content()
        }
    }

    private func swatch(_ color: ClipColor?, isOn: Bool) -> some View {
        Button { model.editor?.colorName = color?.rawValue } label: {
            Circle()
                .fill(color.map { Color(hex: $0.hex) } ?? Color.primary.opacity(0.08))
                .frame(width: 20, height: 20)
                .overlay { if color == nil { Image(systemName: "slash.circle").font(.system(size: 11)).foregroundStyle(.secondary) } }
                .overlay(Circle().strokeBorder(isOn ? Color.primary : .clear, lineWidth: 2).padding(-3))
        }
        .buttonStyle(.plain)
        .help(color?.name ?? "No color")
        .accessibilityLabel(color?.name ?? "No color")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
