import SwiftUI

/// A document as one compact line, for places that list documents inside
/// something else — a medical record, a search result.
struct DocumentRow: View {
    let document: StoredDocument
    /// Which pages the citing record uses. Whole document when omitted.
    var pages: PageSelection = .wholeDocument
    var usage: String?

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: document.kind.symbol)
                .font(.title3)
                .foregroundStyle(Palette.secondaryText)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text(document.displayName)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(document.fileExtension)
                    if !pages.isWholeDocument {
                        Text("·")
                        // The pages this record is about, called out because on
                        // a ninety-page card they are the whole point.
                        Text(pages.localizedText)
                            .foregroundStyle(Palette.secondaryText)
                    } else if let count = document.pageCountText {
                        Text("·")
                        Text(count)
                    }
                    Text("·")
                    Text(document.formattedSize)
                    if let usage {
                        Text("·")
                        Text(usage).lineLimit(1)
                    }
                }
                .font(.caption)
                .foregroundStyle(Palette.secondaryText)
            }

            Spacer(minLength: 8)

            Image(systemName: "eye")
                .imageScale(.small)
                .foregroundStyle(Palette.tertiaryText)
        }
        .contentShape(.rect)
    }
}
