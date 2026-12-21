import SwiftUI

/// A warning or a confirmation in small type: the symbol carries the colour,
/// the words stay in the text colour.
///
/// Orange and green words on a white window are about 2.3 : 1, half of what
/// small text needs (`docs/DESIGN-REVIEW.md`, Д-01).
struct ToneLabelStyle: LabelStyle {
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            configuration.icon.foregroundStyle(tint)
            configuration.title.foregroundStyle(Palette.primaryText)
        }
    }
}

extension LabelStyle where Self == ToneLabelStyle {
    static func tone(_ tint: Color) -> ToneLabelStyle { ToneLabelStyle(tint: tint) }
}
