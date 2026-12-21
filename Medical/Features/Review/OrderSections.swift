import SwiftUI

/// What the doctor ordered, on the review screen: one row per test,
/// examination, referral or return visit.
struct OrdersSection: View {
    @Environment(ArchiveStore.self) private var store

    let record: MedicalEvent

    var body: some View {
        Section {
            ForEach(record.orders) { order in row(order) }
            Button("Add Order") {
                edit { $0.orders.append(CareOrder(name: "")) }
            }
        } header: {
            Text("Ordered by the Doctor")
        } footer: {
            Text("Tests, examinations, referrals and the next visit, as the document says. They show under What’s Due until done.")
                .font(.caption)
                .foregroundStyle(Palette.secondaryText)
        }
    }

    private func row(_ order: CareOrder) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Picker("Kind", selection: binding(order, \.kind)) {
                    ForEach(CareOrder.Kind.allCases) { Text($0.title.localized()).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                TextField("Order", text: binding(order, \.name), prompt: Text("What was ordered"), axis: .vertical)
                    .labelsHidden()
                RowActionButton(help: "Remove this order") {
                    let id = record.id, orderID = order.id
                    store.update { archive in
                        archive.edit(id) { $0.orders.removeAll { $0.id == orderID } }
                        archive.dropDanglingOrders([orderID])
                    }
                }
            }
            HStack(spacing: 8) {
                DueField(due: binding(order, \.due), startingFrom: record.date.date)
                Picker("Repeat", selection: binding(order, \.everyMonths)) {
                    Text("Once").tag(Int?.none)
                    Divider()
                    let usual = [1, 3, 6, 12, 24, 36, 60]
                    let months = (usual + [order.everyMonths].compactMap(\.self).filter { !usual.contains($0) }).sorted()
                    ForEach(months, id: \.self) { count in
                        Text(IntervalText.every(months: count)).tag(Int?.some(count))
                    }
                }
                .labelsHidden()
                .fixedSize()
                Spacer(minLength: 0)
            }
            if let printed = [order.originalName, order.timing, order.notes].compactMap(\.self).nilIfEmptyJoined {
                Text(printed)
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
                    .textSelection(.enabled)
            }
        }
        .padding(.vertical, 2)
    }

    private func edit(_ change: @escaping (inout MedicalEvent) -> Void) {
        let id = record.id
        store.update { $0.edit(id, change) }
    }

    private func binding<T>(_ order: CareOrder, _ field: WritableKeyPath<CareOrder, T>) -> Binding<T> {
        let id = record.id
        return Binding(
            get: { store.archive.event(id: id)?.orders.first { $0.id == order.id }?[keyPath: field] ?? order[keyPath: field] },
            set: { value in
                edit { record in
                    if let index = record.orders.firstIndex(where: { $0.id == order.id }) { record.orders[index][keyPath: field] = value }
                }
            }
        )
    }
}

// File scope: see `BoosterField` on nested types passed through bindings.
private enum DueMode: Hashable {
    case none, day, month, year
}

/// When an order is due: not said, a day, a month or a year.
private struct DueField: View {
    @Binding var due: DateValue?
    let startingFrom: Date

    var body: some View {
        Picker("Due", selection: Binding(get: { mode }, set: { set($0) })) {
            Text("No date").tag(DueMode.none)
            Divider()
            Text("On a day").tag(DueMode.day)
            Text("In a month").tag(DueMode.month)
            Text("In a year").tag(DueMode.year)
        }
        .labelsHidden()
        .fixedSize()
        if let due {
            DatePicker("Due", selection: Binding(
                get: { due.date },
                set: { self.due = DateValue($0, precision: due.precision) }
            ), displayedComponents: .date)
            .labelsHidden()
            if due.precision != .day {
                Text(due.formatted).font(.caption).foregroundStyle(Palette.secondaryText)
            }
        }
    }

    private var mode: DueMode {
        switch due?.precision {
        case nil: .none
        case .day: .day
        case .month: .month
        case .year: .year
        }
    }

    private func set(_ mode: DueMode) {
        let precision: DateValue.Precision
        switch mode {
        case .none: due = nil; return
        case .day: precision = .day
        case .month: precision = .month
        case .year: precision = .year
        }
        due = DateValue(due?.date ?? startingFrom, precision: precision)
    }
}

/// Which earlier orders this record is the result of. Absent when there is
/// nothing to link: most records are nobody's result.
struct AnswersSection: View {
    @Environment(ArchiveStore.self) private var store

    let record: MedicalEvent

    var body: some View {
        let offered = store.archive.ordersToAnswer(with: record.id)
        if !record.answers.isEmpty || !offered.likely.isEmpty || !offered.others.isEmpty {
            Section {
                ForEach(record.answers, id: \.self) { id in
                    if let (order, visit) = store.archive.order(id: id) {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark").foregroundStyle(Palette.secondaryText)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(order.name)
                                Text("Ordered \(visit.date.medium) · \(visit.title)")
                                    .font(.caption)
                                    .foregroundStyle(Palette.secondaryText)
                            }
                            Spacer(minLength: 8)
                            RowActionButton(help: "This is not its result") {
                                let recordID = record.id
                                store.update { $0.unlink(order: id, fromResult: recordID) }
                            }
                        }
                    }
                }
                ForEach(offered.likely) { item in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(item.order.name)?")
                            Text("Ordered \(item.orderedOn.medium) · \(item.recordTitle)")
                                .font(.caption)
                                .foregroundStyle(Palette.secondaryText)
                        }
                        Spacer(minLength: 8)
                        Button("This Is the Result") { link(item) }
                    }
                }
                if !offered.others.isEmpty {
                    Menu("Link to Another Order") {
                        ForEach(offered.others) { item in
                            Button("\(item.order.name) · \(item.orderedOn.medium)") { link(item) }
                        }
                    }
                    .menuStyle(.button)
                    .fixedSize()
                }
            } header: {
                Text("Result of an Order")
            } footer: {
                Text("Linking it marks the order as done.")
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
            }
        }
    }

    private func link(_ item: CareItem) {
        let recordID = record.id, order = item.id
        store.update { $0.link(order: order, toResult: recordID) }
    }
}
