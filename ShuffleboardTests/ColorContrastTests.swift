import Foundation
import XCTest
@testable import Shuffleboard

/// Label and avatar text is black or white, whichever reads better on the background (#212).
final class ColorContrastTests: XCTestCase {
    private func tone(_ hex: String, file: StaticString = #filePath, line: UInt = #line) -> TextTone? {
        guard let color = SRGBColor(hex: hex) else {
            XCTFail("Not a colour: \(hex)", file: file, line: line)
            return nil
        }
        return color.readableText
    }

    // MARK: - Parsing

    func testParsesSixAndEightDigitHex() {
        XCTAssertEqual(SRGBColor(hex: "FF8000"), SRGBColor(red: 1, green: 128.0 / 255, blue: 0))
        XCTAssertEqual(SRGBColor(hex: "#ff8000"), SRGBColor(red: 1, green: 128.0 / 255, blue: 0))
        XCTAssertEqual(SRGBColor(hex: " ff8000\n"), SRGBColor(red: 1, green: 128.0 / 255, blue: 0))
        // Alpha is ignored.
        XCTAssertEqual(SRGBColor(hex: "FF800040"), SRGBColor(red: 1, green: 128.0 / 255, blue: 0))
    }

    func testMalformedHexIsNil() {
        for hex in ["", "#", "fff", "12345", "1234567", "zzzzzz", "not a colour", "123456789"] {
            XCTAssertNil(SRGBColor(hex: hex), hex)
        }
    }

    func testMissingOrMalformedLabelColourFallsBackToLightGreyWithDarkText() {
        XCTAssertEqual(SRGBColor.label(hex: nil), SRGBColor(hex: "cccccc"))
        XCTAssertEqual(SRGBColor.label(hex: ""), SRGBColor(hex: "cccccc"))
        XCTAssertEqual(SRGBColor.label(hex: "zzzzzz"), SRGBColor(hex: "cccccc"))
        XCTAssertEqual(SRGBColor.label(hex: "31CC7C"), SRGBColor(hex: "31CC7C"))
        XCTAssertEqual(SRGBColor.label(hex: nil).readableText, .dark)
        XCTAssertEqual(SRGBColor.label(hex: "garbage").readableText, .dark)
    }

    // MARK: - Luminance and contrast

    func testRelativeLuminance() {
        XCTAssertEqual(SRGBColor.black.relativeLuminance, 0, accuracy: 0.000_1)
        XCTAssertEqual(SRGBColor.white.relativeLuminance, 1, accuracy: 0.000_1)
        // WCAG's linear segment for very dark channels.
        XCTAssertEqual(
            SRGBColor(red: 0, green: 0, blue: 10.0 / 255).relativeLuminance,
            0.0722 * (10.0 / 255) / 12.92,
            accuracy: 0.000_001
        )
    }

    func testContrastRatio() throws {
        XCTAssertEqual(SRGBColor.black.contrastRatio(with: .white), 21, accuracy: 0.001)
        XCTAssertEqual(SRGBColor.white.contrastRatio(with: .black), 21, accuracy: 0.001)
        XCTAssertEqual(SRGBColor.white.contrastRatio(with: .white), 1, accuracy: 0.001)
        // The issue's example: white on Deck's yellow is about 1.4:1.
        let yellow = try XCTUnwrap(SRGBColor(hex: "F1DB50"))
        XCTAssertEqual(yellow.contrastRatio(with: .white), 1.4, accuracy: 0.05)
    }

    // MARK: - Text tone

    func testLightBackgroundsGetDarkText() {
        for hex in ["F1DB50", "31CC7C", "F39C12", "FFFFFF", "cccccc"] {
            XCTAssertEqual(tone(hex), .dark, hex)
        }
    }

    func testDarkBackgroundsGetWhiteText() {
        for hex in ["000000", "B40000", "9C59B6", "1F4E8C"] {
            XCTAssertEqual(tone(hex), .light, hex)
        }
    }

    func testMidBluesGetWhateverReadsBetter() throws {
        // The issue expected white on 317CCC, but white reaches only 4.30:1 there and black 4.89:1, so black wins
        // (Deck's
        // web UI, which goes by CIELAB lightness, picks black too). The same goes for Deck's default blue 0082c9.
        for hex in ["317CCC", "0082c9"] {
            let background = try XCTUnwrap(SRGBColor(hex: hex))
            XCTAssertEqual(background.readableText, .dark, hex)
            XCTAssertLessThan(background.contrastRatio(with: .white), 4.5, hex)
            XCTAssertGreaterThanOrEqual(background.contrastRatio(with: .black), 4.5, hex)
        }
    }

    func testEveryPresetReadsAtLeastFourAndAHalfToOne() throws {
        // BoardColorPickerView.presetColors (a SwiftUI file, so not compiled into the Linux test harness).
        let presets = ["0082c9", "31CC7C", "FF7A66", "F1DB50", "9C59B6", "F39C12"]
        for hex in presets {
            let background = try XCTUnwrap(SRGBColor(hex: hex))
            XCTAssertGreaterThanOrEqual(background.contrastRatio(with: background.readableText.color), 4.5, hex)
        }
    }

    func testAnyColourReadsAtLeastFourAndAHalfToOne() {
        // Black or white always reaches 4.58:1 on any colour, so labels from the web UI are covered too.
        for value in stride(from: 0, through: 255, by: 15) {
            for background in [
                SRGBColor(red: Double(value) / 255, green: Double(value) / 255, blue: Double(value) / 255),
                SRGBColor(red: Double(value) / 255, green: 0.5, blue: 1 - Double(value) / 255),
                SRGBColor(red: 1, green: Double(value) / 255, blue: 0),
            ] {
                XCTAssertGreaterThanOrEqual(background.contrastRatio(with: background.readableText.color), 4.5)
            }
        }
    }

    // MARK: - Avatars

    func testAvatarInitialsReadAtLeastFourAndAHalfToOne() {
        XCTAssertEqual(AvatarPalette.colors.count, 8)
        for color in AvatarPalette.colors {
            XCTAssertGreaterThanOrEqual(color.contrastRatio(with: color.readableText.color), 4.5)
        }
    }

    func testAvatarColourIsStablePerUser() {
        XCTAssertEqual(AvatarPalette.color(forUID: "alice"), AvatarPalette.color(forUID: "alice"))
        XCTAssertTrue(AvatarPalette.colors.contains(AvatarPalette.color(forUID: "")))
        // Same hash as before #212, so each user keeps the colour they had.
        let sum = "alice".unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7FFF_FFFF }
        XCTAssertEqual(AvatarPalette.color(forUID: "alice"), AvatarPalette.colors[sum % 8])
    }
}
