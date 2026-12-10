import XCTest
@testable import ClipCore

final class ClassifierTests: XCTestCase {
    func testProseIsText() {
        XCTAssertEqual(ContentClassifier.classify("Let’s move the launch review to Thursday, 3pm — I’ll send the updated deck before then."), .text)
        XCTAssertEqual(ContentClassifier.classify("I think (maybe) we should go; it's fine."), .text)
        XCTAssertEqual(ContentClassifier.classify("18 Harbour Lane, Unit 4\nBristol BS1 5TX"), .text)
        XCTAssertEqual(ContentClassifier.classify("123456"), .text)
    }

    func testLinks() {
        XCTAssertEqual(ContentClassifier.classify("https://example.com/path?q=1"), .link)
        XCTAssertEqual(ContentClassifier.classify("  http://localhost:3000  "), .link)
        XCTAssertEqual(ContentClassifier.classify("mailto:hello@example.com"), .link)
        XCTAssertEqual(ContentClassifier.classify("see https://example.com for more"), .text)
        XCTAssertEqual(ContentClassifier.classify("file:///tmp/x"), .text)
    }

    func testColors() {
        XCTAssertEqual(ContentClassifier.classify("#F2B544"), .color)
        XCTAssertEqual(ContentClassifier.classify("#fb4"), .color)
        XCTAssertEqual(ContentClassifier.classify("rgb(242, 181, 68)"), .color)
        XCTAssertEqual(ContentClassifier.classify("hsl(39, 87%, 61%)"), .color)
        XCTAssertEqual(ContentClassifier.classify("#hashtag"), .text)
    }

    func testCode() {
        XCTAssertEqual(ContentClassifier.classify("const debounced = useDebounce(query, 250);"), .code)
        XCTAssertEqual(ContentClassifier.classify("git rebase -i origin/main"), .code)
        XCTAssertEqual(ContentClassifier.classify("useEffect(() => {\n  if (!q) return;\n  search(q);\n}, [q]);"), .code)
        XCTAssertEqual(ContentClassifier.classify("func greet() -> String {\n    return \"hi\"\n}"), .code)
        XCTAssertEqual(ContentClassifier.classify("Go to the shop."), .text)
    }
}
