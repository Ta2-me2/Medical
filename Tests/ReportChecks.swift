import Foundation
import PDFKit

/// The report for a doctor (ROADMAP этап 12, SPEC F8, F10, DECISIONS п. 19):
/// what it prints, whose translations, the rules of suggesting them, the
/// server's tools, and the PDF itself, read back. Everything is made up.
func checkDoctorReport() {
    checkReportContent()
    checkReportTranslations()
    checkReportServer()
    checkReportPDF()
}

private func day(_ text: String) -> DateValue { DateValue(isoText: text)! }
private let today = day("2026-06-15").date
private let claude = RecordSource.assistant("Claude")

/// The report as one string; languages are separated by " | ".
private func printed(_ summary: DoctorSummary) -> String {
    summary.blocks.map { block in
        switch block {
        case .text(let text, _): text
        case .fields(let fields): fields.map { "\($0.label): \($0.value)" }.joined(separator: "\n")
        case .table(let table): ([table.title, table.columns.joined(separator: " ; ")] + table.rows.map { $0.cells.joined(separator: " ; ") }).joined(separator: "\n")
        case .rule, .space, .pageBreak: ""
        }
    }.joined(separator: "\n").replacingOccurrences(of: String(Bilingual.mark), with: " | ")
}

private func fixture() -> Archive {
    let owner = Person(
        fullName: "John Appleseed", dateOfBirth: day("1980-05-12").date,
        allergies: [Allergy(substance: "Penicillin", severity: .severe, reaction: "Urticaria")],
        alerts: [MedicalAlert(text: "Carries an adrenaline pen", level: .critical)]
    )
    let document = StoredDocument(
        originalFilename: "letter.pdf", relativePath: "Originals/2025/letter.pdf", contentHash: "h", byteSize: 1,
        kind: .pdf, pageCount: 4, title: "Discharge letter"
    )
    var visit = MedicalEvent(
        personID: owner.id, date: day("2025-03-10"), category: .consultation, specialty: .cardiology,
        title: "Cardiology visit", summary: "Blood pressure 150/95. Started on treatment.",
        diagnoses: [Diagnosis(name: "Essential hypertension", code: "I10", status: .chronic)]
    )
    visit.medications = [Medication(name: "Lisinopril", dosage: "10 mg", frequency: "once a day", isOngoing: true)]
    visit.orders = [CareOrder(kind: .examination, name: "Echocardiography", due: day("2026-09"))]
    visit.notes = [Note(body: "Ask about the gym.")]
    visit.attachments = [DocumentReference(documentID: document.id, pages: PageSelection.parse("2-3")!)]
    let old = MedicalEvent(personID: owner.id, date: day("2010-02"), category: .consultation, title: "Old visit",
                           diagnoses: [Diagnosis(name: "Pneumonia", code: "J18.9", status: .resolved)])
    var lab = MedicalEvent(personID: owner.id, date: day("2026-01-05"), category: .laboratory, title: "Blood test")
    lab.observations = [
        LabObservation(name: "Potassium", value: "5.9", unit: "mmol/L", referenceRange: "3.5-5.1", isAbnormal: true),
        LabObservation(name: "TSH", value: "2.1", unit: "mIU/L", referenceRange: "0.4-4.0"),
    ]
    let draft = MedicalEvent(personID: owner.id, state: .draft, date: day("2026-02-01"), title: "Unchecked draft")
    return Archive(people: [owner], documents: [document], events: [visit, old, lab, draft])
}

private func checkReportContent() {
    section("Doctor's report: what it says")

    var archive = fixture()
    func report(_ change: (inout DoctorReportRequest) -> Void = { _ in }) -> DoctorSummary {
        var request = DoctorReportRequest()
        change(&request)
        return DoctorSummary(archive: archive, request: request, now: today)
    }
    let full = report()
    let text = printed(full)
    check("every built-in word exists in every built-in language", ReportLabels.keys.allSatisfy { key in
        ReportLabels.languages.allSatisfy { ReportLabels.text(key, $0)?.nilIfEmpty != nil }
    })
    check("every section has a name", DoctorReportRequest.Section.allCases.allSatisfy { ReportLabels.keys.contains($0.rawValue) })
    check("enums have their words", (
        EventCategory.allCases.map { "category.\($0.rawValue)" } + Specialty.allCases.map { "specialty.\($0.rawValue)" }
            + Diagnosis.Status.allCases.map { "diagnosis.\($0.rawValue)" } + Allergy.Severity.allCases.map { "severity.\($0.rawValue)" }
            + CareOrder.Kind.allCases.map { "order.\($0.rawValue)" }
    ).allSatisfy { ReportLabels.keys.contains($0) })
    check("the profile, the alert and the allergy are there",
          text.contains("1980-05-12") && text.contains("adrenaline pen") && text.contains("Penicillin"))
    check("a diagnosis carries its code", text.contains("Essential hypertension ; I10"))
    check("an abnormal result is marked", text.contains("5.9 mmol/L *") && !text.contains("2.1 mIU/L *"))
    check("the plan is there", text.contains("Echocardiography") && text.contains("2026-09"))
    check("a month stays a month", text.contains("2010-02") && !text.contains("2010-02-01"))
    check("a draft is not", !text.contains("Unchecked draft"))
    check("notes are off unless asked for, and that is said", !text.contains("gym") && full.parts.contains { $0.section == .notes })
    check("notes when asked for", printed(report { $0.sections.insert(.notes) }).contains("gym"))
    check("nothing is called a translation in English", full.texts.isEmpty && !text.contains("certified"))

    let recent = printed(report { $0.period = .years(1) })
    check("the period leaves out old visits and problems", !recent.contains("Pneumonia") && !recent.contains("Old visit"))
    check("but never an allergy, a current problem or a medication",
          recent.contains("Penicillin") && recent.contains("Essential hypertension") && recent.contains("Lisinopril"))

    let without = printed(report { $0.sections.remove(.allergies) })
    check("a section left out is named", !without.contains("Penicillin") && without.contains(ReportLabels.english("aboutLeftOut")))
    archive.patient.allergies = []
    check("an empty required section does not say there are none", printed(report()).contains(ReportLabels.english("none")))

    let originals = report { $0.sections.insert(.originals) }
    check("only the cited pages are appended, once", originals.originals.map(\.page) == [2, 3])
    let cited = DoctorSummary(
        archive: archive, request: { var r = DoctorReportRequest(); r.sections.insert(.originals); return r }(),
        pageNumbers: Dictionary(uniqueKeysWithValues: originals.originals.map { ($0.key, $0.page + 5) }), now: today
    )
    check("and the record says where they are", printed(cited).contains("7-8") || printed(cited).contains("7–8"))
}

private func checkReportTranslations() {
    section("Doctor's report: translations")

    var archive = fixture()
    let request = DoctorReportRequest(language: "de")
    let visit = archive.events.first { $0.title == "Cardiology visit" }!
    func state(_ original: String) -> ReportText.State? { archive.reportTexts(request).first { $0.original == original }?.state }
    func text(_ request: DoctorReportRequest) -> String { printed(DoctorSummary(archive: archive, request: request, now: today)) }
    func suggest(_ items: [ReportTranslation]) -> AssistantChange { AssistantChange(source: claude, kind: .proposeTranslations, translations: items) }
    func refusal(_ change: AssistantChange) -> String? {
        var copy = archive
        do { try copy.apply(change, now: today); return nil } catch { return (error as? AssistantChangeRefusal)?.reason ?? "?" }
    }

    check("words are asked for, codes and units are not",
          state("Essential hypertension") == .missing && state("Potassium") == .missing && state("TSH") == nil && state("I10") == nil)
    check("the code goes along as a hint", archive.reportTexts(request).first { $0.original == "Essential hypertension" }?.hint?.contains("I10") == true)
    check("a draft's words are not asked for", state("Unchecked draft") == nil)

    let change = suggest([
        ReportTranslation(language: "de", original: "Essential hypertension", text: "Essentielle Hypertonie"),
        ReportTranslation(language: "de", original: "", recordID: visit.id, text: "Blutdruck 150/59. Behandlung begonnen."),
    ])
    check("translations travel in change format 3", change.version == 3)
    let events = archive.events
    _ = try? archive.apply(change, now: today)
    check("a suggestion waits and changes no record", state("Essential hypertension") == .waiting && archive.events == events)
    check("and is not printed", !text(request).contains("Hypertonie") && text(request).contains("Essential hypertension"))
    let summaryItem = archive.reportTexts(request).first { $0.recordID == visit.id }!
    check("swapped digits are noticed", summaryItem.numbersDiffer && !ReportTranslation.numbersDiffer("5 mg on 2020-01-05", "05.01.2020: 5 mg"))

    let item = archive.reportTexts(request).first { $0.original == "Essential hypertension" }!
    archive.setReportTranslation("Essentielle Hypertonie", for: item, in: "de", now: today)
    check("checked, it is printed with the English", text(request).contains("Essentielle Hypertonie | Essential hypertension ; I10"))
    check("or without it", text(DoctorReportRequest(language: "de", includesEnglish: false)).contains("Essentielle Hypertonie ; I10"))
    check("not in another language", !text(DoctorReportRequest(language: "ka")).contains("Hypertonie"))
    check("the report says it is not certified", text(request).contains(ReportLabels.english("notCertified")))

    archive.setReportTranslation("Blutdruck 150/95. Behandlung begonnen.", for: summaryItem, in: "de", now: today)
    check("a checked summary is kept in the record", archive.event(id: visit.id)?.translations["de"] == "Blutdruck 150/95. Behandlung begonnen.")
    check("an assistant cannot replace what was checked", refusal(suggest([
        ReportTranslation(language: "de", original: "Essential hypertension", text: "Bluthochdruck")])) != nil)
    archive.edit(visit.id, now: today) { $0.summary = "Blood pressure 130/80." }
    check("the English changed: the old translation is not printed",
          !text(request).contains("150/95") && archive.reportTexts(request).first { $0.recordID == visit.id }?.state == .missing)

    check("a text not in the report is refused", refusal(suggest([ReportTranslation(language: "de", original: "Nonsense words", text: "x")])) != nil)
    check("an empty translation is refused", refusal(suggest([ReportTranslation(language: "de", original: "Potassium", text: " ")])) != nil)
    check("English is refused", refusal(suggest([ReportTranslation(language: "en", original: "Potassium", text: "Potassium")])) != nil)
    check("no translations is refused", refusal(suggest([])) != nil)

    let unbuilt = DoctorReportRequest(language: "fr")
    check("a language without built-in words asks for them too", archive.reportTexts(unbuilt).contains { $0.original == ReportLabels.english("problems") })

    let data = try? encoder.encode(archive)
    let back = data.flatMap { try? decoder.decode(Archive.self, from: $0) }
    check("translations are saved with the archive", back?.reportTranslations.map(\.text) == archive.reportTranslations.map(\.text) && !archive.reportTranslations.isEmpty)
    archive.removeEvent(id: visit.id)
    check("a record's go with it", !archive.reportTranslations.contains { $0.recordID == visit.id })
}

private func checkReportServer() {
    section("Doctor's report: the server")

    let folder = FileManager.default.temporaryDirectory.appending(path: "medicalid-translations-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: folder) }
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appending(path: "Archive.json")
    try? encoder.encode(fixture()).write(to: url)
    let bytes = try? Data(contentsOf: url)

    let reader = ArchiveReader(root: folder)
    let reads = ReadTools(reader: reader)
    let writes = WriteTools(reader: reader, readTools: reads, applyTimeout: 0.2)
    func json(_ result: ReadTools.Result) -> JSONValue? {
        try? JSONDecoder().decode(JSONValue.self, from: Data((result.content.first?["text"]?.string ?? "").utf8))
    }
    let first = json(reads.call("get_report_texts", arguments: ["language": "de", "limit": 3]))
    let total = first?["notTranslated"]?.int ?? 0
    check("get_report_texts pages through what is missing",
          first?["texts"]?.array?.count == 3 && first?["nextOffset"]?.int == 3 && total > 3)
    check("the language is required", reads.call("get_report_texts", arguments: [:]).isError)
    check("English needs no translation", reads.call("get_report_texts", arguments: ["language": "en"]).isError)

    let all = json(reads.call("get_report_texts", arguments: ["language": "de", "limit": 300]))?["texts"]?.array ?? []
    let reply = writes.call("propose_translations", arguments: [
        "language": "de",
        "translations": .array(all.map { item in
            item["record"].map { ["record": $0, "translation": "Text 150/95"] } ?? ["text": item["text"] ?? "", "translation": "Wort"]
        }),
    ])
    check("propose_translations is queued", !reply.isError && json(reply)?["status"]?.string == "queued")
    check("and says who decides", json(reply)?["state"]?.string == "waiting for the person")
    check("the archive file is not touched", (try? Data(contentsOf: url)) == bytes)
    let after = json(reads.call("get_report_texts", arguments: ["language": "de"]))
    check("what was sent is not asked for again", after?["notTranslated"]?.int == 0 && after?["waitingForThePerson"]?.int == total)
    check("neither text nor record is refused", writes.call("propose_translations", arguments: [
        "language": "de", "translations": [["translation": "x"]]]).isError)
    check("the guide tells how to translate", ArchiveGuide.text.contains("get_report_texts") && ArchiveGuide.text.contains("propose_translations"))
}

private func checkReportPDF() {
    section("Doctor's report: the PDF")

    let library = FileManager.default.temporaryDirectory.appending(path: "medicalid-pdf-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: library) }
    let source = library.appending(path: "Originals/2025/letter.pdf")
    let output = library.appending(path: "report.pdf")
    func strings(_ document: PDFDocument?) -> [String] { (0..<(document?.pageCount ?? 0)).map { document?.page(at: $0)?.string ?? "" } }
    do {
        try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        let pages: [ReportBlock] = (1...4).flatMap { page -> [ReportBlock] in (page > 1 ? [.pageBreak] : []) + [.title("Letter page \(page)")] }
        check("the source has four pages", try PDFReport.render(pages, title: "Letter", to: source) == 4)
        let original = try Data(contentsOf: source)

        var archive = fixture()
        // A value too tall for any page, and enough rows to break the table.
        var long = MedicalEvent(personID: archive.patient.id, date: day("2026-03-01"), category: .laboratory, title: "Long form")
        long.observations = (1...60).map { LabObservation(name: "Analyte \($0)", value: "\($0)", referenceRange: "0-100") }
        long.tables = [ResultTable(title: "Report text", columns: ["Part", "Text"], rows: [
            ResultRow(cells: ["Findings", String(repeating: "A long sentence of the conclusion. ", count: 400) + "Final words."]),
        ])]
        archive.events.append(long)

        var request = DoctorReportRequest(language: "ka")
        request.sections.insert(.originals)
        let summary = try DoctorReport(libraryURL: library).write(archive, request: request, to: output, now: today)
        let document = PDFDocument(url: output)
        let text = strings(document)
        let all = text.joined(separator: "\n")
        check("Georgian and English are both there as text",
              all.contains(ReportLabels.text("allergies", "ka")!) && all.contains(ReportLabels.english("allergies")))
        check("every row of a broken table is there", all.contains("Analyte 1\n") || all.contains("Analyte 1 "))
        check("to the last", all.contains("Analyte 60"))
        check("text taller than a page is not cut", all.contains("Final words."))
        check("the originals close the report", text.suffix(2).first?.contains("Letter page 2") == true && text.last?.contains("Letter page 3") == true)
        check("and no other page of them", !all.contains("Letter page 1") && !all.contains("Letter page 4"))
        check("the record says where they landed", summary.blocks.contains { block in
            guard case .fields(let fields) = block, let count = document?.pageCount else { return false }
            return fields.contains { $0.value.contains("\(count - 1)-\(count)") || $0.value.contains("\(count - 1)–\(count)") }
        })
        check("every page is numbered", text.enumerated().allSatisfy { $1.contains("\($0 + 1) / \(text.count)") })
        check("the original file is as it was", try Data(contentsOf: source) == original)

        try FileManager.default.removeItem(at: source)
        try DoctorReport(libraryURL: library).write(archive, request: request, to: output, now: today)
        check("a missing original does not stop the report", (PDFDocument(url: output)?.pageCount ?? 0) == text.count - 2)
    } catch {
        check("the report was written: \(error)", false)
    }
}
