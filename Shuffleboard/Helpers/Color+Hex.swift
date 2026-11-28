import SwiftUI

extension Color {
    init(_ rgb: SRGBColor) {
        self.init(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue)
    }

    init?(hex: String) {
        guard let rgb = SRGBColor(hex: hex) else { return nil }
        self.init(rgb)
    }

    /// Black or white, whichever reads better on `background` (#212).
    static func readableText(on background: SRGBColor) -> Color {
        Color(background.readableText.color)
    }

    /// Black or white, whichever reads better on a label or board colour; a missing or malformed colour counts as
    /// the light grey label chips fall back to.
    static func readableText(onHex hex: String?) -> Color {
        readableText(on: .label(hex: hex))
    }
}
