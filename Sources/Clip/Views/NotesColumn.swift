import ClipCore
import KeyboardShortcuts
import SwiftUI

/// The quick notes column: a composer, the list, or one note open for editing.
struct NotesColumn: View {
    @ObservedObject var model: ShelfModel
    var focus: FocusState<FocusField?>.Binding

    var body: some View {
        Group {
            if let note = model.editingNote {
                NoteEditor(model: model, note: note, focus: focus)
            } else {
                list
            }
        }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.primary.opacity(0.035))
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "note.text").font(.system(size: 14))
                Text("Quick notes").font(.system(size: 14, weight: .semibold))
                Text("\(model.notes.count)").font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                Text("⌘N")
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.07)))
            }
            .frame(height: 24)

            composer

            if model.notes.isEmpty {
                Text(model.query.isEmpty ? "Notes you jot here stay on this Mac. Drag one into any app, or open it to edit." : "No notes match.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .padding(.top, 4)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(model.notes) { note in
                            NoteRow(note: note)
                                .onTapGesture { model.openNote(note) }
                                .onDrag { NSItemProvider(object: note.body as NSString) }
                                .contextMenu {
                                    Button("Open") { model.openNote(note) }
                                    Button("Paste") { model.pasteNote(note) }
                                    Button("Copy") { model.copy(note.body, label: "note") }
                                    Button(note.pinned ? "Unpin" : "Pin to Top") { model.toggleNotePin(note) }
                                    Divider()
                                    Button("Delete", role: .destructive) { model.deleteNote(note) }
                                }
                        }
                    }
                }
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                if model.draft.isEmpty {
                    Text("Jot a thought, a todo, a number…")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $model.draft)
                    .font(.system(size: 13))
                    .scrollContentBackground(.hidden)
                    .focused(focus, equals: .composer)
                    .accessibilityLabel("New quick note")
            }
            .frame(height: 50)

            HStack(spacing: 2) {
                IconButton(systemName: "checklist", label: "Add checklist item") { model.appendChecklistLine() }
                IconButton(systemName: "doc.on.clipboard", label: "Insert selected clip") { model.insertSelectedClipIntoDraft() }
                Spacer()
                Button("Save  ⌘↵") { model.saveDraft() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color(nsColor: .windowBackgroundColor))
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(model.draft.isEmpty ? 0.35 : 1)))
                    .disabled(model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(model.focusField == .composer ? Color.clipAccent.opacity(0.8) : Color.primary.opacity(0.08)))
    }
}

private struct NoteRow: View {
    let note: Note

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if note.pinned { Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(.secondary) }
                Text(note.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 4)
                Text(RelativeTime.string(from: note.updatedAt)).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            if !note.preview.isEmpty {
                Text(note.preview).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            if let progress = note.progress {
                Text(progress.label).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.001)))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// One note open for editing, with its checklist as tickable rows.
private struct NoteEditor: View {
    @ObservedObject var model: ShelfModel
    let note: Note
    var focus: FocusState<FocusField?>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 2) {
                Button { model.closeNote() } label: {
                    Label("Notes", systemImage: "chevron.left").font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(.plain)
                Spacer()
                IconButton(systemName: note.pinned ? "pin.fill" : "pin", label: note.pinned ? "Unpin note" : "Pin note") {
                    model.toggleNotePin(note)
                }
                IconButton(systemName: "arrow.down.doc", label: "Paste note into the app") {
                    model.flushNoteSave()
                    model.pasteNote(Note(body: model.noteBody))
                }
                IconButton(systemName: "trash", label: "Delete note") { model.deleteNote(note) }
            }

            TextEditor(text: $model.noteBody)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .focused(focus, equals: .noteEditor)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
                .accessibilityLabel("Note text")

            let items = NoteText.checklist(in: model.noteBody)
            if !items.isEmpty {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(items, id: \.line) { item in
                            Button { model.toggleChecklistItem(line: item.line) } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: item.done ? "checkmark.square.fill" : "square")
                                        .foregroundStyle(item.done ? Color.clipAccent : .secondary)
                                    Text(item.text.isEmpty ? "Untitled item" : item.text)
                                        .strikethrough(item.done)
                                        .foregroundStyle(item.done ? .secondary : .primary)
                                        .lineLimit(1)
                                }
                                .font(.system(size: 12.5))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 96)
            }
            Text("Saved automatically · Esc to go back")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }
}

struct IconButton: View {
    let systemName: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}
