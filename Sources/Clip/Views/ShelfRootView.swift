import ClipCore
import KeyboardShortcuts
import SwiftUI

/// The whole shelf: quick notes on the left, clips on the right.
struct ShelfRootView: View {
    @ObservedObject var model: ShelfModel
    @ObservedObject var settings = AppSettings.shared
    @FocusState private var focus: FocusField?

    var body: some View {
        HStack(spacing: 0) {
            NotesColumn(model: model, focus: $focus)
                .frame(width: model.editingNoteID == nil ? 300 : 380)
                .animation(.easeOut(duration: 0.18), value: model.editingNoteID)
            Divider()
            VStack(spacing: 0) {
                TopBar(model: model, settings: settings, focus: $focus)
                FilterBar(model: model)
                CardsRow(model: model, settings: settings)
                Divider()
                ActionBar(model: model)
            }
            .overlay {
                if model.editor != nil {
                    ClipEditorView(model: model, focus: $focus)
                        .transition(.opacity)
                } else if model.previewOpen, let item = model.selected {
                    PreviewView(item: item, model: model)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.15), value: model.previewOpen)
            .animation(.easeOut(duration: 0.15), value: model.editor != nil)
        }
        .id(settings.accent)
        .background(VisualEffectBackground(material: .popover))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
        .onChange(of: focus) { _, new in
            if model.focusField != new { model.focusField = new }
        }
        .onChange(of: model.focusField) { _, new in
            if focus != new { focus = new }
        }
        .onAppear { focus = model.focusField }
    }
}

// MARK: - Top bar

private struct TopBar: View {
    @ObservedObject var model: ShelfModel
    @ObservedObject var settings: AppSettings
    var focus: FocusState<FocusField?>.Binding

    var body: some View {
        HStack(spacing: 4) {
            TabButton(title: "History", isOn: model.tab == .history) { model.tab = .history }
            TabButton(title: "Pinned", isOn: model.tab == .pinned) { model.tab = .pinned }
            TabButton(title: "Snippets", isOn: model.tab == .snippets) { model.tab = .snippets }
            ForEach(model.pinboards) { board in
                TabButton(title: board.name, dot: Color(hex: board.colorHex), isOn: model.tab == .pinboard(board.id ?? -1)) {
                    if let id = board.id { model.tab = .pinboard(id) }
                }
                .contextMenu {
                    Button("Delete “\(board.name)”", role: .destructive) { model.deletePinboard(board) }
                }
            }
            if model.newPinboardName != nil {
                TextField("Pinboard name", text: Binding(
                    get: { model.newPinboardName ?? "" }, set: { model.newPinboardName = $0 }))
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused(focus, equals: .pinboardName)
                    .frame(width: 130, height: 32)
                    .padding(.horizontal, 10)
                    .background(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.2)))
                    .onSubmit { model.createPinboard() }
            } else {
                Button {
                    model.newPinboardName = ""
                    model.focusField = .pinboardName
                } label: {
                    Image(systemName: "plus").font(.system(size: 12, weight: .semibold))
                        .frame(width: 32, height: 32)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("New pinboard (the selected clip is added to it)")
                .accessibilityLabel("New pinboard")
            }

            Spacer(minLength: 12)

            Button { model.stackEnabled.toggle() } label: {
                HStack(spacing: 7) {
                    Circle().fill(model.stackEnabled ? Color.clipAccent : Color.secondary.opacity(0.5)).frame(width: 8, height: 8)
                    Text(model.stackEnabled ? "Paste stack · \(model.stack.count)" : "Paste stack")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(model.stackEnabled ? Color.clipAccent : Color.primary.opacity(0.14)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Copy several things, then paste them in order with \(KeyboardShortcuts.getShortcut(for: .pasteNextFromStack)?.description ?? "the stack shortcut")")

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).font(.system(size: 13))
                TextField(model.digitsPaste ? "Search · 1–9 pastes" : "Search, even text in images", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused(focus, equals: .search)
                    .accessibilityLabel("Search clips and notes")
                if !model.query.isEmpty {
                    Button { model.query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 12)
            .frame(width: 240, height: 34)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
            .overlay(alignment: .trailing) {
                if model.query.isEmpty {
                    Text("⌘K").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.15)))
                        .padding(.trailing, 10)
                        .allowsHitTesting(false)
                }
            }

            Button { settings.keepOpen.toggle() } label: {
                Image(systemName: settings.keepOpen ? "pin.fill" : "pin").font(.system(size: 13))
                    .frame(width: 30, height: 34)
                    .foregroundStyle(settings.keepOpen ? Color.clipAccent : Color.secondary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(settings.keepOpen ? "Keep open is on: the shelf stays after pasting and clicking away" : "Keep the shelf open")
            .accessibilityLabel("Keep shelf open")
            .accessibilityAddTraits(settings.keepOpen ? .isSelected : [])

            Menu {
                Toggle("Keep Shelf Open", isOn: $settings.keepOpen)
                Toggle("Pause Capture", isOn: $settings.paused)
                Divider()
                Button("Clear History") { model.clearHistory() }
                Divider()
                Button("Export History…") { AppEnvironment.shared.exportArchive() }
                Button("Import History…") { AppEnvironment.shared.importArchive() }
                Divider()
                Button("Settings…") { AppEnvironment.shared.openSettings() }
                Button("Quit Clip") { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "line.3.horizontal").font(.system(size: 14))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 30, height: 34)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Menu")
        }
        .padding(.horizontal, 18)
        .frame(height: 60)
    }
}

private struct TabButton: View {
    let title: String
    var dot: Color? = nil
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let dot { Circle().fill(dot).frame(width: 8, height: 8) }
                Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
            }
            .padding(.horizontal, 13)
            .frame(height: 32)
            .foregroundStyle(isOn ? Color(nsColor: .windowBackgroundColor) : Color.primary.opacity(0.75))
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(isOn ? Color.primary : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - Cards

private struct CardsRow: View {
    @ObservedObject var model: ShelfModel
    @ObservedObject var settings: AppSettings

    var body: some View {
        let size = settings.size.cardSize
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                        if model.tab == .history, model.pinnedCount > 0, index == 0 || index == model.pinnedCount {
                            SectionLabel(title: index == 0 ? "Pinned" : "Recent", height: size.height)
                        }
                        ClipCardView(
                            item: item, index: index, isSelected: item.id == model.selectedID,
                            stackPosition: item.clip?.id.flatMap { model.stack.position(of: $0) },
                            now: model.now, images: model.images, size: size,
                            keycap: index < 9 ? (model.digitsPaste ? "\(index + 1)" : "⌥\(index + 1)") : nil,
                            showTime: settings.showTimestamps,
                            actions: CardActions(
                                copy: { model.copyItem(item) },
                                preview: { model.selectedID = item.id; model.previewOpen = true },
                                delete: { model.delete(item) },
                                edit: item.clip.map { clip in { model.edit(clip) } }))
                            .id(item.id)
                            .onTapGesture(count: 2) { model.paste(item) }
                            .onTapGesture { model.selectedID = item.id }
                            .onDrag { model.dragProvider(for: item) }
                            .contextMenu { CardMenu(item: item, model: model) }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 14)
            }
            .onChange(of: model.selectedID) { _, id in
                guard let id else { return }
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) }
            }
        }
        .frame(height: size.height + 30)
        .overlay {
            if model.items.isEmpty { EmptyShelf(model: model) }
        }
        .overlay(alignment: .leading) {
            if (model.selectedIndex ?? 0) >= 5 {
                Button { model.selectFirst() } label: {
                    Image(systemName: "arrow.left.to.line").font(.system(size: 12, weight: .semibold))
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(.regularMaterial))
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.12)))
                        .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
                }
                .buttonStyle(.plain)
                .padding(.leading, 8)
                .help("Back to the newest (Home)")
                .accessibilityLabel("Back to the first clip")
                .transition(.opacity)
            }
        }
    }
}

private struct SectionLabel: View {
    let title: String
    let height: CGFloat

    var body: some View {
        Text(title.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .tracking(1.2)
            .foregroundStyle(.secondary)
            .fixedSize()
            .rotationEffect(.degrees(-90))
            .frame(width: 14, height: height)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Filters

private struct FilterBar: View {
    @ObservedObject var model: ShelfModel

    var body: some View {
        if model.tab != .snippets {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(ShelfFilter.kindFilters, id: \.self) { f in
                        Chip(title: f.title, isOn: model.filter == f) { model.filter = f }
                    }
                    if !model.tags.isEmpty {
                        Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1, height: 16).padding(.horizontal, 4)
                        ForEach(model.tags, id: \.self) { tag in
                            Chip(title: tag, dot: TagStyle.color(for: tag), isOn: model.filter == .tag(tag)) {
                                model.filter = model.filter == .tag(tag) ? .all : .tag(tag)
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
            }
            .frame(height: 40)
        } else {
            Color.clear.frame(height: 40)
        }
    }
}

private struct Chip: View {
    let title: String
    var dot: Color? = nil
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let dot { Circle().fill(dot).frame(width: 7, height: 7) }
                Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
            }
            .padding(.horizontal, 11)
            .frame(height: 26)
            .foregroundStyle(isOn ? Color.primary : Color.primary.opacity(0.7))
            .background(Capsule().fill(isOn ? Color.clipAccent.opacity(0.22) : Color.primary.opacity(0.05)))
            .overlay(Capsule().strokeBorder(isOn ? Color.clipAccent : Color.clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct EmptyShelf: View {
    @ObservedObject var model: ShelfModel

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: model.query.isEmpty ? "doc.on.clipboard" : "magnifyingglass")
                .font(.system(size: 22)).foregroundStyle(.secondary)
            Text(message).font(.system(size: 13)).foregroundStyle(.secondary)
        }
    }

    private var message: String {
        if !model.query.isEmpty { return "Nothing matches “\(model.query)”" }
        if model.filter != .all { return "No \(model.filter.title.lowercased()) clips here yet." }
        switch model.tab {
        case .history: return "Copy something — it shows up here."
        case .pinned: return "Pin a clip (⌘P) to keep it here for good."
        case .snippets: return "Save text you reuse as a snippet from any text clip."
        case .pinboard: return "Right-click a clip and add it to this pinboard."
        }
    }
}

private struct CardMenu: View {
    let item: ShelfItem
    @ObservedObject var model: ShelfModel

    var body: some View {
        Button("Paste") { model.paste(item) }
        if item.clip?.richData != nil {
            Button("Paste as Plain Text") { model.paste(item, plain: true) }
        }
        Button("Copy") { model.copyItem(item) }
        Button("Preview") { model.selectedID = item.id; model.previewOpen = true }
        if let clip = item.clip {
            Divider()
            Button("Edit…") { model.edit(clip) }
            Button(clip.note == nil ? "Add Note…" : "Edit Note…") { model.edit(clip, focusNote: true) }
            Menu("Tag") {
                ForEach(Array(Set(model.tags + ClipTags.suggested)).sorted(), id: \.self) { tag in
                    Toggle(tag, isOn: Binding(get: { clip.tag == tag }, set: { model.setTag($0 ? tag : nil, for: clip) }))
                }
                if clip.tag != nil {
                    Divider()
                    Button("Remove Tag") { model.setTag(nil, for: clip) }
                }
                Divider()
                Button("New Tag…") { model.edit(clip) }
            }
            Menu("Color") {
                ForEach(ClipColor.allCases, id: \.self) { color in
                    Toggle(color.name, isOn: Binding(get: { clip.color == color }, set: { model.setColor($0 ? color : nil, for: clip) }))
                }
                if clip.color != nil {
                    Divider()
                    Button("No Color") { model.setColor(nil, for: clip) }
                }
            }
            Button(clip.pinned ? "Unpin" : "Pin") { model.togglePin(clip) }
            if !model.pinboards.isEmpty {
                Menu("Add to Pinboard") {
                    ForEach(model.pinboards) { board in
                        Button(board.name) { model.move(clip, toPinboard: board.id) }
                    }
                    if clip.pinboardID != nil {
                        Divider()
                        Button("Remove from Pinboard") { model.move(clip, toPinboard: nil) }
                    }
                }
            }
            if clip.kind.isTextual, clip.kind != .secret {
                Button("Save as Note") { model.saveAsNote(clip) }
                Button("Save as Snippet") { model.saveAsSnippet(clip) }
            }
        }
        Divider()
        Button("Delete", role: .destructive) { model.delete(item) }
    }
}

// MARK: - Action bar

private struct ActionBar: View {
    @ObservedObject var model: ShelfModel

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(model.status ?? subtitle).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: 190, alignment: .leading)

            if model.undoableClear != nil {
                Button("Undo") { model.undoClear() }
                    .buttonStyle(AccentButtonStyle())
            }

            Button("Paste  ↵") { model.pasteSelected() }
                .buttonStyle(AccentButtonStyle())
                .disabled(model.selected == nil)

            ForEach(model.actions(for: model.selected)) { action in
                Button(action.title, action: action.run).buttonStyle(SoftButtonStyle())
            }

            Spacer(minLength: 8)

            ViewThatFits(in: .horizontal) {
                Text("␣ preview · ⌘E edit · ⇧↵ plain · ⌘K search · ⌘N note")
                Text("␣ preview · ⌘E edit · ⌘K search")
                Text("␣ preview")
                EmptyView()
            }
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .padding(.horizontal, 18)
        .frame(maxHeight: .infinity)
    }

    private var title: String {
        guard let item = model.selected else { return "Nothing selected" }
        let source = item.sourceName
        return source.isEmpty ? item.kindLabel : "\(item.kindLabel) · \(source)"
    }

    private var subtitle: String {
        switch model.selected {
        case .clip(let c):
            [c.dimensionsText, c.tag, RelativeTime.string(from: c.createdAt, now: model.now)]
                .compactMap { $0 }.joined(separator: " · ")
        case .secret(let s): "Clears in \(RelativeTime.countdown(to: s.expiresAt, now: model.now)) · never saved"
        case .snippet(let s): s.title
        case nil: "Everything stays on this Mac"
        }
    }
}
