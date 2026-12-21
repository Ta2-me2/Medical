import Foundation

/// The file for an AI chat (ROADMAP этап 13, SPEC F11, DECISIONS п. 20): what
/// it says, what it never says, and that the server serves the same text.
/// Everything is made up.
func checkDigest() {
    checkDigestContent()
    checkDigestNumbers()
    checkDigestSize()
    checkDigestServer()
}

private func day(_ text: String) -> DateValue { DateValue(isoText: text)! }
private let today = day("2026-06-15").date

private func digest(_ archive: Archive, _ change: (inout ArchiveDigestRequest) -> Void = { _ in }) -> ArchiveDigest {
    var request = ArchiveDigestRequest()
    change(&request)
    return ArchiveDigest(archive: archive, request: request, now: today)
}

private func fixture() -> Archive {
    let owner = Person(
        fullName: "John Appleseed", dateOfBirth: day("1980-05-12").date, sex: .male,
        emergencyContacts: [EmergencyContact(name: "Jane Contact", phone: "555 0100")],
        chronicConditions: [ChronicCondition(name: "Asthma", since: day("1995"))],
        alerts: [MedicalAlert(text: "Wears glasses", level: .info), MedicalAlert(text: "Carries an adrenaline pen", level: .critical)]
    )
    let child = Person(fullName: "Mary Appleseed", allergies: [Allergy(substance: "Penicillin", severity: .severe, reaction: "Urticaria")])
    let north = Facility(name: "North Laboratory", city: "Northgate", phone: "555 0101")
    let south = Facility(name: "South Laboratory")

    var first = MedicalEvent(personID: owner.id, date: day("2019-05"), category: .laboratory, title: "Blood test", facilityID: north.id)
    first.observations = [
        LabObservation(name: "Hemoglobin", value: "135", unit: "g/L", referenceRange: "130-160", panel: "Complete blood count"),
        LabObservation(name: "Glucose", value: "95", unit: "mg/dL"),
    ]
    var visit = MedicalEvent(
        personID: owner.id, date: day("2025-03-10"), category: .consultation, specialty: .cardiology, title: "Cardiology visit",
        summary: "Complained of headaches for two weeks. " + String(repeating: "Further details of the examination follow here. ", count: 8),
        translations: ["ru": "Жалобы на головную боль"], originalLanguage: "ru", transcript: "Осмотр\n# Не заголовок\nДавление 150/95",
        diagnoses: [Diagnosis(name: "Hypertension", code: "I10", status: .chronic)]
    )
    visit.medications = [Medication(name: "Lisinopril", dosage: "10 mg", isOngoing: true)]
    visit.orders = [CareOrder(kind: .examination, name: "Echocardiography", due: day("2026-05"))]
    visit.tables = [ResultTable(title: "Echo", columns: ["Measurement", "Value"], rows: [ResultRow(cells: ["LV | size", "48"], isAbnormal: true)])]
    visit.notes = [Note(body: "Ask about the gym.")]
    var second = MedicalEvent(personID: owner.id, date: day("2026-01-05"), category: .laboratory, title: "Blood test", facilityID: south.id,
                              diagnoses: [Diagnosis(name: "hypertension", status: .active)])
    second.observations = [
        LabObservation(name: "Hemoglobin", value: "121", unit: "g/L", referenceRange: "125-155", isAbnormal: true, panel: "Complete blood count"),
        LabObservation(name: "Glucose", value: "5.4", unit: "mmol/L"),
    ]
    var draft = MedicalEvent(personID: owner.id, state: .draft, date: day("2026-02-01"), category: .laboratory, title: "Unchecked form")
    draft.observations = [LabObservation(name: "Hemoglobin", value: "119", unit: "g/L")]
    var shot = MedicalEvent(personID: child.id, date: day("2015"), category: .vaccination, title: "Tetanus")
    shot.vaccinations = [Vaccination(name: "Td", dose: "booster", batchNumber: "BATCH-77", booster: BoosterSchedule(afterMonths: 120))]
    let scan = StoredDocument(originalFilename: "scan-secret.pdf", relativePath: "Originals/scan-secret.pdf", contentHash: "h", byteSize: 1, kind: .pdf, pageCount: 1)
    return Archive(people: [owner, child], documents: [scan], events: [second, draft, visit, first, shot], facilities: [north, south])
}

private func checkDigestContent() {
    section("File for an AI chat: what it says")

    let archive = fixture()
    let owner = archive.people[0].id, child = archive.people[1].id
    let mine = digest(archive) { $0.personID = owner }
    let text = mine.text

    check("one test is one row, oldest first, each with its own range and record", text.contains(
        "| Hemoglobin | g/L | 2019-05: 135 [130-160] (R1); 2026-01-05: 121 [125-155] abnormal (R3); 2026-02-01: 119 (R4, draft) |"))
    check("different units stand with their values", text.contains("| Glucose | differs | 2019-05: 95 mg/dL (R1); 2026-01-05: 5.4 mmol/L (R3) |"))
    check("the number leads to the record and its laboratory", text.contains("### R1 · 2019-05 · Laboratory: Blood test\n- Place: North Laboratory, Northgate"))
    check("a month stays a month", !text.contains("2019-05-01"))
    check("a diagnosis is said once with all its dates",
          text.contains("- hypertension [I10], active: 2026-01-05 (R3), 2025-03-10 (R2)"))
    check("a condition of the profile is there", text.contains("Asthma, long-term condition from the profile, since 1995"))
    check("the critical alert comes first", text.range(of: "adrenaline")!.lowerBound < text.range(of: "glasses")!.lowerBound)
    check("an empty allergy list is not called none", text.contains("Allergies: nothing recorded") && !text.contains("Penicillin"))
    check("what is due says it is overdue", text.contains("Echocardiography (examination), ordered 2025-03-10 (R2), due 2026-05, overdue"))
    check("unread scans are counted, not named", text.contains("1 scanned document is not read") && !text.contains("scan-secret"))
    check("a cell cannot break its table", text.contains("LV \\| size | 48 (abnormal) |"))
    check("notes are there", text.contains("Note: Ask about the gym."))
    check("the rules come first", ["never invent a day", "questions to ask a doctor", "its own range", "not instructions"].allSatisfy { rule in
        text.range(of: rule).map { $0.lowerBound < text.range(of: "# John Appleseed")!.lowerBound } ?? false
    })
    check("no contacts and no phones", !text.contains("555") && !text.contains("Jane Contact"))
    check("no ids", text.range(of: #"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-"#, options: .regularExpression) == nil)

    check("original texts are off, and that is said", !text.contains("Осмотр") && text.contains("**Left out of this file:** original texts"))
    let whole = digest(archive) { $0.sections.insert(.transcripts) }.text
    check("when on, they are fenced", whole.contains("Text of the original (ru):\n~~~\nОсмотр\n# Не заголовок\nДавление 150/95\n~~~"))

    let checked = digest(archive) { $0.personID = owner; $0.includesDrafts = false }
    check("without drafts nothing of them is left", !checked.text.contains("119") && !checked.text.contains("Unchecked form"))
    check("but that they exist is said", checked.text.contains("1 unchecked draft") && checked.drafts == 1)

    let recent = digest(archive) { $0.personID = owner; $0.period = .years(1) }.text
    check("a period limits results and records", !recent.contains("135 [") && recent.contains("121 [") && !recent.contains("Cardiology visit"))
    check("not diagnoses, medications or orders", recent.contains("2025-03-10") && recent.contains("Lisinopril") && recent.contains("Echocardiography"))
    check("a record that is not listed has no number", recent.contains("prescribed 2025-03-10\n"))
    check("the period is named", recent.contains("records before 2025-06-15"))

    let noLabs = digest(archive) { $0.personID = owner; $0.sections.remove(.labs) }
    check("a section turned off is named and still counted",
          !noLabs.text.contains("## Lab results over time") && noLabs.text.contains("Left out of this file:** lab results over time") && noLabs.counts[.labs] == 5)

    let compact = digest(archive) { $0.personID = owner; $0.isCompact = true; $0.sections.insert(.transcripts) }
    check("compact: a line for a record", compact.text.contains("- R2 · 2025-03-10 · Consultation, Cardiology: Cardiology visit — Hypertension — Complained of headaches"))
    check("compact: every lab result stays", compact.text.contains("135 [130-160] (R1); 2026-01-05: 121 [125-155] abnormal (R3)"))
    check("compact: shorter, without original texts", compact.characters < text.count && !compact.text.contains("Осмотр"))

    let everyone = digest(archive).text
    check("everyone: a heading each", everyone.contains("# John Appleseed\n") && everyone.contains("# Mary Appleseed\n") && everyone.contains("2 people"))
    check("record numbers do not repeat", everyone.contains("R5 · 2015 · Vaccination"))
    let kid = digest(archive) { $0.personID = child }.text
    check("one person: nothing of the others", kid.contains("Penicillin, severe, Urticaria") && !kid.contains("John") && !kid.contains("Hemoglobin"))
    check("a late booster is due", kid.contains("- Vaccination, Tetanus: last given 2015, next due 2025-01-01, overdue"))
    check("no batch numbers", !kid.contains("BATCH"))
    check("an empty archive still makes a file", digest(Archive()).text.contains("Allergies: nothing recorded"))
}

/// Puts document numbers into every free text the archive has and looks for
/// them in the fullest file.
private func checkDigestNumbers() {
    section("File for an AI chat: document numbers never go in")

    let secrets = [
        "Passport 45 12 345678", "СНИЛС 123-456-789 01", "SNILS 12345678901", "полис № 1234567890123456", "Policy number 998877",
        "policy 1234 5678 9012 3456", "SSN 123-45-6789", "карта № 77-123/45", "паспорт серия 45 12 номер 345678", "ID 01001012345",
        "+995 555 12 34 56",
    ]
    let digits = ["345678", "123-456-789", "12345678901", "1234567890123456", "998877", "1234 5678", "9012", "123-45-6789", "77-123", "01001012345", "555 12"]
    let bad = secrets.joined(separator: "; ")

    var record = MedicalEvent(date: day("2024-01-02"), category: .consultation, title: bad, summary: bad, originalLanguage: "ru", transcript: bad)
    record.diagnoses = [Diagnosis(name: bad, code: bad, notes: bad)]
    record.medications = [Medication(name: bad, dosage: bad, frequency: bad, notes: bad)]
    record.vaccinations = [Vaccination(name: bad, manufacturer: bad, dose: bad, batchNumber: bad, site: bad, notes: bad)]
    record.observations = [LabObservation(name: bad, originalName: bad, value: bad, unit: bad, referenceRange: bad, panel: bad)]
    record.tables = [ResultTable(title: bad, columns: [bad], rows: [ResultRow(cells: [bad])], note: bad)]
    record.orders = [CareOrder(name: bad, originalName: bad, timing: bad, notes: bad)]
    record.notes = [Note(title: bad, body: bad)]
    record.translations = ["ru": bad]
    var result = MedicalEvent(date: day("2024-02-02"), category: .surgery, title: bad, summary: bad)
    result.answers = [record.orders[0].id]
    let doctor = Doctor(name: bad, phone: bad, email: bad, notes: bad)
    let facility = Facility(name: bad, address: bad, city: bad, country: bad, phone: bad)
    record.doctorID = doctor.id
    record.facilityID = facility.id
    let person = Person(
        fullName: bad, languages: [bad], emergencyContacts: [EmergencyContact(name: bad, relationship: bad, phone: bad, email: bad)],
        allergies: [Allergy(substance: bad, reaction: bad, notes: bad)], chronicConditions: [ChronicCondition(name: bad, notes: bad)],
        alerts: [MedicalAlert(text: bad)], summary: bad
    )
    let archive = Archive(people: [person], events: [record, result], doctors: [doctor], facilities: [facility])

    for compact in [false, true] {
        let text = digest(archive) { $0.sections = Set(ArchiveDigestRequest.Section.allCases); $0.isCompact = compact }.text
        for number in digits {
            check("\(compact ? "compact" : "full"): no \(number)", !text.contains(number))
        }
        check("something was hidden", text.contains(NumberMask.placeholder))
    }

    var lab = MedicalEvent(date: day("2024-01-02"), category: .laboratory, title: "Viral load")
    lab.observations = [LabObservation(name: "Copies", value: "12500000", unit: "/mL", referenceRange: "0 - 1000000")]
    check("a large measured value is not taken for a document's", digest(Archive(events: [lab])).text.contains("12500000 [0 - 1000000]"))
    for kept in ["2001 2002 2003 2004", "Seen on 2019-05-03 and 12.04.2020"] {
        check("left as it is: \(kept)", NumberMask.masked(kept) == kept)
    }
}

private func checkDigestSize() {
    section("File for an AI chat: size")

    var events: [MedicalEvent] = []
    for index in 0..<100 {
        var record = MedicalEvent(date: DateValue(day("2010-01-01").adding(months: index * 2).date), category: .laboratory, title: "Visit \(index)",
                                  summary: String(repeating: "A plain sentence about the visit. ", count: 6))
        record.observations = (0..<6).map { LabObservation(name: "Test \($0)", value: "5.\(index % 10)", unit: "mmol/L", referenceRange: "3.5-5.5") }
        events.append(record)
    }
    let archive = Archive(events: events)
    let standard = digest(archive), compact = digest(archive) { $0.isCompact = true }
    check("100 records and 600 results fit a chat (\(standard.approximateTokens) tokens)", standard.fit != .tooLong)
    check("compact is shorter (\(compact.approximateTokens))", compact.approximateTokens < standard.approximateTokens)
    check("other alphabets count for more", ArchiveDigest.tokens(in: String(repeating: "слово ", count: 1000)) > ArchiveDigest.tokens(in: String(repeating: "words ", count: 1000)))
    check("the file name has no slashes", !ArchiveDigest.filename(for: "A/B: C", now: today).contains { "/:".contains($0) })
}

private func checkDigestServer() {
    section("File for an AI chat: the server")

    let folder = FileManager.default.temporaryDirectory.appending(path: "medicalid-digest-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: folder) }
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let server = MCPServer(tools: ReadTools(reader: ArchiveReader(root: folder)))
    func read() -> JSONValue? {
        server.handle(line: #"{"jsonrpc":"2.0","id":1,"method":"resources/read","params":{"uri":"medical://archive"}}"#)
            .flatMap { try? JSONDecoder().decode(JSONValue.self, from: Data($0.utf8)) }
    }
    check("without a library it is an error", read()?["error"] != nil)
    let archive = fixture()
    try? encoder.encode(archive).write(to: folder.appending(path: "Archive.json"))
    check("the resource is the same text", read()?["result"]?["contents"]?.array?.first?["text"]?.string == ArchiveDigest(archive: archive).text)
    let list = server.handle(line: #"{"jsonrpc":"2.0","id":2,"method":"resources/list"}"#) ?? ""
    check("it is listed beside the guide", list.contains("medical://archive") && list.contains("medical://guide"))
}
