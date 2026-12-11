import XCTest
@testable import ClipCore

final class ClassifierTests: XCTestCase {
    func testKinds() {
        let cases: [(String, ClipKind)] = [
            ("https://github.com/x/y", .link),
            ("www.example.com", .link),
            ("  https://example.com/a?b=c  ", .link),
            ("mailto:hello@example.com", .link),
            ("me@example.com", .email),
            ("#f97316", .color),
            ("#fff", .color),
            ("rgb(1, 2, 3)", .color),
            ("hsl(39, 87%, 61%)", .color),
            ("/usr/bin/env", .path),
            ("~/notes.txt", .path),
            ("./target/debug/app", .path),
            ("git status", .shell),
            ("git rebase -i origin/main", .shell),
            ("$ cargo build --release", .shell),
            ("sudo apt install foo", .shell),
            ("use std::collections::HashSet;", .code),
            ("fn main() {\n    println!(\"hi\");\n}", .code),
            ("const x = () => { return 1; };", .code),
            ("const debounced = useDebounce(query, 250);", .code),
            ("useEffect(() => {\n  if (!q) return;\n  search(q);\n}, [q]);", .code),
            ("ghp_abcdefghijklmnopqrstuvwxyz0123", .secret),
            ("f9c0e003-3d16-4858-a405-e41ca0d1c2b3", .text),
            ("e2904cf1a8b7c6d5e4f3a2b1c0d9e8f7a6b5c4d3", .text),
            ("-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXktdjEAAAAA\n-----END OPENSSH PRIVATE KEY-----", .secret),
            ("AKIAIOSFODNN7EXAMPLE", .secret),
            ("sk-proj-AbC123xYz789QwErTy456", .secret),
            ("Xk9#mP2$vL7qR4!n", .secret),
            ("analyze this project. I need improvements", .text),
            ("hello", .text),
            ("Shairon@p123", .text),
            ("Meeting at 5pm; bring notes", .text),
            ("Let’s move the launch review to Thursday, 3pm — I’ll send the updated deck before then.", .text),
            ("I think (maybe) we should go; it's fine.", .text),
            ("18 Harbour Lane, Unit 4\nBristol BS1 5TX", .text),
            ("123456", .text),
            ("#hashtag", .text),
            ("see https://example.com for more", .text),
            ("", .text),
        ]
        for (input, kind) in cases {
            XCTAssertEqual(ContentClassifier.classify(input), kind, input)
        }
    }

    func testHugeTextIsClassifiedCheaply() {
        let big = String(repeating: "word ", count: 200_000)
        XCTAssertEqual(ContentClassifier.classify(big), .text)
    }
}
