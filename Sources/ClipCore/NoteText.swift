import Foundation

/// Reads a note's plain text: its title, a one-line preview, and `- [ ]` / `- [x]` checklist lines.
public enum NoteText {
    public struct Item: Equatable, Sendable {
        public var line: Int
        public var text: String
        public var done: Bool
    }

    public struct Progress: Equatable, Sendable {
        public var done: Int
        public var total: Int
        public var label: String { "\(done) of \(total) done" }
    }

    public static let uncheckedPrefix = "- [ ] "

    public static func checklist(in body: String) -> [Item] {
        lines(of: body).enumerated().compactMap { index, line in
            parse(line).map { Item(line: index, text: $0.text, done: $0.done) }
        }
    }

    public static func progress(of body: String) -> Progress? {
        let items = checklist(in: body)
        guard !items.isEmpty else { return nil }
        return Progress(done: items.filter(\.done).count, total: items.count)
    }

    /// Returns `body` with the checklist item on `line` ticked or unticked.
    public static func toggling(line: Int, in body: String) -> String {
        var all = lines(of: body)
        guard all.indices.contains(line), let item = parse(all[line]) else { return body }
        let indent = all[line].prefix(while: { $0 == " " || $0 == "\t" })
        all[line] = indent + (item.done ? "- [ ] " : "- [x] ") + item.text
        return all.joined(separator: "\n")
    }

    public static func title(of body: String) -> String {
        guard let first = lines(of: body).first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
            return "Untitled"
        }
        return display(first).trimmingCharacters(in: CharacterSet(charactersIn: "# ").union(.whitespaces))
    }

    /// The lines after the title, on one line, with checklist boxes drawn as ☐ / ☑.
    public static func preview(of body: String) -> String {
        let nonEmpty = lines(of: body).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return nonEmpty.dropFirst().map(display).joined(separator: "  ")
    }

    private static func display(_ line: String) -> String {
        if let item = parse(line) { return (item.done ? "☑ " : "☐ ") + item.text }
        return line.trimmingCharacters(in: .whitespaces)
    }

    private static func lines(of body: String) -> [String] {
        body.components(separatedBy: "\n")
    }

    private static func parse(_ line: String) -> (text: String, done: Bool)? {
        let t = line.trimmingCharacters(in: .whitespaces)
        for (prefix, done) in [("- [ ] ", false), ("- [x] ", true), ("- [X] ", true), ("* [ ] ", false), ("* [x] ", true)] {
            if t.hasPrefix(prefix) { return (String(t.dropFirst(prefix.count)), done) }
        }
        if t == "- [ ]" || t == "- [x]" { return ("", t == "- [x]") }
        return nil
    }
}
