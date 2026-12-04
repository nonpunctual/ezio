import XCTest
@testable import ezio

private let fixture = """
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><array><dict>
<key>IORegistryEntryName</key><string>Root</string>
<key>IOObjectClass</key><string>IORegistryEntry</string>
<key>IORegistryEntryID</key><integer>4294967296</integer>
<key>IORegistryEntryChildren</key><array>
<dict>
<key>IORegistryEntryName</key><string>Alpha</string>
<key>IOObjectClass</key><string>AlphaClass</string>
<key>IORegistryEntryID</key><integer>4294967297</integer>
<key>Big</key><integer>18446744073709551615</integer>
<key>Neg</key><integer>-5</integer>
<key>Padded</key><data>QUJDREUAAAAAAA==</data>
<key>SmallInt</key><data>ZAAAAA==</data>
<key>Quoted</key><string>a"b\\c</string>
</dict>
<dict>
<key>IORegistryEntryName</key><string>Beta</string>
<key>IOObjectClass</key><string>BetaClass</string>
<key>IORegistryEntryID</key><integer>4294967298</integer>
</dict>
</array></dict></array></plist>
"""

private func loadFixture() throws -> IORegNode {
    try parsePlane(data: Data(fixture.utf8))
}

private func evalFixture(_ path: String) throws -> EvalResult {
    let root = try loadFixture()
    return try evaluate(expr: PathParser.parse(path), planeLoader: { _ in root })
}

private func nodeNames(_ result: EvalResult) -> [String] {
    guard case .nodes(let contexts) = result else { return [] }
    return contexts.map { $0.node.name }
}

final class PathParserTests: XCTestCase {
    func testBareAsteriskMatchesEveryDescendant() throws {
        XCTAssertEqual(nodeNames(try evalFixture("*")), ["Alpha", "Beta"])
    }

    func testUnterminatedQuoteIsAnError() {
        XCTAssertThrowsError(try PathParser.parse("\"abc"))
    }

    func testPositionZeroAndNegativeAreErrors() {
        XCTAssertThrowsError(try PathParser.parse("/IOService//[0]"))
        XCTAssertThrowsError(try PathParser.parse("/IOService//[-1]"))
    }

    func testPositionSelectsNthChild() throws {
        XCTAssertEqual(nodeNames(try evalFixture("/IOService/[2]")), ["Beta"])
        XCTAssertEqual(nodeNames(try evalFixture("/IOService/[3]")), [])
    }

    func testClassAndNamePredicates() throws {
        XCTAssertEqual(nodeNames(try evalFixture("/IOService//[AlphaClass]")), ["Alpha"])
        XCTAssertEqual(nodeNames(try evalFixture("/IOService//[contains(@name,\"et\")]")), ["Beta"])
        XCTAssertEqual(nodeNames(try evalFixture("/IOService//[@id=0x100000002]")), ["Beta"])
    }
}

final class ValueTests: XCTestCase {
    func testUnsignedAndNegativeIntegers() throws {
        let alpha = try loadFixture().children[0]
        XCTAssertEqual(rawString(alpha.properties["Big"]!), "18446744073709551615")
        XCTAssertEqual(rawString(alpha.properties["Neg"]!), "-5")
    }

    func testNulPaddedDataBecomesText() {
        XCTAssertEqual(decodeBytesAsString([0x41, 0x42, 0x43, 0x44, 0x45, 0, 0, 0, 0, 0]), "ABCDE")
        XCTAssertEqual(decodeBytesAsString([0x68, 0x69, 0]), "hi")
        XCTAssertEqual(decodeBytesAsString([0x68, 0x69]), "hi")
    }

    func testSmallLittleEndianIntegerStaysHex() {
        XCTAssertNil(decodeBytesAsString([0x64, 0, 0, 0]))
        XCTAssertNil(decodeBytesAsString([0, 0, 0, 0]))
    }

    func testDisplayEscaping() {
        XCTAssertEqual(formatValue(.string("a\"b\\c\nd"), indent: 0), "\"a\\\"b\\\\c\\nd\"")
    }
}
