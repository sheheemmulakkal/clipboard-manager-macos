import ClipCore
import KeyboardShortcuts
import SwiftUI

/// The whole shelf: quick notes on the left, clips on the right.
struct ShelfRootView: View {
    @ObservedObject var model: ShelfModel
    @FocusState private var focus: FocusField?

    var body: some View {
        HStack(spacing: 0) {
            NotesColumn(model: model, focus: $focus)
                .frame(width: model.editingNoteID == nil ? 300 : 380)
                .animation(.easeOut(duration: 0.18), value: model.editingNoteID)
            Divider()
            VStack(spacing: 0) {
                TopBar(model: model, focus: $focus)
                CardsRow(model: model)
                Divider()
                ActionBar(model: model)
            }
        }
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
                TextField("Search, even text in images", text: $model.query)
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

            Button { AppEnvironment.shared.openSettings() } label: {
                Image(systemName: "gearshape").font(.system(size: 14))
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Settings")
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

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                        ClipCardView(
                            item: item, index: index, isSelected: item.id == model.selectedID,
                            stackPosition: item.clip?.id.flatMap { model.stack.position(of: $0) },
                            now: model.now, images: model.images)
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
        .frame(height: 228)
        .overlay {
            if model.items.isEmpty { EmptyShelf(model: model) }
        }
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
        if let clip = item.clip {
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
            if clip.kind == .text || clip.kind == .code || clip.kind == .link {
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

            Button("Paste  ↵") { model.pasteSelected() }
                .buttonStyle(AccentButtonStyle())
                .disabled(model.selected == nil)

            ForEach(model.actions(for: model.selected)) { action in
                Button(action.title, action: action.run).buttonStyle(SoftButtonStyle())
            }

            Spacer(minLength: 8)

            ViewThatFits(in: .horizontal) {
                Text("⌘1–9 paste · drag out · ⌘F search · ⌘N note")
                Text("⌘1–9 paste")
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
        case .clip(let c): RelativeTime.string(from: c.createdAt, now: model.now)
        case .secret(let s): "Clears in \(RelativeTime.countdown(to: s.expiresAt, now: model.now)) · never saved"
        case .snippet(let s): s.title
        case nil: "Everything stays on this Mac"
        }
    }
}
