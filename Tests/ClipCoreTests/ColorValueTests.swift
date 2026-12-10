import XCTest
@testable import ClipCore

final class ColorValueTests: XCTestCase {
    func testHexRoundTrip() throws {
        let c = try XCTUnwrap(ColorValue(parsing: "#f2b544"))
        XCTAssertEqual(c.hex, "#F2B544")
        XCTAssertEqual(c.rgbString, "rgb(242, 181, 68)")
        XCTAssertEqual(c.hslString, "hsl(39, 87%, 61%)")
        XCTAssertEqual(c.swiftUI, "Color(red: 0.949, green: 0.71, blue: 0.267)")
    }

    func testShortHexAndAlpha() throws {
        XCTAssertEqual(try XCTUnwrap(ColorValue(parsing: "#FB4")).hex, "#FFBB44")
        let a = try XCTUnwrap(ColorValue(parsing: "#F2B54480"))
        XCTAssertEqual(a.rgbString, "rgba(242, 181, 68, 0.5)")
        XCTAssertEqual(a.hex, "#F2B54480")
    }

    func testRGBAndHSLParsing() throws {
        XCTAssertEqual(try XCTUnwrap(ColorValue(parsing: "rgb(242, 181, 68)")).hex, "#F2B544")
        XCTAssertEqual(try XCTUnwrap(ColorValue(parsing: "hsl(0, 100%, 50%)")).hex, "#FF0000")
        XCTAssertEqual(try XCTUnwrap(ColorValue(parsing: "rgba(0, 0, 0, 0.25)")).alpha, 0.25)
    }

    func testRejectsNonColors() {
        XCTAssertNil(ColorValue(parsing: "#12345"))
        XCTAssertNil(ColorValue(parsing: "#zzzzzz"))
        XCTAssertNil(ColorValue(parsing: "rgb(300, 0, 0)"))
        XCTAssertNil(ColorValue(parsing: "F2B544"))
    }
}
