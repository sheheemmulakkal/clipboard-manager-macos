import Foundation

/// Decides what kind of clip a piece of copied text is. Heuristics only: a wrong
/// guess just means a less fitting icon. Order and rules follow the Linux Clipboard Manager.
public enum ContentClassifier {
    /// The first few KB are plenty to classify, and keep this cheap for huge clips.
    static let detectMaxCharacters = 4096

    public static func classify(_ string: String) -> ClipKind {
        let trimmed = String(string.prefix(detectMaxCharacters)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .text }
        let singleLine = !trimmed.contains("\n")
        let singleToken = singleLine && !trimmed.contains(where: \.isWhitespace)

        if singleToken, isLink(trimmed) { return .link }
        if singleToken, isEmail(trimmed) { return .email }
        if singleLine, ColorValue(parsing: trimmed) != nil { return .color }
        if singleToken, isPath(trimmed) { return .path }
        if isSecret(trimmed, singleToken: singleToken) { return .secret }
        if singleLine, isShell(trimmed) { return .shell }
        if looksLikeCode(trimmed) { return .code }
        return .text
    }

    public static func isLink(_ t: String) -> Bool {
        guard !t.contains(where: \.isWhitespace) else { return false }
        let lower = t.lowercased()
        if lower.hasPrefix("www."), lower.dropFirst(4).contains(".") { return true }
        guard let url = URL(string: t), let scheme = url.scheme?.lowercased() else { return false }
        switch scheme {
        case "http", "https", "ftp": return url.host != nil
        case "mailto": return t.contains("@")
        default: return false
        }
    }

    public static func isEmail(_ t: String) -> Bool {
        let parts = t.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty else { return false }
        let domain = parts[1]
        guard let dot = domain.lastIndex(of: ".") else { return false }
        let host = domain[..<dot], tld = domain[domain.index(after: dot)...]
        return !host.isEmpty && tld.count >= 2 && tld.allSatisfy { $0.isASCII && $0.isLetter }
    }

    public static func isPath(_ t: String) -> Bool {
        ["/", "~/", "./", "../"].contains(where: t.hasPrefix) && t.count > 1 && !t.hasPrefix("//")
    }

    private static let secretPrefixes = [
        "ghp_", "gho_", "ghs_", "github_pat_", "glpat-", "sk-", "xoxb-", "xoxp-", "AKIA", "-----BEGIN",
    ]

    /// API tokens, key material and long mixed-case passwords. UUIDs and hex hashes (git
    /// commits, checksums) are everyday copies, so they are not treated as secrets.
    public static func isSecret(_ t: String, singleToken: Bool) -> Bool {
        if secretPrefixes.contains(where: t.hasPrefix) { return true }
        guard singleToken else { return false }
        if isUUID(t) || t.allSatisfy(\.isHexDigit) { return false }
        guard (16...128).contains(t.count) else { return false }
        return t.contains(where: { $0.isASCII && $0.isLowercase })
            && t.contains(where: { $0.isASCII && $0.isUppercase })
            && t.contains(where: { $0.isASCII && $0.isNumber })
    }

    static func isUUID(_ t: String) -> Bool {
        let parts = t.split(separator: "-", omittingEmptySubsequences: false)
        return parts.map(\.count) == [8, 4, 4, 4, 12] && parts.allSatisfy { $0.allSatisfy(\.isHexDigit) }
    }

    private static let shellCommands: Set<String> = [
        "apt", "brew", "bun", "cargo", "cat", "cd", "chmod", "chown", "cp", "curl", "deno", "docker", "echo",
        "export", "find", "git", "go", "grep", "journalctl", "kubectl", "ln", "ls", "make", "mkdir", "mv",
        "node", "npm", "npx", "open", "pip", "pip3", "pnpm", "python", "python3", "rm", "rsync", "scp",
        "sed", "ssh", "swift", "systemctl", "tar", "wget", "xcodebuild", "yarn",
    ]

    public static func isShell(_ t: String) -> Bool {
        if t.hasPrefix("$ ") || t.hasPrefix("sudo ") { return true }
        guard let space = t.firstIndex(of: " ") else { return false }
        return shellCommands.contains(String(t[..<space]))
    }

    private static let codeTokens = [
        "{", "}", ";", "=>", "->", "::", "()", "fn ", "def ", "func ", "class ", "import ", "use ",
        "let ", "const ", "var ", "return ", "#include", "</", "/>", "==",
    ]

    /// Two or more code-like tokens, or indented lines under a first line.
    public static func looksLikeCode(_ string: String) -> Bool {
        let t = string.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokens = codeTokens.filter { t.contains($0) }.count
        if tokens >= 2 { return true }
        let lines = t.split(separator: "\n")
        return tokens >= 1 && lines.count > 1 && lines.dropFirst().contains { $0.hasPrefix("  ") || $0.hasPrefix("\t") }
    }
}
