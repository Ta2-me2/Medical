import Foundation

/// The whole archive, and the exact shape of `Archive.json` on disk.
///
/// This type is both the in-memory model and the file format. There is no
/// separate persistence model to map to and no schema to keep in step — the
/// file is simply this struct, written out with readable keys and sorted so
/// that diffs between two versions of the archive stay meaningful.
nonisolated struct Archive: Codable, Sendable, Hashable {

    /// Bumped only when a change cannot be expressed by tolerant decoding.
    ///
    /// 3 — people, draft and confirmed records, languages, lab observations.
    /// A format 2 file is converted as it is read (`upgradeToFormat3`); the
    /// store keeps a copy of the file as it was before (`FileArchivePersistence`).
    /// 4 — one name per lab test: units out of names, one spelling per unit,
    /// vital signs as observations (`upgradeToFormat4`, DECISIONS п. 16).
    static let currentFormatVersion = 4

    var formatVersion: Int = Archive.currentFormatVersion
    var archiveID = UUID()
    var createdAt: Date = .now

    /// Whose histories the library keeps. Never empty: the first person is the
    /// library's owner, and a new library starts with one, unnamed.
    var people: [Person] = [Person()]

    /// Every original the library holds, whether or not any record cites it.
    /// A document is a thing in its own right: it arrives before it is filed,
    /// and it can end up cited by several records at once.
    var documents: [StoredDocument] = []

    var events: [MedicalEvent] = []
    var doctors: [Doctor] = []
    var facilities: [Facility] = []
    var tags: [Tag] = []

    /// Orders an assistant suggests adding to confirmed records, waiting for
    /// the person (DECISIONS п. 18).
    var proposals: [OrderProposal] = []

    /// Translations of the texts a doctor's report prints, checked and waiting
    /// to be (DECISIONS п. 19). See `ReportTranslation`.
    var reportTranslations: [ReportTranslation] = []

    /// The first aid kit of 1.0: kept, shown nowhere. See `FirstAidKit`.
    var firstAidKit = FirstAidKit()

    init(
        formatVersion: Int = Archive.currentFormatVersion,
        archiveID: UUID = UUID(),
        createdAt: Date = .now,
        people: [Person] = [Person()],
        documents: [StoredDocument] = [],
        events: [MedicalEvent] = [],
        doctors: [Doctor] = [],
        facilities: [Facility] = [],
        tags: [Tag] = [],
        proposals: [OrderProposal] = [],
        reportTranslations: [ReportTranslation] = [],
        firstAidKit: FirstAidKit = FirstAidKit()
    ) {
        self.formatVersion = formatVersion
        self.archiveID = archiveID
        self.createdAt = createdAt
        self.people = people.isEmpty ? [Person()] : people
        self.documents = documents
        self.events = events
        self.doctors = doctors
        self.facilities = facilities
        self.tags = tags
        self.proposals = proposals
        self.reportTranslations = reportTranslations
        self.firstAidKit = firstAidKit
    }

    // MARK: - People

    /// The first person — the library's owner.
    ///
    /// Screens read the person they show here: the window hands them an archive
    /// focused on the chosen person (`focused(on:)`), which puts that person first.
    var patient: Person {
        get { people.first ?? Person() }
        set {
            if people.isEmpty { people = [newValue] } else { people[0] = newValue }
        }
    }

    /// Who a new record or document belongs to when nothing says otherwise.
    var primaryPersonID: UUID { patient.id }

    func person(id: UUID?) -> Person? {
        id.flatMap { needle in people.first { $0.id == needle } }
    }

    func events(of personID: UUID) -> [MedicalEvent] {
        events.filter { $0.personID == personID }
    }

    // MARK: - Drafts

    /// Records waiting for a person to check them, oldest first.
    var drafts: [MedicalEvent] {
        events.filter(\.isDraft).sorted { $0.createdAt < $1.createdAt }
    }

    var confirmedEvents: [MedicalEvent] {
        events.filter { !$0.isDraft }
    }

    // MARK: - Events

    /// Newest first — the order every screen in this app presents history in.
    var eventsNewestFirst: [MedicalEvent] {
        events.sorted { $0.date > $1.date }
    }

    var years: [Int] {
        Set(events.map(\.year)).sorted(by: >)
    }

    func events(in year: Int) -> [MedicalEvent] {
        events.filter { $0.year == year }.sorted { $0.date > $1.date }
    }

    // MARK: - Documents

    func document(id: UUID) -> StoredDocument? {
        documents.first { $0.id == id }
    }

    /// The documents a record cites, resolved, in the order it cites them.
    func attachments(for event: MedicalEvent) -> [AttachedDocument] {
        event.attachments.compactMap { reference in
            documents.first { $0.id == reference.documentID }
                .map { AttachedDocument(reference: reference, document: $0) }
        }
    }

    /// Every record that cites this document. The answer to "used in".
    func events(using documentID: UUID) -> [MedicalEvent] {
        events
            .filter { event in event.attachments.contains { $0.documentID == documentID } }
            .sorted { $0.date > $1.date }
    }

    /// Which pages of this document each record uses. What the library page
    /// shows under a ninety-page card that four records draw from.
    func citations(of documentID: UUID) -> [Citation] {
        events(using: documentID).compactMap { event in
            event.attachments
                .first { $0.documentID == documentID }
                .map { Citation(eventID: event.id, eventTitle: event.title, pages: $0.pages, date: event.date) }
        }
    }

    /// Read, never stored — see `DocumentStatus`.
    ///
    /// Looks the document up rather than trusting the value handed in: callers
    /// hold copies, and a copy taken before an edit would report the status the
    /// document used to have.
    func status(ofDocumentID id: UUID) -> DocumentStatus {
        guard let document = document(id: id) else { return .notProcessed }
        if document.isArchived { return .archived }
        // A leaflet filed against a medicine has been dealt with just as surely
        // as a scan filed against a record. Counting only records would leave it
        // in the inbox for ever, and would let it be deleted as unused.
        //
        // Only *whether* anything cites it — not which records, not in what
        // order. Building and sorting that list just to ask whether it was
        // empty was the most expensive line on the inbox's hot path.
        if firstAidKit.cites(id) { return .used }
        return events.contains { $0.attachments.contains { $0.documentID == id } } ? .used : .notProcessed
    }

    func status(of document: StoredDocument) -> DocumentStatus {
        status(ofDocumentID: document.id)
    }

    /// Every document, with the records that cite it, in one pass.
    ///
    /// Asking each document in turn which records cite it meant scanning every
    /// record once per document: forty documents and a thousand records is
    /// forty thousand scans, and this runs whenever the Documents or Inbox page
    /// draws, and inside every search. One pass over the records answers the
    /// question for all of them at once. The records per document come out in
    /// the same order `events(using:)` gives, so nothing on screen reorders.
    var allDocuments: [DocumentRecord] {
        var citing: [UUID: [MedicalEvent]] = [:]
        for event in events {
            // A record citing the same document twice, at different pages, is
            // still one record using it.
            for id in Set(event.attachments.map(\.documentID)) {
                citing[id, default: []].append(event)
            }
        }

        var cited = Set(citing.keys)
        for medicine in firstAidKit.medicines {
            for reference in medicine.attachments { cited.insert(reference.documentID) }
        }

        return documents
            .map { document in
                DocumentRecord(
                    document: document,
                    events: (citing[document.id] ?? []).sorted { $0.date > $1.date },
                    status: status(of: document, cited: cited)
                )
            }
            .sorted { $0.sortDate > $1.sortDate }
    }

    /// Every document something points at — a record or a medicine.
    ///
    /// Enough to say "used or not" for every document at once, without
    /// gathering *which* records: collecting those means copying whole records
    /// into lists, and the counts below never look at them.
    private var citedDocumentIDs: Set<UUID> {
        var ids = Set<UUID>()
        for event in events {
            for reference in event.attachments { ids.insert(reference.documentID) }
        }
        for medicine in firstAidKit.medicines {
            for reference in medicine.attachments { ids.insert(reference.documentID) }
        }
        return ids
    }

    /// The same rule as `status(ofDocumentID:)`, answered from a set built once.
    private func status(of document: StoredDocument, cited: Set<UUID>) -> DocumentStatus {
        if document.isArchived { return .archived }
        return cited.contains(document.id) ? .used : .notProcessed
    }

    /// How many documents are in each state, counted in one pass. The inbox's
    /// scope picker shows every one of these numbers at once.
    var documentStatusCounts: [DocumentStatus: Int] {
        let cited = citedDocumentIDs
        var counts: [DocumentStatus: Int] = [:]
        for document in documents {
            counts[status(of: document, cited: cited), default: 0] += 1
        }
        return counts
    }

    func record(for document: StoredDocument) -> DocumentRecord {
        DocumentRecord(document: document, events: events(using: document.id), status: status(of: document))
    }

    /// What the inbox shows: everything that has arrived and not yet been dealt
    /// with, oldest first — the order a backlog should be worked through.
    var inbox: [DocumentRecord] {
        allDocuments
            .filter { $0.status == .notProcessed }
            .sorted { $0.document.importedAt < $1.document.importedAt }
    }

    /// The sidebar's badge. It is drawn on every tab switch, so it is the one
    /// number in the app that has to be cheap above all others.
    var inboxCount: Int {
        let cited = citedDocumentIDs
        return documents.count { status(of: $0, cited: cited) == .notProcessed }
    }

    // MARK: - Notes and vaccinations

    var allNotes: [NoteRecord] {
        events
            .flatMap { event in event.notes.map { NoteRecord(note: $0, event: event) } }
            .sorted { $0.date > $1.date }
    }

    var allVaccinations: [VaccinationRecord] {
        events
            .flatMap { event in event.vaccinations.map { VaccinationRecord(vaccination: $0, event: event) } }
            .sorted { $0.date > $1.date }
    }

    /// Doses gathered into one list per course, alphabetically by title.
    ///
    /// Chronology is the wrong index for the question this page usually gets
    /// asked — "what have I had against this, and when was the last one" — and
    /// answering it by scrolling twenty years of doses is not answering it.
    var vaccinationSeries: [VaccinationSeries] {
        var grouped: [String: [VaccinationRecord]] = [:]
        // `allVaccinations` is already newest first, so each bucket inherits
        // that order rather than being sorted again.
        for record in allVaccinations {
            grouped[record.seriesKey, default: []].append(record)
        }

        return grouped.compactMap { key, records -> VaccinationSeries? in
            guard let newest = records.first else { return nil }
            return VaccinationSeries(key: key, name: newest.event.title, records: records)
        }
        .sorted {
            let byName = $0.name.localizedCaseInsensitiveCompare($1.name)
            return byName == .orderedSame ? $0.key < $1.key : byName == .orderedAscending
        }
    }

    /// Vaccinations that still need repeating, soonest first.
    ///
    /// One entry per course — keyed on the record's title, exactly as the
    /// vaccinations page groups them, so the page and the reminders can never
    /// tell the owner two different stories about what supersedes what. A
    /// later dose supersedes the earlier one's schedule entirely, including
    /// when it was given early or late, because the interval runs from the
    /// injection that happened, not from the one that was planned. That holds
    /// across product names: BCG followed by BCG-M is one course continued,
    /// not two clocks running side by side.
    func vaccinationsDue(asOf now: Date = .now) -> [VaccinationDue] {
        var series: [String: [VaccinationRecord]] = [:]
        for record in allVaccinations {
            series[record.seriesKey, default: []].append(record)
        }

        return series.values
            .compactMap { records -> VaccinationDue? in
                guard let latest = records.map(\.date).max() else { return nil }

                // Several vaccines recorded on the same day are one visit, not
                // a series superseding itself. Whichever of them comes due
                // first speaks for the course: a reminder that arrives early is
                // a nuisance, one that never arrives is a missed dose.
                return records
                    .filter { !($0.date < latest) }
                    .compactMap { record -> VaccinationDue? in
                        guard let schedule = record.vaccination.booster,
                              let due = schedule.dueDate(after: record.date)
                        else { return nil }
                        return VaccinationDue(
                            vaccinationID: record.vaccination.id,
                            eventID: record.event.id,
                            eventTitle: record.event.title,
                            name: record.vaccination.name,
                            seriesKey: record.seriesKey,
                            doseLabel: record.vaccination.dose,
                            lastGiven: record.date,
                            dueOn: due
                        )
                    }
                    .min { $0.dueOn < $1.dueOn }
            }
            .sorted { $0.dueOn < $1.dueOn }
    }

    /// What the dashboard shows: overdue first, then anything due inside the
    /// window. A reminder that fires four years early is not a reminder.
    func vaccinationsNeedingAttention(within months: Int = 12, asOf now: Date = .now) -> [VaccinationDue] {
        let horizon = Calendar.current.date(byAdding: .month, value: months, to: now) ?? now
        return vaccinationsDue(asOf: now).filter { $0.dueOn <= horizon }
    }

    // MARK: - Lookup

    func event(id: UUID) -> MedicalEvent? { events.first { $0.id == id } }
    func doctor(id: UUID?) -> Doctor? { id.flatMap { needle in doctors.first { $0.id == needle } } }
    func facility(id: UUID?) -> Facility? { id.flatMap { needle in facilities.first { $0.id == needle } } }
    func tags(ids: [UUID]) -> [Tag] { tags.filter { ids.contains($0.id) } }

    func doctor(for event: MedicalEvent) -> Doctor? { doctor(id: event.doctorID) }
    func facility(for event: MedicalEvent) -> Facility? { facility(id: event.facilityID) }

    /// The context line under an event title: `Dr. Silva · Northgate Medical Center`.
    func attribution(for event: MedicalEvent) -> String? {
        [doctor(for: event)?.name, facility(for: event)?.name]
            .compactMap(\.self)
            .joined(separator: " · ")
            .nilIfEmpty
    }

    // MARK: - Counts

    var documentCount: Int { documents.count }
    var eventCount: Int { events.count }

    // MARK: - Recent and pinned
    //
    // What the dashboard is made of. Ordered by when things entered the archive
    // rather than when they happened medically: the dashboard answers "what have
    // I been doing", the timeline answers "what happened to me".

    var pinnedEvents: [MedicalEvent] {
        events.filter(\.isPinned).sorted { $0.date > $1.date }
    }

    /// Most recently added first.
    ///
    /// Ties break on the medical date, because a batch of paperwork filed in one
    /// sitting shares a creation time down to the second — and then insertion
    /// order would decide what "recent" means, which is no answer at all.
    func recentEvents(limit: Int) -> [MedicalEvent] {
        let ordered = events.sorted {
            $0.createdAt == $1.createdAt ? $0.date > $1.date : $0.createdAt > $1.createdAt
        }
        return Array(ordered.prefix(limit))
    }

    var isEmpty: Bool { events.isEmpty && documents.isEmpty }

    // MARK: - Mutation

    mutating func upsert(_ event: MedicalEvent) {
        var event = event
        event.updatedAt = .now
        if event.personID == nil { event.personID = primaryPersonID }
        if let index = events.firstIndex(where: { $0.id == event.id }) {
            events[index] = event
        } else {
            events.append(event)
        }
    }

    /// Removes the record. The documents it cited stay in the library and, if no
    /// other record cites them, return to the inbox — the bytes are the one
    /// thing here that cannot be recreated.
    mutating func removeEvent(id: UUID) {
        let orders = Set(event(id: id)?.orders.map(\.id) ?? [])
        events.removeAll { $0.id == id }
        reportTranslations.removeAll { $0.recordID == id }
        dropDanglingOrders(orders)
    }

    /// Forgets a document and every citation of it.
    ///
    /// The file on disk is dealt with separately, by the store: this type only
    /// ever describes the archive, and deciding the fate of bytes is not
    /// something a value type should be able to do by accident.
    mutating func removeDocument(id: UUID) {
        documents.removeAll { $0.id == id }
        for index in events.indices where events[index].attachments.contains(where: { $0.documentID == id }) {
            events[index].attachments.removeAll { $0.documentID == id }
            events[index].updatedAt = .now
        }
        for index in firstAidKit.medicines.indices {
            firstAidKit.medicines[index].attachments.removeAll { $0.documentID == id }
        }
    }

    /// A document nobody has been named for belongs to the person it was
    /// imported for — the one shown in the window — or else the library's owner.
    mutating func addDocuments(_ newDocuments: [StoredDocument], for personID: UUID? = nil) {
        let owner = personID.flatMap { person(id: $0)?.id } ?? primaryPersonID
        documents.append(contentsOf: newDocuments.map { document in
            var document = document
            if document.personIDs.isEmpty { document.personIDs = [owner] }
            return document
        })
    }

    mutating func setArchived(_ isArchived: Bool, forDocument id: UUID) {
        guard let index = documents.firstIndex(where: { $0.id == id }) else { return }
        documents[index].isArchived = isArchived
    }

    mutating func setTitle(_ title: String?, forDocument id: UUID) {
        guard let index = documents.firstIndex(where: { $0.id == id }) else { return }
        documents[index].title = title?.nilIfEmpty
    }

    mutating func attach(_ reference: DocumentReference, to eventID: UUID) {
        guard let index = events.firstIndex(where: { $0.id == eventID }) else { return }
        events[index].attachments.append(reference)
        events[index].updatedAt = .now
    }

    mutating func detach(referenceID: UUID, from eventID: UUID) {
        guard let index = events.firstIndex(where: { $0.id == eventID }) else { return }
        events[index].attachments.removeAll { $0.id == referenceID }
        events[index].updatedAt = .now
    }

    mutating func setPinned(_ isPinned: Bool, forEvent id: UUID) {
        guard let index = events.firstIndex(where: { $0.id == id }) else { return }
        events[index].isPinned = isPinned
        events[index].updatedAt = .now
    }

    mutating func setStatus(_ status: EventStatus, forEvent id: UUID) {
        guard let index = events.firstIndex(where: { $0.id == id }) else { return }
        events[index].status = status
        events[index].updatedAt = .now
    }

    /// Returns the id of an existing doctor with this name, or creates one.
    /// Keeps the reference tables from filling with near-duplicates.
    mutating func resolveDoctor(named name: String, specialty: Specialty? = nil) -> UUID? {
        guard let name = name.nilIfEmpty else { return nil }
        if let existing = doctors.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            return existing.id
        }
        let doctor = Doctor(name: name, specialty: specialty)
        doctors.append(doctor)
        return doctor.id
    }

    mutating func resolveFacility(named name: String, kind: Facility.Kind = .clinic) -> UUID? {
        guard let name = name.nilIfEmpty else { return nil }
        if let existing = facilities.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            return existing.id
        }
        let facility = Facility(name: name, kind: kind)
        facilities.append(facility)
        return facility.id
    }

    /// Resolves a list of tag names to ids, creating the ones that are new.
    mutating func resolveTags(named names: [String]) -> [UUID] {
        names.compactMap { rawName in
            guard let name = rawName.nilIfEmpty else { return nil }
            if let existing = tags.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                return existing.id
            }
            let tag = Tag(name: name)
            tags.append(tag)
            return tag.id
        }
    }

    // MARK: - Tolerant decoding

    private enum CodingKeys: String, CodingKey {
        case formatVersion, archiveID, createdAt, people
        case documents, events, doctors, facilities, tags
        case proposals, reportTranslations, firstAidKit
    }

    /// Version 1 kept documents inside events, plus a short-lived
    /// `unfiledDocuments` list at the top level. Versions 1 and 2 kept one
    /// `patient` where format 3 keeps `people`.
    private enum LegacyCodingKeys: String, CodingKey {
        case unfiledDocuments
        case patient
    }

    /// The format a file says it is in, without reading the rest of it. A file
    /// that does not say is older than the field.
    static func formatVersion(of data: Data) -> Int? {
        struct Probe: Decodable { var formatVersion: Int? }
        guard let probe = try? JSONDecoder().decode(Probe.self, from: data) else { return nil }
        return probe.formatVersion ?? 1
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // A file without the field predates it; one with it says what it is.
        let storedVersion = c.value(.formatVersion, or: 1)
        formatVersion = storedVersion
        archiveID = c.value(.archiveID, or: UUID())
        createdAt = c.value(.createdAt, or: .now)
        let legacy = try? decoder.container(keyedBy: LegacyCodingKeys.self)
        let stored: [Person] = c.value(.people, or: [])
        people = stored.isEmpty ? [legacy?.value(.patient, or: Person()) ?? Person()] : stored
        events = c.value(.events, or: [])
        doctors = c.value(.doctors, or: [])
        facilities = c.value(.facilities, or: [])
        tags = c.value(.tags, or: [])
        proposals = c.value(.proposals, or: [])
        reportTranslations = c.value(.reportTranslations, or: [])
        documents = c.value(.documents, or: [])
        firstAidKit = c.value(.firstAidKit, or: FirstAidKit())

        let unfiled: [StoredDocument] = legacy?.value(.unfiledDocuments, or: []) ?? []

        migrateDocumentsIntoLibrary(alsoAdopting: unfiled)
        if storedVersion < 3 { upgradeToFormat3() }
        if storedVersion < 4 { upgradeToFormat4() }
        formatVersion = Archive.currentFormatVersion
    }

    /// Format 2 → 3, in memory. The single patient is already the first person.
    ///
    /// - every record and document is that person's;
    /// - every record is confirmed and made by hand — that is how format 2 was
    ///   written (the defaults `MedicalEvent` decodes with);
    /// - lab tables become observations (`MedicalEvent.convertLabTables`); the
    ///   rest stay tables;
    /// - the first aid kit is carried over as it is, though 2.0 has no screen
    ///   for it (DECISIONS п. 6).
    ///
    /// Only for files older than format 3: in a format 3 file a table is a table
    /// because someone kept it one.
    private mutating func upgradeToFormat3() {
        giveUnownedToPrimaryPerson()
        for index in events.indices {
            events[index].convertLabTables()
        }
    }

    /// Every record and document nobody has been named for becomes the first
    /// person's. For archives assembled in one go — a format 2 file, the demo.
    mutating func giveUnownedToPrimaryPerson() {
        let owner = primaryPersonID
        for index in events.indices where events[index].personID == nil {
            events[index].personID = owner
        }
        for index in documents.indices where documents[index].personIDs.isEmpty {
            documents[index].personIDs = [owner]
        }
    }

    /// Lifts documents that older archives stored inside events into the
    /// library, leaving each event pointing at them by id.
    ///
    /// Runs on every load and does nothing once there is nothing to lift, so a
    /// file written by any version opens correctly without a migration step to
    /// remember to run — or to get wrong.
    private mutating func migrateDocumentsIntoLibrary(alsoAdopting unfiled: [StoredDocument]) {
        var known = Set(documents.map(\.id))

        for candidate in unfiled where !known.contains(candidate.id) {
            documents.append(candidate)
            known.insert(candidate.id)
        }

        for index in events.indices {
            let nested = events[index].legacyDocuments
            guard !nested.isEmpty else { continue }
            for document in nested where !known.contains(document.id) {
                documents.append(document)
                known.insert(document.id)
            }
            events[index].legacyDocuments = []
        }

        // A citation of a document that is not in the library would render as a
        // phantom attachment. Drop the citation, never the file.
        for index in events.indices {
            events[index].attachments.removeAll { !known.contains($0.documentID) }
        }
    }
}
