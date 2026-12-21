import Foundation

/// The family rules of ROADMAP этап 9 (SPEC F1, F3, F9): whose a record or a
/// document is, the archive one person's window sees, adding people, a
/// document shared by two, and what the Summary reads. Everything is made up.
func checkFamily() {
    section("Family: whose is this, focused archive, Summary")

    let owner = Person(fullName: "John Appleseed", chronicConditions: [ChronicCondition(name: "Asthma")])
    let child = Person(fullName: "Lily Appleseed")
    func day(_ text: String) -> DateValue { DateValue(isoText: text)! }
    func doc(_ name: String, _ people: [UUID]) -> StoredDocument {
        StoredDocument(originalFilename: name, relativePath: "Originals/2024/\(name)",
                       contentHash: "made-up", byteSize: 10, kind: .pdf, personIDs: people)
    }

    let ownScan = doc("own.pdf", [owner.id])
    let childScan = doc("child.pdf", [child.id])
    let shared = doc("both.pdf", [owner.id, child.id])
    let orphan = doc("nobody.pdf", [])
    let stray = doc("stray.pdf", [UUID()])
    let unread = doc("unread.pdf", [child.id])

    let surgery = MedicalEvent(
        personID: owner.id, date: day("2020-03-02"), category: .surgery, title: "Appendectomy",
        attachments: [DocumentReference(documentID: ownScan.id)]
    )
    let visit = MedicalEvent(
        personID: owner.id, date: day("2024-05"), category: .consultation, title: "Check-up",
        diagnoses: [Diagnosis(name: "Hypertension", code: "I10", status: .active),
                    Diagnosis(name: "asthma", status: .chronic),
                    Diagnosis(name: "Flu", status: .resolved)],
        medications: [Medication(name: "Lisinopril", dosage: "10 mg", isOngoing: true),
                      Medication(name: "Old course", isOngoing: false)],
        attachments: [DocumentReference(documentID: shared.id)]
    )
    let ownerDraft = MedicalEvent(
        personID: owner.id, state: .draft, source: .assistant("Claude Code"), date: day("2024-06-01"),
        category: .consultation, title: "Draft visit",
        diagnoses: [Diagnosis(name: "Draft-only diagnosis", status: .active)]
    )
    let childVisit = MedicalEvent(
        personID: child.id, date: day("2023"), category: .vaccination, title: "School vaccines",
        attachments: [DocumentReference(documentID: childScan.id), DocumentReference(documentID: shared.id)]
    )
    let childDraft = MedicalEvent(
        personID: child.id, state: .draft, source: .human, date: day("2024-01-10"),
        category: .laboratory, title: "Blood count"
    )
    let unowned = MedicalEvent(personID: nil, date: day("2019"), category: .other, title: "Old note")

    var archive = Archive(
        people: [owner, child],
        documents: [ownScan, childScan, shared, orphan, stray, unread],
        events: [surgery, visit, ownerDraft, childVisit, childDraft, unowned]
    )

    // Whose is this
    check("a record with no owner is the owner's", archive.ownerID(of: unowned) == owner.id)
    check("a record names its person", archive.ownerID(of: childVisit) == child.id)
    check("a shared document belongs to both",
          archive.belongs(shared, to: owner.id) && archive.belongs(shared, to: child.id))
    check("a document naming nobody is the owner's",
          archive.belongs(orphan, to: owner.id) && !archive.belongs(orphan, to: child.id))
    check("a document naming only someone unknown is the owner's",
          archive.belongs(stray, to: owner.id) && !archive.belongs(stray, to: child.id))
    check("owners of a shared document, in library order",
          archive.owners(of: shared).map(\.id) == [owner.id, child.id])

    // Focused archive
    let lily = archive.focused(on: child.id)
    check("focused: the chosen person comes first", lily.patient.id == child.id && lily.people.count == 2)
    check("focused: only their records",
          Set(lily.events.map(\.id)) == [childVisit.id, childDraft.id])
    check("focused: only their documents, shared ones included",
          Set(lily.documents.map(\.id)) == [childScan.id, shared.id, unread.id])
    check("focused: their drafts and unread documents",
          lily.draftCount == 1 && lily.inboxCount == 1)
    let john = archive.focused(on: owner.id)
    check("focused on the owner: unowned records and documents are theirs",
          john.events.contains { $0.id == unowned.id } && john.documents.contains { $0.id == orphan.id })
    check("focused on someone unknown: the whole archive", archive.focused(on: UUID()) == archive)
    check("backlog per person",
          archive.backlog(of: child.id) == (1, 1) && archive.backlog(of: owner.id).drafts == 1)
    var single = Archive(people: [owner], events: [surgery])
    check("one person: the archive as it is", single.focused(on: owner.id) == single)

    // Adding and changing people
    let added = archive.addPerson(Person(fullName: "Rose Appleseed"))
    check("a person is added at the end", archive.people.last?.id == added && archive.people.count == 3)
    let duplicate = archive.addPerson(owner)
    check("adding an existing id gets a new one", duplicate != owner.id && archive.people.count == 4)
    archive.people.removeLast()
    var renamed = child
    renamed.fullName = "Lily A."
    archive.updatePerson(renamed)
    check("a profile is replaced by id", archive.person(id: child.id)?.fullName == "Lily A." && archive.people[0].id == owner.id)
    archive.updatePerson(Person(fullName: "Stranger"))
    check("updating someone unknown adds nobody", archive.people.count == 3)

    archive.setPeople([child.id, added], forDocument: ownScan.id)
    check("a document's people are set, in library order",
          archive.document(id: ownScan.id)?.personIDs == [child.id, added])
    archive.setPeople([], forDocument: ownScan.id)
    check("a document is never left with nobody", archive.document(id: ownScan.id)?.personIDs == [child.id, added])
    archive.setPeople([UUID()], forDocument: ownScan.id)
    check("unknown people are not set", archive.document(id: ownScan.id)?.personIDs == [child.id, added])
    archive.setPeople([owner.id], forDocument: ownScan.id)

    // New things go to the person on screen
    archive.addDocuments([doc("new.pdf", [])], for: child.id)
    check("an imported document is the chosen person's", archive.documents.last?.personIDs == [child.id])
    archive.addDocuments([doc("new2.pdf", [])], for: UUID())
    check("imported for someone unknown: the owner's", archive.documents.last?.personIDs == [owner.id])
    let blank = archive.addManualDraft(for: child.id)
    check("a record started by hand is the chosen person's", archive.event(id: blank)?.personID == child.id)
    let fromOwn = archive.addManualDraft(citing: ownScan.id, for: child.id)
    check("a record from someone else's document is the document's person",
          archive.event(id: fromOwn)?.personID == owner.id)
    let fromShared = archive.addManualDraft(citing: shared.id, for: child.id)
    check("a record from a shared document is the chosen person's", archive.event(id: fromShared)?.personID == child.id)
    archive.events.removeAll { [blank, fromOwn, fromShared].contains($0.id) }

    // Summary
    let now = Date(timeIntervalSince1970: 1_734_000_000) // December 2024
    let summary = PersonSummary(archive: archive.focused(on: owner.id), now: now)
    check("summary: who", summary.person.id == owner.id)
    check("summary: counts drafts", summary.drafts == 1)
    check("summary: profile conditions first, then active diagnoses, each name once",
          summary.problems.map(\.name) == ["Asthma", "Hypertension"])
    check("summary: a diagnosis keeps its code and record",
          summary.problems.last?.code == "I10" && summary.problems.last?.eventID == visit.id)
    let later = PersonSummary(archive: archive.focused(on: owner.id), now: now.addingTimeInterval(2 * 365 * 86_400))
    check("summary: an active diagnosis older than a year is not current, a chronic one is",
          later.problems.map(\.name) == ["Asthma"])
    check("summary: nothing from drafts", !summary.problems.contains { $0.name == "Draft-only diagnosis" })
    check("summary: operations", summary.procedures.map(\.id) == [surgery.id])
    check("summary: only ongoing medications", summary.medications.map(\.medication.name) == ["Lisinopril"])
    check("summary: recently added includes drafts", summary.recentEvents.contains { $0.id == ownerDraft.id })
    let lilySummary = PersonSummary(archive: archive.focused(on: child.id))
    check("summary of the child: their own", lilySummary.person.id == child.id
          && lilySummary.problems.isEmpty && lilySummary.procedures.isEmpty && lilySummary.drafts == 1)
    single.people[0].chronicConditions = []
    check("summary of an empty profile: no problems", PersonSummary(archive: single).problems.isEmpty)

    // Removing someone
    var family = Archive(people: [owner, child], documents: [childScan, shared], events: [childVisit, childDraft, surgery])
    check("the owner cannot be removed", !family.removePerson(owner.id) && family.people.count == 2)
    check("someone unknown cannot be removed", !family.removePerson(UUID()))
    check("someone else can be removed", family.canRemovePerson(child.id) && family.removePerson(child.id))
    check("removed: gone from the library", family.people.map(\.id) == [owner.id])
    check("removed: their records go to the owner, none lost",
          family.events.count == 3 && family.events.allSatisfy { $0.personID == owner.id })
    check("removed: their own document goes to the owner, a shared one just loses them",
          family.document(id: childScan.id)?.personIDs == [owner.id]
          && family.document(id: shared.id)?.personIDs == [owner.id])
}
