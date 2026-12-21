import Foundation

// What a doctor ordered, and what of it is due (SPEC F6, F9, ROADMAP 10b,
// DECISIONS п. 18).
//
// An order belongs to the record of the visit it was written at. What came of
// it is said by the result's own record (`MedicalEvent.answers`), so there is
// one copy of the link: delete the result and the order is open again, let an
// assistant fill in a draft of the result and the confirmed visit need not
// change. Everything "due" is worked out from these, never stored — and only
// from what a document says: the app invents no check-ups of its own.

/// One thing a doctor asked for: a test, an examination, a specialist, a
/// return visit.
nonisolated struct CareOrder: Identifiable, Hashable, Codable, Sendable {

    enum Kind: String, Codable, CaseIterable, Sendable, Identifiable {
        /// A laboratory test.
        case test
        /// An examination: ECG, ultrasound, X-ray, MRI.
        case examination
        /// Another doctor to see.
        case referral
        /// Coming back to the same doctor.
        case visit

        var id: String { rawValue }

        var title: String {
            switch self {
            case .test: "Lab test"
            case .examination: "Examination"
            case .referral: "Referral"
            case .visit: "Return visit"
            }
        }

        var symbol: String {
            switch self {
            case .test: "testtube.2"
            case .examination: "waveform.path.ecg"
            case .referral: "stethoscope"
            case .visit: "calendar"
            }
        }
    }

    /// How an order ends without a record that answers it. Only a person says so.
    enum Closure: String, Codable, CaseIterable, Sendable {
        case done
        case notNeeded

        var title: String {
            switch self {
            case .done: "Done, no record"
            case .notNeeded: "Not needed"
            }
        }
    }

    var id = UUID()
    var kind: Kind = .test

    /// In English, as a doctor anywhere would call it.
    var name: String

    /// As printed, when that differs.
    var originalName: String?

    /// When it is to be done, as far as the document says. `2027-01` is due by
    /// the end of that month.
    var due: DateValue?

    /// The document's own words about when: "in 10 days", "after the tests".
    var timing: String?

    /// Repeated this often, counted from the last time it was done.
    var everyMonths: Int?

    var notes: String?
    var closure: Closure?

    init(
        id: UUID = UUID(),
        kind: Kind = .test,
        name: String,
        originalName: String? = nil,
        due: DateValue? = nil,
        timing: String? = nil,
        everyMonths: Int? = nil,
        notes: String? = nil,
        closure: Closure? = nil
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.originalName = originalName?.nilIfEmpty
        self.due = due
        self.timing = timing?.nilIfEmpty
        self.everyMonths = everyMonths
        self.notes = notes?.nilIfEmpty
        self.closure = closure
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, name, originalName, due, timing, everyMonths, notes, closure
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, or: UUID())
        kind = c.value(.kind, or: .test)
        name = c.value(.name, or: "Unnamed")
        originalName = c.value(.originalName)
        due = c.value(.due)
        timing = c.value(.timing)
        everyMonths = c.value(.everyMonths)
        notes = c.value(.notes)
        closure = c.value(.closure)
    }

    var searchableText: String {
        [name, originalName ?? "", timing ?? "", notes ?? ""].joined(separator: " ")
    }

    /// Every month / every 6 months / every year.
    var repeatDescription: String? {
        guard let everyMonths, everyMonths > 0 else { return nil }
        if everyMonths % 12 == 0 {
            return everyMonths == 12 ? "every year" : "every \(everyMonths / 12) years"
        }
        return everyMonths == 1 ? "every month" : "every \(everyMonths) months"
    }
}

/// What an assistant suggests adding to a record: orders it read in the
/// document, and which records answer them.
///
/// A confirmed record is the person's and no assistant changes it (DECISIONS
/// п. 12), so the suggestion is kept beside the record until the person adds
/// it or dismisses it. One per record: a new one replaces the one waiting.
nonisolated struct OrderProposal: Identifiable, Hashable, Codable, Sendable {

    /// "This record is the result of that order."
    struct Link: Hashable, Codable, Sendable {
        /// An order of the proposal, or one the record already has.
        var orderID: UUID
        /// The record with the result.
        var recordID: UUID
    }

    var id = UUID()
    /// The record the orders are written in.
    var recordID: UUID
    var source: RecordSource
    var createdAt: Date = .now
    var orders: [CareOrder] = []
    var links: [Link] = []
}

/// One order with everything needed to show it.
nonisolated struct CareItem: Identifiable, Hashable, Sendable {

    /// A record that answers the order.
    struct Result: Identifiable, Hashable, Sendable {
        var id: UUID
        var title: String
        var date: DateValue
        var isDraft: Bool
    }

    enum State: Hashable, Sendable {
        /// Done, closed by hand, or ordered again later.
        case settled
        /// A result is in, in a draft nobody has checked yet.
        case awaitingCheck
        case overdue
        /// Has a date that has not passed.
        case scheduled
        /// Ordered, no date given.
        case open
    }

    var order: CareOrder
    var recordID: UUID
    var recordTitle: String
    var orderedOn: DateValue
    /// Oldest first.
    var results: [Result]
    var isSuperseded: Bool
    /// When it is next due, if anything says so.
    var due: DateValue?
    var state: State

    var id: UUID { order.id }

    /// How it stands, in the words an assistant is given.
    var statusText: String {
        switch state {
        case .settled: order.closure?.title.lowercased() ?? (isSuperseded ? "ordered again later" : "done")
        case .awaitingCheck: "result in a draft"
        case .overdue: "overdue"
        case .scheduled: "scheduled"
        case .open: "not done yet"
        }
    }

    /// The last day that still counts as on time.
    var lastDay: Date? { due?.lastDay }

    /// Asked for long ago with no date, or with one long gone: no longer news.
    /// A repeat never ages — it is still due.
    func isOld(asOf now: Date = .now) -> Bool {
        guard state == .open || state == .overdue, order.everyMonths == nil else { return false }
        let yearAgo = Calendar.current.date(byAdding: .year, value: -1, to: now) ?? now
        return (lastDay ?? orderedOn.lastDay) < yearAgo
    }

    /// How far off it is, if anything says when it is due.
    func timing(asOf now: Date = .now) -> DueTiming? {
        guard let due, let lastDay else { return nil }
        let today = Calendar.current.startOfDay(for: now)
        // A month or a year is due throughout it.
        if due.date <= today, today <= lastDay {
            switch due.precision {
            case .day: return .today
            case .month: return .thisMonth
            case .year: return .thisYear
            }
        }
        return lastDay < today ? .overdue(.init(from: lastDay, to: today)) : .ahead(.init(from: today, to: due.date))
    }
}

nonisolated extension DateValue {
    /// The last day of the period known: the day itself, the end of the month,
    /// the end of the year.
    var lastDay: Date {
        let calendar = Calendar.current
        let next: Date? = switch precision {
        case .day: calendar.date(byAdding: .day, value: 1, to: date)
        case .month: calendar.date(byAdding: .month, value: 1, to: date)
        case .year: calendar.date(byAdding: .year, value: 1, to: date)
        }
        return next.flatMap { calendar.date(byAdding: .day, value: -1, to: $0) } ?? date
    }

    func adding(months: Int) -> DateValue {
        DateValue(Calendar.current.date(byAdding: .month, value: months, to: date) ?? date, precision: precision)
    }
}

// MARK: - Reading the orders

nonisolated extension Archive {

    /// Every order of this archive's records, newest visit first.
    ///
    /// Narrow the archive to a person first (`focused(on:)`): the same test
    /// ordered for two people is two orders.
    func careItems(asOf now: Date = .now) -> [CareItem] {
        let today = Calendar.current.startOfDay(for: now)

        var results: [UUID: [CareItem.Result]] = [:]
        for record in events {
            for id in Set(record.answers) {
                results[id, default: []].append(
                    CareItem.Result(id: record.id, title: record.title, date: record.date, isDraft: record.isDraft)
                )
            }
        }

        // Ordered again: the newer order is the one that counts. A draft's
        // order does not retire a checked one.
        var newest: [String: DateValue] = [:]
        for record in events where !record.isDraft {
            for order in record.orders {
                let key = orderKey(order, in: record)
                if newest[key].map({ $0 < record.date }) ?? true { newest[key] = record.date }
            }
        }

        return eventsNewestFirst.flatMap { record in
            record.orders.map { order in
                let found = (results[order.id] ?? []).sorted { $0.date < $1.date }
                let superseded = newest[orderKey(order, in: record)].map { record.date < $0 } ?? false
                let lastDone = found.last { !$0.isDraft }?.date

                var due = order.due
                if let months = order.everyMonths, months > 0 {
                    // Counted from when it was last done, as boosters are; the
                    // date given is the first one.
                    due = lastDone.map { $0.adding(months: months) } ?? order.due ?? record.date.adding(months: months)
                }

                let state: CareItem.State = if order.closure != nil || superseded {
                    .settled
                } else if lastDone != nil, order.everyMonths == nil {
                    .settled
                } else if found.contains(where: \.isDraft) {
                    .awaitingCheck
                } else if let due {
                    due.lastDay < today ? .overdue : .scheduled
                } else {
                    .open
                }

                return CareItem(
                    order: order, recordID: record.id, recordTitle: record.title, orderedOn: record.date,
                    results: found, isSuperseded: superseded, due: due, state: state
                )
            }
        }
    }

    /// Two orders of the same thing. A return visit is to a particular kind of
    /// doctor, so its specialty counts too.
    private func orderKey(_ order: CareOrder, in record: MedicalEvent) -> String {
        let place = order.kind == .visit ? record.specialty?.rawValue ?? "" : ""
        return "\(order.kind.rawValue)|\(LabNames.key(order.name))|\(place)"
    }

    func order(id: UUID) -> (order: CareOrder, record: MedicalEvent)? {
        for record in events {
            if let order = record.orders.first(where: { $0.id == id }) { return (order, record) }
        }
        return nil
    }

    /// Records that may be the result of an order, earliest first: only
    /// suggestions, since "X-ray" is not always the X-ray that was asked for.
    /// The person links one.
    func likelyResults(for orderID: UUID, limit: Int = 3) -> [MedicalEvent] {
        guard let (order, visit) = order(id: orderID) else { return [] }
        let owner = ownerID(of: visit)
        return Array(events
            .filter { record in
                record.id != visit.id && !record.isDraft && record.date >= visit.date
                    && ownerID(of: record) == owner && !record.answers.contains(orderID)
                    && couldAnswer(record, order, from: visit)
            }
            .sorted { $0.date < $1.date }
            .prefix(limit))
    }

    /// Orders a record may be the result of, for its review screen: every open
    /// order made before it, the likely ones first.
    func ordersToAnswer(with recordID: UUID, asOf now: Date = .now) -> (likely: [CareItem], others: [CareItem]) {
        guard let record = event(id: recordID) else { return ([], []) }
        let open = focused(on: ownerID(of: record)).careItems(asOf: now).filter { item in
            item.recordID != recordID && item.state != .settled && item.orderedOn <= record.date
                && !record.answers.contains(item.id)
        }
        var likely: [CareItem] = [], others: [CareItem] = []
        for item in open {
            if let visit = event(id: item.recordID), couldAnswer(record, item.order, from: visit) {
                likely.append(item)
            } else {
                others.append(item)
            }
        }
        return (likely, others)
    }

    private func couldAnswer(_ record: MedicalEvent, _ order: CareOrder, from visit: MedicalEvent) -> Bool {
        let seen: Set<EventCategory> = [.consultation, .screening, .emergency, .dental, .vision]
        switch order.kind {
        case .test:
            let names = record.observations.flatMap { [$0.name, $0.panel ?? ""] }
            return ([record.title] + names).contains { OrderWords.matches(order.name, $0) }
        case .examination:
            return [.diagnostics, .imaging].contains(record.category) && OrderWords.matches(order.name, record.title)
        case .referral:
            return seen.contains(record.category)
                && [record.title, record.specialty?.title ?? ""].contains { OrderWords.matches(order.name, $0) }
        case .visit:
            guard seen.contains(record.category), record.date > visit.date else { return false }
            return (record.specialty != nil && record.specialty == visit.specialty)
                || (record.doctorID != nil && record.doctorID == visit.doctorID)
        }
    }
}

/// Whether a record's words cover an order's: "Cardiologist" and "Cardiology
/// consultation", "Elbow X-ray" and "Right elbow X-ray" — but not "Shoulder MRI"
/// and "Hip MRI".
nonisolated enum OrderWords {
    private static let filler: Set<String> = [
        "test", "tests", "consultation", "examination", "exam", "study", "repeat", "control", "doctor",
        "the", "of", "and", "with", "for", "in", "a", "an",
    ]

    static func matches(_ order: String, _ text: String) -> Bool {
        let wanted = stems(order), given = stems(text)
        return !wanted.isEmpty && wanted.isSubset(of: given)
    }

    /// Words cut to six letters, so endings do not matter.
    private static func stems(_ text: String) -> Set<String> {
        Set(LabNames.key(text)
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { !filler.contains($0) }
            .map { String($0.prefix(6)) })
    }
}

// MARK: - What is due (the Summary)

/// The orders the Summary shows (SPEC F9). From checked records only, like the
/// rest of it.
nonisolated struct CarePlan: Sendable {
    /// Overdue, then by date, then what has no date, newest first.
    var current: [CareItem] = []
    /// On time, and not for another three months or more: a yearly test done
    /// last month is not what to think about now.
    var later: [CareItem] = []
    /// Asked for over a year ago and never heard of since.
    var old: [CareItem] = []

    var isEmpty: Bool { current.isEmpty && later.isEmpty && old.isEmpty }

    /// `archive` should already be focused on the person.
    init(archive: Archive, now: Date = .now) {
        let checked = Set(archive.confirmedEvents.map(\.id))
        let waiting = archive.careItems(asOf: now).filter { checked.contains($0.recordID) && $0.state != .settled }
        let dated = waiting.filter { $0.due != nil }.sorted { $0.lastDay! < $1.lastDay! }
        let undated = waiting.filter { $0.due == nil }
        let soon = Calendar.current.date(byAdding: .month, value: 3, to: now) ?? now
        for item in dated + undated {
            if item.isOld(asOf: now) {
                old.append(item)
            } else if item.state == .scheduled, let due = item.due, due.date > soon {
                later.append(item)
            } else {
                current.append(item)
            }
        }
    }
}

// MARK: - A person's changes

nonisolated extension Archive {

    /// Says that a record is the result of an order. Not its own, and not
    /// someone else's.
    mutating func link(order orderID: UUID, toResult recordID: UUID, now: Date = .now) {
        guard let (_, visit) = order(id: orderID), visit.id != recordID,
              let result = event(id: recordID), ownerID(of: result) == ownerID(of: visit)
        else { return }
        edit(recordID, now: now) { if !$0.answers.contains(orderID) { $0.answers.append(orderID) } }
    }

    mutating func unlink(order orderID: UUID, fromResult recordID: UUID, now: Date = .now) {
        edit(recordID, now: now) { $0.answers.removeAll { $0 == orderID } }
    }

    mutating func setClosure(_ closure: CareOrder.Closure?, forOrder orderID: UUID, now: Date = .now) {
        guard let (_, record) = order(id: orderID) else { return }
        edit(record.id, now: now) { record in
            if let index = record.orders.firstIndex(where: { $0.id == orderID }) { record.orders[index].closure = closure }
        }
    }

    // MARK: Suggestions to confirmed records

    /// Suggestions whose record is in this archive — a focused one shows the
    /// person's own — by the record's date, newest first.
    var waitingProposals: [OrderProposal] {
        let dated: [(proposal: OrderProposal, date: DateValue)] = proposals.compactMap { proposal in
            event(id: proposal.recordID).map { (proposal: proposal, date: $0.date) }
        }
        let ordered = dated.sorted { a, b in
            a.date == b.date ? a.proposal.createdAt < b.proposal.createdAt : a.date > b.date
        }
        return ordered.map(\.proposal)
    }

    var proposalCount: Int {
        guard !proposals.isEmpty else { return 0 }
        let ids = Set(events.map(\.id))
        return proposals.count { ids.contains($0.recordID) }
    }

    /// Adds a suggestion to its record — all of it, or only the rows kept —
    /// and takes it off the list.
    mutating func accept(
        _ proposalID: UUID, orders kept: Set<UUID>? = nil, links keptLinks: Set<OrderProposal.Link>? = nil, now: Date = .now
    ) {
        guard let proposal = proposals.first(where: { $0.id == proposalID }) else { return }
        let orders = proposal.orders.filter { kept?.contains($0.id) ?? true }
        edit(proposal.recordID, now: now) { record in
            for order in orders where !record.orders.contains(where: { $0.id == order.id }) { record.orders.append(order) }
        }
        for link in proposal.links where keptLinks?.contains(link) ?? true {
            // Does nothing for an order left out just above.
            self.link(order: link.orderID, toResult: link.recordID, now: now)
        }
        dismiss(proposalID)
    }

    mutating func dismiss(_ proposalID: UUID) {
        proposals.removeAll { $0.id == proposalID }
    }

    /// Undoes `accept`: the orders and links it added go, the suggestion waits
    /// again. `proposal` is the one that was accepted.
    mutating func restore(_ proposal: OrderProposal, linked: [OrderProposal.Link], now: Date = .now) {
        let added = Set(proposal.orders.map(\.id))
        for link in linked { unlink(order: link.orderID, fromResult: link.recordID, now: now) }
        edit(proposal.recordID, now: now) { record in record.orders.removeAll { added.contains($0.id) } }
        if !proposals.contains(where: { $0.id == proposal.id }) { proposals.append(proposal) }
    }

    /// After records or orders went: links to orders that are gone, and
    /// suggestions about records that are gone.
    mutating func dropDanglingOrders(_ gone: Set<UUID>) {
        if !gone.isEmpty {
            for index in events.indices where events[index].answers.contains(where: gone.contains) {
                events[index].answers.removeAll(where: gone.contains)
            }
        }
        guard !proposals.isEmpty else { return }
        let records = Set(events.map(\.id))
        proposals.removeAll { !records.contains($0.recordID) }
        for index in proposals.indices {
            proposals[index].links.removeAll { gone.contains($0.orderID) || !records.contains($0.recordID) }
        }
        proposals.removeAll { $0.orders.isEmpty && $0.links.isEmpty }
    }
}

/// When something is due, counted from today. The words are the screen's.
nonisolated enum DueTiming: Hashable, Sendable {
    case today, thisMonth, thisYear
    case ahead(Span)
    case overdue(Span)

    enum Span: Hashable, Sendable {
        case days(Int), weeks(Int), months(Int), years(Int)

        /// In the largest unit that still says something: years from two on,
        /// weeks from two on.
        init(from: Date, to: Date) {
            let parts = Calendar.current.dateComponents([.month, .day], from: from, to: to)
            let months = parts.month ?? 0
            let days = parts.day ?? 0
            self = if months >= 24 { .years(months / 12) }
                else if months >= 1 { .months(months) }
                else if days >= 14 { .weeks(days / 7) }
                else { .days(days) }
        }
    }
}
