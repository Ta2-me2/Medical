import Foundation

/// A translation of one text of the doctor's report (SPEC F8, DECISIONS п. 19).
///
/// The archive keeps every text once, in English. "Haemoglobin" stands in
/// thirty records but is translated once per language, so a translation is
/// found by the English text itself: change the text and it has no
/// translation again, which is right — the old one said something else.
///
/// A record's summary is the exception: its translations live in the record
/// (`MedicalEvent.translations`). One waiting to be checked waits here, with
/// `recordID`; once checked it is written into the record, and what stays here
/// remembers which English text it was made from.
nonisolated struct ReportTranslation: Identifiable, Hashable, Codable, Sendable {
    var id = UUID()
    /// ISO 639: the language of `text`.
    var language: String
    /// The English text, trimmed, exactly as in the archive.
    var original: String
    /// Set for a record's summary.
    var recordID: UUID?
    var text: String
    var source: RecordSource = .human
    /// Only checked translations are printed.
    var isChecked = false
    var updatedAt: Date = .now

    init(
        id: UUID = UUID(), language: String, original: String, recordID: UUID? = nil, text: String,
        source: RecordSource = .human, isChecked: Bool = false, updatedAt: Date = .now
    ) {
        self.id = id
        self.language = language
        self.original = original.trimmingCharacters(in: .whitespacesAndNewlines)
        self.recordID = recordID
        self.text = text
        self.source = source
        self.isChecked = isChecked
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, language, original, recordID, text, source, isChecked, updatedAt
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, or: UUID())
        language = c.value(.language, or: "")
        original = c.value(.original, or: "")
        recordID = c.value(.recordID)
        text = c.value(.text, or: "")
        source = c.value(.source, or: .human)
        isChecked = c.value(.isChecked, or: false)
        updatedAt = c.value(.updatedAt, or: .now)
    }

    /// Whether the two texts hold different numbers — the mistake that matters
    /// most in a dose or a result, and the one a person who cannot read the
    /// doctor's language can still see. A date may be written another way and
    /// trip this; it only asks for a look.
    static func numbersDiffer(_ a: String, _ b: String) -> Bool {
        func numbers(_ text: String) -> [String] {
            text.split { !$0.isNumber }.map { run in
                let trimmed = run.drop { $0 == "0" }
                return trimmed.isEmpty ? "0" : String(trimmed)
            }.sorted()
        }
        return numbers(a) != numbers(b)
    }
}

/// One text a report prints in words, and how its translation stands.
nonisolated struct ReportText: Identifiable, Hashable, Sendable {

    enum State: Hashable, Sendable {
        case missing
        /// Suggested, not checked: not printed yet.
        case waiting
        case checked
    }

    var original: String
    /// Set for a record's summary.
    var recordID: UUID?
    /// What helps translating: the record's title, an ICD-10 code.
    var hint: String?
    var translation: String?
    var state: State
    var source: RecordSource?

    var id: String { recordID?.uuidString ?? original }
    var numbersDiffer: Bool { translation.map { ReportTranslation.numbersDiffer(original, $0) } ?? false }
}

nonisolated extension Archive {

    // MARK: - Reading

    /// The checked translation of a record's summary. One made from an earlier
    /// wording of the summary does not count: it may say "left" where the
    /// record now says "right".
    func summaryTranslation(of record: MedicalEvent, in language: String) -> String? {
        guard let text = record.translations[language]?.nilIfEmpty else { return nil }
        let made = reportTranslations.first {
            $0.recordID == record.id && $0.language == language && $0.isChecked
        }
        if let made, made.text == text, made.original != record.summary.nilIfEmpty { return nil }
        return text
    }

    /// Every text a report would print in `language` for the person this
    /// archive is focused on, in the order it prints them.
    func reportTexts(_ request: DoctorReportRequest) -> [ReportText] {
        guard request.language != "en" else { return [] }
        return DoctorSummary(archive: self, request: request).texts
    }

    /// The same for a whole library and a full report: what an assistant may
    /// translate.
    func allReportTexts(in language: String) -> [ReportText] {
        var request = DoctorReportRequest(language: language)
        request.sections = Set(DoctorReportRequest.Section.allCases)
        var seen = Set<String>()
        return people.flatMap { focused(on: $0.id).reportTexts(request) }.filter { seen.insert($0.id).inserted }
    }

    // MARK: - A person's changes

    /// Writes a translation the person typed or looked over. Empty text
    /// removes it.
    mutating func setReportTranslation(_ text: String, for item: ReportText, in language: String, now: Date = .now) {
        let value = text.nilIfEmpty
        let index = reportTranslations.firstIndex {
            $0.language == language && $0.recordID == item.recordID && (item.recordID != nil || $0.original == item.original)
        }
        if let value {
            var entry = index.map { reportTranslations[$0] }
                ?? ReportTranslation(language: language, original: item.original, recordID: item.recordID, text: value)
            // Reworded by the person: it is theirs now.
            if entry.text != value { entry.source = .human }
            entry.original = item.original
            entry.text = value
            entry.isChecked = true
            entry.updatedAt = now
            if let index { reportTranslations[index] = entry } else { reportTranslations.append(entry) }
        } else if let index {
            reportTranslations.remove(at: index)
        }
        if let recordID = item.recordID {
            edit(recordID, now: now) { $0.translations[language] = value }
        }
    }

    // MARK: - An assistant's suggestions

    /// Puts suggested translations beside the texts they are for. Nothing is
    /// printed until the person checks it, and what they have checked stays.
    mutating func proposeTranslations(_ change: AssistantChange, at now: Date) throws -> AssistantChangeOutcome {
        let given = change.translations ?? []
        guard let first = given.first else { throw AssistantChangeRefusal("No translations were given.") }
        guard given.count <= 500 else { throw AssistantChangeRefusal("At most 500 translations at once.") }
        let language = try Self.checkedLanguage(first.language, field: "language")
        guard language != "en" else {
            throw AssistantChangeRefusal("The archive is in English already; give the language of the doctor.")
        }

        let known = Dictionary(uniqueKeysWithValues: allReportTexts(in: language).map { ($0.id, $0) })
        var unknown: [String] = [], kept = 0, added = 0
        for item in given {
            guard let text = item.text.nilIfEmpty else { throw AssistantChangeRefusal("A translation is empty: \"\(item.original.prefix(60))\".") }
            guard text.count <= AssistantLimits.summary else { throw AssistantChangeRefusal("A translation is too long (at most \(AssistantLimits.summary) characters).") }
            if let id = item.recordID, let record = event(id: id), record.isDraft {
                throw AssistantChangeRefusal("\"\(record.title)\" is a draft: give its translation with update_draft.")
            }
            let key = item.recordID?.uuidString ?? item.original.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let wanted = known[key] else {
                unknown.append(String(key.prefix(60)))
                continue
            }
            if wanted.state == .checked { kept += 1; continue }
            reportTranslations.removeAll {
                $0.language == language && $0.recordID == wanted.recordID
                    && (wanted.recordID != nil || $0.original == wanted.original)
            }
            reportTranslations.append(ReportTranslation(
                language: language, original: wanted.original, recordID: wanted.recordID, text: text,
                source: change.source, updatedAt: now
            ))
            added += 1
        }
        guard unknown.isEmpty else {
            throw AssistantChangeRefusal("\(unknown.count) of these texts are not in the report; copy them exactly as get_report_texts gives them: \(unknown.prefix(3).map { "\"\($0)\"" }.joined(separator: ", ")).")
        }
        guard added > 0 else {
            throw AssistantChangeRefusal("The person has already checked all of these translations; they stay as they are.")
        }
        return AssistantChangeOutcome(
            message: "Suggested \(added) translation\(added == 1 ? "" : "s") (\(language))"
                + (kept > 0 ? "; \(kept) the person had already checked stay as they are" : "")
                + ". They are not in the report until the person checks them in Medical (Doctor Report → Translations)."
        )
    }
}
