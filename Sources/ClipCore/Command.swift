import Foundation

/// The `Clip` command line, matching the Linux Clipboard Manager's commands.
public enum ClipCommand: Equatable, Sendable {
    case start
    case show
    case toggle
    case pause
    case resume
    case togglePause
    case clear
    case list(limit: Int)
    case note(String)
    case quit
    case reload
    case help
    case version

    public static let usage = """
    Usage: Clip [COMMAND]

    Without a command, starts Clip (or opens the shelf if it is already running).

    Commands (sent to the running app):
      show              Open the shelf
      toggle            Open the shelf, or close it if open
      pause             Stop recording the clipboard
      resume            Start recording again
      toggle-pause      Pause or resume
      clear             Remove all unpinned clips (undo from the shelf)
      note TEXT         Add a quick note
      quit              Quit Clip
      reload            Restart Clip

    Commands that read your history:
      list [-n N]       Print the most recent clips (default 20)

    Options:
      -h, --help        Show this help
      -V, --version     Show the version

    The same commands work as links: clip://toggle, clip://pause, clip://note?text=…
    """

    /// Commands the running app carries out (sent to it as a clip:// link).
    public var urlPath: String? {
        switch self {
        case .show: "show"
        case .toggle: "toggle"
        case .pause: "pause"
        case .resume: "resume"
        case .togglePause: "toggle-pause"
        case .clear: "clear"
        case .note: "note"
        case .quit: "quit"
        case .reload: "reload"
        case .start, .list, .help, .version: nil
        }
    }

    public var url: URL? {
        guard let path = urlPath else { return nil }
        var components = URLComponents()
        components.scheme = "clip"
        components.host = path
        if case .note(let text) = self { components.queryItems = [URLQueryItem(name: "text", value: text)] }
        return components.url
    }

    /// Parses arguments after the program name. Arguments macOS adds (`-psn_…`, `-NS…`, `-Apple…`)
    /// are ignored.
    public static func parse(_ arguments: [String]) -> Result<ClipCommand, CommandError> {
        let args = arguments.filter { !$0.hasPrefix("-psn_") && !$0.hasPrefix("-NS") && !$0.hasPrefix("-Apple") }
        let none: (ClipCommand, ArraySlice<String>) -> Result<ClipCommand, CommandError> = { command, rest in
            rest.isEmpty ? .success(command) : .failure(.unexpected(rest.first!))
        }
        guard let first = args.first else { return .success(.start) }
        let rest = args.dropFirst()
        switch first {
        case "-h", "--help", "help": return .success(.help)
        case "-V", "--version": return .success(.version)
        case "show": return none(.show, rest)
        case "toggle": return none(.toggle, rest)
        case "pause": return none(.pause, rest)
        case "resume": return none(.resume, rest)
        case "toggle-pause": return none(.togglePause, rest)
        case "clear": return none(.clear, rest)
        case "quit": return none(.quit, rest)
        case "reload": return none(.reload, rest)
        case "note":
            let text = rest.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? .failure(.missing("note text")) : .success(.note(text))
        case "list":
            if rest.isEmpty { return .success(.list(limit: 20)) }
            guard rest.count == 2, ["-n", "--limit"].contains(rest.first!) else { return .failure(.unexpected(rest.first!)) }
            guard let n = Int(rest.last!), n > 0 else { return .failure(.invalidLimit(rest.last!)) }
            return .success(.list(limit: n))
        default:
            return .failure(.unknown(first))
        }
    }

    /// Reads a clip:// link back into a command.
    public static func from(url: URL) -> ClipCommand? {
        guard url.scheme == "clip", let host = url.host else { return nil }
        if host == "note" {
            let text = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "text" }?.value ?? ""
            return text.isEmpty ? .show : .note(text)
        }
        if case .success(let command) = parse([host]), command.urlPath != nil { return command }
        return nil
    }

    /// `list` output: one line per clip, newest first, `*` marking pinned clips.
    public static func formatList(_ clips: [Clip], limit: Int) -> String {
        guard !clips.isEmpty else { return "(history is empty)\n" }
        return clips.prefix(limit).enumerated().map { index, clip in
            var preview = clip.kind == .image ? (clip.dimensionsText ?? "Image")
                : clip.kind == .secret ? "••••••••"
                : clip.text.split(whereSeparator: \.isNewline).joined(separator: " ")
            if preview.count > 70 { preview = String(preview.prefix(69)) + "…" }
            let number = String(index + 1).leftPadded(to: 2)
            let title = clip.displayTitle.padding(toLength: 10, withPad: " ", startingAt: 0)
            return "\(number) \(clip.pinned ? "*" : " ") \(title) \(preview)\n"
        }.joined()
    }

    public enum CommandError: Error, Equatable, CustomStringConvertible {
        case unknown(String)
        case unexpected(String)
        case invalidLimit(String)
        case missing(String)

        public var description: String {
            switch self {
            case .unknown(let c): "unknown command '\(c)' (see --help)"
            case .unexpected(let a): "unexpected argument '\(a)'"
            case .invalidLimit(let n): "invalid limit '\(n)'"
            case .missing(let what): "missing \(what)"
            }
        }
    }
}

private extension String {
    func leftPadded(to width: Int) -> String {
        count >= width ? self : String(repeating: " ", count: width - count) + self
    }
}
