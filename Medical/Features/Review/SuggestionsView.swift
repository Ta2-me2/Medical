import SwiftUI

/// Orders an assistant suggests for records already checked (DECISIONS п. 18).
///
/// The records themselves have not changed: each card adds its rows to its
/// record, or goes. The words of the document stand under each row, so most
/// can be judged without opening the scan.
struct SuggestionsView: View {
    @Environment(ArchiveStore.self) private var store
    @Environment(Router.self) private var router

    /// Rows unticked, by order id and by link.
    @State private var leftOut: Set<UUID> = []
    @State private var linksLeftOut: Set<OrderProposal.Link> = []
    @State private var added: (proposal: OrderProposal, title: String, links: [OrderProposal.Link])?
    @State private var dismissed: (proposal: OrderProposal, title: String)?

    var body: some View {
        let archive = store.shown

        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.rowSpacing) {
                Text("An assistant read these in records you have already checked. Untick what is wrong; nothing is in a record until you add it.")
                    .foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 4)

                if added != nil || dismissed != nil { undoBar }

                ForEach(archive.waitingProposals) { proposal in
                    if let record = archive.event(id: proposal.recordID) { card(proposal, record, archive) }
                }
            }
            .frame(maxWidth: Metrics.readableWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
            .pageInsets()
        }
    }

    private var undoBar: some View {
        HStack(spacing: 8) {
            Image(systemName: added != nil ? "checkmark.circle.fill" : "xmark.circle")
                .foregroundStyle(added != nil ? Palette.complete : Palette.secondaryText)
            Text(added.map { String(localized: "Added to “\($0.title)”.") } ?? String(localized: "Suggestion for “\(dismissed?.title ?? "")” dismissed."))
                .lineLimit(1)
            Spacer(minLength: 8)
            Button("Undo", action: undo).buttonStyle(.link)
        }
        .font(.callout)
        .padding(.vertical, 4)
    }

    private func card(_ proposal: OrderProposal, _ record: MedicalEvent, _ archive: Archive) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.title).font(.headline)
                    Text([record.date.medium, archive.attribution(for: record), proposal.source.localizedTitle].compactMap(\.self).joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(Palette.secondaryText)
                }
                Spacer(minLength: 8)
                Button("Open Record") { router.open(event: record.id) }
                    .buttonStyle(.link)
                    .font(.subheadline)
            }

            VStack(alignment: .leading, spacing: 10) {
                ForEach(proposal.orders) { order in
                    row(order, links: proposal.links.filter { $0.orderID == order.id }, isNew: true, archive)
                }
                // Results of orders the record already has.
                ForEach(record.orders.filter { order in proposal.links.contains { $0.orderID == order.id } }) { order in
                    row(order, links: proposal.links.filter { $0.orderID == order.id }, isNew: false, archive)
                }
            }

            HStack(spacing: 10) {
                Spacer()
                Button("Dismiss") { dismiss(proposal, record) }
                Button("Add to Record") { add(proposal, record) }
                    .buttonStyle(.borderedProminent)
                    .disabled(kept(proposal).orders.isEmpty && kept(proposal).links.isEmpty)
            }
        }
        .cardSurface()
    }

    private func row(_ order: CareOrder, links: [OrderProposal.Link], isNew: Bool, _ archive: Archive) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if isNew {
                TickBox(isOn: ticked(order.id, in: $leftOut)) { title(order) }
            } else {
                title(order)
            }
            ForEach(links, id: \.self) { link in
                if let result = archive.event(id: link.recordID) {
                    TickBox(isOn: ticked(link, in: $linksLeftOut)) {
                        Text("Done: \(result.title) · \(result.date.medium)")
                            .font(.callout)
                    }
                    .disabled(leftOut.contains(order.id))
                    .padding(.leading, 20)
                }
            }
        }
    }

    private func title(_ order: CareOrder) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                Image(systemName: order.kind.symbol)
                    .imageScale(.small)
                    .foregroundStyle(Palette.secondaryText)
                    .frame(width: 16)
                Text(order.name)
                if let when = [order.due.map { String(localized: "due \($0.medium)") }, order.repeatText?.lowercased()].compactMap(\.self).nilIfEmptyJoined {
                    Text(when).font(.caption).foregroundStyle(Palette.secondaryText)
                }
            }
            if let printed = [order.originalName.map { "“\($0)”" }, order.timing, order.notes].compactMap(\.self).nilIfEmptyJoined {
                Text(printed)
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
                    .padding(.leading, 22)
            }
        }
    }

    private func ticked<T: Hashable>(_ value: T, in set: Binding<Set<T>>) -> Binding<Bool> {
        Binding(
            get: { !set.wrappedValue.contains(value) },
            set: { on in if on { set.wrappedValue.remove(value) } else { set.wrappedValue.insert(value) } }
        )
    }

    private func kept(_ proposal: OrderProposal) -> (orders: Set<UUID>, links: Set<OrderProposal.Link>) {
        let orders = Set(proposal.orders.map(\.id)).subtracting(leftOut)
        return (orders, Set(proposal.links.filter { !linksLeftOut.contains($0) && !leftOut.contains($0.orderID) }))
    }

    private func add(_ proposal: OrderProposal, _ record: MedicalEvent) {
        let kept = kept(proposal)
        store.update { $0.accept(proposal.id, orders: kept.orders, links: kept.links) }
        added = (proposal, record.title, Array(kept.links))
        dismissed = nil
    }

    private func dismiss(_ proposal: OrderProposal, _ record: MedicalEvent) {
        store.update { $0.dismiss(proposal.id) }
        dismissed = (proposal, record.title)
        added = nil
    }

    private func undo() {
        if let added {
            store.update { $0.restore(added.proposal, linked: added.links) }
        } else if let dismissed {
            store.update { $0.restore(dismissed.proposal, linked: []) }
        }
        added = nil
        dismissed = nil
    }
}
