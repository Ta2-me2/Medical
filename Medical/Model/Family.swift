import Foundation

// A library may keep several people's histories (SPEC F1, С6). The window
// shows one person at a time; these are the rules for "whose is this", kept in
// the model so the app and the MCP server answer the question the same way.

nonisolated extension Archive {

    // MARK: - Whose is this

    /// A record with no owner predates people (or was written by a tool that
    /// did not say): it is the library owner's, as format 3 files them.
    func ownerID(of event: MedicalEvent) -> UUID {
        event.personID.flatMap { person(id: $0)?.id } ?? primaryPersonID
    }

    /// A document belongs to everyone it names; one that names nobody, or only
    /// people no longer in the library, is the owner's.
    func belongs(_ document: StoredDocument, to personID: UUID) -> Bool {
        let named = document.personIDs.filter { person(id: $0) != nil }
        return named.isEmpty ? personID == primaryPersonID : named.contains(personID)
    }

    /// The people a document is shown for, in library order.
    func owners(of document: StoredDocument) -> [Person] {
        people.filter { belongs(document, to: $0.id) }
    }

    /// The archive as one person's window sees it: their records and documents
    /// only, with them first, so every screen that reads `patient` reads them.
    /// Doctors, clinics, tags and the cupboard are the household's and stay.
    ///
    /// A reading, never written back: changes go to the whole archive by id.
    func focused(on personID: UUID) -> Archive {
        guard let index = people.firstIndex(where: { $0.id == personID }) else { return self }
        if people.count == 1 { return self }
        var focused = self
        var reordered = people
        reordered.insert(reordered.remove(at: index), at: 0)
        focused.people = reordered
        focused.events = events.filter { ownerID(of: $0) == personID }
        focused.documents = documents.filter { belongs($0, to: personID) }
        return focused
    }

    /// What waits for this person: drafts to check and documents to read.
    func backlog(of personID: UUID) -> (drafts: Int, unprocessed: Int) {
        let mine = focused(on: personID)
        return (mine.draftCount, mine.inboxCount)
    }

    // MARK: - Changing people

    /// Adds someone to the library. A person with no name is still a person —
    /// the profile is filled in later — but gets a placeholder to be found by.
    @discardableResult
    mutating func addPerson(_ person: Person) -> UUID {
        var person = person
        if people.contains(where: { $0.id == person.id }) { person.id = UUID() }
        people.append(person)
        return person.id
    }

    /// Replaces a profile by id. Nobody is added this way.
    mutating func updatePerson(_ person: Person) {
        guard let index = people.firstIndex(where: { $0.id == person.id }) else { return }
        people[index] = person
    }

    /// Whether someone can be taken out of the library: anyone but the owner,
    /// who every unowned record and document falls back to.
    func canRemovePerson(_ id: UUID) -> Bool {
        id != primaryPersonID && person(id: id) != nil
    }

    /// Takes someone out of the library — a person added by mistake, above all.
    /// Nothing medical is lost with them: their records go to the owner, and
    /// so do documents that were theirs alone; a shared document just loses
    /// them. Returns false, changing nothing, for the owner or someone unknown.
    @discardableResult
    mutating func removePerson(_ id: UUID, now: Date = .now) -> Bool {
        guard canRemovePerson(id) else { return false }
        let owner = primaryPersonID
        for index in events.indices where events[index].personID == id {
            events[index].personID = owner
            events[index].updatedAt = now
        }
        for index in documents.indices where documents[index].personIDs.contains(id) {
            documents[index].personIDs.removeAll { $0 == id }
            if documents[index].personIDs.isEmpty { documents[index].personIDs = [owner] }
        }
        people.removeAll { $0.id == id }
        return true
    }

    /// Who a document belongs to. Never nobody: an empty choice is ignored,
    /// since a document with no owner would quietly become the library owner's.
    mutating func setPeople(_ personIDs: [UUID], forDocument id: UUID) {
        let known = people.map(\.id).filter { personIDs.contains($0) }
        guard !known.isEmpty, let index = documents.firstIndex(where: { $0.id == id }) else { return }
        documents[index].personIDs = known
    }
}

// MARK: - Summary (SPEC F9)

/// What the Summary page shows for one person, read from their focused archive.
///
/// Only checked records count, as in the report for a doctor (DECISIONS п. 7):
/// the page shows what a doctor would see. Drafts are counted, not shown.
nonisolated struct PersonSummary: Sendable {

    nonisolated struct Problem: Identifiable, Hashable, Sendable {
        var id: String { name.lowercased() }
        let name: String
        let code: String?
        /// `since` for a condition from the profile, the record's date for a diagnosis.
        let date: DateValue?
        /// The record it was written in; nil for one from the profile.
        let eventID: UUID?
    }

    nonisolated struct CurrentMedication: Identifiable, Hashable, Sendable {
        let id: UUID
        let medication: Medication
        let eventID: UUID
        let eventDate: DateValue
    }

    let person: Person
    let drafts: Int
    let unprocessed: Int
    let problems: [Problem]
    let procedures: [MedicalEvent]
    let medications: [CurrentMedication]
    /// Due within a year, or overdue.
    let vaccinationsDue: [VaccinationDue]
    /// Every other repeat that is planned, soonest first.
    let vaccinationsLater: [VaccinationDue]
    let pinned: [MedicalEvent]
    let recentEvents: [MedicalEvent]
    let hasRecords: Bool
    let hasDocuments: Bool

    static let limit = 5

    /// `archive` should already be focused on the person (`Archive.focused`).
    init(archive: Archive, now: Date = .now) {
        person = archive.patient
        drafts = archive.draftCount
        unprocessed = archive.inboxCount
        hasRecords = !archive.events.isEmpty
        hasDocuments = !archive.documents.isEmpty

        var checked = archive
        checked.events = archive.confirmedEvents
        let newestFirst = checked.eventsNewestFirst

        // The profile's own conditions first: someone wrote them down on
        // purpose. Then what checked records say is still going on, newest
        // first, each name once: chronic ones whenever recorded; "active" ones
        // only from the last year — readers mark acute illnesses active too,
        // and a cold from three years ago is not a current problem.
        let yearAgo = Calendar(identifier: .gregorian).date(byAdding: .year, value: -1, to: now) ?? now
        var seen = Set<String>()
        var problems: [Problem] = []
        for condition in archive.patient.chronicConditions {
            let problem = Problem(name: condition.name, code: nil, date: condition.since, eventID: nil)
            if seen.insert(problem.id).inserted { problems.append(problem) }
        }
        for event in newestFirst {
            for diagnosis in event.diagnoses
            where diagnosis.status == .chronic || (diagnosis.status == .active && event.date.date >= yearAgo) {
                let name = diagnosis.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { continue }
                let problem = Problem(name: name, code: diagnosis.code?.nilIfEmpty, date: event.date, eventID: event.id)
                if seen.insert(problem.id).inserted { problems.append(problem) }
            }
        }
        self.problems = problems

        procedures = newestFirst.filter { $0.category == .surgery || $0.category == .hospitalization }

        // Marked as ongoing and not ended. Without that mark a medication is
        // history: a course from years ago is not what someone takes today.
        var names = Set<String>()
        var current: [CurrentMedication] = []
        for event in newestFirst {
            for medication in event.medications where medication.isOngoing && medication.endDate == nil {
                guard names.insert(medication.name.lowercased()).inserted else { continue }
                current.append(CurrentMedication(id: medication.id, medication: medication, eventID: event.id, eventDate: event.date))
            }
        }
        medications = current

        let planned = checked.vaccinationsDue(asOf: now)
        vaccinationsDue = checked.vaccinationsNeedingAttention(asOf: now)
        vaccinationsLater = Array(planned.dropFirst(vaccinationsDue.count))
        pinned = Array(checked.pinnedEvents.prefix(8))
        // Recent includes drafts: they are what has just arrived, marked as such.
        recentEvents = archive.recentEvents(limit: Self.limit)
    }
}
