import SwiftUI

// MARK: - Label chips

/// Fills a label chip with the label's colour and draws its text in black or white, whichever reads better on it
/// (#212). With Increase Contrast on, the chip also gets a thin border so a light label stands out from the card.
private struct LabelChipStyle: ViewModifier {
    let hex: String?

    func body(content: Content) -> some View {
        let background = SRGBColor.label(hex: hex)
        content
            .background(Color(background))
            .foregroundStyle(Color.readableText(on: background))
            .clipShape(Capsule())
            .increasedContrastBorder(Capsule())
    }
}

// MARK: - Increase Contrast border

/// A thin border around a colour swatch, chip or dot, drawn only when Increase Contrast is on.
private struct IncreasedContrastBorder<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content.overlay {
            if contrast == .increased {
                shape.strokeBorder(Color.primary.opacity(0.7), lineWidth: 1)
            }
        }
    }
}

extension View {
    /// Styles this view as a chip for a label with the given colour (e.g. `"31CC7C"`).
    func labelChip(hex: String?) -> some View {
        modifier(LabelChipStyle(hex: hex))
    }

    /// Outlines this view with `shape` when Increase Contrast is on, so a light colour stands out from its background.
    func increasedContrastBorder(_ shape: some InsettableShape) -> some View {
        modifier(IncreasedContrastBorder(shape: shape))
    }
}
