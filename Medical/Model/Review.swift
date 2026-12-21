import Foundation

/// What the review screen does to the archive (SPEC F5, ROADMAP stage 7).
///
/// The screen edits a record in place, field by field, rather than on a copy
/// committed at the end. That is what lets an assistant keep improving a draft
/// while it is open: a change to one field never writes the others back
/// (DECISIONS п. 12, "known limitations"). Everything here is plain model code,
/// so the rules are checked without a window.
nonisolated extension Archive {

    // MARK: - The queue of drafts

    /// The drafts in the order they are checked: oldest first, as they arrived,
    /// then by the date of what happened. The same order every time, so "next"
    /// means the same thing on every visit.
    var reviewQueue: [MedicalEvent] {
        events.filter(\.isDraft).sorted {
            $0.createdAt == $1.createdAt ? $0.date < $1.date : $0.createdAt < $1.createdAt
        }
    }

    /// The draft to show after `id` leaves the queue: the one after it, or —
    /// when it was the last — the one before. `nil` when no other draft is left.
    func draft(after id: UUID) -> UUID? {
        let queue = reviewQueue.map(\.id)
        guard let index = queue.firstIndex(of: id) else { return queue.first }
        if index + 1 < queue.count { return queue[index + 1] }
        return index > 0 ? queue[index - 1] : nil
    }

    /// Marks a draft checked and says which draft comes next.
    ///
    /// A record without a title cannot be confirmed: every list in the app is
    /// headed by it. Confirming leaves the source as it was — who read the
    /// document stays on record after a person vouched for it.
    @discardableResult
    mutating func confirm(_ id: UUID, now: Date = .now) -> UUID? {
        guard let index = events.firstIndex(where: { $0.id == id }), events[index].isDraft,
              events[index].title.nilIfEmpty != nil
        else { return nil }
        let next = draft(after: id)
        tidy(id, now: now)
        events[index].state = .confirmed
        events[index].updatedAt = now
        return next
    }

    /// How many records wait for checking — the sidebar's badge.
    var draftCount: Int { events.count(where: \.isDraft) }

    /// Drops what was started and left empty — a diagnosis row with no name,
    /// a result with neither name nor value, a note with no text — and trims
    /// the title. Done when a person leaves a record or confirms it, not while
    /// they type: an empty row just added is about to be filled.
    mutating func tidy(_ id: UUID, now: Date = .now) {
        edit(id, now: now) { record in
            if let title = record.title.nilIfEmpty { record.title = title }
            record.summary = record.summary.trimmingCharacters(in: .whitespacesAndNewlines)
            if record.transcript.nilIfEmpty == nil { record.transcript = nil }
            record.diagnoses.removeAll { $0.name.nilIfEmpty == nil }
            record.medications.removeAll { $0.name.nilIfEmpty == nil }
            record.vaccinations.removeAll { $0.name.nilIfEmpty == nil }
            record.observations.removeAll { $0.name.nilIfEmpty == nil && $0.value.nilIfEmpty == nil }
            record.observations = record.observations.map(LabNames.tidied)
            record.orders.removeAll { $0.name.nilIfEmpty == nil }
            record.notes.removeAll { $0.body.nilIfEmpty == nil }
            record.translations = record.translations.filter { $0.value.nilIfEmpty != nil }
        }
    }

    /// Undoes `confirm`: the record waits for checking again.
    mutating func reopen(_ id: UUID, now: Date = .now) {
        guard let index = events.firstIndex(where: { $0.id == id }) else { return }
        events[index].state = .draft
        events[index].updatedAt = now
    }

    // MARK: - Manual drafts (SPEC С3)

    /// A record a person starts by hand: a draft, so it waits in the same
    /// queue an assistant's does until it is checked.
    ///
    /// From a document, the title is a tidied filename and the date the day it
    /// was imported — both wrong more often than right, both better starting
    /// points than nothing; the screen puts the scan beside them to correct.
    @discardableResult
    mutating func addManualDraft(citing documentID: UUID? = nil, for personID: UUID? = nil, now: Date = .now) -> UUID {
        let document = documentID.flatMap { self.document(id: $0) }
        // The person whose window it was started in, when the document is
        // theirs too (or there is none); otherwise the document's first owner.
        let chosen = personID.flatMap { self.person(id: $0)?.id }
        let owner: UUID = if let chosen, document.map({ belongs($0, to: chosen) }) ?? true {
            chosen
        } else {
            document.flatMap { owners(of: $0).first?.id } ?? primaryPersonID
        }
        let record = MedicalEvent(
            personID: owner,
            state: .draft,
            source: .human,
            date: DateValue(document?.importedAt ?? now, precision: .day),
            category: .other,
            title: document.map { Self.tidiedTitle($0.displayName) } ?? "New record",
            attachments: document.map { [DocumentReference(documentID: $0.id)] } ?? [],
            createdAt: now,
            updatedAt: now
        )
        events.append(record)
        return record.id
    }

    /// Turns `blood_test-2019.pdf` into `Blood test 2019`.
    static func tidiedTitle(_ filename: String) -> String {
        let base = (filename as NSString).deletingPathExtension
        let words = base
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .split(separator: " ")
            .joined(separator: " ")
        guard let first = words.first else { return "New record" }
        return first.uppercased() + words.dropFirst()
    }

    // MARK: - Editing one record

    /// Changes one record in place and stamps it. Every edit on the review
    /// screen goes through here, one field at a time.
    mutating func edit(_ id: UUID, now: Date = .now, _ change: (inout MedicalEvent) -> Void) {
        guard let index = events.firstIndex(where: { $0.id == id }) else { return }
        var record = events[index]
        change(&record)
        guard record != events[index] else { return }
        record.updatedAt = now
        events[index] = record
    }

    /// The doctor, by name: an existing one is reused, a new one added. Empty
    /// clears it. Called when a name is finished, not on every keystroke —
    /// otherwise every prefix typed would become a doctor.
    mutating func setDoctor(named name: String, for id: UUID, now: Date = .now) {
        guard let record = event(id: id) else { return }
        let doctorID = resolveDoctor(named: name.trimmingCharacters(in: .whitespacesAndNewlines), specialty: record.specialty)
        edit(id, now: now) { $0.doctorID = doctorID }
    }

    /// The clinic, by name, the same way. A new clinic takes `kind`.
    mutating func setClinic(named name: String, kind: Facility.Kind = .clinic, for id: UUID, now: Date = .now) {
        let facilityID = resolveFacility(named: name.trimmingCharacters(in: .whitespacesAndNewlines), kind: kind)
        edit(id, now: now) { $0.facilityID = facilityID }
    }

    /// What kind of place the record's clinic is.
    ///
    /// The kind belongs to the clinic, not to the record, so this changes it
    /// for every record of that clinic: the hospital that an assistant filed
    /// as a laboratory is a hospital everywhere once corrected.
    mutating func setFacilityKind(_ kind: Facility.Kind, for id: UUID) {
        guard let facilityID = event(id: id)?.facilityID,
              let index = facilities.firstIndex(where: { $0.id == facilityID })
        else { return }
        facilities[index].kind = kind
    }

    /// How many other records name this record's clinic.
    func otherRecords(sharingFacilityOf id: UUID) -> Int {
        guard let facilityID = event(id: id)?.facilityID else { return 0 }
        return events.count { $0.id != id && $0.facilityID == facilityID }
    }

    /// Tags from a comma-separated list, created as needed.
    mutating func setTags(_ text: String, for id: UUID, now: Date = .now) {
        let names = text.split(separator: ",").compactMap { $0.trimmingCharacters(in: .whitespaces).nilIfEmpty }
        let ids = resolveTags(named: names)
        edit(id, now: now) { $0.tagIDs = ids }
    }
}

// MARK: - Pasting lab results (SPEC С3)

nonisolated enum PastedLabResults {

    /// Lab results from text copied out of a spreadsheet, a PDF or a web page:
    /// one result per line, cells separated by tabs (or, failing that, by two
    /// or more spaces, or a semicolon).
    ///
    /// When the first line is a heading the table converter recognises
    /// (`Test / Result / Unit / Reference` and their synonyms), its columns say
    /// which cell is which. Otherwise the order is name, value, unit,
    /// reference. Lines without a value are dropped: a pasted section heading
    /// is not a result.
    static func parse(_ text: String, panel: String? = nil) -> [LabObservation] {
        let lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n")
            .map(String.init)
            .filter { $0.trimmingCharacters(in: .whitespaces).nilIfEmpty != nil }
        guard !lines.isEmpty else { return [] }

        let rows = lines.map(cells)
        var order: [ObservationTables.Role] = [.name, .value, .unit, .reference]
        var body = rows[...]
        let headingRoles = rows[0].map { ObservationTables.Role.of(heading: $0) }
        if headingRoles.allSatisfy({ $0 != nil }), headingRoles.contains(.name), headingRoles.contains(.value) {
            order = headingRoles.compactMap(\.self)
            body = rows.dropFirst()
        }

        return body.compactMap { row in
            func cell(_ role: ObservationTables.Role) -> String? {
                guard let index = order.firstIndex(of: role), row.indices.contains(index) else { return nil }
                return row[index].nilIfEmpty
            }
            guard let name = cell(.name), let value = cell(.value) else { return nil }
            return LabNames.tidied(LabObservation(
                name: name,
                originalName: cell(.originalName),
                value: value,
                unit: cell(.unit),
                referenceRange: cell(.reference),
                loinc: cell(.loinc),
                panel: panel?.nilIfEmpty
            ))
        }
    }

    /// The cells of pasted text, row by row; blank lines dropped.
    static func rows(_ text: String) -> [[String]] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n")
            .map(String.init)
            .filter { $0.trimmingCharacters(in: .whitespaces).nilIfEmpty != nil }
            .map(cells)
    }

    static func cells(_ line: String) -> [String] {
        let separated: [String]
        if line.contains("\t") {
            separated = line.components(separatedBy: "\t")
        } else if line.contains(";") {
            separated = line.components(separatedBy: ";")
        } else {
            separated = line.split(separator: /\s{2,}/).map(String.init)
        }
        return separated.map { $0.trimmingCharacters(in: .whitespaces) }
    }
}

// MARK: - Pasting into the results grid (AUDIT А-001)

nonisolated extension MedicalEvent {

    /// The columns of the results grid, in order.
    static let labGridRoles: [ObservationTables.Role] = [.name, .value, .unit, .reference]

    /// Pastes a block of cells into the results of one panel, as a
    /// spreadsheet does: the block's top-left cell lands on `row`, `column`
    /// (grid order: test, result, unit, reference); rows that exist are
    /// overwritten from that column on, rows past the end are added.
    ///
    /// A first line of headings the converter knows (`Test / Result / Unit /
    /// Reference` and synonyms) says which cell is which; the block then fills
    /// whole rows. Returns the ids of the results written.
    @discardableResult
    mutating func pasteLabCells(_ block: [[String]], panel: String?, row: Int?, column: Int) -> [UUID] {
        var block = block.filter { $0.contains { $0.nilIfEmpty != nil } }
        guard !block.isEmpty else { return [] }

        var mapping: [ObservationTables.Role?] = Self.labGridRoles.indices.map { index in
            let target = column + index
            return Self.labGridRoles.indices.contains(target) ? Self.labGridRoles[target] : nil
        }
        let headings = block[0].map { ObservationTables.Role.of(heading: $0) }
        if headings.allSatisfy({ $0 != nil }), headings.contains(.name), headings.contains(.value) {
            mapping = headings
            block.removeFirst()
        }

        let members = observations.indices.filter { observations[$0].panel == panel?.nilIfEmpty }
        var written: [UUID] = []
        for (offset, cells) in block.enumerated() {
            let target = (row ?? members.count) + offset
            var observation: LabObservation
            let existingIndex = members.indices.contains(target) ? members[target] : nil
            if let existingIndex {
                observation = observations[existingIndex]
            } else {
                observation = LabObservation(name: "", value: "", panel: panel)
            }
            for (index, cell) in cells.enumerated() where mapping.indices.contains(index) {
                guard let role = mapping[index] else { continue }
                let value = cell.trimmingCharacters(in: .whitespaces)
                switch role {
                case .name: observation.name = value
                case .value: observation.value = value
                case .unit: observation.unit = value.nilIfEmpty
                case .reference: observation.referenceRange = value.nilIfEmpty
                case .originalName: observation.originalName = value.nilIfEmpty
                case .loinc: observation.loinc = value.nilIfEmpty
                }
            }
            observation = LabNames.tidied(observation)
            if let existingIndex {
                observations[existingIndex] = observation
            } else {
                // After the panel's last result, so the panel stays together.
                let after = (observations.lastIndex { $0.panel == panel?.nilIfEmpty }).map { $0 + 1 } ?? observations.count
                observations.insert(observation, at: after)
            }
            written.append(observation.id)
        }
        return written
    }
}

nonisolated extension ResultTable {

    /// Pastes a block of cells into a free table at `row`, `column`: existing
    /// cells are overwritten, rows and columns are added as needed.
    mutating func paste(_ block: [[String]], row: Int?, column: Int) {
        let block = block.filter { $0.contains { $0.nilIfEmpty != nil } }
        guard !block.isEmpty else { return }
        let start = row ?? rows.count
        let width = column + (block.map(\.count).max() ?? 0)
        while columns.count < width { addColumn() }
        for (offset, cells) in block.enumerated() {
            let target = start + offset
            while rows.count <= target { addRow() }
            squareUp()
            for (index, cell) in cells.enumerated() {
                rows[target].cells[column + index] = cell.trimmingCharacters(in: .whitespaces)
            }
        }
    }
}
