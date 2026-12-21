import Foundation

/// Checks that the demo library shows everything version 2.0 can do (SPEC F15)
/// and that it is made through the same steps as a real one.
func checkDemoArchive() async {
    section("The demo library")

    let root = FileManager.default.temporaryDirectory.appending(path: "medical-demo-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = ArchiveStore(persistence: FileArchivePersistence(root: root), acceptsAssistantChanges: false)
    await store.load()
    await DemoArchive.fill(store)

    let archive = store.archive
    check("it holds an adult and a child", archive.people.count == 2
        && (archive.people[0].age ?? 0) >= 18 && (archive.people[1].age ?? 99) < 18)
    check("every record and document belongs to someone",
          archive.events.allSatisfy { $0.personID != nil } && archive.documents.allSatisfy { !$0.personIDs.isEmpty })
    check("no first aid kit any more", archive.firstAidKit.medicines.isEmpty)
    check("no record is dated later than today", archive.events.allSatisfy { $0.date.date <= .now })

    for person in archive.people {
        let mine = archive.focused(on: person.id), name = person.displayName
        check("\(name): checked records and drafts", mine.confirmedEvents.count >= 8 && mine.draftCount >= 1)
        check("\(name): drafts are read by an assistant and cite a document",
              mine.events.filter(\.isDraft).allSatisfy { $0.source.kind == .assistant && !$0.attachments.isEmpty })
        check("\(name): an unread document", mine.inboxCount >= 1)
        check("\(name): a test followed over several dates", mine.labTests.contains { $0.results.count >= 4 })
        check("\(name): something is due", !CarePlan(archive: mine).current.isEmpty)
        check("\(name): a vaccination is due", !PersonSummary(archive: mine).vaccinationsDue.isEmpty)
    }

    let john = archive.focused(on: archive.people[0].id)
    let states = Set(john.careItems().map(\.state))
    check("orders done, waiting for a check, with a date and without one",
          states.isSuperset(of: [.settled, .awaitingCheck, .scheduled, .open]))
    check("orders suggested for a checked record", john.proposalCount == 1)
    check("repeats further than a year away", !PersonSummary(archive: john).vaccinationsLater.isEmpty)
    check("something out of range", !john.latestOutOfRange.isEmpty)
    check("one document cited at different pages",
          john.documents.contains { document in john.events(using: document.id).count >= 3 })
    check("set-aside papers", john.documentStatusCounts[.archived] ?? 0 >= 1)
    check("texts in the language of the originals", john.events.contains { $0.transcript != nil && $0.originalLanguage == "de" })

    var request = DoctorReportRequest(language: "de")
    request.sections = Set(DoctorReportRequest.Section.allCases)
    let texts = john.reportTexts(request)
    let missing = texts.filter { $0.state == .missing }
    check("a German report: translated, with a few texts left to check",
          missing.isEmpty && (1...4).contains(texts.count { $0.state == .waiting }))
    if !missing.isEmpty { print("      not translated:\n" + missing.map { "      | " + $0.original }.joined(separator: "\n")) }

    await store.verifyIntegrity()
    check("every file is in place and matches its hash", !archive.documents.isEmpty && store.integrityIssues.isEmpty)
    let reopened = ArchiveStore(persistence: FileArchivePersistence(root: root), acceptsAssistantChanges: false)
    await reopened.load()
    check("it opens again as it was", reopened.archive.events.count == archive.events.count && reopened.archive.documents.count == archive.documents.count)
}
