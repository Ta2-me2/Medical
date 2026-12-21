import Foundation

/// What the owner chose for a report (SPEC F10).
nonisolated struct DoctorReportRequest: Hashable, Sendable {

    /// The sections, in the order they are printed: those of the International
    /// Patient Summary, then the details.
    enum Section: String, CaseIterable, Identifiable, Sendable {
        case allergies, problems, medications
        case vaccinations, procedures, results, pastProblems, plan
        case labHistory, visits, notes, originals

        var id: String { rawValue }

        var title: String { ReportLabels.english(rawValue) }

        /// IPS requires these even when empty ("no information recorded").
        var isRequired: Bool { [.allergies, .problems, .medications].contains(self) }
    }

    enum Period: Hashable, Sendable {
        case all
        case years(Int)
        case since(Date)

        func start(asOf now: Date) -> Date? {
            switch self {
            case .all: nil
            case .years(let years): Calendar.current.date(byAdding: .year, value: -years, to: now).map { Calendar.current.startOfDay(for: $0) }
            case .since(let date): Calendar.current.startOfDay(for: date)
            }
        }
    }

    /// Scans can show passport and policy numbers, and notes are the owner's
    /// own, so neither goes to a doctor unless asked for.
    static let offByDefault: Set<Section> = [.notes, .originals]

    /// The doctor's language, ISO 639.
    var language = "en"
    /// English beside the doctor's language: the common language of medicine,
    /// and a check on the translation (DECISIONS п. 7).
    var includesEnglish = true
    var period = Period.all
    var sections = Set(Section.allCases).subtracting(offByDefault)

    init(language: String = "en", includesEnglish: Bool = true, period: Period = .all) {
        self.language = language
        self.includesEnglish = includesEnglish
        self.period = period
    }

    func includes(_ section: Section) -> Bool { sections.contains(section) }
}

/// A piece of a printed page. `PDFReport` draws them.
nonisolated enum ReportBlock: Sendable {
    case text(String, ReportTextStyle)
    case table(ResultTable)
    /// Label-and-value lines for one record.
    case fields([ReportField])
    case rule
    case space(Double)
    case pageBreak

    static func title(_ text: String) -> ReportBlock { .text(text, .title) }
    static func heading(_ text: String) -> ReportBlock { .text(text, .heading) }
    static func subheading(_ text: String) -> ReportBlock { .text(text, .subheading) }
    static func body(_ text: String) -> ReportBlock { .text(text, .body) }
    static func caption(_ text: String) -> ReportBlock { .text(text, .caption) }

    /// Drops anything with no value, so a record only shows what it knows.
    static func fields(_ pairs: [(String, String?)]) -> ReportBlock {
        .fields(pairs.compactMap { label, value in
            value?.nilIfEmpty.map { ReportField(label: label, value: $0) }
        })
    }
}

/// One line of a record's details. Not a table: records hold different things,
/// and a table of mostly empty columns is how a report becomes unreadable.
nonisolated struct ReportField: Sendable {
    var label: String
    var value: String
}

nonisolated enum ReportTextStyle: Sendable {
    case title, heading, subheading, body, caption
}

/// Text in the doctor's language with the English under it, in one string: the
/// part after the mark is drawn smaller and grey.
nonisolated enum Bilingual {
    static let mark: Character = "\u{1F}"

    static func pair(_ first: String, _ second: String) -> String {
        first == second ? first : "\(first)\(mark)\(second)"
    }

    static func split(_ text: String) -> (first: String, second: String?) {
        guard let index = text.firstIndex(of: mark) else { return (text, nil) }
        return (String(text[..<index]), String(text[text.index(after: index)...]))
    }

    /// Several pairs as one: the first languages together, then the English.
    static func join(_ parts: [String], separator: String) -> String {
        let split = parts.map(split)
        let first = split.map(\.first).joined(separator: separator)
        guard split.contains(where: { $0.second != nil }) else { return first }
        return pair(first, split.map { $0.second ?? $0.first }.joined(separator: separator))
    }
}

/// Puts words into the doctor's language and remembers every text it was asked
/// for, so the list of texts to translate is exactly what the report prints.
private nonisolated final class ReportWriter {
    let language: String
    let bilingual: Bool
    private let archive: Archive
    private let known: [String: ReportTranslation]
    private(set) var texts: [ReportText] = []
    private var seen: Set<String> = []

    init(archive: Archive, request: DoctorReportRequest) {
        self.archive = archive
        language = request.language
        bilingual = request.includesEnglish && request.language != "en"
        known = Dictionary(
            archive.reportTranslations.filter { $0.language == request.language }
                .map { ($0.recordID?.uuidString ?? $0.original, $0) },
            uniquingKeysWith: { $0.isChecked ? $0 : $1 }
        )
    }

    var hasUntranslated: Bool { texts.contains { $0.state != .checked } }

    private func pair(_ translated: String, _ english: String) -> String {
        bilingual ? Bilingual.pair(translated, english) : translated
    }

    /// A fixed word of the report.
    func label(_ key: String, _ argument: String? = nil) -> String {
        func fill(_ text: String) -> String { argument.map { text.replacingOccurrences(of: "%@", with: $0) } ?? text }
        let english = ReportLabels.english(key)
        guard language != "en" else { return fill(english) }
        if let own = ReportLabels.text(key, language) { return pair(fill(own), fill(english)) }
        let split = Bilingual.split(text(english, hint: "a fixed label of the report"))
        return split.second == nil ? fill(split.first) : pair(fill(split.first), fill(english))
    }

    /// Words of the archive. Codes, acronyms, units and numbers are printed as
    /// they are in any language.
    func text(_ raw: String, hint: String? = nil) -> String {
        let original = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard language != "en", Self.hasWords(original) else { return original }
        let entry = known[original]
        if seen.insert(original).inserted {
            texts.append(ReportText(
                original: original, hint: hint, translation: entry?.text,
                state: entry.map { $0.isChecked ? .checked : .waiting } ?? .missing, source: entry?.source
            ))
        }
        guard let entry, entry.isChecked else { return original }
        return pair(entry.text, original)
    }

    /// A record's summary: the translation kept in the record, and the English
    /// separately, since it is long enough for a paragraph of its own.
    func summary(_ record: MedicalEvent) -> String? {
        guard let original = record.summary.nilIfEmpty else { return nil }
        guard language != "en" else { return original }
        let checked = archive.summaryTranslation(of: record, in: language)
        let entry = known[record.id.uuidString]
        let waiting = entry.flatMap { !$0.isChecked && $0.original == original ? $0 : nil }
        if seen.insert(record.id.uuidString).inserted {
            texts.append(ReportText(
                original: original, recordID: record.id, hint: "\(record.date.isoText) · \(record.title)",
                translation: checked ?? waiting?.text,
                state: checked != nil ? .checked : waiting != nil ? .waiting : .missing,
                source: checked != nil && entry?.text != checked ? nil : entry?.source
            ))
        }
        return checked.map { pair($0, original) } ?? original
    }

    /// Whether a text holds a word rather than only codes, units and numbers:
    /// three letters in a row, not all capitals. "Negative" and "Eye" do;
    /// "TSH", "mmHg", "10^9/L" and "1:160" do not.
    static func hasWords(_ text: String) -> Bool {
        text.split { !$0.isLetter }.contains { word in
            word.count >= 3 && word.dropFirst().allSatisfy(\.isLowercase) && !units.contains(word.lowercased())
        }
    }

    private static let units: Set<String> = ["mmol", "nmol", "pmol", "umol", "µmol", "μmol", "mol", "bpm", "min", "sec"]
}

/// The report for a doctor: what it says, before anyone draws it.
///
/// Modelled on the International Patient Summary (DECISIONS п. 7, 19). It
/// only repeats what checked records and the profile say — it draws no
/// conclusions. Plain model code, shared with the MCP server, which asks it
/// which texts still need a translation.
nonisolated struct DoctorSummary: Sendable {

    typealias Section = DoctorReportRequest.Section

    /// A section that has something to print.
    struct Part: Identifiable, Hashable, Sendable {
        var section: Section
        var count: Int
        var id: String { section.rawValue }
    }

    /// A page range of an original, printed at the end of the report.
    struct Original: Hashable, Sendable {
        var document: StoredDocument
        var page: Int
        var key: String { "\(document.id.uuidString)#\(page)" }
    }

    let blocks: [ReportBlock]
    /// What every section holds, ticked or not.
    let parts: [Part]
    /// The words printed, in order, and how their translations stand.
    let texts: [ReportText]
    /// The pages the printed records cite, each once.
    let originals: [Original]
    /// `John Appleseed · 1980-05-12 · Translation not certified`.
    let footer: String
    let pageWord: String

    /// - `archive`: focused on the person (`Archive.focused`).
    /// - `pageNumbers`: where each original's page landed in the PDF, by
    ///   `Original.key`; empty until it is known.
    init(archive: Archive, request: DoctorReportRequest, pageNumbers: [String: Int] = [:], now: Date = .now) {
        let writer = ReportWriter(archive: archive, request: request)
        let person = archive.patient
        var checked = archive
        checked.events = archive.confirmedEvents
        let summary = PersonSummary(archive: checked, now: now)
        let start = request.period.start(asOf: now)
        var inPeriod = checked
        if let start { inPeriod.events = checked.events.filter { ($0.endDate ?? $0.date).lastDay >= start } }

        var blocks: [ReportBlock] = []
        var parts: [Part] = []
        var leftOut: [Section] = []

        /// Counts a section, and prints it when it was asked for.
        func section(_ section: Section, _ count: Int, _ content: () -> [ReportBlock]) {
            if count > 0 || section.isRequired { parts.append(Part(section: section, count: count)) }
            guard request.includes(section) else {
                if count > 0 { leftOut.append(section) }
                return
            }
            guard count > 0 || section.isRequired else { return }
            blocks.append(.heading(writer.label(section.rawValue)))
            blocks += count > 0 ? content() : [.body(writer.label("none"))]
        }

        func table(_ labels: [String], _ rows: [ResultRow]) -> ReportBlock {
            .table(ResultTable(title: "", columns: labels.map { writer.label($0) }, rows: rows).droppingEmptyColumns())
        }

        // Who
        blocks.append(.title(person.displayName))
        blocks.append(.text(writer.label("title"), .subheading))
        blocks.append(.fields([
            (writer.label("born"), person.dateOfBirth.map(DateValue.calendarString)),
            (writer.label("sex"), person.sex.map { writer.label("sex.\($0.rawValue)") }),
            (writer.label("blood"), person.bloodType?.title),
            (writer.label("height"), person.formattedHeight),
            (writer.label("weight"), person.formattedWeight),
            (writer.label("prepared"), DateValue.calendarString(from: now)),
            (writer.label("period"), start.map { writer.label("since", DateValue.calendarString(from: $0)) } ?? writer.label("allTime")),
        ]))
        blocks.append(.caption(writer.label("compiledBy")))
        if request.language != "en" { blocks.append(.caption(writer.label("notCertified"))) }
        blocks.append(.rule)

        // Alerts are not a choice: they are what a stranger must know.
        if !person.alerts.isEmpty {
            blocks.append(.heading(writer.label("alerts")))
            blocks += person.alerts.map { .body(writer.text($0.text)) }
        }

        section(.allergies, person.allergies.count) {
            [table(["substance", "severity", "reaction"], person.allergies.sorted { $0.severity > $1.severity }.map { allergy in
                ResultRow(
                    cells: [
                        writer.text(allergy.substance),
                        writer.label("severity.\(allergy.severity.rawValue)"),
                        Bilingual.join([allergy.reaction, allergy.notes].compactMap(\.nilIfEmpty).map { writer.text($0) }, separator: "; "),
                    ],
                    isAbnormal: allergy.severity >= .severe
                )
            })]
        }

        section(.problems, summary.problems.count) {
            [table(["diagnosis", "code", "date"], summary.problems.map { problem in
                ResultRow(cells: [
                    writer.text(problem.name, hint: problem.code.map { "ICD-10 \($0)" }), problem.code ?? "", problem.date?.isoText ?? "",
                ])
            })]
        }

        section(.medications, summary.medications.count) {
            [table(["medication", "dose", "frequency", "startDate"], summary.medications.map { current in
                let medication = current.medication
                return ResultRow(cells: [
                    medication.name, writer.text(medication.dosage ?? ""), writer.text(medication.frequency ?? ""),
                    (medication.startDate ?? current.eventDate).isoText,
                ])
            })]
        }

        let series = checked.vaccinationSeries
        section(.vaccinations, series.reduce(0) { $0 + $1.doseCount }) {
            [table(["vaccination", "doses", "vaccine"], series.map { course in
                var products: [String] = []
                for name in course.records.map(\.vaccination.name) where !products.contains(name) { products.append(name) }
                return ResultRow(cells: [
                    writer.text(course.name),
                    course.records.reversed().map(\.date.isoText).joined(separator: ", "),
                    products.joined(separator: ", "),
                ])
            })]
        }

        section(.procedures, summary.procedures.count) {
            [table(["date", "procedure", "place"], summary.procedures.map { record in
                ResultRow(cells: [Self.dates(of: record), writer.text(record.title), Self.place(of: record, in: archive)])
            })]
        }

        let outside = inPeriod.latestOutOfRange
        section(.results, outside.count) {
            [table(["test", "result", "range", "date"], outside.compactMap { test in
                test.latest.map { latest in
                    ResultRow(cells: [
                        writer.text(test.name), Self.value(latest.observation, writer),
                        writer.text(latest.observation.referenceRange ?? ""), latest.date.isoText,
                    ])
                }
            })]
        }

        // What the summary above does not call current, each diagnosis once, the newest
        // first. Ruled-out ones are not a history; they stay in their record.
        let current = Set(summary.problems.map(\.id))
        var named = current
        var past: [(diagnosis: Diagnosis, date: DateValue)] = []
        for record in inPeriod.eventsNewestFirst {
            for diagnosis in record.diagnoses where diagnosis.status != .ruledOut {
                guard let name = diagnosis.name.nilIfEmpty, named.insert(name.lowercased()).inserted else { continue }
                past.append((diagnosis, record.date))
            }
        }
        section(.pastProblems, past.count) {
            [table(["diagnosis", "code", "date"], past.map { item in
                ResultRow(cells: [
                    writer.text(item.diagnosis.name, hint: item.diagnosis.code.nilIfEmpty.map { "ICD-10 \($0)" }),
                    item.diagnosis.code ?? "", item.date.isoText,
                ])
            })]
        }

        let plan = CarePlan(archive: checked, now: now)
        let open = plan.current + plan.later
        section(.plan, open.count) {
            [table(["order", "kind", "due", "orderedOn"], open.map { item in
                let when = [
                    item.due?.isoText,
                    item.order.everyMonths.map { writer.label("everyMonths", String($0)) },
                    item.due == nil ? item.order.timing.map { writer.text($0) } : nil,
                ].compactMap(\.self)
                return ResultRow(cells: [
                    writer.text(item.order.name), writer.label("order.\(item.order.kind.rawValue)"),
                    Bilingual.join(when, separator: ", "), item.orderedOn.isoText,
                ])
            })]
        }

        // Details
        let tests = inPeriod.labTests
        section(.labHistory, tests.count) { Self.labHistory(tests, writer) }

        let visits = inPeriod.eventsNewestFirst.filter(Self.earnsEntry)
        var originals: [Original] = []
        if request.includes(.originals) {
            var seen = Set<String>()
            for record in inPeriod.eventsNewestFirst {
                for original in Self.originals(of: record, in: archive) where seen.insert(original.key).inserted {
                    originals.append(original)
                }
            }
        }
        section(.visits, visits.count) {
            visits.flatMap { Self.entry($0, in: archive, writer, showsNotes: request.includes(.notes), pageNumbers) }
        }

        // Notes are printed with their records; the choice is only whether.
        let notes = visits.reduce(0) { $0 + $1.notes.count }
        if notes > 0 {
            parts.append(Part(section: .notes, count: notes))
        }
        let pages = Set(inPeriod.events.flatMap { Self.originals(of: $0, in: archive).map(\.key) }).count
        if pages > 0 { parts.append(Part(section: .originals, count: pages)) }

        // About
        blocks.append(.heading(writer.label("about")))
        blocks.append(.caption(writer.label("aboutSource")))
        if request.language != "en" { blocks.append(.caption(writer.label("aboutTranslation"))) }
        if !leftOut.isEmpty {
            let names = Bilingual.join(leftOut.map { writer.label($0.rawValue) }, separator: "; ")
            blocks.append(.caption(Bilingual.join([writer.label("aboutLeftOut"), names], separator: ": ")))
        }
        blocks.append(.caption(writer.label("aboutEmpty")))
        blocks.append(.caption(writer.label("aboutResults")))
        // Asked for in any case, so that it has a translation when needed.
        let englishOnly = writer.label("aboutEnglishOnly")
        let original = Bilingual.split(writer.label("originals")).first
        let pageWord = Bilingual.split(writer.label("page")).first
        let notCertified = Bilingual.split(writer.label("notCertified")).first
        if request.language != "en", writer.hasUntranslated { blocks.append(.caption(englishOnly)) }

        self.blocks = blocks
        self.parts = Section.allCases.compactMap { section in parts.first { $0.section == section } }
        texts = writer.texts
        self.originals = originals
        self.pageWord = pageWord
        originalWord = original
        footer = [
            person.displayName, person.dateOfBirth.map(DateValue.calendarString),
            request.language == "en" ? nil : notCertified,
        ].compactMap(\.self).joined(separator: "  ·  ")
    }

    /// "Original documents", in the doctor's language.
    let originalWord: String

    // MARK: - Pieces

    private static func dates(of record: MedicalEvent) -> String {
        [record.date.isoText, record.endDate?.isoText].compactMap(\.self).joined(separator: " – ")
    }

    private static func place(of record: MedicalEvent, in archive: Archive) -> String {
        guard let facility = archive.facility(for: record) else { return "" }
        return [facility.name, facility.location].compactMap(\.self).joined(separator: ", ")
    }

    /// `5.4 mmol/L *`
    private static func value(_ observation: LabObservation, _ writer: ReportWriter) -> String {
        let value = writer.text(observation.value)
        let tail = [observation.unit.nilIfEmpty, observation.isAbnormal ? "*" : nil].compactMap(\.self).joined(separator: " ")
        return tail.isEmpty ? value : Bilingual.join([value, tail], separator: " ")
    }

    /// One row per test: the latest result with its own range, then the
    /// earlier ones, newest first. Grouped as the latest form grouped them.
    private static func labHistory(_ tests: [LabTestHistory], _ writer: ReportWriter) -> [ReportBlock] {
        let other = ""
        var panels: [String] = []
        var groups: [String: [LabTestHistory]] = [:]
        for test in tests {
            let panel = test.latest?.observation.panel?.nilIfEmpty ?? other
            if groups[panel] == nil { panels.append(panel) }
            groups[panel, default: []].append(test)
        }
        let ordered = panels.sorted { a, b in
            a.isEmpty != b.isEmpty ? b.isEmpty : a.localizedCaseInsensitiveCompare(b) == .orderedAscending
        }
        return ordered.map { panel in
            .table(ResultTable(
                title: panel.isEmpty ? (panels.count > 1 ? writer.label("otherTests") : "") : writer.text(panel),
                columns: ["test", "result", "range", "date", "earlier"].map { writer.label($0) },
                rows: groups[panel]!.compactMap { test in
                    guard let latest = test.latest else { return nil }
                    let earlier = test.results.dropLast().reversed().map { point in
                        Bilingual.join([value(point.observation, writer), "(\(point.date.isoText))"], separator: " ")
                    }
                    return ResultRow(
                        cells: [
                            writer.text(test.name), value(latest.observation, writer),
                            writer.text(latest.observation.referenceRange ?? ""), latest.date.isoText,
                            Bilingual.join(earlier, separator: "\n"),
                        ],
                        isAbnormal: latest.observation.isAbnormal
                    )
                }
            ).droppingEmptyColumns())
        }
    }

    /// A record whose every fact is already in a table above — a dose, a set
    /// of lab values — is not printed again.
    private static func earnsEntry(_ record: MedicalEvent) -> Bool {
        record.summary.nilIfEmpty != nil || !record.diagnoses.isEmpty || !record.medications.isEmpty
            || !record.tables.isEmpty || !record.orders.isEmpty
            || !(record.category == .vaccination || record.category == .laboratory)
    }

    private static func entry(
        _ record: MedicalEvent, in archive: Archive, _ writer: ReportWriter, showsNotes: Bool, _ pageNumbers: [String: Int]
    ) -> [ReportBlock] {
        var blocks: [ReportBlock] = [
            .subheading(Bilingual.join([dates(of: record), writer.text(record.title)], separator: "  ")),
        ]
        let kind = [writer.label("category.\(record.category.rawValue)"), record.specialty.map { writer.label("specialty.\($0.rawValue)") }]
            .compactMap(\.self)
        let diagnoses = record.diagnoses.map { diagnosis in
            let status = diagnosis.status == .active ? nil : writer.label("diagnosis.\(diagnosis.status.rawValue)")
            let name = Bilingual.join(
                [writer.text(diagnosis.name, hint: diagnosis.code.nilIfEmpty.map { "ICD-10 \($0)" }), diagnosis.code.nilIfEmpty.map { "(\($0))" }].compactMap(\.self),
                separator: " "
            )
            return Bilingual.join([name, status, diagnosis.notes.nilIfEmpty.map { writer.text($0) }].compactMap(\.self), separator: ", ")
        }
        let medications = record.medications.map { medication in
            Bilingual.join([
                medication.name,
                medication.dosage.nilIfEmpty.map { writer.text($0) },
                medication.frequency.nilIfEmpty.map { writer.text($0) },
                medication.notes.nilIfEmpty.map { writer.text($0) },
            ].compactMap(\.self), separator: ", ")
        }
        let orders = record.orders.map { writer.text($0.name) }
        blocks.append(.fields([
            (writer.label("kind"), Bilingual.join(kind, separator: ", ")),
            (writer.label("doctor"), archive.doctor(for: record)?.name),
            (writer.label("place"), place(of: record, in: archive)),
            (writer.label("diagnoses"), Bilingual.join(diagnoses, separator: "\n")),
            (writer.label("prescribed"), Bilingual.join(medications, separator: "\n")),
            (writer.label("order"), Bilingual.join(orders, separator: "; ")),
            (writer.label("document"), citation(of: record, in: archive, writer, pageNumbers)),
        ]))
        if let summary = writer.summary(record) { blocks.append(.body(summary)) }
        for table in record.tables where !table.rows.isEmpty {
            blocks.append(.table(ResultTable(
                title: writer.text(table.title),
                columns: table.columns.map { writer.text($0) },
                rows: table.rows.map { ResultRow(cells: $0.cells.map { writer.text($0) }, isAbnormal: $0.isAbnormal) },
                note: table.note.nilIfEmpty.map { writer.text($0) }
            )))
        }
        if showsNotes {
            blocks += record.notes.map { .fields([(writer.label("notes"), writer.text($0.body))]) }
        }
        blocks.append(.space(8))
        return blocks
    }

    /// `page 14–15` of this PDF. Nothing when the originals are not in it: a
    /// file name on the patient's Mac tells a doctor nothing.
    private static func citation(
        of record: MedicalEvent, in archive: Archive, _ writer: ReportWriter, _ pageNumbers: [String: Int]
    ) -> String? {
        let pages = originals(of: record, in: archive).compactMap { pageNumbers[$0.key] }
        guard !pages.isEmpty else { return nil }
        let ranges = PageSelection(pageNumbers: pages).storedText
        return Bilingual.join([writer.label("page"), ranges], separator: " ")
    }

    static func originals(of record: MedicalEvent, in archive: Archive) -> [Original] {
        archive.attachments(for: record).flatMap { attachment in
            let count = max(attachment.document.pageCount ?? 1, 1)
            let pages = attachment.reference.pages.isWholeDocument
                ? Array(1...count) : attachment.reference.pages.pageNumbers
            return pages.map { Original(document: attachment.document, page: $0) }
        }
    }
}
