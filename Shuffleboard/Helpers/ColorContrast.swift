import Foundation

// MARK: - SRGBColor

/// An sRGB colour with components from 0 to 1, parsed from the hex strings Deck stores for boards and labels.
///
/// Foundation only, so the contrast maths can be tested anywhere; `Color(_:)` in `Color+Hex.swift` turns one into a
/// SwiftUI colour.
struct SRGBColor: Equatable, Sendable {
    let red: Double
    let green: Double
    let blue: Double

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// Parses `RRGGBB` or `RRGGBBAA` (alpha ignored), with or without a leading `#`; nil for anything else.
    init?(hex: String) {
        var hexSanitized = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        hexSanitized = hexSanitized.replacingOccurrences(of: "#", with: "")
        var rgb: UInt64 = 0
        guard Scanner(string: hexSanitized).scanHexInt64(&rgb) else { return nil }
        if hexSanitized.count == 8 {
            rgb >>= 8
        } else if hexSanitized.count != 6 {
            return nil
        }
        self.init(
            red: Double((rgb & 0xFF0000) >> 16) / 255,
            green: Double((rgb & 0x00FF00) >> 8) / 255,
            blue: Double(rgb & 0x0000FF) / 255
        )
    }

    static let white = Self(red: 1, green: 1, blue: 1)
    static let black = Self(red: 0, green: 0, blue: 0)

    /// What a label chip shows when its colour is missing or can't be read: Deck's light grey `cccccc`.
    static let labelFallback = Self(red: 0.8, green: 0.8, blue: 0.8)

    /// The colour a label chip is filled with: the label's own colour, or `labelFallback`.
    static func label(hex: String?) -> Self {
        hex.flatMap(Self.init(hex:)) ?? labelFallback
    }

    /// WCAG 2 relative luminance, from 0 (black) to 1 (white).
    var relativeLuminance: Double {
        func linear(_ channel: Double) -> Double {
            channel <= 0.040_45 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG 2 contrast ratio with another colour, from 1 (the same) to 21 (black on white).
    func contrastRatio(with other: Self) -> Double {
        let lighter = max(relativeLuminance, other.relativeLuminance)
        let darker = min(relativeLuminance, other.relativeLuminance)
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// Black or white, whichever has the higher contrast with this colour as a background (as Deck's web UI does).
    ///
    /// One of the two always reaches at least 4.58:1, above the 4.5:1 WCAG asks for small text.
    var readableText: TextTone {
        contrastRatio(with: .black) >= contrastRatio(with: .white) ? .dark : .light
    }
}

// MARK: - TextTone

/// The colour of text drawn on a coloured background.
enum TextTone: Equatable, Sendable {
    /// Black text, for light backgrounds.
    case dark
    /// White text, for dark backgrounds.
    case light

    var color: SRGBColor {
        switch self {
        case .dark: .black
        case .light: .white
        }
    }
}

// MARK: - Avatar palette

/// The colours behind users' initials in avatar badges.
///
/// Fixed sRGB values (macOS's light-appearance teal, orange, pink, indigo, green, brown, purple and red) rather
/// than SwiftUI's system colours, which change with the appearance and can't be read back, so the initials' colour
/// can be worked out from them.
enum AvatarPalette {
    static let colors: [SRGBColor] = [
        "30B0C7", // teal
        "FF9500", // orange
        "FF2D55", // pink
        "5856D6", // indigo
        "34C759", // green
        "A2845E", // brown
        "AF52DE", // purple
        "FF3B30", // red
    ].compactMap(SRGBColor.init(hex:))

    /// The same colour for a user on every launch (`String.hashValue` changes between launches).
    static func color(forUID uid: String) -> SRGBColor {
        let sum = uid.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7FFF_FFFF }
        return colors[sum % colors.count]
    }
}
