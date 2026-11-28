import Foundation
import XCTest
@testable import Shuffleboard

/// Which links from card descriptions the app opens (#208): web and mail only.
final class LinkPolicyTests: XCTestCase {
    private func allows(_ string: String, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        guard let url = URL(string: string) else {
            XCTFail("Not a URL: \(string)", file: file, line: line)
            return false
        }
        return LinkPolicy.allows(url)
    }

    func testAllowsWebAndMailLinks() {
        XCTAssertTrue(allows("https://example.com/notes"))
        XCTAssertTrue(allows("http://example.com"))
        XCTAssertTrue(allows("mailto:alice@example.com"))
        XCTAssertTrue(allows("mailto:alice@example.com?subject=Card"))
    }

    func testSchemesAreCaseInsensitive() {
        XCTAssertTrue(allows("HTTPS://example.com"))
        XCTAssertTrue(allows("Http://example.com"))
        XCTAssertTrue(allows("MailTo:alice@example.com"))
        XCTAssertFalse(allows("FiLe:///Applications"))
        XCTAssertFalse(allows("SMB://server/share"))
    }

    func testRefusesOtherSchemes() {
        XCTAssertFalse(allows("file:///Applications"))
        XCTAssertFalse(allows("smb://server/share"))
        XCTAssertFalse(allows("afp://server/share"))
        XCTAssertFalse(allows("shortcuts://run-shortcut?name=Wipe"))
        XCTAssertFalse(allows("javascript:alert(1)"))
        XCTAssertFalse(allows("x-apple.systempreferences:com.apple.preference.security"))
        XCTAssertFalse(allows("ftp://example.com/file"))
        XCTAssertFalse(allows("tel:+3531234567"))
        XCTAssertFalse(allows("data:text/html,hello"))
    }

    func testRefusesLinksWithoutASchemeOrHost() {
        XCTAssertFalse(allows("notes/plan.md"))
        XCTAssertFalse(allows("//example.com/path"))
        XCTAssertFalse(allows("example.com"))
        XCTAssertFalse(allows("https:relative"))
        XCTAssertFalse(allows("http:///path"))
    }

    func testRemovingDisallowedLinksKeepsTextAndAllowedLinks() throws {
        let web = try XCTUnwrap(URL(string: "https://example.com"))
        let file = try XCTUnwrap(URL(string: "file:///Applications"))
        var text = AttributedString("See ")
        var good = AttributedString("notes")
        good.link = web
        var bad = AttributedString("apps")
        bad.link = file
        bad.languageIdentifier = "ga"
        text += good
        text += AttributedString(" and ")
        text += bad

        let result = LinkPolicy.removingDisallowedLinks(from: text)

        XCTAssertEqual(String(result.characters), "See notes and apps")
        XCTAssertEqual(result.runs.compactMap(\.link), [web])
        let apps = try XCTUnwrap(result.range(of: "apps"))
        XCTAssertNil(result[apps].runs.first?.link)
        XCTAssertEqual(result[apps].runs.first?.languageIdentifier, "ga")
    }

    func testRemovingDisallowedLinksLeavesSafeTextAlone() throws {
        var text = AttributedString("Plain ")
        var link = AttributedString("site")
        link.link = try XCTUnwrap(URL(string: "https://example.com"))
        text += link
        XCTAssertEqual(LinkPolicy.removingDisallowedLinks(from: text), text)
    }

    #if os(macOS)
    /// The Markdown a description is parsed with (`MarkdownView.inline`); its parser only exists on Apple systems.
    func testMarkdownLinksToOtherSchemesBecomePlainText() throws {
        let markdown = "[x](file:///Applications), [notes](https://example.com) and [run](shortcuts://run-shortcut)"
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let parsed = try AttributedString(markdown: markdown, options: options)

        let result = LinkPolicy.removingDisallowedLinks(from: parsed)

        XCTAssertEqual(String(result.characters), "x, notes and run")
        XCTAssertEqual(result.runs.compactMap(\.link), try [XCTUnwrap(URL(string: "https://example.com"))])
    }
    #endif
}
