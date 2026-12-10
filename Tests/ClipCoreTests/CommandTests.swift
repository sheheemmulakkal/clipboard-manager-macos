import XCTest
@testable import ClipCore

final class CommandTests: XCTestCase {
    private func parse(_ args: String...) -> Result<ClipCommand, ClipCommand.CommandError> {
        ClipCommand.parse(args)
    }

    func testParsesCommands() {
        XCTAssertEqual(ClipCommand.parse([]), .success(.start))
        XCTAssertEqual(parse("show"), .success(.show))
        XCTAssertEqual(parse("toggle"), .success(.toggle))
        XCTAssertEqual(parse("pause"), .success(.pause))
        XCTAssertEqual(parse("resume"), .success(.resume))
        XCTAssertEqual(parse("toggle-pause"), .success(.togglePause))
        XCTAssertEqual(parse("clear"), .success(.clear))
        XCTAssertEqual(parse("list"), .success(.list(limit: 20)))
        XCTAssertEqual(parse("list", "-n", "5"), .success(.list(limit: 5)))
        XCTAssertEqual(parse("list", "--limit", "7"), .success(.list(limit: 7)))
        XCTAssertEqual(parse("note", "buy", "milk"), .success(.note("buy milk")))
        XCTAssertEqual(parse("quit"), .success(.quit))
        XCTAssertEqual(parse("reload"), .success(.reload))
        XCTAssertEqual(parse("--help"), .success(.help))
        XCTAssertEqual(parse("-V"), .success(.version))
        XCTAssertEqual(parse("-psn_0_12345"), .success(.start), "LaunchServices arguments are ignored")
        XCTAssertEqual(parse("-NSDocumentRevisionsDebugMode", "YES"), .failure(.unknown("YES")))
    }

    func testRejectsBadInput() {
        XCTAssertEqual(parse("frobnicate"), .failure(.unknown("frobnicate")))
        XCTAssertEqual(parse("list", "-n", "x"), .failure(.invalidLimit("x")))
        XCTAssertEqual(parse("show", "extra"), .failure(.unexpected("extra")))
        XCTAssertEqual(parse("note"), .failure(.missing("note text")))
    }

    func testURLRoundTrip() throws {
        for command in [ClipCommand.show, .toggle, .pause, .resume, .togglePause, .clear, .quit, .reload, .note("a & b")] {
            let url = try XCTUnwrap(command.url)
            XCTAssertEqual(ClipCommand.from(url: url), command, url.absoluteString)
        }
        XCTAssertNil(ClipCommand.list(limit: 3).url)
        XCTAssertNil(ClipCommand.from(url: URL(string: "clip://list")!))
        XCTAssertNil(ClipCommand.from(url: URL(string: "https://toggle")!))
    }

    func testListOutput() {
        var a = Clip(id: 1, kind: .text, text: "hello\nworld", contentHash: "a")
        a.pinned = true
        let b = Clip(id: 2, kind: .link, text: "https://example.com", contentHash: "b")
        let c = Clip(id: 3, kind: .secret, text: "ghp_secret", contentHash: "c", label: "GitHub")
        let lines = ClipCommand.formatList([a, b, c], limit: 10).split(separator: "\n")
        XCTAssertEqual(lines.count, 3)
        XCTAssertTrue(lines[0].hasPrefix(" 1 *"))
        XCTAssertTrue(lines[0].contains("hello world"))
        XCTAssertTrue(lines[1].contains("Link"))
        XCTAssertTrue(lines[2].contains("GitHub"))
        XCTAssertFalse(lines[2].contains("ghp_"), "secrets are never printed")
        XCTAssertEqual(ClipCommand.formatList([], limit: 10), "(history is empty)\n")
        XCTAssertEqual(ClipCommand.formatList([a, b, c], limit: 2).split(separator: "\n").count, 2)
    }
}
