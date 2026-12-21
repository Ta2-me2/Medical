import SwiftUI

/// "What's Due" on the Summary (SPEC F9): what doctors ordered and is not done
/// yet, what is to be repeated, the next visit. Only what checked records say
/// — see `CarePlan`.
struct WhatsDueSection: View {
    @Environment(ArchiveStore.self) private var store
    @Environment(Router.self) private var router

    let plan: CarePlan

    @State private var showsLater = false
    @State private var showsOld = false

    var body: some View {
        let items = plan.current + (showsLater ? plan.later : []) + (showsOld ? plan.old : [])

        VStack(alignment: .leading, spacing: Metrics.headerSpacing) {
            SectionHeader("What’s Due")
            GroupedRows {
                if items.isEmpty {
                    GroupedRow(showsDivider: false) {
                        Text("Nothing to do now")
                            .foregroundStyle(Palette.secondaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    GroupedRow(showsDivider: index < items.count - 1) { row(item) }
                }
            }
            HStack(spacing: 16) {
                if !plan.later.isEmpty {
                    Button(showsLater ? "Hide Later" : "Show \(plan.later.count) Later") { showsLater.toggle() }
                        .help("Not due for another three months or more")
                }
                if !plan.old.isEmpty {
                    Button(showsOld ? "Hide Older" : "Show \(plan.old.count) Older") { showsOld.toggle() }
                        .help("Ordered more than a year ago, and nothing in the archive says it was done")
                }
            }
            .buttonStyle(.link)
            .font(.subheadline)
        }
    }

    private func row(_ item: CareItem) -> some View {
        HStack(spacing: 10) {
            Button { router.open(event: item.recordID) } label: {
                HStack(spacing: 10) {
                    Image(systemName: item.order.kind.symbol)
                        .foregroundStyle(Palette.secondaryText)
                        .frame(width: 16)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.order.name).lineLimit(2)
                        Text(origin(item))
                            .font(.caption)
                            .foregroundStyle(Palette.secondaryText)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 12)
                    OrderStateLabel(item: item)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Open the record it was ordered in")

            OrderMenu(item: item)
        }
    }

    /// `Ordered 12 May 2026 · Cardiology consultation · every year`
    private func origin(_ item: CareItem) -> String {
        [String(localized: "Ordered \(item.orderedOn.medium)"), item.recordTitle, item.order.repeatText?.lowercased() ?? item.order.timing]
            .compactMap(\.self).joined(separator: " · ")
    }
}
