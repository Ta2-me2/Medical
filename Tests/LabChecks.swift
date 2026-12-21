import Foundation

// ROADMAP stage 10, DECISIONS п. 16: one name per lab test, format 4, the
// tests over time, merging, pasting into the grid, masking numbers.
// Made-up data only.

private func labDay(_ year: Int, _ month: Int, _ dayOfMonth: Int) -> DateValue {
    let date = Calendar(identifier: .gregorian).date(from: DateComponents(year: year, month: month, day: dayOfMonth, hour: 12))!
    return DateValue(date, precision: .day)
}

func checkLabs() async {
    checkLabNames()
    checkFormatFour()
    await checkFormatFourOnDisk()
    checkLabHistory()
    checkLabPaste()
    checkLabAssistantRules()
    checkNumberMask()
}

// MARK: - Names and units

private func checkLabNames() {
    section("Lab tests: names and units")

    check("superscript exponent", LabNames.normalizedUnit("10⁹/L") == "10^9/L")
    check("starred exponent", LabNames.normalizedUnit("10*12/L") == "10^12/L")
    check("caret exponent stays", LabNames.normalizedUnit("10^9/L") == "10^9/L")
    check("Greek mu becomes the micro sign", LabNames.normalizedUnit("\u{03BC}mol/L") == "\u{00B5}mol/L")
    check("a squared metre is not an exponent", LabNames.normalizedUnit("mL/min/1.73 m²") == "mL/min/1.73 m²")

    check("unit after a comma comes out", LabNames.splitUnit(fromName: "Hemoglobin (HGB), g/L")! == ("Hemoglobin (HGB)", "g/L"))
    check("a percent is a unit", LabNames.splitUnit(fromName: "Basophils, %")! == ("Basophils", "%"))
    check("only the last comma", LabNames.splitUnit(fromName: "ESR, Westergren method, mm/h")! == ("ESR, Westergren method", "mm/h"))
    check("a plain unit word", LabNames.splitUnit(fromName: "Mean corpuscular volume (MCV), fL")! == ("Mean corpuscular volume (MCV)", "fL"))
    check("a word is not a unit", LabNames.splitUnit(fromName: "Glucose, urine") == nil)
    check("a method is not a unit", LabNames.splitUnit(fromName: "Bacteria, microscopy") == nil)
    check("two words are not a unit", LabNames.splitUnit(fromName: "Urine protein, test strip") == nil)

    let typed = LabNames.tidied(LabObservation(name: " Platelets (PLT), 10⁹/L ", value: "250"))
    check("tidied: name without unit", typed.name == "Platelets (PLT)")
    check("tidied: unit taken and spelt one way", typed.unit == "10^9/L")
    let kept = LabNames.tidied(LabObservation(name: "Total calcium, mmol/L", value: "2.4", unit: "mmol/L"))
    check("a name with a unit field already set is left alone", kept.name == "Total calcium, mmol/L")
    check("a vital sign takes its one name", LabNames.tidied(LabObservation(name: "Pulse", value: "72")).name == "Heart rate")
    check("brackets do not hide a vital sign", VitalSign.of(name: "Body mass index (BMI)")?.name == "Body mass index")
    check("an echo measurement is not a vital sign", VitalSign.of(name: "Left atrium (LA)") == nil)

    check("abbreviation in brackets", LabNames.abbreviationKey("Alanine aminotransferase (ALT) activity") == "alt")
    check("the name is the abbreviation", LabNames.abbreviationKey("ALT") == "alt")
    check("abbreviation before a comma", LabNames.abbreviationKey("TSH, sensitive") == "tsh")
    check("a qualifier after the brackets counts",
          LabNames.abbreviationKey("Nucleated red cells (NRBC), absolute") != LabNames.abbreviationKey("Nucleated red cells (NRBC), relative"))
    check("a method in brackets is not an abbreviation", LabNames.abbreviationKey("ESR (Westergren)") == nil)
    check("Free T4 is an abbreviation", LabNames.isAbbreviation("Free T4"))
    check("ceremony words dropped", LabNames.plainKey("Total cholesterol concentration") == LabNames.plainKey("Cholesterol"))
    check("but not the specimen", LabNames.plainKey("Urine creatinine") != LabNames.plainKey("Creatinine"))
    check("blood is not ceremony", LabNames.plainKey("Total red blood cells") == "red blood cells")
}

// MARK: - Format 3 → 4

private func formatThreeLibrary() -> (archive: Archive, labID: UUID, visitID: UUID, keptID: UUID, stamp: Date) {
    var archive = Archive()
    let stamp = Date(timeIntervalSince1970: 1_600_000_000)
    let lab = MedicalEvent(
        date: labDay(2021, 3, 4), category: .laboratory, title: "Blood count",
        observations: [
            LabObservation(name: "Hemoglobin (HGB), g/L", value: "141", referenceRange: "130-160"),
            LabObservation(name: "White blood cells (WBC)", value: "5.1", unit: "10⁹/L", referenceRange: "4.0-9.0"),
        ],
        createdAt: stamp, updatedAt: stamp
    )
    let visit = MedicalEvent(
        date: labDay(2022, 6, 1), category: .consultation, title: "Cardiology consultation",
        tables: [ResultTable(
            title: "Examination", columns: ["Measurement", "Value", "Unit"],
            rows: [
                ResultRow(cells: ["Blood pressure", "128/82", "mmHg"]),
                ResultRow(cells: ["Pulse", "70", "bpm"]),
                ResultRow(cells: ["Left atrium (LA)", "36", "mm"]),
            ],
            note: "Seated."
        ), ResultTable(
            title: "Vitals", columns: ["Measurement", "Value"],
            rows: [ResultRow(cells: ["Weight", "74"])],
            note: "Morning."
        )],
        createdAt: stamp, updatedAt: stamp
    )
    let kept = MedicalEvent(
        date: labDay(2022, 7, 1), category: .consultation, title: "Check-up",
        tables: [ResultTable(
            title: "Examination", columns: ["Measurement", "Value", "Comment"],
            rows: [ResultRow(cells: ["Pulse", "66", "after a walk"])]
        )],
        createdAt: stamp, updatedAt: stamp
    )
    archive.events = [lab, visit, kept]
    archive.giveUnownedToPrimaryPerson()
    return (archive, lab.id, visit.id, kept.id, stamp)
}

/// The archive as a format 3 file.
private func formatThreeFile(_ archive: Archive) -> Data {
    let data = (try? encoder.encode(archive)) ?? Data()
    var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    object["formatVersion"] = 3
    return (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])) ?? Data()
}

private func checkFormatFour() {
    section("Format 4: one name per lab test")

    let made = formatThreeLibrary()
    let data = formatThreeFile(made.archive)
    check("the file is format 3", Archive.formatVersion(of: data) == 3)
    guard let read = try? decoder.decode(Archive.self, from: data) else { check("format 3 reads", false); return }
    check("it reads as format 4", read.formatVersion == 4)

    let lab = read.event(id: made.labID)
    check("the unit left the name", lab?.observations.first?.name == "Hemoglobin (HGB)" && lab?.observations.first?.unit == "g/L")
    check("one spelling of the unit", lab?.observations.last?.unit == "10^9/L")
    check("values and ranges untouched", lab?.observations.map(\.value) == ["141", "5.1"]
          && lab?.observations.first?.referenceRange == "130-160")
    check("ids kept", lab?.observations.map(\.id) == made.archive.event(id: made.labID)?.observations.map(\.id))

    let visit = read.event(id: made.visitID)
    let vitals = visit?.observations.filter { $0.panel == VitalSign.panel } ?? []
    check("vital signs became observations", vitals.map(\.name) == ["Blood pressure", "Heart rate", "Weight"])
    check("with their units", vitals.map { $0.unit ?? "" } == ["mmHg", "bpm", ""])
    check("the echo row stayed in its table", visit?.tables.count == 1 && visit?.tables.first?.rows.map { $0.cells[0] } == ["Left atrium (LA)"])
    check("the emptied table went, its note kept", visit?.notes.map(\.body) == ["Morning."] && visit?.tables.first?.note == "Seated.")
    let before = made.archive.events.reduce(0) { $0 + $1.observations.count + $1.tables.reduce(0) { $0 + $1.rows.count } }
    let after = read.events.reduce(0) { $0 + $1.observations.count + $1.tables.reduce(0) { $0 + $1.rows.count } }
    check("no row lost: results plus table rows", before == after)

    let kept = read.event(id: made.keptID)
    check("a table with a column nobody reads stays whole", kept?.tables.first?.rows.count == 1 && kept?.observations.isEmpty == true)
    check("records keep their updatedAt", read.events.allSatisfy { $0.updatedAt == made.stamp })

    // Reading the written file again changes nothing.
    let again = try? decoder.decode(Archive.self, from: (try? encoder.encode(read)) ?? Data())
    check("the upgrade happens once", again?.events == read.events)
}

private func checkFormatFourOnDisk() async {
    section("Format 4: the library on disk")

    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appending(path: "medical-format4-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? fileManager.removeItem(at: root) }
    try? fileManager.createDirectory(at: root, withIntermediateDirectories: true)
    let original = formatThreeFile(formatThreeLibrary().archive)
    let archiveURL = root.appending(path: ArchiveLocation.archiveFilename)
    try? original.write(to: archiveURL)

    let persistence = FileArchivePersistence(root: root)
    let loaded = try? await persistence.load()
    let snapshots = root.appending(path: ArchiveLocation.snapshotsFolder, directoryHint: .isDirectory)
    let copies = ((try? fileManager.contentsOfDirectory(at: snapshots, includingPropertiesForKeys: nil)) ?? [])
        .filter { $0.lastPathComponent.hasPrefix("format-3-before-upgrade-") }
    check("a format 3 library opens", loaded?.events.count == 3)
    check("a copy of the format 3 file is kept", copies.count == 1)
    check("byte for byte", copies.first.flatMap { try? Data(contentsOf: $0) } == original)
    check("reading alone does not rewrite the file", (try? Data(contentsOf: archiveURL)) == original)
}

// MARK: - Tests over time, renaming, duplicates

private func checkLabHistory() {
    section("Lab tests over time")

    var archive = Archive()
    let clinic = Facility(name: "Harbor Point Laboratory", kind: .laboratory)
    archive.facilities = [clinic]
    let old = MedicalEvent(date: labDay(2019, 1, 10), category: .laboratory, title: "Liver panel", facilityID: clinic.id,
                           observations: [LabObservation(name: "ALT", value: "22", unit: "U/L", referenceRange: "<40"),
                                          LabObservation(name: "Cholesterol", value: "4.9", unit: "mmol/L", referenceRange: "<5.2")])
    let middle = MedicalEvent(date: labDay(2021, 5, 2), category: .laboratory, title: "Biochemistry",
                              observations: [LabObservation(name: "Alanine aminotransferase (ALT) activity", value: "45", unit: "U/L", referenceRange: "0-40", isAbnormal: true),
                                             LabObservation(name: "Total cholesterol concentration", value: "5.6", unit: "mmol/L", isAbnormal: true),
                                             LabObservation(name: "Nucleated red blood cells (NRBC), absolute", value: "0", unit: "10^9/L"),
                                             LabObservation(name: "ESR (Westergren)", value: "8", unit: "mm/h")])
    let recent = MedicalEvent(date: labDay(2023, 9, 9), category: .laboratory, title: "Biochemistry",
                              observations: [LabObservation(name: "alanine aminotransferase (ALT) activity", value: "31", unit: "U/L", referenceRange: "0-40"),
                                             LabObservation(name: "Nucleated red blood cells (NRBC), relative", value: "0", unit: "%"),
                                             LabObservation(name: "ESR, Panchenkov method", value: "6", unit: "mm/h")])
    let draft = MedicalEvent(state: .draft, source: .assistant("Claude Code"), date: labDay(2024, 2, 2), category: .laboratory,
                             title: "Lipids", observations: [LabObservation(name: "Cholesterol", value: "6.1", unit: "mmol/L", isAbnormal: true)])
    archive.events = [recent, old, draft, middle]
    archive.giveUnownedToPrimaryPerson()

    let tests = archive.labTests
    let alt = tests.first { $0.name.lowercased().hasPrefix("alanine") }
    check("one test per name, case ignored", alt?.results.count == 2)
    check("oldest first", alt?.results.map(\.observation.value) == ["45", "31"])
    check("named as in the newest result", alt?.name == "alanine aminotransferase (ALT) activity")
    check("a result knows its clinic", tests.first { $0.name == "ALT" }?.latest?.clinic == "Harbor Point Laboratory")
    check("drafts are in the history, marked", tests.first { $0.name == "Cholesterol" }?.latest?.isDraft == true)
    check("tests A–Z", tests.map(\.name) == tests.map(\.name).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })

    let duplicates = archive.labDuplicates()
    check("ALT is offered to join the longer name",
          duplicates.contains { $0.name == "ALT" && $0.sameAs == "alanine aminotransferase (ALT) activity" })
    check("cholesterol by its plain name", duplicates.contains { Set([$0.name, $0.sameAs]) == ["Cholesterol", "Total cholesterol concentration"] })
    check("absolute and relative are not offered", !duplicates.contains { $0.name.contains("NRBC") })
    check("two methods of ESR are not offered", !duplicates.contains { $0.name.contains("ESR") })
    let dismissed = Set(duplicates.filter { $0.name == "ALT" }.map(\.id))
    check("a dismissed suggestion stays dismissed", !archive.labDuplicates(dismissed: dismissed).contains { $0.name == "ALT" })

    let stamp = Date(timeIntervalSince1970: 1_700_000_000)
    var renamed = archive
    let previous = renamed.renameLabTest("ALT", to: "Alanine aminotransferase (ALT) activity", now: stamp)
    check("renaming onto a name in use merges", renamed.labTests.first { $0.name.hasPrefix("Alanine") }?.results.count == 3)
    check("the confirmed record changed, and says when", renamed.event(id: old.id)?.updatedAt == stamp)
    check("records without the test are untouched", renamed.event(id: draft.id) == archive.event(id: draft.id))
    check("what changed is remembered: ALT and the other spelling", previous.count == 2)
    check("names of other spellings join too",
          renamed.events.flatMap(\.observations).filter { $0.name.lowercased().contains("alanine") }.allSatisfy { $0.name == "Alanine aminotransferase (ALT) activity" })
    renamed.restoreLabNames(previous)
    check("undo gives every result its name back",
          renamed.events.map { $0.observations.map(\.name) } == archive.events.map { $0.observations.map(\.name) })
    check("renaming to nothing does nothing", renamed.renameLabTest("ALT", to: "  ").isEmpty)
    check("result count by name", archive.labResultCount(named: "alanine aminotransferase (alt) ACTIVITY") == 2)

    let outside = archive.latestOutOfRange
    check("outside range: latest value only, drafts left out", outside.map(\.name) == ["Total cholesterol concentration"])

    check("numbers: comma decimal", LabValue.number("5,4") == 5.4)
    check("numbers: not a comparison", LabValue.number("<0.1") == nil && LabValue.number("negative") == nil)
    check("pressure as a pair", LabValue.pair("128/82")! == (128, 82))
    check("range with a dash", LabValue.range("3.5 – 5.0")! == (3.5, 5.0))
    check("range with an upper bound", LabValue.range("< 5.2")! == (nil, 5.2))
    check("range with a lower bound", LabValue.range(">1,0")! == (1.0, nil))
    check("range that is text", LabValue.range("negative") == nil)
}

// MARK: - Pasting into the grid

private func checkLabPaste() {
    section("Results grid: pasting a block")

    var record = MedicalEvent(date: labDay(2024, 1, 1), category: .laboratory, title: "Blood count",
                              observations: [LabObservation(name: "Hemoglobin", value: "", panel: "Complete blood count"),
                                             LabObservation(name: "Glucose", value: "5.0", unit: "mmol/L", panel: "Biochemistry")])
    let block = PastedLabResults.rows("Test\tResult\tUnits\tReference range\nHemoglobin\t141\tg/L\t130-160\nPlatelets (PLT), 10⁹/L\t250\t\t150-400\n\n")
    check("rows split on tabs, blank lines dropped", block.count == 3 && block[1] == ["Hemoglobin", "141", "g/L", "130-160"])
    record.pasteLabCells(block, panel: "Complete blood count", row: 0, column: 0)
    let blood = record.observations.filter { $0.panel == "Complete blood count" }
    check("the first row is overwritten in place", blood.first?.value == "141" && blood.first?.id == record.observations.first?.id)
    check("the next row is added to the panel", blood.count == 2 && blood.last?.name == "Platelets (PLT)" && blood.last?.unit == "10^9/L")
    check("the panel stays together", record.observations.map(\.panel) == ["Complete blood count", "Complete blood count", "Biochemistry"])

    // Values only, pasted into the result column of the second row onward.
    record.pasteLabCells([["255", "10^9/L"]], panel: "Complete blood count", row: 1, column: 1)
    check("a column block lands from its column", record.observations[1].value == "255" && record.observations[1].name == "Platelets (PLT)")
    check("the next cell takes the unit", record.observations[1].unit == "10^9/L")
    record.pasteLabCells([["Ferritin", "40", "ng/mL", "15-150"]], panel: "Biochemistry", row: nil, column: 0)
    check("no row: appended to its panel", record.observations.last?.name == "Ferritin" && record.observations.last?.panel == "Biochemistry")
    check("two spaces separate cells too", PastedLabResults.rows("Iron  18  µmol/L")[0] == ["Iron", "18", "µmol/L"])

    var table = ResultTable(title: "Spirometry", columns: ["Measure", "Value"], rows: [ResultRow(cells: ["FEV1", "3.1"])])
    table.paste([["FVC", "4.0", "L"], ["FEV1/FVC", "78", "%"]], row: 1, column: 0)
    check("a free table grows rows and columns", table.rows.count == 3 && table.columns.count == 3 && table.rows[2].cells == ["FEV1/FVC", "78", "%"])
    table.paste([["3.2"]], row: 0, column: 1)
    check("a free table overwrites a cell", table.rows[0].cells == ["FEV1", "3.2", ""])
}

// MARK: - The same rules for an assistant

private func checkLabAssistantRules() {
    section("Lab results from an assistant (Archive.apply)")

    var archive = Archive()
    let source = RecordSource.assistant("Claude Code")
    let id = UUID()
    let refused: String? = {
        do {
            try archive.apply(AssistantChange(source: source, kind: .createDraft, recordID: id, fields: DraftFields(
                date: labDay(2024, 4, 4), category: .consultation, title: "Check-up",
                observations: [LabObservation(name: "Mean corpuscular volume (MCV), fL", value: "88")]
            )))
            try archive.apply(AssistantChange(source: source, kind: .addTable, recordID: id, table: ResultTable(
                title: "Examination", columns: ["Measurement", "Value", "Unit"],
                rows: [ResultRow(cells: ["Pulse", "64", "bpm"]), ResultRow(cells: ["Ejection fraction", "62", "%"])]
            )))
            return nil
        } catch let refusal as AssistantChangeRefusal {
            return refusal.reason
        } catch {
            return "\(error)"
        }
    }()
    check("the changes are accepted", refused == nil)
    let record = archive.event(id: id)
    check("the unit is taken out of the name", record?.observations.first?.name == "Mean corpuscular volume (MCV)"
          && record?.observations.first?.unit == "fL")
    check("a vital sign from a table is an observation", record?.observations.contains { $0.name == "Heart rate" && $0.panel == VitalSign.panel } == true)
    check("the rest stays a table", record?.tables.first?.rows.count == 1)
}

// MARK: - Masking numbers in the text layer

private func checkNumberMask() {
    section("Server: document numbers hidden in the text layer")

    let hidden = NumberMask.placeholder
    check("an insurance number after №", NumberMask.masked("Policy № 1234567890123456 from 01.02.2020") == "Policy № \(hidden) from 01.02.2020")
    check("a SNILS shape", NumberMask.masked("SNILS 123-456-789 01") == "SNILS \(hidden)")
    check("a passport shape", NumberMask.masked("Passport 45 12 345678 issued") == "Passport \(hidden) issued")
    check("a phone number", NumberMask.masked("Tel +1 (555) 123-45-67") == "Tel \(hidden)")
    check("a card id after a word", NumberMask.masked("Card No. 77-123/45") == "Card No. \(hidden)")
    check("a long dotted register number", NumberMask.masked("Reg 123.45.67.89.123456789 ok") == "Reg \(hidden) ok")
    check("a postal code at the head of an address", NumberMask.masked("Address: 123456, Springfield") == "Address: \(hidden), Springfield")
    for kept in ["Hemoglobin 135 g/L 120-160", "NEUT# 3.2 10^9/L", "Taken 12.03.2019 10:22:05", "Glucose 5.4 3.9 - 6.1", "PLT 250000 /µL"] {
        check("left as it is: \(kept)", NumberMask.masked(kept) == kept)
    }
}
