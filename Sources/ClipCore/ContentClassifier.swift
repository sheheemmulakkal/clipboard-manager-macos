import Foundation

/// Decides what kind of clip a piece of copied text is.
public enum ContentClassifier {
    public static func classify(_ string: String) -> ClipKind {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .text }
        if ColorValue(parsing: trimmed) != nil { return .color }
        if isLink(trimmed) { return .link }
        if looksLikeCode(string) { return .code }
        return .text
    }

    public static func isLink(_ trimmed: String) -> Bool {
        guard !trimmed.contains(where: \.isWhitespace) else { return false }
        if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() {
            switch scheme {
            case "http", "https", "ftp": return url.host != nil
            case "mailto": return trimmed.contains("@")
            default: return false
            }
        }
        return false
    }

    private static let shellCommands: Set<String> = [
        "git", "npm", "npx", "pnpm", "yarn", "brew", "sudo", "cd", "ls", "curl", "wget", "docker",
        "kubectl", "python", "python3", "pip", "pip3", "swift", "xcodebuild", "ssh", "scp", "make",
        "cargo", "go", "node", "bun", "deno", "export", "chmod", "rm", "mv", "cp", "mkdir", "cat", "grep",
    ]

    private static let symbolSignals = ["{", "}", ";", "=>", "->", "==", "!=", "&&", "||", "</", "/>", " = ", "()"]
    private static let keywordSignals = [
        "func ", "function ", "const ", "let ", "var ", "def ", "class ", "import ", "return ", "if (",
        "for (", "while (", "#include", "SELECT ", "FROM ", "public ", "private ", "struct ", "fn ", "=> {",
    ]

    public static func looksLikeCode(_ string: String) -> Bool {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = trimmed.split(separator: "\n", omittingEmptySubsequences: false)

        // A one-line shell command: `git rebase -i origin/main`.
        if lines.count == 1, let first = trimmed.split(separator: " ").first,
           shellCommands.contains(String(first).trimmingCharacters(in: CharacterSet(charactersIn: "$ "))),
           trimmed.split(separator: " ").count > 1, !trimmed.hasSuffix(".") {
            return true
        }

        var score = 0
        for signal in symbolSignals where trimmed.contains(signal) { score += 1 }
        for keyword in keywordSignals where trimmed.contains(keyword) { score += 2 }
        if lines.count > 1, lines.dropFirst().contains(where: { $0.hasPrefix("  ") || $0.hasPrefix("\t") }) {
            score += 2
        }
        // Prose ends in a full stop and rarely has braces.
        if trimmed.hasSuffix("."), !trimmed.contains("{") { score -= 2 }
        return score >= 4
    }
}
