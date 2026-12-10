import XCTest
@testable import ClipCore

final class NoteTextTests: XCTestCase {
    let body = "Launch checklist\n- [x] Final copy\n- [ ] Pricing slide\n- [ ] Press kit"

    func testTitleAndPreview() {
        XCTAssertEqual(NoteText.title(of: body), "Launch checklist")
        XCTAssertEqual(NoteText.preview(of: body), "☑ Final copy  ☐ Pricing slide  ☐ Press kit")
        XCTAssertEqual(NoteText.title(of: "\n\n# Ideas\nmore"), "Ideas")
        XCTAssertEqual(NoteText.title(of: "  "), "Untitled")
        XCTAssertEqual(NoteText.title(of: "- [ ] buy milk"), "☐ buy milk")
    }

    func testProgress() {
        XCTAssertEqual(NoteText.progress(of: body), NoteText.Progress(done: 1, total: 3))
        XCTAssertNil(NoteText.progress(of: "plain note"))
    }

    func testToggle() {
        let toggled = NoteText.toggling(line: 2, in: body)
        XCTAssertEqual(NoteText.progress(of: toggled), NoteText.Progress(done: 2, total: 3))
        XCTAssertTrue(toggled.contains("- [x] Pricing slide"))
        XCTAssertEqual(NoteText.toggling(line: 1, in: body).components(separatedBy: "\n")[1], "- [ ] Final copy")
        XCTAssertEqual(NoteText.toggling(line: 0, in: body), body)
        XCTAssertEqual(NoteText.toggling(line: 99, in: body), body)
    }
}
