import Foundation
import XCTest
@testable import Shuffleboard

/// Reading the address typed on the sign-in screen (#215).
final class ServerAddressTests: XCTestCase {
    private func address(_ input: String, file: StaticString = #filePath, line: UInt = #line) -> ServerAddress? {
        switch ServerAddress.parse(input) {
        case let .success(address):
            return address
        case let .failure(error):
            XCTFail("\(input) was refused: \(error)", file: file, line: line)
            return nil
        }
    }

    private func assertURL(
        _ input: String,
        _ expected: String,
        upgraded: Bool = false,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let parsed = address(input, file: file, line: line) else { return }
        XCTAssertEqual(parsed.url.absoluteString, expected, input, file: file, line: line)
        XCTAssertEqual(parsed.upgradedFromHTTP, upgraded, input, file: file, line: line)
    }

    private func assertRefused(
        _ input: String,
        _ expected: ServerAddressError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        switch ServerAddress.parse(input) {
        case let .success(address):
            XCTFail("\(input) was accepted as \(address.url)", file: file, line: line)
        case let .failure(error):
            XCTAssertEqual(error, expected, input, file: file, line: line)
        }
    }

    // MARK: - Accepted

    func testABareHostGetsHTTPS() {
        assertURL("cloud.example", "https://cloud.example")
        XCTAssertEqual(address("cloud.example")?.displayName, "cloud.example")
        XCTAssertEqual(address("cloud.example")?.server, "cloud.example")
    }

    func testAPortAndASubFolderAreKept() {
        assertURL("cloud.example:8443/nextcloud/", "https://cloud.example:8443/nextcloud")
        let parsed = address("cloud.example:8443/nextcloud/")
        XCTAssertEqual(parsed?.displayName, "cloud.example:8443/nextcloud")
        XCTAssertEqual(parsed?.server, "cloud.example:8443")
        assertURL("https://cloud.example/tools/nextcloud", "https://cloud.example/tools/nextcloud")
        assertURL("cloud.example:443", "https://cloud.example", upgraded: false)
    }

    func testHTTPIsUpgradedAndSaysSo() {
        assertURL("http://cloud.example", "https://cloud.example", upgraded: true)
        assertURL("HTTP://Cloud.Example/", "https://cloud.example", upgraded: true)
        assertURL("https://cloud.example", "https://cloud.example")
        assertURL("HTTPS://CLOUD.EXAMPLE", "https://cloud.example")
    }

    func testAHostStartingWithHTTPIsAHost() {
        assertURL("httpd.example.com", "https://httpd.example.com")
        assertURL("http-cloud.example", "https://http-cloud.example")
        assertURL("https.example:8443", "https://https.example:8443")
    }

    func testPagesCopiedFromTheBrowserAreCutBackToTheServer() {
        assertURL("https://cloud.example/apps/deck/board/3", "https://cloud.example")
        assertURL("https://cloud.example/index.php/login", "https://cloud.example")
        assertURL("https://cloud.example/index.php/apps/deck/#/board/3", "https://cloud.example")
        assertURL("https://cloud.example/login?redirect_url=/apps/deck", "https://cloud.example")
        assertURL("https://cloud.example/ocs/v2.php/apps/deck", "https://cloud.example")
        assertURL("https://cloud.example/nextcloud/apps/deck/board/3", "https://cloud.example/nextcloud")
        assertURL("https://cloud.example/nextcloud/index.php/apps/files/", "https://cloud.example/nextcloud")
        assertURL("https://cloud.example/remote.php/dav/files/rob", "https://cloud.example")
        assertURL("cloud.example/status.php", "https://cloud.example")
    }

    func testQueryFragmentAndExtraSlashesAreDropped() {
        assertURL("https://cloud.example/?x=1#top", "https://cloud.example")
        assertURL("https://cloud.example#top", "https://cloud.example")
        assertURL("cloud.example?x=1", "https://cloud.example")
        assertURL("https://cloud.example//nextcloud//", "https://cloud.example/nextcloud")
        assertURL("https://cloud.example/./nextcloud/", "https://cloud.example/nextcloud")
    }

    func testTrailingDotsAndSurroundingSpaceAreIgnored() {
        assertURL("cloud.example.", "https://cloud.example")
        assertURL("https://cloud.example./nextcloud", "https://cloud.example/nextcloud")
        assertURL("  cloud.example\n", "https://cloud.example")
        assertURL("cloud.example:", "https://cloud.example")
    }

    func testIPAddresses() {
        assertURL("192.168.1.10", "https://192.168.1.10")
        assertURL("[::1]:8443", "https://[::1]:8443")
        assertURL("https://[2001:DB8::1]/nextcloud", "https://[2001:db8::1]/nextcloud")
        XCTAssertEqual(address("[::1]:8443")?.server, "[::1]:8443")
    }

    func testNamesInOtherScriptsUsePunycode() {
        assertURL("bücher.example", "https://xn--bcher-kva.example")
        assertURL("https://MÜNCHEN.example/cloud", "https://xn--mnchen-3ya.example/cloud")
        assertURL("日本語。jp", "https://xn--wgv71a119e.jp")
        assertURL("xn--bcher-kva.example", "https://xn--bcher-kva.example")
        // Shown as typed, in lower case.
        XCTAssertEqual(address("Bücher.example:8443")?.server, "bücher.example:8443")
        // A decomposed ü is the same name.
        assertURL("bu\u{0308}cher.example", "https://xn--bcher-kva.example")
    }

    func testPathCharactersAreEncodedOnce() {
        assertURL("cloud.example/my%20cloud", "https://cloud.example/my%20cloud")
        assertURL("cloud.example/wolke-ä", "https://cloud.example/wolke-%C3%A4")
        XCTAssertEqual(address("cloud.example/wolke-ä")?.displayName, "cloud.example/wolke-ä")
    }

    // MARK: - Refused

    func testNothingTypedIsRefusedWithoutAHint() {
        assertRefused("", .empty)
        assertRefused("   \n\t", .empty)
        assertRefused("https://", .missingHost)
        assertRefused("http://", .missingHost)
        assertRefused("https:///nextcloud", .missingHost)
        assertRefused(":8443", .missingHost)
        XCTAssertNil(ServerAddressError.empty.hint)
        XCTAssertNil(ServerAddressError.missingHost.hint, "still being typed")
    }

    func testCredentialsAreRefused() {
        assertRefused("user:pw@cloud.example", .credentials)
        assertRefused("https://rob@cloud.example/nextcloud", .credentials)
        assertRefused("https://user:pw@cloud.example:8443", .credentials)
    }

    func testSpacesAreRefused() {
        assertRefused("cloud example", .containsSpaces)
        assertRefused("https://cloud.example/next cloud", .containsSpaces)
        assertRefused("cloud\u{00A0}example", .containsSpaces)
    }

    func testOtherSchemesAreRefused() {
        assertRefused("ftp://cloud.example", .unsupportedScheme)
        assertRefused("file:///etc/passwd", .unsupportedScheme)
        assertRefused("webdav://cloud.example", .unsupportedScheme)
    }

    func testBadPortsAndHostsAreRefused() {
        assertRefused("cloud.example:0", .invalidPort)
        assertRefused("cloud.example:65536", .invalidPort)
        assertRefused("cloud.example:84a3", .invalidPort)
        assertRefused("cloud..example", .invalidHost)
        assertRefused("cloud.example..", .invalidHost)
        assertRefused(".", .invalidHost)
        assertRefused("cloud!.example", .invalidHost)
        assertRefused("::1", .invalidHost)
        assertRefused("[::1", .invalidHost)
        assertRefused("[::1]x", .invalidHost)
        assertRefused("[cloud.example]", .invalidHost)
        assertRefused("[fe80::1%25en0]", .invalidHost)
        assertRefused("cloud\\example", .invalidHost)
        assertRefused("bücher／example", .invalidHost)
        assertRefused(String(repeating: "a", count: 64) + ".example", .invalidHost)
    }

    func testEveryRefusalWorthMentioningHasAHint() {
        for error in [ServerAddressError.containsSpaces, .credentials, .unsupportedScheme, .invalidPort, .invalidHost] {
            let hint = error.hint ?? ""
            XCTAssertGreaterThan(hint.split(separator: " ").count, 3, "\(error): \(hint)")
            XCTAssertTrue(hint.hasSuffix("."), "\(error): \(hint)")
        }
    }

    // MARK: - Punycode

    /// The examples of RFC 3492, section 7.1, in lower case.
    func testPunycodeMatchesTheRFC() {
        let examples = [
            (
                "\u{0644}\u{064A}\u{0647}\u{0645}\u{0627}\u{0628}\u{062A}\u{0643}\u{0644}\u{0645}\u{0648}\u{0634}"
                    + "\u{0639}\u{0631}\u{0628}\u{064A}\u{061F}",
                "egbpdaj6bu4bxfgehfvwxn"
            ),
            ("\u{4ED6}\u{4EEC}\u{4E3A}\u{4EC0}\u{4E48}\u{4E0D}\u{8BF4}\u{4E2D}\u{6587}", "ihqwcrb4cv8a8dqg056pqjye"),
            ("b\u{00FC}cher", "bcher-kva"),
            ("3\u{5E74}b\u{7D44}\u{91D1}\u{516B}\u{5148}\u{751F}", "3b-ww4c5e180e575a65lsy2b"),
        ]
        for (label, expected) in examples {
            XCTAssertEqual(Punycode.encode(Array(label.unicodeScalars)), expected, label)
        }
    }
}
