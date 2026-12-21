import Foundation

// Lab results followed over time (SPEC F6, ROADMAP stage 10, DECISIONS п. 16).
//
// One test has to carry one name, or its history breaks into pieces: the
// same haemoglobin as "Hemoglobin (HGB)" in one record and "Hemoglobin (HGB),
// g/L" in the next is two tests to every list and chart. What can be told
// mechanically — units written into the name, one unit spelt two ways, a vital
// sign typed into a free table — is put right here, the same way when a file is
// opened, when an assistant writes and when a person pastes. What takes
// judgement — "ALT" and "Alanine aminotransferase (ALT) activity" — is only
// suggested; a person merges.

nonisolated enum LabNames {

    // MARK: - Units

    /// One spelling per unit: `10⁹/L` and `10*9/L` become `10^9/L`, the Greek
    /// mu becomes the micro sign. Nothing is converted — a unit stays the unit
    /// the laboratory printed (F6).
    static func normalizedUnit(_ unit: String) -> String {
        var text = unit.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\u{03BC}", with: "\u{00B5}")
        // An exponent after "10", written in superscript or with a star.
        let superscripts: [Character: Character] = [
            "⁰": "0", "¹": "1", "²": "2", "³": "3", "⁴": "4", "⁵": "5", "⁶": "6", "⁷": "7", "⁸": "8", "⁹": "9",
        ]
        var result = ""
        var index = text.startIndex
        while index < text.endIndex {
            let rest = text[index...]
            if rest.hasPrefix("10"), let after = text.index(index, offsetBy: 2, limitedBy: text.endIndex) {
                var exponent = ""
                var cursor = after
                if cursor < text.endIndex, text[cursor] == "*" || text[cursor] == "^" {
                    let next = text.index(after: cursor)
                    var digits = ""
                    var probe = next
                    while probe < text.endIndex, text[probe].isASCII, text[probe].isNumber {
                        digits.append(text[probe]); probe = text.index(after: probe)
                    }
                    if !digits.isEmpty { exponent = digits; cursor = probe }
                } else {
                    while cursor < text.endIndex, let digit = superscripts[text[cursor]] {
                        exponent.append(digit); cursor = text.index(after: cursor)
                    }
                }
                if !exponent.isEmpty {
                    result += "10^" + exponent
                    index = cursor
                    continue
                }
            }
            result.append(text[index])
            index = text.index(after: index)
        }
        text = result
        return text
    }

    /// Plain units that a name may end with after a comma. Anything with a
    /// slash, a percent or a digit is taken as a unit as well; a bare word
    /// ("urine", "serum", "microscopy") is not.
    private static let plainUnits: Set<String> = [
        "fl", "pg", "g", "mg", "µg", "ng", "kg", "mmhg", "u", "iu", "miu", "cm", "mm", "bpm", "°c", "s", "sec", "min",
    ]

    /// The unit written at the end of a name — `Hemoglobin (HGB), g/L` — as
    /// `("Hemoglobin (HGB)", "g/L")`; `nil` when the name ends with no unit.
    static func splitUnit(fromName name: String) -> (name: String, unit: String)? {
        guard let comma = name.range(of: ",", options: .backwards) else { return nil }
        let head = name[..<comma.lowerBound].trimmingCharacters(in: .whitespaces)
        let tail = name[comma.upperBound...].trimmingCharacters(in: .whitespaces)
        guard !head.isEmpty, !tail.isEmpty, tail.count <= 16, !tail.contains(" ") || tail.contains("/") else { return nil }
        let looksLikeUnit = tail.contains("/") || tail.contains("%") || tail.contains("‰")
            || tail.contains(where: { $0.isNumber }) || plainUnits.contains(tail.lowercased())
        return looksLikeUnit ? (head, tail) : nil
    }

    /// The observation with its unit out of its name and spelt one way.
    static func tidied(_ observation: LabObservation) -> LabObservation {
        var tidied = observation
        tidied.name = observation.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if tidied.unit == nil, let split = splitUnit(fromName: tidied.name) {
            tidied.name = split.name
            tidied.unit = split.unit
        }
        if let unit = tidied.unit {
            tidied.unit = normalizedUnit(unit).nilIfEmpty
        }
        if let vital = VitalSign.of(name: tidied.name) {
            tidied.name = vital.name
        }
        return tidied
    }

    // MARK: - Grouping

    /// The key a test is grouped by: case, accents and spacing ignored.
    static func key(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    // MARK: - Possible duplicates

    /// What two names of one test are likely to share: the abbreviation in
    /// brackets ("Alanine aminotransferase (ALT) activity" → ALT), or the name
    /// itself when it is one ("ALT", "TSH, sensitive" → TSH). A qualifier after
    /// the brackets keeps tests apart that differ by it ("(NRBC), absolute" and
    /// "(NRBC), relative").
    static func abbreviationKey(_ name: String) -> String? {
        if let open = name.range(of: "(", options: .backwards),
           let close = name.range(of: ")", range: open.upperBound..<name.endIndex) {
            let inside = name[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespaces)
            if isAbbreviation(inside) {
                let after = name[close.upperBound...].trimmingCharacters(in: .whitespaces)
                let qualifier = after.hasPrefix(",") ? key(String(after.dropFirst())) : ""
                return key(inside) + (qualifier.isEmpty ? "" : "|" + qualifier)
            }
        }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if isAbbreviation(trimmed) { return key(trimmed) }
        if let comma = trimmed.firstIndex(of: ",") {
            let head = trimmed[..<comma].trimmingCharacters(in: .whitespaces)
            if isAbbreviation(head) { return key(head) }
        }
        return nil
    }

    /// "ALT", "HbA1c", "RE-LYMP#", "Free T4" — but not "Westergren".
    static func isAbbreviation(_ text: String) -> Bool {
        var core = text
        let free = core.hasPrefix("Free ")
        if free { core.removeFirst(5) }
        guard (2...10).contains(core.count), !core.contains(" ") else { return false }
        let upper = core.count(where: \.isUppercase)
        let lower = core.count(where: \.isLowercase)
        // "Free T4": one capital and a digit is enough after "Free".
        return upper >= (free ? 1 : 2) && upper >= lower
    }

    /// Words that name the same test with more or less ceremony: "Total
    /// cholesterol concentration" is "Cholesterol".
    private static let ceremony: Set<String> = ["total", "serum", "plasma", "concentration", "activity", "level"]

    static func plainKey(_ name: String) -> String? {
        // Brackets out, what follows them kept: "(NRBC), relative" stays
        // apart from "(NRBC), absolute".
        let base = name.replacing(/\([^)]*\)/, with: " ")
        let words = key(base).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        let kept = words.filter { !ceremony.contains($0) }
        guard !kept.isEmpty, kept.count < words.count || words.count == 1 else { return nil }
        return kept.joined(separator: " ")
    }
}

// MARK: - Vital signs

/// Measurements taken at a visit — blood pressure, pulse, weight — are
/// observations too, under the panel "Vital signs", so they can be followed
/// over time like a blood value (DECISIONS п. 16). Each has one English name.
nonisolated struct VitalSign: Sendable {
    let name: String
    let aliases: Set<String>

    static let panel = "Vital signs"

    static let all: [VitalSign] = [
        VitalSign(name: "Blood pressure", aliases: ["blood pressure", "bp", "arterial pressure", "arterial blood pressure"]),
        VitalSign(name: "Heart rate", aliases: ["heart rate", "pulse", "pulse rate", "hr"]),
        VitalSign(name: "Respiratory rate", aliases: ["respiratory rate", "respiration rate", "breathing rate", "rr"]),
        VitalSign(name: "Body temperature", aliases: ["body temperature", "temperature"]),
        VitalSign(name: "Height", aliases: ["height", "body height"]),
        VitalSign(name: "Weight", aliases: ["weight", "body weight"]),
        VitalSign(name: "Body mass index", aliases: ["body mass index", "bmi"]),
        VitalSign(name: "SpO2", aliases: ["spo2", "oxygen saturation", "o2 saturation", "sao2"]),
        VitalSign(name: "Waist circumference", aliases: ["waist circumference", "waist"]),
    ]

    /// The vital sign a name stands for, brackets ignored: "Body mass index
    /// (BMI)", "Pulse".
    static func of(name: String) -> VitalSign? {
        var base = name
        if let open = base.firstIndex(of: "(") { base = String(base[..<open]) }
        let folded = LabNames.key(base.trimmingCharacters(in: .whitespaces))
        return all.first { $0.aliases.contains(folded) }
    }
}

nonisolated extension MedicalEvent {

    /// Rows of free tables that are vital signs become observations under
    /// "Vital signs". Only from a table whose every column is understood
    /// (a name, a value, and perhaps a unit and a reference): a column nobody
    /// reads would be dropped with the row. A table left with no rows goes,
    /// and its note becomes a note of the record, as when a lab table converts.
    ///
    /// Leaves `updatedAt` alone: the record says the same, written down as the
    /// archive now writes it.
    mutating func liftVitalSigns() {
        var lifted: [LabObservation] = []
        var keptTables: [ResultTable] = []
        for table in tables {
            guard let roles = Self.vitalRoles(of: table) else { keptTables.append(table); continue }
            var remaining = table
            remaining.rows = []
            for row in table.rows {
                func cell(_ role: ObservationTables.Role) -> String? {
                    guard let index = roles.firstIndex(of: role), row.cells.indices.contains(index) else { return nil }
                    return row.cells[index].nilIfEmpty
                }
                let wider = row.cells.count > roles.count
                    && !row.cells[roles.count...].allSatisfy { $0.nilIfEmpty == nil }
                if !wider, let name = cell(.name), VitalSign.of(name: name) != nil, let value = cell(.value) {
                    lifted.append(LabNames.tidied(LabObservation(
                        id: row.id, name: name, value: value, unit: cell(.unit),
                        referenceRange: cell(.reference), isAbnormal: row.isAbnormal, panel: VitalSign.panel
                    )))
                } else {
                    remaining.rows.append(row)
                }
            }
            if remaining.rows.allSatisfy(\.isBlank) {
                if let note = table.note?.nilIfEmpty {
                    notes.append(Note(title: table.title.nilIfEmpty, body: note, createdAt: updatedAt, updatedAt: updatedAt))
                }
            } else {
                keptTables.append(remaining)
            }
        }
        guard !lifted.isEmpty else { return }
        tables = keptTables
        observations.append(contentsOf: lifted)
    }

    /// The role of each column, when every column is one a vital sign row can
    /// be read from; `nil` otherwise.
    private static func vitalRoles(of table: ResultTable) -> [ObservationTables.Role]? {
        let names: Set<String> = ["measurement", "measure", "parameter", "indicator", "vital sign", "sign"]
        var roles: [ObservationTables.Role] = []
        for heading in table.columns {
            let folded = LabNames.key(heading.trimmingCharacters(in: .whitespaces))
            if names.contains(folded) {
                roles.append(.name)
            } else if let role = ObservationTables.Role.of(heading: heading), [.name, .value, .unit, .reference].contains(role) {
                roles.append(role)
            } else {
                return nil
            }
        }
        guard Set(roles).count == roles.count, roles.contains(.name), roles.contains(.value) else { return nil }
        return roles
    }

    /// Format 3 → 4 for one record: units out of names, one spelling per
    /// unit, vital signs as observations. `updatedAt` is kept.
    mutating func upgradeLabResultsToFormat4() {
        let kept = updatedAt
        observations = observations.map(LabNames.tidied)
        liftVitalSigns()
        updatedAt = kept
    }
}

// MARK: - Tests over time

/// One result of a test, with what it was measured at.
nonisolated struct LabResultPoint: Identifiable, Hashable, Sendable {
    var observation: LabObservation
    var recordID: UUID
    var recordTitle: String
    var date: DateValue
    var isDraft: Bool
    var clinic: String?

    var id: UUID { observation.id }
}

/// Every result of one test, oldest first.
nonisolated struct LabTestHistory: Identifiable, Hashable, Sendable {
    /// The grouping key (`LabNames.key`).
    var id: String
    /// As written in the newest result.
    var name: String
    var results: [LabResultPoint]

    var latest: LabResultPoint? { results.last }
    var units: [String] {
        var seen: [String] = []
        for unit in results.map({ $0.observation.unit ?? "" }) where !seen.contains(unit) { seen.append(unit) }
        return seen
    }
    /// Every spelling the results use.
    var names: Set<String> { Set(results.map(\.observation.name)) }
}

/// A suggestion that two names are one test.
nonisolated struct LabDuplicate: Identifiable, Hashable, Sendable {
    /// The name with fewer results, to be renamed.
    var name: String
    /// The name it would take.
    var sameAs: String
    var id: String { name + "→" + sameAs }
}

nonisolated extension Archive {

    /// Format 3 → 4, in memory: see `MedicalEvent.upgradeLabResultsToFormat4`.
    mutating func upgradeToFormat4() {
        for index in events.indices {
            events[index].upgradeLabResultsToFormat4()
        }
    }

    /// Every test with results in this archive (narrow it to a person first
    /// with `focused(on:)`), by name A–Z.
    var labTests: [LabTestHistory] {
        var groups: [String: [LabResultPoint]] = [:]
        for record in events {
            let clinic = facility(for: record)?.name
            for observation in record.observations where observation.name.nilIfEmpty != nil {
                groups[LabNames.key(observation.name), default: []].append(LabResultPoint(
                    observation: observation, recordID: record.id, recordTitle: record.title,
                    date: record.date, isDraft: record.isDraft, clinic: clinic
                ))
            }
        }
        return groups.map { key, results in
            let ordered = results.sorted { $0.date == $1.date ? $0.recordTitle < $1.recordTitle : $0.date < $1.date }
            return LabTestHistory(id: key, name: ordered.last?.observation.name ?? key, results: ordered)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// How many results carry a name — case, accents and spacing ignored.
    func labResultCount(named name: String) -> Int {
        let key = LabNames.key(name)
        return events.reduce(0) { $0 + $1.observations.count { LabNames.key($0.name) == key } }
    }

    /// Gives every result of a test a new name, in every record of the library
    /// — confirmed ones too: this is a person's correction made in the app
    /// (DECISIONS п. 16). Renaming to a name already in use merges the two.
    /// Returns what was changed, so it can be put back (`restoreLabNames`).
    @discardableResult
    mutating func renameLabTest(_ name: String, to newName: String, now: Date = .now) -> [UUID: String] {
        let target = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return [:] }
        // Other spellings of the target ("alanine…" for "Alanine…") join too.
        let keys: Set<String> = [LabNames.key(name), LabNames.key(target)]
        var previous: [UUID: String] = [:]
        for index in events.indices {
            var changed = false
            for o in events[index].observations.indices where keys.contains(LabNames.key(events[index].observations[o].name)) {
                let old = events[index].observations[o].name
                guard old != target else { continue }
                previous[events[index].observations[o].id] = old
                events[index].observations[o].name = target
                changed = true
            }
            if changed { events[index].updatedAt = now }
        }
        return previous
    }

    /// Undoes `renameLabTest`: each result gets the name it had.
    mutating func restoreLabNames(_ previous: [UUID: String], now: Date = .now) {
        guard !previous.isEmpty else { return }
        for index in events.indices {
            var changed = false
            for o in events[index].observations.indices {
                if let old = previous[events[index].observations[o].id] {
                    events[index].observations[o].name = old
                    changed = true
                }
            }
            if changed { events[index].updatedAt = now }
        }
    }

    /// Names that look like another name of the same test. Only suggestions:
    /// "ESR (Westergren)" and "ESR, Panchenkov method" are different methods,
    /// and only a person can say. The name with fewer results is offered to
    /// take the other's.
    func labDuplicates(dismissed: Set<String> = []) -> [LabDuplicate] {
        let tests = labTests
        var found: [LabDuplicate] = []
        var used: Set<String> = []
        for keyOf in [LabNames.abbreviationKey, LabNames.plainKey] {
            var byKey: [String: [LabTestHistory]] = [:]
            for test in tests {
                if let key = keyOf(test.name) { byKey[key, default: []].append(test) }
            }
            for group in byKey.values where group.count > 1 {
                // Two different abbreviations say two tests, whatever the words.
                let abbreviations = Set(group.compactMap { LabNames.abbreviationKey($0.name) })
                if abbreviations.count > 1 { continue }
                let ranked = group.sorted {
                    $0.results.count != $1.results.count ? $0.results.count > $1.results.count : $0.name.count > $1.name.count
                }
                let target = ranked[0]
                for other in ranked.dropFirst() where !used.contains(other.id) {
                    let duplicate = LabDuplicate(name: other.name, sameAs: target.name)
                    guard !dismissed.contains(duplicate.id) else { continue }
                    found.append(duplicate)
                    used.insert(other.id)
                }
            }
        }
        return found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The latest result of each test that was outside its range, newest
    /// first — the Summary's "Outside Range". Confirmed records only, as the
    /// rest of the Summary (F9).
    var latestOutOfRange: [LabTestHistory] {
        var confirmed = self
        confirmed.events = events.filter { !$0.isDraft }
        return confirmed.labTests
            .filter { $0.latest?.observation.isAbnormal == true }
            .sorted { ($0.latest?.date ?? DateValue(.distantPast)) > ($1.latest?.date ?? DateValue(.distantPast)) }
    }
}

// MARK: - Reading numbers off text

/// Numbers for the chart. The archive keeps values as printed (`<0.1`,
/// `negative`, `120/80`); only here are they read, and what does not read as a
/// number is shown in the table and left off the chart.
nonisolated enum LabValue {

    /// `5.4`, `5,4`, ` 12 ` → a number; `<0.1`, `negative`, `1:160` → `nil`.
    static func number(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard !trimmed.isEmpty, trimmed.allSatisfy({ $0.isNumber || $0 == "." || $0 == "-" }) else { return nil }
        return Double(trimmed)
    }

    /// `120/80` → (120, 80): systolic and diastolic.
    static func pair(_ text: String) -> (Double, Double)? {
        let parts = text.split(separator: "/").map(String.init)
        guard parts.count == 2, let a = number(parts[0]), let b = number(parts[1]) else { return nil }
        return (a, b)
    }

    /// The bounds of a printed range: `3.5–5.0`, `3,5 - 5,0`, `< 5.2`, `>1`.
    static func range(_ text: String?) -> (low: Double?, high: Double?)? {
        guard var t = text?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
        t = t.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "—", with: "-")
            .replacingOccurrences(of: "–", with: "-").replacingOccurrences(of: "...", with: "-")
        for (prefix, isUpper) in [("<=", true), ("≤", true), ("<", true), (">=", false), ("≥", false), (">", false)] where t.hasPrefix(prefix) {
            guard let value = number(String(t.dropFirst(prefix.count))) else { return nil }
            return isUpper ? (nil, value) : (value, nil)
        }
        // "3.5-5.0": split on the dash that is not a leading minus.
        let body = t.dropFirst()
        guard let dash = body.firstIndex(of: "-") else { return nil }
        let low = number(String(t[..<dash])), high = number(String(t[t.index(after: dash)...]))
        guard let low, let high, low <= high else { return nil }
        return (low, high)
    }
}
