import Foundation

/// A change an assistant asks for, through the MCP server (DECISIONS п. 12).
///
/// The server never writes the archive. It writes one of these into the
/// library's queue (`AssistantQueue`), and the application — the archive's one
/// writer — applies it with `Archive.apply(_:)`. The server runs the same
/// function on its own copy first, only to answer straight away when a change
/// cannot pass; the application's run is the one that counts.
///
/// What an assistant can do is exactly the list in `Kind`. There is no kind
/// that deletes a record or a document, changes a person, or touches a record
/// a person has confirmed — those rules live in `apply`, not in the server.
nonisolated struct AssistantChange: Identifiable, Hashable, Codable, Sendable {

    /// Bumped when a change written by a newer server could be misread here.
    /// 2 — orders: an older Medical would apply the rest of a change and lose
    /// them without a word. A change without any is still written as 1.
    /// 3 — translations for the doctor's report.
    static let currentVersion = 3

    enum Kind: String, Codable, CaseIterable, Sendable {
        /// A new record, always a draft.
        case createDraft
        /// Fields of a draft. Lists given replace the draft's lists.
        case updateDraft
        /// Lab results appended to a draft.
        case addLabResults
        /// A table appended to a draft (a lab table becomes lab results, as on screen).
        case addTable
        /// Documents and pages cited by a draft.
        case attachDocuments
        /// A document that needs no record of its own, set aside.
        case markDocumentProcessed
        /// Orders, and the records that answer them, suggested for a record.
        /// Changes no record: the person adds the suggestion or dismisses it.
        case proposeOrders
        /// Translations of the report's texts. Nothing is printed until the
        /// person checks it.
        case proposeTranslations

        var title: String {
            switch self {
            case .createDraft: "create draft"
            case .updateDraft: "update draft"
            case .addLabResults: "add lab results"
            case .addTable: "add table"
            case .attachDocuments: "attach documents"
            case .markDocumentProcessed: "mark document processed"
            case .proposeOrders: "propose orders"
            case .proposeTranslations: "propose translations"
            }
        }
    }

    /// What was done, in the person's words, for the journal on screen.
    static func journalTitle(forKind raw: String) -> String {
        switch Kind(rawValue: raw) {
        case .createDraft: "New Draft"
        case .updateDraft: "Draft Changed"
        case .addLabResults: "Lab Results Added"
        case .addTable: "Table Added"
        case .attachDocuments: "Pages Attached"
        case .markDocumentProcessed: "Document Set Aside"
        case .proposeOrders: "Orders Suggested"
        case .proposeTranslations: "Translations Suggested"
        case nil: "Unreadable Change"
        }
    }

    var version: Int = AssistantChange.currentVersion
    var id = UUID()
    var createdAt: Date = .now

    /// Which assistant asked: `{"kind": "assistant", "name": "Claude Desktop"}`.
    var source: RecordSource
    var kind: Kind

    /// The draft this change is about. For `createDraft`, the id the new
    /// record gets — chosen by the server, so it can answer with it at once.
    var recordID: UUID?
    var documentID: UUID?

    var fields: DraftFields?
    var observations: [LabObservation]?
    var table: ResultTable?
    var attachments: [DocumentReference]?
    var proposal: OrderProposal?
    var translations: [ReportTranslation]?

    init(
        id: UUID = UUID(),
        createdAt: Date = .now,
        source: RecordSource,
        kind: Kind,
        recordID: UUID? = nil,
        documentID: UUID? = nil,
        fields: DraftFields? = nil,
        observations: [LabObservation]? = nil,
        table: ResultTable? = nil,
        attachments: [DocumentReference]? = nil,
        proposal: OrderProposal? = nil,
        translations: [ReportTranslation]? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.source = source
        self.kind = kind
        self.recordID = recordID
        self.documentID = documentID
        self.fields = fields
        self.observations = observations
        self.table = table
        self.attachments = attachments
        self.proposal = proposal
        self.translations = translations
        version = kind == .proposeTranslations ? 3
            : kind == .proposeOrders || fields?.orders != nil || fields?.answers != nil ? 2 : 1
    }
}

/// The fields of a draft an assistant fills in. `nil` leaves a field as it is.
///
/// For text, an empty string clears the field. Lists replace the draft's list
/// whole; translations are merged by language, an empty text removing one.
nonisolated struct DraftFields: Hashable, Codable, Sendable {
    var personID: UUID?
    var date: DateValue?
    var endDate: DateValue?
    var category: EventCategory?
    var specialty: Specialty?
    var title: String?
    /// In English.
    var summary: String?
    var doctor: String?
    var clinic: String?
    /// What kind of place the clinic is. Only used when the clinic is new to
    /// the archive: an existing one is the person's and keeps its kind.
    var clinicKind: Facility.Kind?
    /// Only used when the clinic is new to the archive.
    var clinicCity: String?
    var clinicCountry: String?
    var diagnoses: [Diagnosis]?
    var medications: [Medication]?
    var vaccinations: [Vaccination]?
    var originalLanguage: String?
    var transcript: String?
    var translations: [String: String]?
    var observations: [LabObservation]?
    var tables: [ResultTable]?
    var attachments: [DocumentReference]?
    /// What the doctor ordered.
    var orders: [CareOrder]?
    /// Orders of other records this one is the result of.
    var answers: [UUID]?
    var notes: [Note]?

    init(
        personID: UUID? = nil,
        date: DateValue? = nil,
        endDate: DateValue? = nil,
        category: EventCategory? = nil,
        specialty: Specialty? = nil,
        title: String? = nil,
        summary: String? = nil,
        doctor: String? = nil,
        clinic: String? = nil,
        clinicKind: Facility.Kind? = nil,
        clinicCity: String? = nil,
        clinicCountry: String? = nil,
        diagnoses: [Diagnosis]? = nil,
        medications: [Medication]? = nil,
        vaccinations: [Vaccination]? = nil,
        originalLanguage: String? = nil,
        transcript: String? = nil,
        translations: [String: String]? = nil,
        observations: [LabObservation]? = nil,
        tables: [ResultTable]? = nil,
        attachments: [DocumentReference]? = nil,
        orders: [CareOrder]? = nil,
        answers: [UUID]? = nil,
        notes: [Note]? = nil
    ) {
        self.personID = personID
        self.date = date
        self.endDate = endDate
        self.category = category
        self.specialty = specialty
        self.title = title
        self.summary = summary
        self.doctor = doctor
        self.clinic = clinic
        self.clinicKind = clinicKind
        self.clinicCity = clinicCity
        self.clinicCountry = clinicCountry
        self.diagnoses = diagnoses
        self.medications = medications
        self.vaccinations = vaccinations
        self.originalLanguage = originalLanguage
        self.transcript = transcript
        self.translations = translations
        self.observations = observations
        self.tables = tables
        self.attachments = attachments
        self.orders = orders
        self.answers = answers
        self.notes = notes
    }
}

/// Why a change was not applied, in a sentence the assistant can act on.
nonisolated struct AssistantChangeRefusal: Error, Hashable, Sendable {
    var reason: String
    init(_ reason: String) { self.reason = reason }
}

/// What a change did, for the journal and for the assistant's reply.
nonisolated struct AssistantChangeOutcome: Hashable, Sendable {
    var message: String
    var recordID: UUID?
    var documentID: UUID?
}

// MARK: - Applying

nonisolated extension Archive {

    /// Limits that keep one change from filling the archive with noise.
    enum AssistantLimits {
        static let title = 300
        static let summary = 20_000
        static let transcript = 200_000
        static let shortText = 2_000
        static let listItems = 1_000
        static let orders = 100
    }

    /// Applies an assistant's change, or throws why it may not be applied.
    ///
    /// All or nothing: the archive is only changed when every check passes.
    /// The rules (DECISIONS п. 12): new records are drafts with the
    /// assistant as their source; only drafts change; nothing is deleted;
    /// people are referred to, never created or edited; documents and pages
    /// must exist; a document is set aside only while it is unprocessed.
    @discardableResult
    mutating func apply(_ change: AssistantChange, now: Date = .now) throws -> AssistantChangeOutcome {
        guard change.version <= AssistantChange.currentVersion else {
            throw AssistantChangeRefusal("This change was written by a newer version of Medical's server (change format \(change.version)). Update Medical.")
        }
        guard change.source.kind == .assistant else {
            throw AssistantChangeRefusal("Changes in the assistant queue must come from an assistant.")
        }

        var working = self
        let outcome: AssistantChangeOutcome

        switch change.kind {
        case .createDraft:
            guard let id = change.recordID else {
                throw AssistantChangeRefusal("A new draft needs an id.")
            }
            guard event(id: id) == nil else {
                throw AssistantChangeRefusal("A record with id \(id.uuidString) already exists; use update_draft to change a draft.")
            }
            guard let fields = change.fields else {
                throw AssistantChangeRefusal("A new draft needs its fields.")
            }
            guard fields.date != nil else {
                throw AssistantChangeRefusal("A new draft needs a date (2019, 2019-05 or 2019-05-03).")
            }
            guard fields.title?.nilIfEmpty != nil else {
                throw AssistantChangeRefusal("A new draft needs a title.")
            }
            var record = MedicalEvent(
                id: id,
                personID: fields.personID ?? primaryPersonID,
                state: .draft,
                source: change.source,
                date: fields.date!,
                category: fields.category ?? .other,
                title: fields.title!.nilIfEmpty!,
                createdAt: now,
                updatedAt: now
            )
            try working.fill(&record, with: fields, at: now)
            working.events.append(record)
            outcome = AssistantChangeOutcome(
                message: "Created draft \"\(record.title)\" (\(record.date.isoText)) for \(working.person(id: record.personID)?.displayName ?? "the owner")\(Self.contents(of: record)).",
                recordID: record.id
            )

        case .updateDraft:
            var record = try working.draftForChange(change)
            guard let fields = change.fields else {
                throw AssistantChangeRefusal("Nothing to change: no fields were given.")
            }
            try working.fill(&record, with: fields, at: now)
            record.updatedAt = now
            working.replace(record)
            outcome = AssistantChangeOutcome(
                message: "Updated draft \"\(record.title)\"\(Self.contents(of: record)).",
                recordID: record.id
            )

        case .addLabResults:
            var record = try working.draftForChange(change)
            let added = try Self.checked(change.observations ?? [])
            guard !added.isEmpty else { throw AssistantChangeRefusal("No lab results were given.") }
            guard record.observations.count + added.count <= AssistantLimits.listItems else {
                throw AssistantChangeRefusal("A record holds at most \(AssistantLimits.listItems) lab results.")
            }
            record.observations.append(contentsOf: added)
            record.updatedAt = now
            working.replace(record)
            outcome = AssistantChangeOutcome(
                message: "Added \(added.count) lab result\(added.count == 1 ? "" : "s") to draft \"\(record.title)\" (\(record.observations.count) in all).",
                recordID: record.id
            )

        case .addTable:
            var record = try working.draftForChange(change)
            guard let table = change.table else { throw AssistantChangeRefusal("No table was given.") }
            let checked = try Self.checked(table)
            let labBefore = record.observations.count
            record.saveResultTable(checked, notedAt: now)
            record.updatedAt = now
            working.replace(record)
            let asLab = record.observations.count - labBefore
            outcome = AssistantChangeOutcome(
                message: asLab > 0
                    ? "The table \"\(checked.displayTitle)\" has lab results or vital signs, so \(asLab) of its rows were stored as lab results of draft \"\(record.title)\"."
                    : "Added table \"\(checked.displayTitle)\" (\(checked.rows.count) rows) to draft \"\(record.title)\".",
                recordID: record.id
            )

        case .attachDocuments:
            var record = try working.draftForChange(change)
            let references = try working.checked(change.attachments ?? [])
            guard !references.isEmpty else { throw AssistantChangeRefusal("No documents were given.") }
            var added = 0
            for reference in references where !record.attachments.contains(where: {
                $0.documentID == reference.documentID && $0.pages == reference.pages
            }) {
                record.attachments.append(reference)
                added += 1
            }
            record.updatedAt = now
            working.replace(record)
            outcome = AssistantChangeOutcome(
                message: added == 0
                    ? "Draft \"\(record.title)\" already cites those pages."
                    : "Draft \"\(record.title)\" now cites \(record.attachments.count) document reference\(record.attachments.count == 1 ? "" : "s").",
                recordID: record.id
            )

        case .markDocumentProcessed:
            guard let id = change.documentID, let document = document(id: id) else {
                throw AssistantChangeRefusal("No document with that id. Find ids with list_unprocessed_documents.")
            }
            switch status(ofDocumentID: id) {
            case .archived:
                throw AssistantChangeRefusal("The document \"\(document.displayName)\" is already set aside.")
            case .used:
                throw AssistantChangeRefusal("The document \"\(document.displayName)\" is cited by a record, so it is processed already; there is nothing to set aside.")
            case .notProcessed:
                working.setArchived(true, forDocument: id)
            }
            outcome = AssistantChangeOutcome(
                message: "Set aside \"\(document.displayName)\": it no longer waits in the inbox. The file stays in the library.",
                documentID: id
            )

        case .proposeOrders:
            outcome = try working.propose(change, at: now)

        case .proposeTranslations:
            outcome = try working.proposeTranslations(change, at: now)
        }

        self = working
        return outcome
    }

    // MARK: - Rules

    /// The draft a change is about. A confirmed record is refused here, and
    /// this is the only way the other kinds reach a record.
    private func draftForChange(_ change: AssistantChange) throws -> MedicalEvent {
        guard let id = change.recordID, let record = event(id: id) else {
            throw AssistantChangeRefusal("No record with that id. Drafts you create have the id from create_draft's reply.")
        }
        guard record.state == .draft else {
            throw AssistantChangeRefusal("\"\(record.title)\" is a confirmed record — checked by the person — and assistants cannot change it. Tell the person what looks wrong instead.")
        }
        return record
    }

    private mutating func replace(_ record: MedicalEvent) {
        guard let index = events.firstIndex(where: { $0.id == record.id }) else { return }
        events[index] = record
    }

    /// Writes the given fields into a draft, checking each one.
    private mutating func fill(_ record: inout MedicalEvent, with fields: DraftFields, at now: Date) throws {
        if let personID = fields.personID {
            guard person(id: personID) != nil else {
                throw AssistantChangeRefusal("No person with that id. Assistants cannot add people: use list_people.")
            }
            record.personID = personID
        }
        if let date = fields.date {
            try Self.checkDate(date, field: "date", now: now)
            record.date = date
        }
        if let end = fields.endDate {
            try Self.checkDate(end, field: "end_date", now: now)
            record.endDate = end
        }
        if let end = record.endDate, end < record.date {
            throw AssistantChangeRefusal("end_date is before the date.")
        }
        if let category = fields.category { record.category = category }
        if let specialty = fields.specialty { record.specialty = specialty }
        if let title = fields.title {
            guard let text = title.nilIfEmpty else { throw AssistantChangeRefusal("The title cannot be empty.") }
            try Self.checkLength(text, AssistantLimits.title, field: "title")
            record.title = text
        }
        if let summary = fields.summary {
            try Self.checkLength(summary, AssistantLimits.summary, field: "summary")
            record.summary = summary.nilIfEmpty ?? ""
        }
        if let transcript = fields.transcript {
            try Self.checkLength(transcript, AssistantLimits.transcript, field: "transcript")
            record.transcript = transcript.nilIfEmpty
        }
        if let language = fields.originalLanguage {
            if let code = language.nilIfEmpty {
                record.originalLanguage = try Self.checkedLanguage(code, field: "original_language")
            } else {
                record.originalLanguage = nil
            }
        }
        if let translations = fields.translations {
            for (rawCode, text) in translations {
                let code = try Self.checkedLanguage(rawCode, field: "translations")
                try Self.checkLength(text, AssistantLimits.summary, field: "translations.\(code)")
                record.translations[code] = text.nilIfEmpty
            }
        }

        if let name = fields.doctor {
            if let text = name.nilIfEmpty {
                try Self.checkLength(text, AssistantLimits.title, field: "doctor")
                record.doctorID = resolveDoctor(named: text, specialty: fields.specialty ?? record.specialty)
            } else {
                record.doctorID = nil
            }
        }
        if let name = fields.clinic {
            if let text = name.nilIfEmpty {
                try Self.checkLength(text, AssistantLimits.title, field: "clinic")
                let isNew = !facilities.contains { $0.name.caseInsensitiveCompare(text) == .orderedSame }
                // The kind is the place's, not the record's: a blood test taken
                // in a hospital does not make the hospital a laboratory. Without
                // one, the person sets it on the review screen.
                let id = resolveFacility(named: text, kind: fields.clinicKind ?? .other)
                // A new clinic takes the place given; an existing one is the
                // person's reference data and is not edited by an assistant.
                if isNew, let index = facilities.firstIndex(where: { $0.id == id }) {
                    facilities[index].city = fields.clinicCity?.nilIfEmpty
                    facilities[index].country = fields.clinicCountry?.nilIfEmpty
                }
                record.facilityID = id
            } else {
                record.facilityID = nil
            }
        }

        if let diagnoses = fields.diagnoses {
            record.diagnoses = try Self.checked(diagnoses)
        }
        if let medications = fields.medications {
            record.medications = try Self.checkedNamed(medications.map { ($0, $0.name) }, field: "medications")
        }
        if let vaccinations = fields.vaccinations {
            record.vaccinations = try Self.checkedNamed(vaccinations.map { ($0, $0.name) }, field: "vaccinations")
        }
        if let observations = fields.observations {
            record.observations = try Self.checked(observations)
        }
        if let tables = fields.tables {
            guard tables.count <= 50 else { throw AssistantChangeRefusal("At most 50 tables per record.") }
            let checkedTables = try tables.map(Self.checked)
            // Lab tables become lab results, as a table saved on screen does.
            record.tables = []
            for table in checkedTables { record.saveResultTable(table, notedAt: now) }
        }
        if let attachments = fields.attachments {
            record.attachments = try checked(attachments)
        }
        if let orders = fields.orders {
            // An order that stays keeps its id: results point at it.
            let before = record.orders
            record.orders = try Self.checked(orders).map { order in
                var order = order
                if let same = before.first(where: { Self.isSame($0, order) }) {
                    order.id = same.id
                    order.closure = same.closure
                }
                return order
            }
            dropDanglingOrders(Set(before.map(\.id)).subtracting(record.orders.map(\.id)))
        }
        if let answers = fields.answers {
            for id in answers {
                guard let (order, visit) = order(id: id) else {
                    throw AssistantChangeRefusal("No order with id \(id.uuidString). Orders and their ids are in get_summary and get_record.")
                }
                guard visit.id != record.id else {
                    throw AssistantChangeRefusal("\"\(order.name)\" was ordered in this same record; `answers` names orders of other records.")
                }
                guard ownerID(of: visit) == ownerID(of: record) else {
                    throw AssistantChangeRefusal("\"\(order.name)\" was ordered for another person.")
                }
            }
            var seen = Set<UUID>()
            record.answers = answers.filter { seen.insert($0).inserted }
        }
        if let notes = fields.notes {
            guard notes.count <= 100 else { throw AssistantChangeRefusal("At most 100 notes per record.") }
            record.notes = try notes.map { note in
                guard let body = note.body.nilIfEmpty else { throw AssistantChangeRefusal("A note needs text.") }
                try Self.checkLength(body, AssistantLimits.summary, field: "notes")
                return Note(title: note.title?.nilIfEmpty, body: body, createdAt: now, updatedAt: now)
            }
        }
    }

    /// A suggestion for a record: checked, stripped of what the record already
    /// says, and put in place of the one waiting for the same record.
    private mutating func propose(_ change: AssistantChange, at now: Date) throws -> AssistantChangeOutcome {
        guard let given = change.proposal, let record = event(id: given.recordID) else {
            throw AssistantChangeRefusal("No record with that id. Find ids with list_records.")
        }
        let already = record.orders
        if record.isDraft, !given.orders.isEmpty {
            throw AssistantChangeRefusal("\"\(record.title)\" is a draft: write its orders with update_draft.")
        }

        // Something the record has under the same name is that order.
        var renamed: [UUID: UUID] = [:]
        var orders: [CareOrder] = []
        for order in try Self.checked(given.orders, keepingIDs: true) {
            if let same = (already + orders).first(where: { Self.isSame($0, order) }) {
                renamed[order.id] = same.id
            } else {
                orders.append(order)
            }
        }

        let known = Set((already + orders).map(\.id))
        var links: [OrderProposal.Link] = []
        for link in given.links {
            let orderID = renamed[link.orderID] ?? link.orderID
            guard known.contains(orderID) else {
                throw AssistantChangeRefusal("The order \(orderID.uuidString) is not one of \"\(record.title)\".")
            }
            guard let result = event(id: link.recordID) else {
                throw AssistantChangeRefusal("No record with id \(link.recordID.uuidString) to be a result.")
            }
            guard result.id != record.id else {
                throw AssistantChangeRefusal("A record is not the result of its own orders.")
            }
            guard ownerID(of: result) == ownerID(of: record) else {
                throw AssistantChangeRefusal("\"\(result.title)\" is another person's record.")
            }
            guard result.date.lastDay >= record.date.date else {
                throw AssistantChangeRefusal("\"\(result.title)\" (\(result.date.isoText)) is earlier than the order (\(record.date.isoText)).")
            }
            let clean = OrderProposal.Link(orderID: orderID, recordID: result.id)
            if !result.answers.contains(orderID), !links.contains(clean) { links.append(clean) }
        }
        guard !orders.isEmpty || !links.isEmpty else {
            throw AssistantChangeRefusal("Nothing new to propose: \"\(record.title)\" already has these orders and results.")
        }

        proposals.removeAll { $0.recordID == record.id }
        proposals.append(OrderProposal(
            recordID: record.id, source: change.source, createdAt: now, orders: orders, links: links
        ))
        return AssistantChangeOutcome(
            message: "Proposed \(orders.count) order\(orders.count == 1 ? "" : "s") and \(links.count) result link\(links.count == 1 ? "" : "s") for \"\(record.title)\". The record is unchanged until the person adds them in Medical (Review).",
            recordID: record.id
        )
    }

    private static func isSame(_ a: CareOrder, _ b: CareOrder) -> Bool {
        a.kind == b.kind && LabNames.key(a.name) == LabNames.key(b.name)
    }

    private static func checked(_ orders: [CareOrder], keepingIDs: Bool = false) throws -> [CareOrder] {
        guard orders.count <= AssistantLimits.orders else {
            throw AssistantChangeRefusal("At most \(AssistantLimits.orders) orders per record.")
        }
        return try orders.map { order in
            guard let name = order.name.nilIfEmpty else { throw AssistantChangeRefusal("Each order needs a name in English.") }
            for text in [name, order.originalName ?? "", order.timing ?? ""] {
                try checkLength(text, AssistantLimits.title, field: "orders")
            }
            try checkLength(order.notes ?? "", AssistantLimits.shortText, field: "orders.notes")
            if let due = order.due, !(1850...2200).contains(due.year) {
                throw AssistantChangeRefusal("orders.due \(due.isoText) is not a plausible date.")
            }
            if let months = order.everyMonths, !(1...600).contains(months) {
                throw AssistantChangeRefusal("orders.every_months must be between 1 and 600.")
            }
            // How an order ended is the person's to say, so `closure` is dropped.
            return CareOrder(
                id: keepingIDs ? order.id : UUID(), kind: order.kind, name: name, originalName: order.originalName,
                due: order.due, timing: order.timing, everyMonths: order.everyMonths, notes: order.notes
            )
        }
    }

    private func checked(_ references: [DocumentReference]) throws -> [DocumentReference] {
        guard references.count <= 100 else { throw AssistantChangeRefusal("At most 100 document references per record.") }
        return try references.map { reference in
            guard let document = document(id: reference.documentID) else {
                throw AssistantChangeRefusal("No document with id \(reference.documentID.uuidString). Find ids with list_unprocessed_documents or search.")
            }
            if let count = document.pageCount, let last = reference.pages.pageNumbers.last, last > count {
                throw AssistantChangeRefusal("\"\(document.displayName)\" has \(count) page\(count == 1 ? "" : "s"); page \(last) does not exist.")
            }
            return DocumentReference(documentID: reference.documentID, pages: reference.pages)
        }
    }

    private static func checked(_ diagnoses: [Diagnosis]) throws -> [Diagnosis] {
        guard diagnoses.count <= 100 else { throw AssistantChangeRefusal("At most 100 diagnoses per record.") }
        return try diagnoses.map { diagnosis in
            guard let name = diagnosis.name.nilIfEmpty else { throw AssistantChangeRefusal("A diagnosis needs a name.") }
            try checkLength(name, AssistantLimits.title, field: "diagnoses.name")
            var copy = diagnosis
            copy.name = name
            copy.code = try diagnosis.code.nilIfEmpty.map(checkedICD10)
            copy.notes = diagnosis.notes.nilIfEmpty
            return copy
        }
    }

    private static func checkedNamed<T>(_ items: [(T, String)], field: String) throws -> [T] {
        guard items.count <= 100 else { throw AssistantChangeRefusal("At most 100 \(field) per record.") }
        return try items.map { item, name in
            guard let text = name.nilIfEmpty else { throw AssistantChangeRefusal("Each of \(field) needs a name.") }
            try checkLength(text, AssistantLimits.title, field: field)
            return item
        }
    }

    private static func checked(_ observations: [LabObservation]) throws -> [LabObservation] {
        guard observations.count <= AssistantLimits.listItems else {
            throw AssistantChangeRefusal("At most \(AssistantLimits.listItems) lab results at once.")
        }
        return try observations.map { observation in
            guard let name = observation.name.nilIfEmpty else {
                throw AssistantChangeRefusal("Each lab result needs a name in English.")
            }
            guard let value = observation.value.nilIfEmpty else {
                throw AssistantChangeRefusal("The lab result \"\(name)\" has no value. Write it as printed, e.g. \"<0.1\" or \"negative\".")
            }
            for text in [name, value, observation.originalName ?? "", observation.unit ?? "",
                         observation.referenceRange ?? "", observation.panel ?? "", observation.loinc ?? ""] {
                try checkLength(text, AssistantLimits.title, field: "lab_results")
            }
            // One name and one unit spelling per test (DECISIONS п. 16): the
            // history of a test must not break on how it was typed.
            return LabNames.tidied(LabObservation(
                name: name,
                originalName: observation.originalName,
                value: value,
                unit: observation.unit,
                referenceRange: observation.referenceRange,
                isAbnormal: observation.isAbnormal,
                loinc: observation.loinc,
                panel: observation.panel
            ))
        }
    }

    private static func checked(_ table: ResultTable) throws -> ResultTable {
        let columns = table.columns.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !columns.isEmpty, columns.contains(where: { !$0.isEmpty }) else {
            throw AssistantChangeRefusal("A table needs column headings.")
        }
        guard columns.count <= 30, table.rows.count <= AssistantLimits.listItems else {
            throw AssistantChangeRefusal("A table holds at most 30 columns and \(AssistantLimits.listItems) rows.")
        }
        for row in table.rows where row.cells.count > columns.count {
            throw AssistantChangeRefusal("A row of \"\(table.displayTitle)\" has more cells (\(row.cells.count)) than the table has columns (\(columns.count)).")
        }
        for text in table.rows.flatMap(\.cells) + columns + [table.title] {
            try checkLength(text, AssistantLimits.shortText, field: "table")
        }
        try checkLength(table.note ?? "", AssistantLimits.summary, field: "table.note")
        let rows = table.rows
            .map { ResultRow(cells: $0.cells, isAbnormal: $0.isAbnormal) }
            .filter { !$0.isBlank }
        return ResultTable(title: table.title.trimmingCharacters(in: .whitespacesAndNewlines), columns: columns, rows: rows, note: table.note.nilIfEmpty)
    }

    private static func checkDate(_ date: DateValue, field: String, now: Date) throws {
        let calendar = Calendar.current
        guard date.year >= 1850 else {
            throw AssistantChangeRefusal("\(field) \(date.isoText) is too early to be a medical record.")
        }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        guard date.date <= tomorrow else {
            throw AssistantChangeRefusal("\(field) \(date.isoText) is in the future. Records are about what happened; a planned visit or test is an order (`orders`) of the record it was planned in.")
        }
    }

    private static func checkLength(_ text: String, _ limit: Int, field: String) throws {
        guard text.count <= limit else {
            throw AssistantChangeRefusal("\(field) is too long (\(text.count) characters, at most \(limit)).")
        }
    }

    /// ISO 639 with an optional region or script: `ru`, `ka`, `pt-BR`.
    static func checkedLanguage(_ text: String, field: String) throws -> String {
        let code = text.trimmingCharacters(in: .whitespaces)
        let parts = code.split(separator: "-", omittingEmptySubsequences: false)
        let base = parts.first.map(String.init) ?? ""
        let baseOK = (2...3).contains(base.count) && base.allSatisfy { $0.isASCII && $0.isLetter }
        let restOK = parts.dropFirst().allSatisfy { part in
            (2...8).contains(part.count) && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        }
        guard baseOK, restOK else {
            throw AssistantChangeRefusal("\(field): \"\(text)\" is not a language code. Use ISO 639, e.g. \"ru\", \"ka\", \"en\".")
        }
        return ([base.lowercased()] + parts.dropFirst().map(String.init)).joined(separator: "-")
    }

    /// `J06.9`, `E11`, `C7A.0`: a Latin letter, two more characters, and an
    /// optional part after a dot. Cyrillic look-alikes are refused by name —
    /// a code copied from a Russian form often has one.
    static func checkedICD10(_ text: String) throws -> String {
        let code = text.trimmingCharacters(in: .whitespaces).uppercased()
        if code.unicodeScalars.contains(where: { (0x0400...0x04FF).contains($0.value) }) {
            throw AssistantChangeRefusal("The ICD-10 code \"\(text)\" contains Cyrillic letters; write it with Latin letters.")
        }
        let pieces = code.split(separator: ".", omittingEmptySubsequences: false)
        let head = Array(pieces.first ?? "")
        let isAlnum: (Character) -> Bool = { $0.isASCII && ($0.isLetter || $0.isNumber) }
        let headOK = head.count == 3 && head[0].isASCII && head[0].isLetter && head[1].isASCII && head[1].isNumber && isAlnum(head[2])
        let tailOK = pieces.count == 1 || (pieces.count == 2 && (1...4).contains(pieces[1].count) && pieces[1].allSatisfy(isAlnum))
        guard headOK, tailOK else {
            throw AssistantChangeRefusal("\"\(text)\" is not an ICD-10 code (e.g. J06.9). Leave the code out when the form has none.")
        }
        return code
    }

    /// `: 12 lab results, 1 document`, or nothing.
    private static func contents(of record: MedicalEvent) -> String {
        var parts: [String] = []
        func count(_ n: Int, _ one: String, _ many: String) {
            if n > 0 { parts.append("\(n) \(n == 1 ? one : many)") }
        }
        count(record.diagnoses.count, "diagnosis", "diagnoses")
        count(record.medications.count, "medication", "medications")
        count(record.vaccinations.count, "vaccination", "vaccinations")
        count(record.observations.count, "lab result", "lab results")
        count(record.tables.count, "table", "tables")
        count(record.attachments.count, "document reference", "document references")
        count(record.orders.count, "order", "orders")
        count(record.answers.count, "answered order", "answered orders")
        count(record.notes.count, "note", "notes")
        if record.transcript != nil { parts.append("transcript") }
        return parts.isEmpty ? "" : ": " + parts.joined(separator: ", ")
    }
}

nonisolated extension DateValue {

    /// `2019`, `2019-05` or `2019-05-03`: only the parts that are known.
    var isoText: String {
        let full = DateValue.calendarString(from: date)
        switch precision {
        case .day: return full
        case .month: return String(full.prefix(7))
        case .year: return String(full.prefix(4))
        }
    }

    /// Reads `2019`, `2019-05` or `2019-05-03`, with the precision the text
    /// has. `nil` for anything else, including an impossible day.
    init?(isoText text: String) {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: "-", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count),
              parts[0].count == 4,
              parts.dropFirst().allSatisfy({ $0.count == 2 }),
              parts.allSatisfy({ $0.allSatisfy(\.isASCII) && Int($0) != nil })
        else { return nil }
        let numbers = parts.compactMap { Int($0) }
        let components = DateComponents(year: numbers[0], month: numbers.count > 1 ? numbers[1] : 1, day: numbers.count > 2 ? numbers[2] : 1)
        guard components.isValidDate(in: Calendar.current),
              let date = Calendar.current.date(from: components)
        else { return nil }
        let precision: Precision = switch numbers.count {
        case 1: .year
        case 2: .month
        default: .day
        }
        self.init(date, precision: precision)
    }
}
