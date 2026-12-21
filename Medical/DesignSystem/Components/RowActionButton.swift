import SwiftUI

/// The small grey symbol at the end of a row: take it away, delete it.
///
/// The symbol stays small, the place to press does not: macOS asks for at
/// least 20 × 20 pt, and a bare symbol is 13. The words are both the tooltip
/// and what VoiceOver reads.
struct RowActionButton: View {
    var symbol = "minus.circle.fill"
    let help: LocalizedStringResource
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .foregroundStyle(Palette.secondaryText)
                .frame(width: Metrics.rowAction, height: Metrics.rowAction)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(Text(help))
        .accessibilityLabel(Text(help))
    }
}
