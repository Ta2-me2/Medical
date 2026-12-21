import Foundation

/// Format 3: people, drafts, languages, lab observations — and the reading of
/// format 2 files into it.
///
/// Format 2 files are made here the way 1.0 wrote them: an archive encoded,
/// then put back into the old shape (one `patient`, no owners, no states, lab
/// results as tables). The demo library 1.0 shipped with is read as well, from
/// `Fixtures/`. Everything in both is made up.
func checkFormatThree() async {
    checkObservationTables()
    checkResultTableEditing()
    checkUpgradeOfMadeUpLibrary()
    checkUpgradeOfDemoLibrary()
    checkFormatThreeStaysAsWritten()
    await checkUpgradeOnDisk()
    await upgradeLibraryForVerificationIfAsked()
}

// MARK: - Format 2, as 1.0 wrote it

private func encodedArchive(_ archive: Archive) -> Data {
    (try? encoder.encode(archive)) ?? Data()
}

/// The archive as a format 2 file: the shape 1.0 wrote, which is format 3
/// without everything format 3 added.
private func formatTwoFile(from archive: Archive) -> Data {
    guard var root = (try? JSONSerialization.jsonObject(with: encodedArchive(archive))) as? [String: Any] else {
        return Data()
    }
    root["formatVersion"] = 2
    root["patient"] = (root["people"] as? [Any])?.first
    root["people"] = nil
    root["events"] = (root["events"] as? [[String: Any]])?.map { event in
        var event = event
        for key in ["personID", "state", "source", "originalLanguage", "transcript", "observations"] {
            event[key] = nil
        }
        return event
    }
    root["documents"] = (root["documents"] as? [[String: Any]])?.map { document in
        var document = document
        document["personIDs"] = nil
        return document
    }
    return (try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])) ?? Data()
}

private func json(_ data: Data) -> [String: Any] {
    ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]) ?? [:]
}

/// Every string and number in a JSON value, trimmed — what "nothing is lost"
/// is checked against. Keys are left out: format 3 renames some of them.
private func leaves(_ value: Any, skipping skipped: Set<String> = []) -> Set<String> {
    var found = Set<String>()
    func walk(_ value: Any, key: String?) {
        if let key, skipped.contains(key) { return }
        switch value {
        case let dictionary as [String: Any]:
            for (key, value) in dictionary { walk(value, key: key) }
        case let array as [Any]:
            for value in array { walk(value, key: key) }
        case let string as String:
            if let trimmed = string.nilIfEmpty { found.insert(trimmed) }
        case let number as NSNumber:
            found.insert(number.stringValue)
        default:
            break
        }
    }
    walk(value, key: nil)
    return found
}

/// What a format 2 file holds, counted the way the conversion should keep it.
private struct FormatTwoCounts {
    var events = 0
    var documents = 0
    var tables = 0
    var rows = 0
    var abnormalRows = 0
    var notes = 0
    var medicines = 0

    init(_ root: [String: Any]) {
        let events = root["events"] as? [[String: Any]] ?? []
        self.events = events.count
        documents = (root["documents"] as? [Any])?.count ?? 0
        medicines = ((root["firstAidKit"] as? [String: Any])?["medicines"] as? [Any])?.count ?? 0
        for event in events {
            notes += (event["notes"] as? [Any])?.count ?? 0
            for table in event["tables"] as? [[String: Any]] ?? [] {
                tables += 1
                for row in table["rows"] as? [[String: Any]] ?? [] {
                    let cells = row["cells"] as? [String] ?? []
                    guard cells.contains(where: { $0.nilIfEmpty != nil }) else { continue }
                    rows += 1
                    if row["isAbnormal"] as? Bool == true { abnormalRows += 1 }
                }
            }
        }
    }
}

/// Checks a format 2 file against what format 3 made of it: counts, owners,
/// states, and that every value in the old file is somewhere in the new one.
private func checkNothingLost(old oldData: Data, new archive: Archive, label: String) {
    let old = json(oldData)
    let new = json(encodedArchive(archive))
    let counts = FormatTwoCounts(old)
    let owner = archive.people.first?.id

    check("\(label): written in the current format", new["formatVersion"] as? Int == Archive.currentFormatVersion)
    check("\(label): one person, the old patient", archive.people.count == 1
          && (old["patient"] as? [String: Any])?["id"] as? String == owner?.uuidString)
    check("\(label): the person keeps every field",
          leaves(old["patient"] ?? [:]) == leaves((new["people"] as? [Any])?.first ?? [:]))
    check("\(label): no patient key is written", new["patient"] == nil)
    check("\(label): every record is kept", archive.events.count == counts.events)
    check("\(label): every document is kept", archive.documents.count == counts.documents)
    check("\(label): every record is the person's", archive.events.allSatisfy { $0.personID == owner })
    check("\(label): every document is the person's",
          archive.documents.allSatisfy { $0.personIDs == [owner].compactMap(\.self) })
    check("\(label): every record is confirmed", archive.events.allSatisfy { $0.state == .confirmed })
    check("\(label): every record was made by hand", archive.events.allSatisfy { $0.source == .human })

    let observations = archive.events.reduce(0) { $0 + $1.observations.count }
    let tableRows = archive.events.reduce(0) { total, event in
        total + event.tables.reduce(0) { $0 + $1.rows.filter { !$0.isBlank }.count }
    }
    check("\(label): every table row is an observation or still a row", observations + tableRows == counts.rows)
    let abnormal = archive.events.reduce(0) { total, event in
        total + event.observations.count(where: \.isAbnormal)
            + event.tables.reduce(0) { $0 + $1.rows.count(where: \.isAbnormal) }
    }
    check("\(label): every abnormal mark is kept", abnormal == counts.abnormalRows)

    let convertedWithNotes = (old["events"] as? [[String: Any]] ?? []).reduce(0) { total, event in
        let keptIDs = Set(archive.event(id: UUID(uuidString: event["id"] as? String ?? "") ?? UUID())?
            .tables.map(\.id.uuidString) ?? [])
        return total + (event["tables"] as? [[String: Any]] ?? []).count { table in
            !keptIDs.contains(table["id"] as? String ?? "")
                && (table["note"] as? String)?.nilIfEmpty != nil
        }
    }
    check("\(label): a converted table's note becomes a note of the record",
          archive.events.reduce(0) { $0 + $1.notes.count } == counts.notes + convertedWithNotes)
    check("\(label): the first aid kit is kept", archive.firstAidKit.medicines.count == counts.medicines
          && new["firstAidKit"].map { leaves($0) } == old["firstAidKit"].map { leaves($0) })

    // What a converted table had beyond its rows goes, and only that: its
    // column headings (observations have fields for them), its own id and the
    // ids of its blank rows (nothing refers to either).
    var dropped = Set<String>()
    for event in old["events"] as? [[String: Any]] ?? [] {
        let kept = Set(archive.event(id: UUID(uuidString: event["id"] as? String ?? "") ?? UUID())?
            .tables.map(\.id.uuidString) ?? [])
        for table in event["tables"] as? [[String: Any]] ?? [] {
            guard let id = table["id"] as? String, !kept.contains(id) else { continue }
            dropped.insert(id)
            for row in table["rows"] as? [[String: Any]] ?? []
            where !(row["cells"] as? [String] ?? []).contains(where: { $0.nilIfEmpty != nil }) {
                if let rowID = row["id"] as? String { dropped.insert(rowID) }
            }
        }
    }
    let lost = leaves(old, skipping: ["columns", "formatVersion"]).subtracting(leaves(new)).subtracting(dropped)
    check("\(label): every value in the old file is in the new one", lost.isEmpty)
    if !lost.isEmpty { print("        \(lost.count) value(s) missing") }

    let again = try? decoder.decode(Archive.self, from: encodedArchive(archive))
    check("\(label): reading the new file gives the same archive", again == archive)
    check("\(label): and writing it again gives the same file",
          again.map(encodedArchive) == encodedArchive(archive))
}

// MARK: - Lab tables and observations

private func checkObservationTables() {
    section("Format 3: lab tables and observations")

    typealias Role = ObservationTables.Role
    check("Test is the test name", Role.of(heading: "Test") == .name)
    check("Units with a colon is the unit", Role.of(heading: "Units:") == .unit)
    check("Unit(s) is the unit", Role.of(heading: "Unit(s)") == .unit)
    check("Reference range is the reference", Role.of(heading: " reference range ") == .reference)
    check("an unknown heading is nothing", Role.of(heading: "Before") == nil)

    let lab = ResultTable(
        title: "Lipid panel",
        columns: ["Test", "Result", "Units", "Reference"],
        rows: [
            ResultRow(cells: ["Cholesterol", "5.9", "mmol/L", "< 5.2"], isAbnormal: true),
            ResultRow(cells: ["", "", "", ""]),
            ResultRow(cells: ["HDL", "1.4", "mmol/L", "> 1.0"]),
        ]
    )
    let converted = ObservationTables.observations(from: lab)
    check("a Test / Result / Units / Reference table converts", converted?.count == 2)
    check("the blank row is dropped", converted?.map(\.name) == ["Cholesterol", "HDL"])
    check("row ids become observation ids", converted?.first?.id == lab.rows[0].id)
    check("value, unit and range are read", converted?.first.map {
        $0.value == "5.9" && $0.unit == "mmol/L" && $0.referenceRange == "< 5.2"
    } == true)
    check("the abnormal mark is kept", converted?.first?.isAbnormal == true)
    check("the title becomes the panel", converted?.allSatisfy { $0.panel == "Lipid panel" } == true)

    let noUnits = ResultTable(columns: ["Test", "Result", "Reference"], rows: [ResultRow(cells: ["ALT", "26 U/L", "0–41"])])
    check("a table without units converts", ObservationTables.observations(from: noUnits)?.first?.unit == nil)
    check("the value keeps its units as printed",
          ObservationTables.observations(from: noUnits)?.first?.value == "26 U/L")

    func stays(_ columns: [String], _ cells: [String] = ["a", "b", "c", "d"]) -> Bool {
        ObservationTables.observations(from: ResultTable(columns: columns, rows: [ResultRow(cells: cells)])) == nil
    }
    check("without a reference it stays a table", stays(["Test", "Result", "Unit"]))
    check("an unknown column keeps it a table", stays(["Test", "Result", "Reference", "Comment"]))
    check("spirometry stays a table", stays(["Measure", "Before", "After bronchodilator", "Predicted"]))
    check("two result columns keep it a table", stays(["Test", "Result", "Value", "Reference"]))
    check("text past the last column keeps it a table",
          stays(["Test", "Result", "Reference"], ["a", "b", "c", "stray"]))
    check("an empty, unnamed column does not",
          !stays(["Test", "Result", "Reference", ""], ["a", "b", "c", ""]))
    check("an unnamed column with text in it does", stays(["Test", "Result", "Reference", ""]))

    let coded = [
        LabObservation(name: "Glucose", originalName: "Глюкоза", value: "5.1", unit: "mmol/L",
                       referenceRange: "3.9–6.1", loinc: "2345-7", panel: "Biochemistry"),
        LabObservation(name: "Haemoglobin", value: "141", unit: "g/L", referenceRange: "130–170", panel: "Blood count"),
        LabObservation(name: "Urea", value: "4.0", referenceRange: "2.5–8.3", panel: "Biochemistry"),
    ]
    let tables = ObservationTables.tables(from: coded)
    check("one table per panel, in order of appearance", tables.map(\.title) == ["Biochemistry", "Blood count"])
    check("a panel's table carries its first observation's id", tables.first?.id == coded[0].id)
    check("original name and LOINC get columns when used",
          tables.first?.columns == ["Test", "Result", "Unit", "Reference", "Original name", "LOINC"])
    check("and not when unused", tables.last?.columns == ["Test", "Result", "Unit", "Reference"])
    let back = tables.flatMap { ObservationTables.observations(from: $0) ?? [] }
    check("tables convert back to the same observations",
          back.sorted { $0.id.uuidString < $1.id.uuidString } == coded.sorted { $0.id.uuidString < $1.id.uuidString })

    let unitless = ObservationTables.tables(from: [LabObservation(name: "Colour", value: "Yellow", referenceRange: "Yellow")])
    check("no unit column when nothing has a unit", unitless.first?.columns == ["Test", "Result", "Reference"])
}

// MARK: - Editing tables on the 1.0 screens

private func checkResultTableEditing() {
    section("Format 3: tables on the 1.0 screens")

    var event = MedicalEvent(date: DateValue(Date(), precision: .day), title: "Blood test")
    let lab = ResultTable(
        title: "Blood count",
        columns: ["Test", "Result", "Unit", "Reference"],
        rows: [
            ResultRow(cells: ["Haemoglobin", "141", "g/L", "130–170"]),
            ResultRow(cells: ["Platelets", "90", "×10⁹/L", "150–400"], isAbnormal: true),
        ]
    )
    let free = ResultTable(title: "Spirometry", columns: ["Measure", "Before", "After"], rows: [ResultRow(cells: ["FEV1", "2.9", "3.2"])])

    event.saveResultTable(lab)
    event.saveResultTable(free)
    check("a new lab table is stored as observations", event.observations.count == 2 && event.tables.count == 1)
    check("the screens see both tables, lab first", event.resultTables.map(\.title) == ["Blood count", "Spirometry"])
    check("the record counts its tables", event.tableCount == 2)
    check("observations are searchable", event.searchableText.contains("Platelets"))

    let before = event.observations
    for table in event.resultTables { event.saveResultTable(table) }
    check("saving unchanged tables changes nothing", event.observations == before && event.tables == [free])

    var edited = event.resultTables[0]
    edited.rows[0].cells[1] = "139"
    event.saveResultTable(edited)
    check("an edited value is saved", event.observations.first?.value == "139")
    check("the observation keeps its id", event.observations.first?.id == before.first?.id)

    var noted = event.resultTables[0]
    noted.note = "Fasting sample."
    event.saveResultTable(noted)
    check("a note under a lab table becomes a note of the record",
          event.notes.count == 1 && event.notes.first?.body == "Fasting sample." && event.notes.first?.title == "Blood count")
    check("and the observations stay", event.observations.count == 2)

    var widened = event.resultTables[0]
    widened.addColumn(named: "Comment")
    widened.rows[0].cells[4] = "Haemolysed"
    event.saveResultTable(widened)
    check("a column the observations cannot hold makes it a free table",
          event.observations.isEmpty && event.tables.count == 2 && event.tables.contains { $0.id == widened.id })

    event.saveResultTable(lab)
    let observationIDs = Set(event.observations.map(\.id))
    let panelID = event.resultTables.first { observationIDs.contains($0.id) }?.id
    if let panelID { event.removeResultTable(id: panelID) }
    check("removing a lab table removes its observations", panelID != nil && event.observations.isEmpty)
    event.removeResultTable(id: free.id)
    check("removing a free table removes it", !event.tables.contains { $0.id == free.id })

    var archive = Archive()
    archive.people.append(Person(fullName: "Second Person"))
    archive.upsert(MedicalEvent(date: DateValue(Date()), title: "New"))
    check("a new record is the first person's", archive.events.first?.personID == archive.people[0].id)
    archive.addDocuments([document("new.pdf")])
    check("a new document is the first person's", archive.documents.first?.personIDs == [archive.people[0].id])
    check("the 1.0 screens see the first person", archive.patient.id == archive.people[0].id)
    archive.patient.fullName = "Renamed"
    check("editing the patient edits the first person", archive.people[0].fullName == "Renamed" && archive.people.count == 2)

    var draft = MedicalEvent(date: DateValue(Date()), title: "Read off a scan")
    draft.state = .draft
    draft.source = .assistant("Claude")
    archive.upsert(draft)
    check("drafts are listed apart", archive.drafts.map(\.title) == ["Read off a scan"])
    check("and are not confirmed records", !archive.confirmedEvents.contains { $0.id == draft.id })
}

// MARK: - Reading format 2

/// A made-up library in format 2, with every kind of table the conversion
/// has to tell apart, a first aid kit, and two documents.
private func madeUpLibrary() -> Archive {
    var archive = Archive()
    archive.patient = Person(
        fullName: "Jane Example",
        dateOfBirth: Date(timeIntervalSince1970: 315_532_800),
        bloodType: .oPositive,
        heightCM: 168,
        languages: ["en", "fr"],
        allergies: [Allergy(substance: "Penicillin", severity: .severe, reaction: "Rash")]
    )
    let scan = StoredDocument(originalFilename: "lab.pdf", relativePath: "Originals/2024/lab.pdf",
                              contentHash: "abc", byteSize: 2048, kind: .pdf, pageCount: 2,
                              importedAt: Date(timeIntervalSince1970: 1_700_000_000))
    let photo = StoredDocument(originalFilename: "rash.jpg", relativePath: "Originals/2024/rash.jpg",
                               contentHash: "def", byteSize: 4096, kind: .image, pageCount: 1,
                               importedAt: Date(timeIntervalSince1970: 1_700_000_100), isArchived: true)
    archive.documents = [scan, photo]
    let stamp = Date(timeIntervalSince1970: 1_710_000_000)

    var labs = MedicalEvent(date: DateValue(Date(timeIntervalSince1970: 1_705_000_000)), category: .laboratory,
                            title: "Annual bloods", summary: "Cholesterol slightly high.",
                            attachments: [DocumentReference(documentID: scan.id, pages: PageSelection.parse("2")!)],
                            createdAt: stamp, updatedAt: stamp)
    labs.diagnoses = [Diagnosis(name: "Hypercholesterolaemia", code: "E78.0")]
    labs.tables = [
        ResultTable(title: "Lipids", columns: ["Test", "Result", "Units", "Reference"], rows: [
            ResultRow(cells: ["Cholesterol", "5.9", "mmol/L", "< 5.2"], isAbnormal: true),
            ResultRow(cells: ["", "", "", ""]),
            ResultRow(cells: ["LDL", "3.1", "mmol/L", "< 3.0"], isAbnormal: true),
        ], note: "Units as printed."),
        ResultTable(title: "Liver", columns: ["Test", "Result", "Reference"], rows: [
            ResultRow(cells: ["ALT", "22 U/L", "0–41"]),
        ]),
        ResultTable(title: "Remarks", columns: ["Test", "Result", "Reference", "Comment"], rows: [
            ResultRow(cells: ["Sample", "Haemolysed", "—", "Repeat advised"]),
        ]),
    ]
    labs.notes = [Note(body: "Repeat in a year.", createdAt: stamp, updatedAt: stamp)]

    var lungs = MedicalEvent(date: DateValue(Date(timeIntervalSince1970: 1_600_000_000), precision: .month),
                             category: .diagnostics, title: "Spirometry", createdAt: stamp, updatedAt: stamp)
    lungs.tables = [ResultTable(title: "Spirometry", columns: ["Measure", "Before", "After"], rows: [
        ResultRow(cells: ["FEV1", "2.9 L", "3.2 L"]),
    ])]
    lungs.translations = ["fr": "Spirométrie normale."]

    let shot = MedicalEvent(date: DateValue(Date(timeIntervalSince1970: 1_500_000_000), precision: .year),
                            category: .vaccination, title: "Tetanus",
                            vaccinations: [Vaccination(name: "Td", booster: BoosterSchedule(afterMonths: 120))],
                            createdAt: stamp, updatedAt: stamp)
    archive.events = [labs, lungs, shot]
    archive.firstAidKit = FirstAidKit(
        medicines: [{
            var medicine = Medicine(name: "Paracetamol 500 mg")
            medicine.expiry = DateValue(Date(timeIntervalSince1970: 1_800_000_000), precision: .month)
            medicine.kinds = ["painAndFever"]
            return medicine
        }()],
        hiddenKinds: ["rehydration"]
    )
    _ = archive.resolveTags(named: ["routine"])
    _ = archive.resolveDoctor(named: "Dr. Example")
    _ = archive.resolveFacility(named: "Example Clinic")
    return archive
}

private func checkUpgradeOfMadeUpLibrary() {
    section("Format 3: reading a made-up format 2 library")

    let file = formatTwoFile(from: madeUpLibrary())
    check("the made-up file is format 2", Archive.formatVersion(of: file) == 2 && json(file)["patient"] != nil)
    guard let archive = try? decoder.decode(Archive.self, from: file) else {
        check("the made-up file reads", false)
        return
    }
    checkNothingLost(old: file, new: archive, label: "made-up")

    let labs = archive.events[0]
    check("both lab tables became observations", labs.observations.map(\.panel) == ["Lipids", "Lipids", "Liver"])
    check("the table with an unknown column stayed", labs.tables.map(\.title) == ["Remarks"])
    check("the spirometry table stayed", archive.events[1].tables.map(\.title) == ["Spirometry"])
    check("the table note is a note titled after it",
          labs.notes.contains { $0.title == "Lipids" && $0.body == "Units as printed." })
    check("the diagnosis keeps its ICD-10 code", labs.diagnoses.first?.code == "E78.0")
    check("the record's time of change is kept", labs.updatedAt == Date(timeIntervalSince1970: 1_710_000_000))
    check("translations are kept", archive.events[1].translations["fr"] == "Spirométrie normale.")
    check("hidden first aid kinds are kept", archive.firstAidKit.hiddenKinds == ["rehydration"])
}

private func checkUpgradeOfDemoLibrary() {
    section("Format 3: reading the 1.0 demo library")

    let path = "Fixtures/demo-archive-format-2.json"
    guard let file = FileManager.default.contents(atPath: path) else {
        check("the demo library is in Tests/Fixtures", false)
        return
    }
    check("the demo file is format 2", Archive.formatVersion(of: file) == 2)
    guard let archive = try? decoder.decode(Archive.self, from: file) else {
        check("the demo file reads", false)
        return
    }
    checkNothingLost(old: file, new: archive, label: "demo")
    check("demo: John Appleseed is the first person", archive.patient.fullName == "John Appleseed")
    check("demo: the blood panel became observations",
          archive.events.contains { $0.observations.count == 6 && $0.observations.allSatisfy { $0.panel == "Blood panel" } })
    check("demo: the spirometry table stayed a table",
          archive.events.contains { $0.tables.map(\.title) == ["Spirometry"] })
}

private func checkFormatThreeStaysAsWritten() {
    section("Format 3: a format 3 file is read as written")

    var archive = Archive()
    var event = MedicalEvent(date: DateValue(Date()), title: "Kept as a table")
    event.tables = [ResultTable(columns: ["Test", "Result", "Reference"], rows: [ResultRow(cells: ["A", "1", "0–2"])])]
    event.state = .draft
    event.source = .assistant("Claude Opus 5.5")
    event.originalLanguage = "ru"
    event.transcript = "Текст оригинала."
    event.translations = ["de": "Zusammenfassung."]
    archive.upsert(event)
    archive.people.append(Person(fullName: "Child Example", sex: .female))
    var shared = document("family.pdf")
    shared.personIDs = archive.people.map(\.id)
    archive.addDocuments([shared])

    let data = encodedArchive(archive)
    let read = try? decoder.decode(Archive.self, from: data)
    check("a saved file says its format", Archive.formatVersion(of: data) == Archive.currentFormatVersion)
    check("a lab-looking table someone kept stays a table", read?.events.first?.tables.count == 1)
    check("draft, source, language and transcript round-trip", read?.events.first.map {
        $0.state == .draft && $0.source == .assistant("Claude Opus 5.5")
            && $0.originalLanguage == "ru" && $0.transcript == "Текст оригинала."
    } == true)
    check("the source is written as kind and name",
          String(data: data, encoding: .utf8)?.contains("\"kind\" : \"assistant\"") == true)
    check("two people round-trip", read?.people.map(\.fullName) == ["", "Child Example"] && read?.people[1].sex == .female)
    check("a document can belong to two people", read?.documents.first?.personIDs.count == 2)
    check("the whole archive round-trips", read.map(encodedArchive) == data)

    let empty = try? decoder.decode(Archive.self, from: Data(#"{"formatVersion": 3, "people": []}"#.utf8))
    check("an archive is never without a person", empty?.people.count == 1)
}

// MARK: - On disk

private func checkUpgradeOnDisk() async {
    section("Format 3: the file before conversion is kept")

    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appending(path: "medical-format3-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? fileManager.removeItem(at: root) }
    try? fileManager.createDirectory(at: root, withIntermediateDirectories: true)

    let original = formatTwoFile(from: madeUpLibrary())
    let archiveURL = root.appending(path: ArchiveLocation.archiveFilename)
    try? original.write(to: archiveURL)

    func kept() -> [URL] {
        let snapshots = root.appending(path: ArchiveLocation.snapshotsFolder, directoryHint: .isDirectory)
        return ((try? fileManager.contentsOfDirectory(at: snapshots, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("format-2-before-upgrade-") }
    }

    let persistence = FileArchivePersistence(root: root)
    let loaded = try? await persistence.load()
    check("a format 2 library opens", loaded?.events.count == 3)
    check("a copy of the file is kept before converting", kept().count == 1)
    check("the copy is the file byte for byte", kept().first.flatMap { try? Data(contentsOf: $0) } == original)
    check("reading alone does not rewrite the file", (try? Data(contentsOf: archiveURL)) == original)

    _ = try? await persistence.load()
    check("opening it again keeps one copy, not two", kept().count == 1)

    // More rolling snapshots than the limit, all older than the copy's stamp.
    let snapshots = root.appending(path: ArchiveLocation.snapshotsFolder, directoryHint: .isDirectory)
    for index in 0..<(ArchiveLocation.snapshotLimit + 5) {
        try? Data("{}".utf8).write(to: snapshots.appending(path: String(format: "archive-2000-01-01-%06d.json", index)))
    }
    if let loaded { try? await persistence.save(loaded) }
    let written = (try? Data(contentsOf: archiveURL)) ?? Data()
    check("saving writes the current format", Archive.formatVersion(of: written) == Archive.currentFormatVersion)
    check("the copy outlives the pruning of snapshots", kept().count == 1)
    let rolling = ((try? fileManager.contentsOfDirectory(at: snapshots, includingPropertiesForKeys: nil)) ?? [])
        .filter { $0.lastPathComponent.hasPrefix("archive-") }
    check("rolling snapshots are still pruned", rolling.count == ArchiveLocation.snapshotLimit)

    let reopened = try? await persistence.load()
    check("the format 3 file reads back the same", reopened == loaded)
    check("a format 3 file needs no copy", kept().count == 1)
}

// MARK: - A copy of a real library

/// With `MEDICAL_VERIFY_LIBRARY` naming a copy under `build/libraries/`, opens
/// it and saves it exactly as the app would, converting it to format 3, and
/// prints counts — never contents. Compare the result with the original using
/// `Scripts/compare-formats.py`.
private func upgradeLibraryForVerificationIfAsked() async {
    guard let path = ProcessInfo.processInfo.environment["MEDICAL_VERIFY_LIBRARY"]?.nilIfEmpty else { return }
    section("Format 3: converting \(URL(fileURLWithPath: path).lastPathComponent)")

    let root = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
    guard root.path(percentEncoded: false).contains("/build/libraries/") else {
        check("only a copy under build/libraries/ is converted", false)
        return
    }
    guard let before = FileManager.default.contents(atPath: root.appending(path: ArchiveLocation.archiveFilename).path(percentEncoded: false)),
          Archive.formatVersion(of: before) == 2
    else {
        check("the copy is a format 2 library", false)
        return
    }

    let persistence = FileArchivePersistence(root: root)
    guard let archive = try? await persistence.load() else {
        check("the copy opens", false)
        return
    }
    checkNothingLost(old: before, new: archive, label: "copy")
    let tables = archive.events.reduce(0) { $0 + $1.tables.count }
    let observations = archive.events.reduce(0) { $0 + $1.observations.count }
    print("        \(archive.events.count) records, \(archive.documents.count) documents, \(observations) observations, \(tables) tables left")

    do {
        try await persistence.save(archive)
        check("the copy is saved in format 3", true)
    } catch {
        check("the copy is saved in format 3", false)
    }
}
