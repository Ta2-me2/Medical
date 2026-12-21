import Foundation

/// The review screen's model (ROADMAP этап 7, SPEC F5): the queue of drafts,
/// confirming and undoing, records started by hand, names written when
/// finished, the clinic's kind, pasting lab results; and what the stage fixed
/// around it — the server counting queued changes, `clinic_kind`, and the
/// `Assistant/App.json` mark left behind by a process that is gone.
/// Everything is made up.
func checkReview() async {
    checkReviewModel()
    checkPastedResults()
    let folder = FileManager.default.temporaryDirectory
        .appending(path: "medicalid-review-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: folder) }
    checkAppMark(in: folder)
    await checkServerSeesQueue(in: folder)
}

private func reviewDay(_ text: String) -> DateValue { DateValue(isoText: text)! }

private func checkReviewModel() {
    section("Review: drafts, checking, records by hand")

    let owner = Person(fullName: "John Appleseed")
    let scan = StoredDocument(
        originalFilename: "blood_test-2024.pdf", relativePath: "Originals/2024/a.pdf",
        contentHash: "made-up", byteSize: 10, kind: .pdf, pageCount: 2, personIDs: [owner.id]
    )
    let clinic = Facility(name: "Harbor Point Hospital", kind: .laboratory)
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let first = MedicalEvent(personID: owner.id, state: .draft, source: .assistant("Claude Code"),
                             date: reviewDay("2024-03-01"), title: "Lipid panel", facilityID: clinic.id,
                             createdAt: start, updatedAt: start)
    let second = MedicalEvent(personID: owner.id, state: .draft, source: .assistant("Claude Code"),
                              date: reviewDay("2023-01"), title: "Consultation", facilityID: clinic.id,
                              createdAt: start.addingTimeInterval(60), updatedAt: start)
    let checked = MedicalEvent(personID: owner.id, date: reviewDay("2022"), title: "Old visit", facilityID: clinic.id)
    var archive = Archive(people: [owner], documents: [scan], events: [second, checked, first], facilities: [clinic])

    check("drafts are checked oldest first", archive.reviewQueue.map(\.id) == [first.id, second.id])
    check("the badge counts drafts", archive.draftCount == 2)
    check("after the first comes the second", archive.draft(after: first.id) == second.id)
    check("after the last comes the one before", archive.draft(after: second.id) == first.id)

    let next = archive.confirm(first.id, now: start.addingTimeInterval(120))
    check("confirming says which draft is next", next == second.id)
    check("a confirmed record is no longer a draft", archive.event(id: first.id)?.state == .confirmed)
    check("and keeps who read it", archive.event(id: first.id)?.source == .assistant("Claude Code"))
    check("the queue shrinks", archive.reviewQueue.map(\.id) == [second.id])
    check("a confirmed record cannot be confirmed again", archive.confirm(first.id) == nil)
    check("the last draft has no next", archive.confirm(second.id) == nil && archive.draftCount == 0)
    archive.reopen(second.id)
    check("undo puts it back in the queue", archive.reviewQueue.map(\.id) == [second.id])

    archive.edit(second.id) { $0.title = "   " }
    check("a record without a title is not confirmed", archive.confirm(second.id) == nil && archive.event(id: second.id)?.isDraft == true)
    archive.edit(second.id) { $0.title = "Consultation" }

    // Empty rows are dropped when the record is checked, not while typed.
    archive.edit(second.id) { record in
        record.diagnoses = [Diagnosis(name: ""), Diagnosis(name: "Sprain")]
        record.observations = [LabObservation(name: "", value: ""), LabObservation(name: "Glucose", value: "5.0")]
        record.notes = [Note(body: "  ")]
        record.translations = ["ru": "", "de": "Text"]
    }
    check("rows just added stay while editing", archive.event(id: second.id)?.diagnoses.count == 2)
    archive.confirm(second.id)
    let tidied = archive.event(id: second.id)
    check("checking drops what was left empty",
          tidied?.diagnoses.map(\.name) == ["Sprain"] && tidied?.observations.count == 1
          && tidied?.notes.isEmpty == true && tidied?.translations == ["de": "Text"])

    // Editing in place stamps only a real change.
    let before = archive.event(id: checked.id)?.updatedAt
    archive.edit(checked.id, now: start.addingTimeInterval(500)) { $0.title = "Old visit" }
    check("an edit that changes nothing leaves the record alone", archive.event(id: checked.id)?.updatedAt == before)
    archive.edit(checked.id, now: start.addingTimeInterval(500)) { $0.summary = "Seen." }
    check("a real edit is stamped", archive.event(id: checked.id)?.updatedAt == start.addingTimeInterval(500))

    // Records by hand (SPEC С3).
    let manual = archive.addManualDraft(citing: scan.id, now: start)
    let made = archive.event(id: manual)
    check("a record by hand starts as a draft", made?.isDraft == true && made?.source == .human)
    check("citing its document", made?.attachments.map(\.documentID) == [scan.id])
    check("titled after the file", made?.title == "Blood test 2024")
    check("for the document's person", made?.personID == owner.id)
    check("the document leaves the inbox", archive.status(of: scan) == .used)
    check("the document is in a draft", archive.record(for: scan).usageCount == 1)
    let blank = archive.addManualDraft(now: start)
    check("a record without a document can be started too", archive.event(id: blank)?.attachments.isEmpty == true
          && archive.event(id: blank)?.title == "New record")

    // Names are written once finished; existing ones are reused.
    archive.setDoctor(named: "Anna Smith", for: manual)
    archive.setDoctor(named: "anna smith", for: blank)
    check("a doctor is added once and reused", archive.doctors.count == 1
          && archive.event(id: manual)?.doctorID == archive.event(id: blank)?.doctorID)
    archive.setDoctor(named: "", for: blank)
    check("an empty name clears the doctor", archive.event(id: blank)?.doctorID == nil)
    archive.setClinic(named: "Harbor Point Hospital", for: manual)
    check("an existing clinic is reused", archive.facilities.count == 1 && archive.event(id: manual)?.facilityID == clinic.id)
    archive.setTags("follow-up,  cardiology ,", for: manual)
    check("tags from a comma-separated list", archive.tags(ids: archive.event(id: manual)?.tagIDs ?? []).map(\.name) == ["follow-up", "cardiology"])

    // The clinic's kind is the clinic's (the pilot's hospital filed as a laboratory).
    check("other records of the clinic are counted", archive.otherRecords(sharingFacilityOf: manual) == 3)
    archive.setFacilityKind(.hospital, for: manual)
    check("the kind changes for the clinic", archive.facility(id: clinic.id)?.kind == .hospital)
    check("so every record of it reads hospital", archive.facility(for: archive.event(id: checked.id)!)?.kind == .hospital)
    archive.setFacilityKind(.pharmacy, for: blank)
    check("a record without a clinic changes no clinic", archive.facilities.map(\.kind) == [.hospital])

    // The kind an assistant gives; without one, no guess from the category.
    var assisted = archive
    _ = try? assisted.apply(AssistantChange(
        source: .assistant("Claude Code"), kind: .createDraft, recordID: UUID(),
        fields: DraftFields(date: reviewDay("2024"), category: .laboratory, title: "CBC", clinic: "Northgate General", clinicKind: .hospital)
    ))
    check("a new clinic takes the kind the assistant gives", assisted.facilities.first { $0.name == "Northgate General" }?.kind == .hospital)
    _ = try? assisted.apply(AssistantChange(
        source: .assistant("Claude Code"), kind: .createDraft, recordID: UUID(),
        fields: DraftFields(date: reviewDay("2024"), category: .laboratory, title: "CBC", clinic: "Elm Street Centre")
    ))
    check("without one it is not guessed from the category", assisted.facilities.first { $0.name == "Elm Street Centre" }?.kind == .other)
    _ = try? assisted.apply(AssistantChange(
        source: .assistant("Claude Code"), kind: .createDraft, recordID: UUID(),
        fields: DraftFields(date: reviewDay("2024"), title: "Visit", clinic: "Harbor Point Hospital", clinicKind: .dentalOffice)
    ))
    check("an existing clinic keeps its kind", assisted.facility(id: clinic.id)?.kind == .hospital)
}

private func checkPastedResults() {
    section("Review: pasting lab results")

    let tabs = PastedLabResults.parse("Haemoglobin\t135\tg/L\t120-160\nWBC\t6.1\t10^9/L\t4.0-9.0\n", panel: "CBC")
    check("tab-separated rows become results", tabs.count == 2 && tabs[0].name == "Haemoglobin" && tabs[0].value == "135"
          && tabs[0].unit == "g/L" && tabs[0].referenceRange == "120-160" && tabs[1].panel == "CBC")

    let headed = PastedLabResults.parse("Test\tReference\tResult\nGlucose\t3.9-5.5\t5.0")
    check("a heading row says which column is which", headed.count == 1 && headed[0].value == "5.0" && headed[0].referenceRange == "3.9-5.5")

    let spaced = PastedLabResults.parse("Cholesterol    5.4    mmol/L    < 5.2\nLipids\n")
    check("columns separated by spaces, a heading line dropped", spaced.count == 1 && spaced[0].referenceRange == "< 5.2")

    check("text with no results gives none", PastedLabResults.parse("Dear doctor,\nplease see attached.").isEmpty)
}

private func checkAppMark(in folder: URL) {
    section("Review: the open-library mark of a process that is gone")

    let library = folder.appending(path: "Marks", directoryHint: .isDirectory)
    try? FileManager.default.createDirectory(at: AssistantQueue.folder(in: library), withIntermediateDirectories: true)

    // A process that ran and ended: its number names nothing now.
    let finished = Process()
    finished.executableURL = URL(fileURLWithPath: "/usr/bin/true")
    try? finished.run()
    finished.waitUntilExit()
    let dead = AssistantQueue.AppMarker(pid: finished.processIdentifier, executable: "/usr/bin/true", openedAt: .now)
    try? AssistantQueue.encoder.encode(dead).write(to: AssistantQueue.appURL(in: library))
    check("a mark of a finished process is not an open Medical", !AssistantQueue.isAppOpen(on: library))
    check("it is taken away before the library opens", AssistantQueue.removeStaleMark(in: library)
          && !FileManager.default.fileExists(atPath: AssistantQueue.appURL(in: library).path(percentEncoded: false)))

    // A live process that started after the mark was written did not write it.
    let reused = AssistantQueue.AppMarker(pid: ProcessInfo.processInfo.processIdentifier, executable: "",
                                          openedAt: Date(timeIntervalSince1970: 1_000_000))
    check("a number reused by a later process is not the mark's", !AssistantQueue.isLive(reused))

    AssistantQueue.markOpen(in: library)
    check("this process's own mark is live", AssistantQueue.isAppOpen(on: library))
    check("and is not taken away", !AssistantQueue.removeStaleMark(in: library) && AssistantQueue.isAppOpen(on: library))
    AssistantQueue.markClosed(in: library)
    check("closing takes it away", !AssistantQueue.isAppOpen(on: library))
}

private func checkServerSeesQueue(in folder: URL) async {
    section("Review: the server counts changes waiting in the queue")

    let library = folder.appending(path: "Library", directoryHint: .isDirectory)
    let owner = Person(fullName: "John Appleseed")
    let scans = (1...3).map { index in
        StoredDocument(originalFilename: "scan-\(index).pdf", relativePath: "Originals/2024/scan-\(index).pdf",
                       contentHash: "made-up-\(index)", byteSize: 10, kind: .pdf, pageCount: 1, personIDs: [owner.id])
    }
    try? FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
    try? await FileArchivePersistence(root: library).save(Archive(people: [owner], documents: scans))
    let archiveFile = library.appending(path: ArchiveLocation.archiveFilename)
    let stamp = try? FileManager.default.attributesOfItem(atPath: archiveFile.path(percentEncoded: false))[.modificationDate] as? Date

    let reader = ArchiveReader(root: library)
    let readTools = ReadTools(reader: reader)
    let server = MCPServer(tools: readTools, writeTools: WriteTools(reader: reader, readTools: readTools, applyTimeout: 0.2))
    _ = server.handle(line: #"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"claude-code","version":"1"}}}"#)

    func call(_ tool: String, _ arguments: JSONValue) -> JSONValue? {
        let line = MCPServer.encode(["jsonrpc": "2.0", "id": 1, "method": "tools/call",
                                     "params": ["name": .string(tool), "arguments": arguments]])
        let reply = server.handle(line: line).flatMap { try? JSONDecoder().decode(JSONValue.self, from: Data($0.utf8)) }
        let text = reply?["result"]?["content"]?.array?.first?["text"]?.string ?? ""
        return try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    check("three documents wait at first", call("list_unprocessed_documents", [:])?["total"]?.int == 3)

    let created = call("create_draft", [
        "date": "2024-02-10", "category": "laboratory", "title": "Blood count",
        "clinic": "Northgate General", "clinic_kind": "hospital",
        "documents": [["id": .string(scans[0].id.uuidString)]],
    ])
    check("Medical closed: the draft is queued", created?["status"]?.string == "queued")

    let unprocessed = call("list_unprocessed_documents", [:])
    check("the document a queued draft cites is no longer listed", unprocessed?["total"]?.int == 2
          && unprocessed?["documents"]?.array?.contains { $0["id"]?.string == scans[0].id.uuidString } == false)
    check("and the reply says a change waits in the queue", unprocessed?["waitingInQueue"]?.int == 1)
    check("the summary counts agree", call("get_summary", [:])?["counts"]?["unprocessedDocuments"]?.int == 2
          && call("get_summary", [:])?["counts"]?["drafts"]?.int == 1)
    check("the queued draft can be read", call("get_record", ["id": created?["recordID"] ?? ""])?["title"]?.string == "Blood count")

    let wrongKind = call("create_draft", ["date": "2024", "category": "other", "title": "X", "clinic_kind": "castle"])
    check("an unknown clinic_kind is refused with the list", wrongKind == nil || wrongKind?["status"]?.string != "queued")

    let after = try? FileManager.default.attributesOfItem(atPath: archiveFile.path(percentEncoded: false))[.modificationDate] as? Date
    check("Archive.json is not touched by reading the queue", stamp == after)
    check("the queue holds exactly the one change", AssistantQueue.pending(in: library).count == 1)
}
