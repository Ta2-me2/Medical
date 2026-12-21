import Foundation

/// Assistants' changes (ROADMAP этап 5, DECISIONS п. 12): the rules in
/// `Archive.apply`, the queue in the library, the application applying it —
/// closed and open — with a snapshot before every write, and the server's
/// write tools. Everything is made up and lives in a temporary folder.
func checkAssistantChanges() async {
    checkAssistantRules()

    let folder = FileManager.default.temporaryDirectory
        .appending(path: "medicalid-assistant-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: folder) }
    await checkAssistantQueue(in: folder)
}

// MARK: - A made-up archive

private struct AssistantFixture {
    var archive: Archive
    var owner: Person
    var child: Person
    var confirmed: MedicalEvent
    var inbox: StoredDocument
    var used: StoredDocument
    var clinic: Facility
}

private func assistantDay(_ text: String) -> DateValue { DateValue(isoText: text)! }

private func makeAssistantFixture() -> AssistantFixture {
    let owner = Person(fullName: "John Appleseed", sex: .male)
    let child = Person(fullName: "Lily Appleseed", sex: .female)
    let inbox = StoredDocument(
        originalFilename: "scan.pdf", relativePath: "Originals/2024/scan.pdf",
        contentHash: "made-up", byteSize: 10, kind: .pdf, pageCount: 3, personIDs: [owner.id]
    )
    let used = StoredDocument(
        originalFilename: "letter.pdf", relativePath: "Originals/2024/letter.pdf",
        contentHash: "made-up", byteSize: 10, kind: .pdf, pageCount: 1, personIDs: [owner.id]
    )
    let clinic = Facility(name: "Harbor Point Clinic", kind: .clinic, city: "Springfield")
    var confirmed = MedicalEvent(
        personID: owner.id, date: assistantDay("2023-04-02"), category: .consultation,
        title: "Checked consultation", summary: "Checked by the owner.", facilityID: clinic.id
    )
    confirmed.attachments = [DocumentReference(documentID: used.id)]
    confirmed.observations = [LabObservation(name: "Glucose", value: "5.1", unit: "mmol/L")]
    let archive = Archive(
        people: [owner, child], documents: [inbox, used], events: [confirmed], facilities: [clinic]
    )
    return AssistantFixture(
        archive: archive, owner: owner, child: child, confirmed: confirmed,
        inbox: inbox, used: used, clinic: clinic
    )
}

private let claude = RecordSource.assistant("Claude Desktop")

private func refusal(_ body: () throws -> Void) -> String? {
    do {
        try body()
        return nil
    } catch let refusal as AssistantChangeRefusal {
        return refusal.reason
    } catch {
        return "\(error)"
    }
}

// MARK: - Rules

private func checkAssistantRules() {
    section("Assistant changes: rules (Archive.apply)")

    let made = makeAssistantFixture()
    var archive = made.archive
    let draftID = UUID()

    let fields = DraftFields(
        personID: made.child.id, date: assistantDay("2024-05"), category: .laboratory,
        title: "Blood count", summary: "Within range.", doctor: "Dr. Helen Carter", clinic: "Harbor Point Laboratory",
        clinicCity: "Springfield",
        diagnoses: [Diagnosis(name: "Iron deficiency", code: " d50.9 ")],
        originalLanguage: "RU", transcript: "Гемоглобин 120 г/л",
        translations: ["ru": "В пределах нормы."],
        observations: [LabObservation(name: "Haemoglobin", originalName: "Гемоглобин", value: "120", unit: "g/L", referenceRange: "115-145")],
        attachments: [DocumentReference(documentID: made.inbox.id, pages: PageSelection.parse("1-2")!)]
    )
    let created = refusal {
        try archive.apply(AssistantChange(source: claude, kind: .createDraft, recordID: draftID, fields: fields))
    }
    check("a draft is created", created == nil)
    let draft = archive.event(id: draftID)
    check("it is a draft", draft?.state == .draft)
    check("its source is the assistant", draft?.source == claude)
    check("it belongs to the person named", draft?.personID == made.child.id)
    check("the date keeps its precision", draft?.date.precision == .month && draft?.date.isoText == "2024-05")
    check("the ICD-10 code is tidied", draft?.diagnoses.first?.code == "D50.9")
    check("the language code is lower case", draft?.originalLanguage == "ru")
    check("transcript, translation and lab result are kept",
          draft?.transcript == "Гемоглобин 120 г/л" && draft?.translations["ru"] != nil && draft?.observations.count == 1)
    check("the document leaves the inbox", archive.status(ofDocumentID: made.inbox.id) == .used)
    check("a new doctor and clinic are added", archive.doctors.count == 1 && archive.facilities.count == 2)
    check("the new clinic takes its city", archive.facilities.first { $0.name == "Harbor Point Laboratory" }?.city == "Springfield")
    check("nobody's profile changed", archive.people == made.archive.people)

    // The rules hold whatever the server checked.
    let before = archive
    func refused(_ label: String, _ change: AssistantChange, containing word: String) {
        var copy = archive
        let reason = refusal { try copy.apply(change) }
        check(label, reason?.localizedCaseInsensitiveContains(word) == true && copy == before)
    }
    refused("a confirmed record cannot be updated",
            AssistantChange(source: claude, kind: .updateDraft, recordID: made.confirmed.id, fields: DraftFields(title: "Changed")),
            containing: "confirmed")
    refused("nor given lab results",
            AssistantChange(source: claude, kind: .addLabResults, recordID: made.confirmed.id,
                            observations: [LabObservation(name: "X", value: "1")]),
            containing: "confirmed")
    refused("nor a table",
            AssistantChange(source: claude, kind: .addTable, recordID: made.confirmed.id,
                            table: ResultTable(title: "T", columns: ["A"], rows: [ResultRow(cells: ["1"])])),
            containing: "confirmed")
    refused("nor documents",
            AssistantChange(source: claude, kind: .attachDocuments, recordID: made.confirmed.id,
                            attachments: [DocumentReference(documentID: made.inbox.id)]),
            containing: "confirmed")
    refused("a change must come from an assistant",
            AssistantChange(source: .human, kind: .updateDraft, recordID: draftID, fields: DraftFields(title: "x")),
            containing: "assistant")
    refused("people are not created",
            AssistantChange(source: claude, kind: .createDraft, recordID: UUID(),
                            fields: DraftFields(personID: UUID(), date: assistantDay("2024"), title: "x")),
            containing: "cannot add people")
    refused("a record id is not reused",
            AssistantChange(source: claude, kind: .createDraft, recordID: made.confirmed.id,
                            fields: DraftFields(date: assistantDay("2024"), title: "x")),
            containing: "already exists")
    refused("a draft needs a date",
            AssistantChange(source: claude, kind: .createDraft, recordID: UUID(), fields: DraftFields(title: "x")),
            containing: "date")
    refused("no dates in the future",
            AssistantChange(source: claude, kind: .updateDraft, recordID: draftID,
                            fields: DraftFields(date: DateValue(Date.now.addingTimeInterval(86_400 * 30)))),
            containing: "future")
    refused("an ICD-10 code with Cyrillic letters",
            AssistantChange(source: claude, kind: .updateDraft, recordID: draftID,
                            fields: DraftFields(diagnoses: [Diagnosis(name: "Flu", code: "Ј10")])),
            containing: "Cyrillic")
    refused("something that is not an ICD-10 code",
            AssistantChange(source: claude, kind: .updateDraft, recordID: draftID,
                            fields: DraftFields(diagnoses: [Diagnosis(name: "Flu", code: "flu")])),
            containing: "not an ICD-10")
    refused("a made-up language code",
            AssistantChange(source: claude, kind: .updateDraft, recordID: draftID,
                            fields: DraftFields(originalLanguage: "Russian language")),
            containing: "language code")
    refused("a page the document does not have",
            AssistantChange(source: claude, kind: .attachDocuments, recordID: draftID,
                            attachments: [DocumentReference(documentID: made.inbox.id, pages: PageSelection.parse("4")!)]),
            containing: "page 4")
    refused("a document that is not there",
            AssistantChange(source: claude, kind: .attachDocuments, recordID: draftID,
                            attachments: [DocumentReference(documentID: UUID())]),
            containing: "No document")
    refused("a lab result without a value",
            AssistantChange(source: claude, kind: .addLabResults, recordID: draftID,
                            observations: [LabObservation(name: "Glucose", value: " ")]),
            containing: "no value")
    refused("a cited document is not set aside",
            AssistantChange(source: claude, kind: .markDocumentProcessed, documentID: made.used.id),
            containing: "cited")
    refused("a newer change format is not guessed at", {
        var change = AssistantChange(source: claude, kind: .updateDraft, recordID: draftID, fields: DraftFields(title: "x"))
        change.version = AssistantChange.currentVersion + 1
        return change
    }(), containing: "newer")

    check("no kind of change deletes anything",
          !AssistantChange.Kind.allCases.contains { ["delete", "remove"].contains(where: $0.rawValue.lowercased().contains) })

    // Drafts can change.
    check("a draft can be updated", refusal {
        try archive.apply(AssistantChange(source: claude, kind: .updateDraft, recordID: draftID,
                                          fields: DraftFields(title: "Complete blood count", clinic: "Harbor Point Clinic", clinicCity: "Elsewhere")))
    } == nil && archive.event(id: draftID)?.title == "Complete blood count")
    check("an existing clinic is reused, not edited",
          archive.facilities.count == 2 && archive.facilities.first { $0.id == made.clinic.id }?.city == "Springfield"
            && archive.event(id: draftID)?.facilityID == made.clinic.id)
    check("lab results are appended", refusal {
        try archive.apply(AssistantChange(source: claude, kind: .addLabResults, recordID: draftID,
                                          observations: [LabObservation(name: "Ferritin", value: "<5", unit: "ng/mL", isAbnormal: true)]))
    } == nil && archive.event(id: draftID)?.observations.map(\.name) == ["Haemoglobin", "Ferritin"])
    let freeTable = ResultTable(title: "Spirometry", columns: ["Parameter", "Value"], rows: [ResultRow(cells: ["FEV1", "3.1 L"])])
    check("a free table stays a table", refusal {
        try archive.apply(AssistantChange(source: claude, kind: .addTable, recordID: draftID, table: freeTable))
    } == nil && archive.event(id: draftID)?.tables.count == 1)
    let labTable = ResultTable(title: "Lipids", columns: ["Test", "Result", "Unit", "Reference"],
                               rows: [ResultRow(cells: ["Cholesterol", "5.9", "mmol/L", "<5.2"], isAbnormal: true)])
    check("a lab table becomes lab results, as on screen", refusal {
        try archive.apply(AssistantChange(source: claude, kind: .addTable, recordID: draftID, table: labTable))
    } == nil && archive.event(id: draftID)?.observations.last?.panel == "Lipids"
        && archive.event(id: draftID)?.observations.last?.isAbnormal == true)
    check("an attached page range is added once", refusal {
        let change = AssistantChange(source: claude, kind: .attachDocuments, recordID: draftID,
                                     attachments: [DocumentReference(documentID: made.inbox.id, pages: PageSelection.parse("3")!)])
        try archive.apply(change)
        try archive.apply(change)
    } == nil && archive.event(id: draftID)?.attachments.count == 2)

    // A document with no record of its own.
    var lone = made.archive
    check("an unprocessed document is set aside", refusal {
        try lone.apply(AssistantChange(source: claude, kind: .markDocumentProcessed, documentID: made.inbox.id))
    } == nil && lone.status(ofDocumentID: made.inbox.id) == .archived && lone.documents.count == 2)
    check("but only once", refusal {
        try lone.apply(AssistantChange(source: claude, kind: .markDocumentProcessed, documentID: made.inbox.id))
    }?.contains("already") == true)

    check("the confirmed record is as it was", archive.event(id: made.confirmed.id) == made.confirmed)
    check("dates read with their precision",
          DateValue(isoText: "2019")?.precision == .year && DateValue(isoText: "2019-05-03")?.precision == .day
            && DateValue(isoText: "2019-13") == nil && DateValue(isoText: "2019-02-30") == nil && DateValue(isoText: "19") == nil)
}

// MARK: - Queue, application and server

private func fileStamps(in folder: URL) -> [String: String] {
    var stamps: [String: String] = [:]
    let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isDirectoryKey]
    guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { return [:] }
    for case let url as URL in walker {
        guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isDirectory != true else { continue }
        stamps[url.path(percentEncoded: false)] = "\(values.fileSize ?? -1) \(values.contentModificationDate?.timeIntervalSince1970 ?? -1)"
    }
    return stamps
}

private func names(in folder: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []).filter { !$0.hasPrefix(".") }.sorted()
}

private func snapshots(in library: URL) -> [String] {
    names(in: library.appending(path: ArchiveLocation.snapshotsFolder)).filter { $0.hasPrefix("archive-") }
}

private func readArchive(_ library: URL) -> Archive? {
    guard let data = try? Data(contentsOf: library.appending(path: ArchiveLocation.archiveFilename)) else { return nil }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try? decoder.decode(Archive.self, from: data)
}

private func call(_ server: MCPServer, _ tool: String, _ arguments: JSONValue) -> (json: JSONValue?, isError: Bool) {
    let line = MCPServer.encode(["jsonrpc": "2.0", "id": 1, "method": "tools/call",
                                 "params": ["name": .string(tool), "arguments": arguments]])
    let reply = server.handle(line: line).flatMap { try? JSONDecoder().decode(JSONValue.self, from: Data($0.utf8)) }
    let text = reply?["result"]?["content"]?.array?.first?["text"]?.string ?? ""
    return (try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)), reply?["result"]?["isError"]?.bool ?? false)
}

/// Waits, letting the main queue run, until `condition` holds or time runs out.
private func eventually(_ seconds: Double = 5, _ condition: () -> Bool) async -> Bool {
    let deadline = Date.now.addingTimeInterval(seconds)
    while Date.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(50))
    }
    return condition()
}

private func checkAssistantQueue(in folder: URL) async {
    section("Assistant changes: queue while Medical is closed")

    let library = folder.appending(path: "Library", directoryHint: .isDirectory)
    let made = makeAssistantFixture()
    try? FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
    try? await FileArchivePersistence(root: library).save(made.archive)
    let queue = AssistantQueue.queueFolder(in: library)

    // The server, as Claude Desktop starts it.
    let reader = ArchiveReader(root: library)
    let readTools = ReadTools(reader: reader)
    let writeTools = WriteTools(reader: reader, readTools: readTools, applyTimeout: 0.5)
    let server = MCPServer(tools: readTools, writeTools: writeTools)
    _ = server.handle(line: #"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"claude-ai","version":"1"}}}"#)

    let toolsReply = server.handle(line: #"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#)
        .flatMap { try? JSONDecoder().decode(JSONValue.self, from: Data($0.utf8)) }
    let tools = toolsReply?["result"]?["tools"]?.array ?? []
    let writing = Set(tools.filter { $0["annotations"]?["readOnlyHint"] == false }.compactMap { $0["name"]?.string })
    check("the server offers the write tools", writing == [
        "create_draft", "update_draft", "add_lab_results", "add_table", "attach_document", "mark_document_processed", "propose_orders",
        "propose_translations",
    ])
    check("and still the read tools, and a change log", tools.count == ReadTools.definitions.count + 9)
    check("no tool deletes", !tools.contains { tool in
        let name = tool["name"]?.string ?? ""
        return name.contains("delete") || name.contains("remove") || tool["annotations"]?["destructiveHint"] == true
    })

    let archiveBefore = fileStamps(in: library)
    let snapshotsBefore = snapshots(in: library)

    let created = call(server, "create_draft", [
        "person": "Lily",
        "date": "2024-05",
        "category": "laboratory",
        "title": "Blood count",
        "summary": "Haemoglobin within range.",
        "original_language": "ru",
        "transcript": "Гемоглобин 120 г/л",
        "lab_results": [["name": "Haemoglobin", "original_name": "Гемоглобин", "value": "120", "unit": "g/L", "reference_range": "115-145"]],
        "documents": [["id": .string(made.inbox.id.uuidString), "pages": "1-2"]],
    ])
    let draftText = created.json?["recordID"]?.string ?? ""
    check("closed: the draft is queued, with its id", created.json?["status"]?.string == "queued" && UUID(uuidString: draftText) != nil)
    check("and the reply says when it will be applied", created.json?["message"]?.string?.contains("next time Medical opens") == true)

    let added = call(server, "add_lab_results", [
        "id": .string(draftText),
        "lab_results": [["name": "Ferritin", "value": "<5", "unit": "ng/mL", "is_abnormal": true]],
    ])
    check("a later change can use the queued draft", added.json?["status"]?.string == "queued")

    let onConfirmed = call(server, "update_draft", ["id": .string(made.confirmed.id.uuidString), "title": "Changed"])
    check("a confirmed record is refused at once", onConfirmed.isError && onConfirmed.json?["status"]?.string == "refused")
    check("with the reason", onConfirmed.json?["message"]?.string?.contains("confirmed") == true)
    check("a typo in a field name is refused",
          call(server, "create_draft", ["date": "2024", "category": "other", "title": "x", "diagnosis": "flu"]).isError)
    check("a date with an invented day is refused",
          call(server, "create_draft", ["date": "2024-13-01", "category": "other", "title": "x"]).isError)
    check("an unknown person is refused",
          call(server, "create_draft", ["person": "Nobody", "date": "2024", "category": "other", "title": "x"]).isError)
    check("only two changes wait", names(in: queue).count == 2)

    // A change that slipped past the server's check is still refused by Medical.
    let sneaky = AssistantChange(source: claude, kind: .updateDraft, recordID: made.confirmed.id, fields: DraftFields(title: "Changed"))
    _ = try? AssistantQueue.enqueue(sneaky, in: library)
    try? Data("not a change".utf8).write(to: queue.appending(path: "00000000-broken.json"))

    var library_ = fileStamps(in: library)
    library_ = library_.filter { !$0.key.contains("/\(AssistantQueue.folderName)/") }
    check("the server wrote nothing but its queue", library_ == archiveBefore)
    check("and took no snapshot", snapshots(in: library) == snapshotsBefore)

    let log = call(server, "get_change_log", [:])
    check("the change log counts what waits", log.json?["waitingInQueue"]?.int == 4 && log.json?["medicalIsOpen"] == false)

    section("Assistant changes: Medical opens and applies the queue")

    let variable = ArchiveLocation.overrideVariable
    setenv(variable, library.path(percentEncoded: false), 1)
    defer { unsetenv(variable) }

    let beforeBytes = try? Data(contentsOf: library.appending(path: ArchiveLocation.archiveFilename))
    let confirmedOnDisk = readArchive(library)?.event(id: made.confirmed.id)
    let store = ArchiveStore()
    await store.load()

    let draftID = UUID(uuidString: draftText)
    let draft = draftID.flatMap { store.archive.event(id: $0) }
    check("the queued draft is in the open archive", draft != nil)
    check("as a draft from Claude Desktop", draft?.state == .draft && draft?.source.name == "Claude Desktop")
    check("for the person asked for", draft?.personID == made.child.id)
    check("with both lab results", draft?.observations.map(\.name) == ["Haemoglobin", "Ferritin"])
    check("the confirmed record is untouched", confirmedOnDisk != nil && store.archive.event(id: made.confirmed.id) == confirmedOnDisk)
    check("the profiles are untouched", store.archive.people == made.archive.people)
    check("it is on disk", readArchive(library)?.event(id: draftID ?? UUID()) != nil)

    let newSnapshots = snapshots(in: library).filter { !snapshotsBefore.contains($0) }
    let snapshotBytes = newSnapshots.first.flatMap { try? Data(contentsOf: library.appending(path: "\(ArchiveLocation.snapshotsFolder)/\($0)")) }
    check("a snapshot was taken before writing", newSnapshots.count == 1)
    check("holding the archive as it was", snapshotBytes != nil && snapshotBytes == beforeBytes)

    check("the queue is empty", names(in: queue).isEmpty)
    check("refused changes are kept aside", names(in: AssistantQueue.failedFolder(in: library)).count == 2)
    let journal = AssistantQueue.journal(in: library)
    check("the journal has every change", journal.count == 4)
    check("two applied, two refused",
          journal.filter { $0.outcome == .applied }.count == 2 && journal.filter { $0.outcome == .refused }.count == 2)
    check("the refusal says why",
          journal.first { $0.changeID == sneaky.id }?.message.contains("confirmed") == true)
    check("each line names the assistant", journal.filter { $0.changeID != nil }.allSatisfy { $0.source == "Claude Desktop" })
    check("Medical marks the library open", AssistantQueue.isAppOpen(on: library))

    section("Assistant changes: Medical is open")

    // A new second, so the next save makes a snapshot of its own.
    try? await Task.sleep(for: .milliseconds(1_100))
    let beforeLive = try? Data(contentsOf: library.appending(path: ArchiveLocation.archiveFilename))
    let liveID = UUID()
    _ = try? AssistantQueue.enqueue(AssistantChange(
        source: claude, kind: .createDraft, recordID: liveID,
        fields: DraftFields(date: assistantDay("2024-06-01"), category: .consultation, title: "Follow-up visit")
    ), in: library)
    check("a draft appears in the open window without reopening", await eventually { store.archive.event(id: liveID) != nil })
    check("and is saved", await eventually { readArchive(library)?.event(id: liveID) != nil })
    let liveSnapshot = snapshots(in: library).last.flatMap {
        try? Data(contentsOf: library.appending(path: "\(ArchiveLocation.snapshotsFolder)/\($0)"))
    }
    check("after a snapshot of the archive before it", liveSnapshot != nil && liveSnapshot == beforeLive)

    let sneakyLive = AssistantChange(source: claude, kind: .addLabResults, recordID: made.confirmed.id,
                                     observations: [LabObservation(name: "Glucose", value: "9.9")])
    _ = try? AssistantQueue.enqueue(sneakyLive, in: library)
    check("a change to a confirmed record is refused by the open app",
          await eventually { AssistantQueue.journal(in: library).contains { $0.changeID == sneakyLive.id && $0.outcome == .refused } })
    check("and the record stays as it was", store.archive.event(id: made.confirmed.id) == confirmedOnDisk)

    // Applied, but the app stopped before the file was removed.
    if let firstApplied = journal.first(where: { $0.outcome == .applied })?.changeID {
        let replay = AssistantChange(id: firstApplied, source: claude, kind: .addLabResults, recordID: draftID,
                                     observations: [LabObservation(name: "Ferritin", value: "<5")])
        let count = store.archive.event(id: draftID ?? UUID())?.observations.count
        _ = try? AssistantQueue.enqueue(replay, in: library)
        check("a change already in the journal is not applied twice",
              await eventually { names(in: queue).isEmpty } && store.archive.event(id: draftID ?? UUID())?.observations.count == count)
    }

    // Saving fails: the change is undone and waits in the queue.
    let root = library.path(percentEncoded: false)
    chmod(root, 0o555)
    let blockedID = UUID()
    _ = try? AssistantQueue.enqueue(AssistantChange(
        source: claude, kind: .createDraft, recordID: blockedID,
        fields: DraftFields(date: assistantDay("2024-07"), title: "Blocked")
    ), in: library)
    _ = await eventually(2) { if case .failed = store.saveState { return true } else { return false } }
    check("when saving fails the change is undone", store.archive.event(id: blockedID) == nil)
    check("and stays in the queue", names(in: queue).count == 1)
    check("and is not journalled", !AssistantQueue.journal(in: library).contains { $0.recordID == blockedID })
    chmod(root, 0o755)
    await store.applyAssistantChanges()
    check("it is applied on the next pass", store.archive.event(id: blockedID) != nil && names(in: queue).isEmpty)

    await checkServerWaitsForMedical(library: library, store: store)
}

/// The built server, over a pipe, while this process plays the open Medical:
/// the reply waits for Medical's verdict.
private func checkServerWaitsForMedical(library: URL, store: ArchiveStore) async {
    guard let path = ProcessInfo.processInfo.environment["MEDICAL_MCP_BINARY"], !path.isEmpty else {
        print("  ----  medical-mcp not built for this run; process checks skipped")
        return
    }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    var environment = ProcessInfo.processInfo.environment
    environment["MEDICAL_LIBRARY"] = library.path(percentEncoded: false)
    process.environment = environment
    let input = Pipe(), output = Pipe()
    process.standardInput = input
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch {
        check("medical-mcp starts", false)
        return
    }
    let lines = [
        #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"claude-code","version":"1"}}}"#,
        #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"create_draft","arguments":{"date":"2024-08-02","category":"imaging","title":"Knee X-ray"}}}"#,
        #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"get_change_log","arguments":{"limit":1}}}"#,
    ]
    input.fileHandleForWriting.write(Data((lines.joined(separator: "\n") + "\n").utf8))
    try? input.fileHandleForWriting.close()
    let reader = output.fileHandleForReading
    // Read off the main actor: Medical's side of this conversation runs on it.
    let data = await Task.detached { reader.readDataToEndOfFile() }.value
    process.waitUntilExit()

    let replies = String(decoding: data, as: UTF8.self).split(separator: "\n")
        .compactMap { try? JSONDecoder().decode(JSONValue.self, from: Data($0.utf8)) }
    let text = replies.first { $0["id"]?.int == 2 }?["result"]?["content"]?.array?.first?["text"]?.string ?? ""
    let reply = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    check("open: the server answers with Medical's verdict", reply?["status"]?.string == "applied")
    let id = reply?["recordID"]?.string.flatMap(UUID.init(uuidString:))
    check("and the draft is already in the window", id.flatMap { store.archive.event(id: $0) }?.source.name == "Claude Code")
    let logText = replies.first { $0["id"]?.int == 3 }?["result"]?["content"]?.array?.first?["text"]?.string ?? ""
    let log = try? JSONDecoder().decode(JSONValue.self, from: Data(logText.utf8))
    check("the change log shows it", log?["changes"]?.array?.first?["outcome"]?.string == "applied" && log?["medicalIsOpen"] == true)
}
