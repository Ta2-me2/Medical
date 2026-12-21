import Foundation

/// One lab result: a named value with its units and the reference interval
/// printed beside it.
///
/// Format 3 keeps lab results as observations rather than as free tables, so
/// that one test can be followed across years and laboratories. The date and
/// the source document are the record's: an observation belongs to the record
/// that cites the form it was read from.
///
/// The value stays text, exactly as printed — `5.4`, `<0.1`, `negative`,
/// `1:160`. Parsing it into a number is a reading, and readings belong to the
/// screens that need them, not to the archive.
nonisolated struct LabObservation: Identifiable, Hashable, Codable, Sendable {

    var id = UUID()

    /// In English: what a doctor anywhere would call it.
    var name: String

    /// As printed on the form, in the form's language, when that differs.
    var originalName: String?

    var value: String
    var unit: String?

    /// As printed, e.g. `3.5–5.0` or `< 5.2`. Ranges differ by laboratory, age
    /// and method, so the one on the form is the only one that applies.
    var referenceRange: String?

    /// Set by a person, or by an assistant reading the form's own range — never
    /// by the app on its own (as with `ResultRow.isAbnormal`).
    var isAbnormal: Bool = false

    /// LOINC code, when known. Lets a report name the test in the doctor's
    /// language from a code list rather than from a translation.
    var loinc: String?

    /// The heading the result was printed under — "Complete blood count",
    /// "Lipid panel". Results that share one are shown together.
    var panel: String?

    init(
        id: UUID = UUID(),
        name: String,
        originalName: String? = nil,
        value: String,
        unit: String? = nil,
        referenceRange: String? = nil,
        isAbnormal: Bool = false,
        loinc: String? = nil,
        panel: String? = nil
    ) {
        self.id = id
        self.name = name
        self.originalName = originalName?.nilIfEmpty
        self.value = value
        self.unit = unit?.nilIfEmpty
        self.referenceRange = referenceRange?.nilIfEmpty
        self.isAbnormal = isAbnormal
        self.loinc = loinc?.nilIfEmpty
        self.panel = panel?.nilIfEmpty
    }

    var searchableText: String {
        [name, originalName ?? "", value, unit ?? "", referenceRange ?? "", loinc ?? "", panel ?? ""]
            .joined(separator: " ")
    }

    // MARK: - Tolerant decoding

    private enum CodingKeys: String, CodingKey {
        case id, name, originalName, value, unit, referenceRange, isAbnormal, loinc, panel
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, or: UUID())
        name = c.value(.name, or: "")
        originalName = c.value(.originalName)
        value = c.value(.value, or: "")
        unit = c.value(.unit)
        referenceRange = c.value(.referenceRange)
        isAbnormal = c.value(.isAbnormal, or: false)
        loinc = c.value(.loinc)
        panel = c.value(.panel)
    }
}

/// Between observations and the result tables the 1.0 screens draw and edit.
///
/// A table converts when it is plainly a lab form: every column is one of the
/// known kinds below, and among them are the test, the result and the
/// reference interval (`Test / Result / Unit(s) / Reference`, or without the
/// units column). Anything else — spirometry before and after, a list of
/// measurements, a column nobody here recognises — stays a table, untouched.
///
/// Going back, observations are grouped by `panel` into one table each, with
/// the same columns, so a table shown on screen and saved unchanged converts to
/// exactly the observations it came from.
nonisolated enum ObservationTables {

    enum Role: CaseIterable, Sendable {
        case name, value, unit, reference, originalName, loinc

        /// The heading a generated table uses for this column.
        var heading: String {
            switch self {
            case .name: "Test"
            case .value: "Result"
            case .unit: "Unit"
            case .reference: "Reference"
            case .originalName: "Original name"
            case .loinc: "LOINC"
            }
        }

        /// Headings read as this column, compared without case or trailing
        /// punctuation.
        var headings: Set<String> {
            switch self {
            case .name: ["test", "tests", "test name", "name", "parameter", "analyte", "indicator", "investigation"]
            case .value: ["result", "results", "value"]
            case .unit: ["unit", "units", "unit(s)"]
            case .reference: [
                "reference", "reference range", "reference interval", "reference values", "reference value",
                "ref range", "ref. range", "normal range", "normal values", "norm",
            ]
            case .originalName: ["original name", "original", "name on form"]
            case .loinc: ["loinc", "loinc code"]
            }
        }

        static func of(heading: String) -> Role? {
            var key = heading.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            while let last = key.last, last == ":" || last == "." { key.removeLast() }
            return allCases.first { $0.headings.contains(key) }
        }
    }

    /// The table's rows as observations, or `nil` when the table is not a lab
    /// form and must stay a table. Blank rows carry nothing and are dropped.
    /// Row ids become observation ids; the table's title becomes the panel.
    ///
    /// The table's note is not looked at: what happens to it is the caller's
    /// decision (see `MedicalEvent.saveResultTable`).
    static func observations(from table: ResultTable) -> [LabObservation]? {
        var roles: [Int: Role] = [:]
        for (index, heading) in table.columns.enumerated() {
            if let role = Role.of(heading: heading) {
                guard !roles.values.contains(role) else { return nil }
                roles[index] = role
            } else {
                // A column with no heading and nothing in it is a leftover from
                // editing, not information.
                let unused = heading.nilIfEmpty == nil
                    && table.rows.allSatisfy { $0.cells.indices.contains(index) ? $0.cells[index].nilIfEmpty == nil : true }
                guard unused else { return nil }
            }
        }
        let present = Set(roles.values)
        guard present.contains(.name), present.contains(.value), present.contains(.reference) else { return nil }

        // A row wider than the header holds text no column names. Converting
        // it would drop that text.
        for row in table.rows where row.cells.count > table.columns.count {
            guard row.cells[table.columns.count...].allSatisfy({ $0.nilIfEmpty == nil }) else { return nil }
        }

        func cell(_ row: ResultRow, _ role: Role) -> String? {
            guard let index = roles.first(where: { $0.value == role })?.key,
                  row.cells.indices.contains(index)
            else { return nil }
            return row.cells[index].nilIfEmpty
        }

        return table.rows.compactMap { row in
            guard !row.isBlank else { return nil }
            return LabObservation(
                id: row.id,
                name: cell(row, .name) ?? "",
                originalName: cell(row, .originalName),
                value: cell(row, .value) ?? "",
                unit: cell(row, .unit),
                referenceRange: cell(row, .reference),
                isAbnormal: row.isAbnormal,
                loinc: cell(row, .loinc),
                panel: table.title
            )
        }
    }

    /// Observations that share a panel, in the order the panels first appear.
    /// Each group's id is its first observation's id: stable while the group
    /// is shown, and the id its table carries on screen.
    static func groups(of observations: [LabObservation]) -> [(id: UUID, panel: String?, observations: [LabObservation])] {
        var order: [String] = []
        var grouped: [String: [LabObservation]] = [:]
        for observation in observations {
            let key = observation.panel ?? ""
            if grouped[key] == nil { order.append(key) }
            grouped[key, default: []].append(observation)
        }
        return order.compactMap { key in
            guard let members = grouped[key], let first = members.first else { return nil }
            return (first.id, key.nilIfEmpty, members)
        }
    }

    /// One table per panel, for the screens and the report that draw tables.
    static func tables(from observations: [LabObservation]) -> [ResultTable] {
        groups(of: observations).map { group in
            // Test, result and reference are always there: without them the
            // table would not convert back. The rest only when used.
            var roles: [Role] = [.name, .value]
            if group.observations.contains(where: { $0.unit != nil }) { roles.append(.unit) }
            roles.append(.reference)
            if group.observations.contains(where: { $0.originalName != nil }) { roles.append(.originalName) }
            if group.observations.contains(where: { $0.loinc != nil }) { roles.append(.loinc) }

            let rows = group.observations.map { observation in
                ResultRow(
                    id: observation.id,
                    cells: roles.map { role in
                        switch role {
                        case .name: observation.name
                        case .value: observation.value
                        case .unit: observation.unit ?? ""
                        case .reference: observation.referenceRange ?? ""
                        case .originalName: observation.originalName ?? ""
                        case .loinc: observation.loinc ?? ""
                        }
                    },
                    isAbnormal: observation.isAbnormal
                )
            }
            return ResultTable(id: group.id, title: group.panel ?? "", columns: roles.map(\.heading), rows: rows)
        }
    }
}
