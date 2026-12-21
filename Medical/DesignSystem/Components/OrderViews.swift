import SwiftUI

/// When an order is due, in a word, wherever orders are listed. Colour only
/// where something is late; the symbol says it without the colour.
struct OrderStateLabel: View {
    let item: CareItem

    var body: some View {
        switch item.state {
        case .settled:
            label(settled,
                  symbol: item.order.closure == .notNeeded || item.isSuperseded ? nil : "checkmark", tint: Palette.secondaryText)
        case .awaitingCheck:
            label(String(localized: "Result to check"), symbol: "checklist", tint: Palette.selection)
        case .overdue:
            label(dated, symbol: "exclamationmark.circle.fill", tint: Palette.warning)
        case .scheduled:
            label(dated, symbol: "clock", tint: Palette.secondaryText)
        case .open:
            label(String(localized: "Not done yet"), symbol: nil, tint: Palette.secondaryText)
        }
    }

    private var settled: String {
        if let closure = item.order.closure { return closure.title.localized() }
        return item.isSuperseded ? String(localized: "Ordered again later") : String(localized: "Done (order)", defaultValue: "Done")
    }

    /// `Overdue by 3 weeks · 14 Jan 2026`
    private var dated: String {
        [item.timing()?.localizedText, item.due?.medium].compactMap(\.self).joined(separator: " · ")
    }

    private func label(_ text: String, symbol: String?, tint: Color) -> some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol).imageScale(.small).foregroundStyle(tint) }
            Text(text).monospacedDigit()
                .foregroundStyle(tint == Palette.secondaryText ? Palette.secondaryText : Palette.primaryText)
        }
        .font(.caption)
        .fixedSize()
    }
}

/// What a person can say about an order: which record is its result, that it
/// was done without one, or that it is not needed. Nothing settles itself.
struct OrderMenu: View {
    @Environment(ArchiveStore.self) private var store

    let item: CareItem

    var body: some View {
        Menu {
            let archive = store.archive
            let likely = archive.likelyResults(for: item.id)
            if item.state != .settled {
                if !likely.isEmpty {
                    Section("Done: This Is the Result") {
                        ForEach(likely) { resultButton($0) }
                    }
                }
                let rest = others(in: archive, except: Set(likely.map(\.id)))
                if !rest.isEmpty {
                    Menu(likely.isEmpty ? "Done: Choose the Result" : "Another Record") {
                        ForEach(rest) { resultButton($0) }
                    }
                }
                Divider()
                Button("Done, No Record") { close(.done) }
                Button("Not Needed") { close(.notNeeded) }
            }
            if item.order.closure != nil {
                Button("Still to Do") { close(nil) }
            }
            if !item.results.isEmpty {
                Section("Results") {
                    ForEach(item.results) { result in
                        Button("Unlink “\(result.title)” · \(result.date.medium)") {
                            let order = item.id
                            store.update { $0.unlink(order: order, fromResult: result.id) }
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .foregroundStyle(Palette.secondaryText)
                .frame(width: 26, height: 26)
                .contentShape(.rect)
                .accessibilityLabel("Actions for \(item.order.name)")
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Link the result, or mark it done or not needed")
    }

    private func resultButton(_ record: MedicalEvent) -> some View {
        Button("\(record.title) · \(record.date.medium)") {
            let order = item.id, id = record.id
            store.update { $0.link(order: order, toResult: id) }
        }
    }

    /// The person's other records since the order, newest first.
    private func others(in archive: Archive, except shown: Set<UUID>) -> [MedicalEvent] {
        guard let visit = archive.event(id: item.recordID) else { return [] }
        let owner = archive.ownerID(of: visit)
        let linked = Set(item.results.map(\.id))
        return Array(archive.eventsNewestFirst.filter { record in
            record.id != visit.id && record.date >= visit.date && archive.ownerID(of: record) == owner
                && !shown.contains(record.id) && !linked.contains(record.id)
        }.prefix(30))
    }

    private func close(_ closure: CareOrder.Closure?) {
        let order = item.id
        store.update { $0.setClosure(closure, forOrder: order) }
    }
}
