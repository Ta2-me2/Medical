import SwiftUI

/// Names typed on the review screen that become archive entries — a doctor, a
/// clinic, tags — are held here while typed and written when finished
/// (Return, leaving the field, switching record, "Mark as Checked").
/// Written on every keystroke, each prefix would become a doctor of its own.
///
/// Page ranges are held the same way: `15-` is a range being typed, not one
/// to throw away.
@Observable
final class ReviewFormState {
    private(set) var recordID: UUID?
    var doctor = ""
    var clinic = ""
    var tags = ""
    var pageDrafts: [UUID: String] = [:]

    private var loaded = (doctor: "", clinic: "", tags: "")

    /// Shows a record's names. Whatever was being typed for the previous
    /// record is written first.
    func load(_ id: UUID?, from store: ArchiveStore) {
        guard id != recordID else { return }
        leave(store)
        recordID = id
        pageDrafts = [:]
        guard let id, let record = store.archive.event(id: id) else {
            loaded = ("", "", "")
            (doctor, clinic, tags) = loaded
            return
        }
        loaded = (
            store.archive.doctor(for: record)?.name ?? "",
            store.archive.facility(for: record)?.name ?? "",
            store.archive.tags(ids: record.tagIDs).map(\.name).joined(separator: ", ")
        )
        (doctor, clinic, tags) = loaded
    }

    /// Writes the names that changed since they were shown.
    func commit(to store: ArchiveStore) {
        guard let id = recordID, store.archive.event(id: id) != nil else { return }
        if doctor != loaded.doctor {
            let name = doctor
            store.update { $0.setDoctor(named: name, for: id) }
            loaded.doctor = doctor
        }
        if clinic != loaded.clinic {
            let name = clinic
            store.update { $0.setClinic(named: name, for: id) }
            loaded.clinic = clinic
        }
        if tags != loaded.tags {
            let text = tags
            store.update { $0.setTags(text, for: id) }
            loaded.tags = tags
        }
    }

    /// Leaving a record: names written, rows left empty dropped.
    func leave(_ store: ArchiveStore) {
        commit(to: store)
        // Only when there is something to drop: every update is a save.
        guard let id = recordID else { return }
        var tidied = store.archive
        tidied.tidy(id)
        if tidied.events != store.archive.events { store.update { $0.tidy(id) } }
    }

    /// Forgets the names, so the next `load` reads them afresh — after an
    /// undo, say, which puts the archive back underneath the screen.
    func reset() { recordID = nil }
}

// File scope: see `BoosterField` on nested types passed through bindings.
enum ReviewFocus: Hashable {
    case doctor, clinic, tags
}

/// Languages offered for the original and for translations. The archive takes
/// any ISO 639 code (an assistant may write one not listed); these are the
/// ones a person is likely to pick.
enum ReviewLanguages {
    static let common = ["en", "ru", "ka", "uk", "be", "hy", "az", "kk", "de", "fr", "es", "it", "pt", "pl", "tr", "he", "ar", "zh", "ja"]

    static func name(_ code: String) -> String {
        LanguageName.of(code)
    }
}

/// The right half of the review screen: every field of the record, edited in
/// place. Each change is written to the archive as it is made (see
/// `Archive.edit`), so nothing here is lost by switching records, and an
/// assistant's change to another field is never written over.
struct ReviewForm: View {
    @Environment(ArchiveStore.self) private var store

    let record: MedicalEvent
    @Bindable var state: ReviewFormState
    var onAttachFromLibrary: () -> Void
    var onImport: () -> Void

    @State private var editedTable: ResultTable?
    @State private var pasteFailed = false
    @FocusState private var focus: ReviewFocus?

    private var id: UUID { record.id }
    private var archive: Archive { store.archive }

    var body: some View {
        Form {
            recordSection
            placeSection
            summarySection
            originalSection
            diagnosesSection
            medicationsSection
            OrdersSection(record: record)
            AnswersSection(record: record)
            labSection
            tablesSection
            vaccinationsSection
            documentsSection
            notesSection
            tagsSection
        }
        .formStyle(.grouped)
        .onChange(of: focus) { old, _ in
            if old != nil { state.commit(to: store) }
        }
        .sheet(item: $editedTable) { table in
            ResultTableEditor(table: table) { saved in
                edit { $0.saveResultTable(saved) }
            }
        }
    }

    // MARK: - Writing

    private func edit(_ change: @escaping (inout MedicalEvent) -> Void) {
        let id = id
        store.update { $0.edit(id, change) }
    }

    private func binding<T>(_ keyPath: WritableKeyPath<MedicalEvent, T>) -> Binding<T> {
        let id = id, fallback = record[keyPath: keyPath]
        return Binding(
            get: { store.archive.event(id: id)?[keyPath: keyPath] ?? fallback },
            set: { value in store.update { $0.edit(id) { $0[keyPath: keyPath] = value } } }
        )
    }

    /// An optional text: empty is absent. Not trimmed while typing — a space
    /// typed before the next word must stay.
    private func text(_ keyPath: WritableKeyPath<MedicalEvent, String?>) -> Binding<String> {
        let id = id, fallback = record[keyPath: keyPath]
        return Binding(
            get: { (store.archive.event(id: id).map { $0[keyPath: keyPath] } ?? fallback) ?? "" },
            set: { value in store.update { $0.edit(id) { $0[keyPath: keyPath] = value.isEmpty ? nil : value } } }
        )
    }

    /// One element of a list in the record, by id.
    private func element<Item: Identifiable, Value>(
        _ list: WritableKeyPath<MedicalEvent, [Item]>, _ itemID: Item.ID, _ field: WritableKeyPath<Item, Value>, fallback: Value
    ) -> Binding<Value> where Item.ID == UUID {
        let id = id
        return Binding(
            get: {
                store.archive.event(id: id)?[keyPath: list].first { $0.id == itemID }?[keyPath: field] ?? fallback
            },
            set: { value in
                store.update { archive in
                    archive.edit(id) { record in
                        guard let index = record[keyPath: list].firstIndex(where: { $0.id == itemID }) else { return }
                        record[keyPath: list][index][keyPath: field] = value
                    }
                }
            }
        )
    }

    private func optionalElement<Item: Identifiable>(
        _ list: WritableKeyPath<MedicalEvent, [Item]>, _ itemID: Item.ID, _ field: WritableKeyPath<Item, String?>
    ) -> Binding<String> where Item.ID == UUID {
        let inner = element(list, itemID, field, fallback: nil)
        return Binding(get: { inner.wrappedValue ?? "" }, set: { inner.wrappedValue = $0.isEmpty ? nil : $0 })
    }

    private func removeButton(_ help: LocalizedStringResource, action: @escaping () -> Void) -> some View {
        RowActionButton(help: help, action: action)
    }

    // MARK: - Record

    private var recordSection: some View {
        Section {
            TextField("Title", text: binding(\.title), prompt: Text("What this record is"))

            LabeledContent("Date") {
                HStack(spacing: 8) {
                    DatePicker("Date", selection: dateBinding(\.date), displayedComponents: .date)
                        .labelsHidden()
                    Picker("Known Precision", selection: precisionBinding) {
                        ForEach(DateValue.Precision.allCases) { Text($0.title.localized()).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }

            Toggle("Lasted Some Time", isOn: Binding(
                get: { store.archive.event(id: id)?.endDate != nil },
                set: { on in edit { $0.endDate = on ? DateValue($0.date.date, precision: $0.date.precision) : nil } }
            ))
            if let end = record.endDate {
                LabeledContent("Until") {
                    DatePicker("Until", selection: Binding(
                        get: { store.archive.event(id: id)?.endDate?.date ?? end.date },
                        set: { date in edit { $0.endDate = DateValue(date, precision: $0.endDate?.precision ?? .day) } }
                    ), in: record.date.date..., displayedComponents: .date)
                    .labelsHidden()
                }
            }

            Picker("Category", selection: binding(\.category)) {
                ForEach(EventCategory.allCases) { Label($0.localizedTitle, systemImage: $0.symbol).tag($0) }
            }

            Picker("Specialty", selection: binding(\.specialty)) {
                Text("Not specified").tag(Specialty?.none)
                Divider()
                ForEach(Specialty.allCases) { Text($0.title.localized()).tag(Specialty?.some($0)) }
            }

            StatusPicker(status: binding(\.status))

            if archive.people.count > 1 {
                Picker("Person", selection: binding(\.personID)) {
                    ForEach(archive.people) { Text($0.displayName).tag(UUID?.some($0.id)) }
                }
            }
        }
    }

    private func dateBinding(_ keyPath: WritableKeyPath<MedicalEvent, DateValue>) -> Binding<Date> {
        let id = id, fallback = record[keyPath: keyPath]
        return Binding(
            get: { (store.archive.event(id: id)?[keyPath: keyPath] ?? fallback).date },
            set: { date in edit { $0[keyPath: keyPath] = DateValue(date, precision: $0[keyPath: keyPath].precision) } }
        )
    }

    private var precisionBinding: Binding<DateValue.Precision> {
        let id = id, fallback = record.date.precision
        return Binding(
            get: { store.archive.event(id: id)?.date.precision ?? fallback },
            set: { precision in edit { $0.date = DateValue($0.date.date, precision: precision) } }
        )
    }

    // MARK: - Doctor and clinic

    private var placeSection: some View {
        Section {
            TextField("Doctor", text: $state.doctor, prompt: Text("Name as printed"))
                .focused($focus, equals: .doctor)
                .onSubmit { state.commit(to: store) }
            TextField("Clinic", text: $state.clinic, prompt: Text("Clinic, laboratory or hospital"))
                .focused($focus, equals: .clinic)
                .onSubmit { state.commit(to: store) }
            Picker("Clinic Type", selection: Binding(
                get: { store.archive.facility(for: record)?.kind ?? .clinic },
                set: { kind in
                    let id = id
                    store.update { $0.setFacilityKind(kind, for: id) }
                }
            )) {
                ForEach(Facility.Kind.allCases) { Text($0.title.localized()).tag($0) }
            }
            .disabled(record.facilityID == nil)
        } footer: {
            let others = archive.otherRecords(sharingFacilityOf: id)
            if others > 0 {
                Text("The type belongs to the clinic: it changes in \(others) other records too.")
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
            }
        }
    }

    // MARK: - Summary and translations

    private var summarySection: some View {
        Section {
            TextEditor(text: binding(\.summary))
                .font(.body)
                .frame(minHeight: 90)
            ForEach(record.translations.keys.sorted(), id: \.self) { code in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(ReviewLanguages.name(code))
                            .font(.caption)
                            .foregroundStyle(Palette.secondaryText)
                        Spacer()
                        removeButton("Remove this translation") {
                            edit { $0.translations[code] = nil }
                        }
                    }
                    TextEditor(text: Binding(
                        get: { store.archive.event(id: id)?.translations[code] ?? "" },
                        set: { value in edit { $0.translations[code] = value } }
                    ))
                    .font(.body)
                    .frame(minHeight: 70)
                }
            }
            Menu("Add Translation") {
                ForEach(ReviewLanguages.common.filter { $0 != "en" && record.translations[$0] == nil }, id: \.self) { code in
                    Button(ReviewLanguages.name(code)) { edit { $0.translations[code] = "" } }
                }
            }
            .menuStyle(.button)
            .fixedSize()
        } header: {
            Text(LocalizedStringResource("Summary (record)", defaultValue: "Summary"))
        } footer: {
            Text("In English, for a doctor anywhere. A translation is the same summary in another language.")
                .font(.caption)
                .foregroundStyle(Palette.secondaryText)
        }
    }

    // MARK: - The original's text

    private var originalSection: some View {
        Section {
            Picker("Language", selection: binding(\.originalLanguage)) {
                Text("Not specified").tag(String?.none)
                Divider()
                let codes = ReviewLanguages.common + (record.originalLanguage.map { ReviewLanguages.common.contains($0) ? [] : [$0] } ?? [])
                ForEach(codes, id: \.self) { Text(ReviewLanguages.name($0)).tag(String?.some($0)) }
            }
            // Scrolls inside past a screenful: a two-page form is long, and
            // the sections after it should not be a long way down.
            TextEditor(text: text(\.transcript))
                .font(.body)
                .frame(minHeight: 140, maxHeight: 320)
        } header: {
            Text("Original Text")
        } footer: {
            Text("The document's text in its own language, as read off the scan.")
                .font(.caption)
                .foregroundStyle(Palette.secondaryText)
        }
    }

    // MARK: - Diagnoses and medications

    private var diagnosesSection: some View {
        Section("Diagnoses") {
            ForEach(record.diagnoses) { diagnosis in
                HStack(spacing: 8) {
                    TextField("Diagnosis", text: element(\.diagnoses, diagnosis.id, \.name, fallback: ""), prompt: Text("Diagnosis"), axis: .vertical)
                        .labelsHidden()
                    TextField("ICD-10", text: optionalElement(\.diagnoses, diagnosis.id, \.code), prompt: Text("ICD-10"))
                        .labelsHidden()
                        .font(.body.monospaced())
                        .frame(width: 80)
                    Picker("Status", selection: element(\.diagnoses, diagnosis.id, \.status, fallback: .active)) {
                        ForEach(Diagnosis.Status.allCases) { Text($0.title.localized()).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    removeButton("Remove this diagnosis") {
                        edit { $0.diagnoses.removeAll { $0.id == diagnosis.id } }
                    }
                }
            }
            Button("Add Diagnosis") { edit { $0.diagnoses.append(Diagnosis(name: "")) } }
        }
    }

    private var medicationsSection: some View {
        Section("Medications") {
            ForEach(record.medications) { medication in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        TextField("Medication", text: element(\.medications, medication.id, \.name, fallback: ""), prompt: Text("Medication"), axis: .vertical)
                            .labelsHidden()
                        removeButton("Remove this medication") {
                            edit { $0.medications.removeAll { $0.id == medication.id } }
                        }
                    }
                    HStack(spacing: 8) {
                        TextField("Dosage", text: optionalElement(\.medications, medication.id, \.dosage), prompt: Text("Dosage"))
                            .labelsHidden()
                        TextField("How often", text: optionalElement(\.medications, medication.id, \.frequency), prompt: Text("How often"))
                            .labelsHidden()
                        Toggle("Ongoing", isOn: element(\.medications, medication.id, \.isOngoing, fallback: false))
                            .toggleStyle(.checkbox)
                            .fixedSize()
                    }
                }
                .padding(.vertical, 2)
            }
            Button("Add Medication") { edit { $0.medications.append(Medication(name: "")) } }
        }
    }

    // MARK: - Lab results

    private var labSection: some View {
        Section {
            let groups = ObservationTables.groups(of: record.observations)
            // With no results yet, one empty grid to paste into.
            let shown: [(id: UUID, panel: String?, observations: [LabObservation])] = groups.isEmpty ? [(record.id, nil, [])] : groups
            ForEach(shown, id: \.id) { group in
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Panel", text: panelBinding(group.panel), prompt: Text("Panel, e.g. Complete blood count"))
                        .labelsHidden()
                        .textFieldStyle(.plain)
                        .font(.headline)
                        .disabled(group.observations.isEmpty)
                    labGrid(panel: group.panel, observations: group.observations)
                }
                .padding(.vertical, 2)
            }
            HStack(spacing: 12) {
                Button("Add Result") {
                    let panel = record.observations.last?.panel
                    edit { $0.observations.append(LabObservation(name: "", value: "", panel: panel)) }
                }
                Button("Paste Results") { pasteResults() }
                    .help("Rows copied from a table or a PDF: test, result, unit, reference, separated by tabs.")
                if pasteFailed {
                    Label("The clipboard has no rows with a test and a result.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .labelStyle(.tone(Palette.warning))
                }
            }
        } header: {
            let abnormal = record.observations.count(where: \.isAbnormal)
            let counts = [
                record.observations.isEmpty ? nil : record.observations.count.formatted(),
                abnormal > 0 ? String(localized: "\(abnormal) outside range") : nil,
            ].compactMap(\.self)
            Text(([String(localized: "Lab Results")] + counts).joined(separator: " · "))
        } footer: {
            Text("Type as in a spreadsheet: Tab and Return move on, ⌘V pastes a block of cells where the cursor is, Delete removes the selected rows.")
                .font(.caption)
                .foregroundStyle(Palette.secondaryText)
        }
    }

    /// One panel's results as a spreadsheet (AUDIT А-001): each cell is
    /// written to the archive as it is typed.
    private func labGrid(panel: String?, observations: [LabObservation]) -> some View {
        let showsOriginal = observations.contains { $0.originalName != nil }
        var columns: [SpreadsheetGrid.Column] = [
            .init(title: String(localized: "Test"), minWidth: 150, maxWidth: 340, placeholder: String(localized: "Test")),
            .init(title: String(localized: "Result"), minWidth: 56, maxWidth: 120),
            .init(title: String(localized: "Unit"), minWidth: 56, maxWidth: 110),
            .init(title: String(localized: "Reference"), minWidth: 76, maxWidth: 140),
            .init(title: String(localized: "Outside the reference range"), kind: .check),
        ]
        if showsOriginal { columns.append(.init(title: String(localized: "On the form"), minWidth: 100, maxWidth: 260)) }
        let rows = observations.map { o in
            SpreadsheetGrid.Row(
                id: o.id,
                cells: [o.name, o.value, o.unit ?? "", o.referenceRange ?? ""] + (showsOriginal ? [o.originalName ?? ""] : []),
                checks: [o.isAbnormal]
            )
        }
        return SpreadsheetGrid(
            columns: columns,
            rows: rows,
            onEdit: { rowID, column, text in
                edit { record in
                    guard let index = record.observations.firstIndex(where: { $0.id == rowID }) else { return }
                    switch column {
                    case 0: record.observations[index].name = text
                    case 1: record.observations[index].value = text
                    case 2: record.observations[index].unit = text.nilIfEmpty
                    case 3: record.observations[index].referenceRange = text.nilIfEmpty
                    default: record.observations[index].originalName = text.nilIfEmpty
                    }
                }
            },
            onCheck: { rowID, _, on in
                edit { record in
                    if let index = record.observations.firstIndex(where: { $0.id == rowID }) { record.observations[index].isAbnormal = on }
                }
            },
            onPaste: { row, column, block in
                edit { $0.pasteLabCells(block, panel: panel, row: row, column: min(column, 3)) }
            },
            onDelete: { ids in
                edit { $0.observations.removeAll { ids.contains($0.id) } }
            },
            onAddRow: {
                let added = LabObservation(name: "", value: "", panel: panel)
                edit { record in
                    let after = (record.observations.lastIndex { $0.panel == panel }).map { $0 + 1 } ?? record.observations.count
                    record.observations.insert(added, at: after)
                }
                return added.id
            }
        )
        .frame(height: SpreadsheetGrid.height(rows: rows.count))
    }

    /// Renames a panel: every result printed under it moves together.
    private func panelBinding(_ panel: String?) -> Binding<String> {
        let id = id
        return Binding(
            get: { panel ?? "" },
            set: { value in
                store.update { archive in
                    archive.edit(id) { record in
                        for index in record.observations.indices where record.observations[index].panel == panel {
                            record.observations[index].panel = value.isEmpty ? nil : value
                        }
                    }
                }
            }
        )
    }

    private func pasteResults() {
        let text = NSPasteboard.general.string(forType: .string) ?? ""
        let pasted = PastedLabResults.parse(text, panel: record.observations.last?.panel)
        pasteFailed = pasted.isEmpty
        guard !pasted.isEmpty else { return }
        edit { $0.observations.append(contentsOf: pasted) }
    }

    // MARK: - Other tables

    private var tablesSection: some View {
        Section {
            ForEach(record.tables) { table in
                ResultTableView(table: table) {
                    editedTable = table
                } onDelete: {
                    edit { $0.removeResultTable(id: table.id) }
                }
            }
            Button("Add Table") { editedTable = ResultTable(title: "", columns: ["Measurement", "Value", "Unit"], rows: []) }
        } header: {
            Text("Other Tables")
        } footer: {
            Text("Measurements and findings that are not lab results.")
                .font(.caption)
                .foregroundStyle(Palette.secondaryText)
        }
    }

    // MARK: - Vaccinations

    private var vaccinationsSection: some View {
        Section("Vaccinations") {
            ForEach(record.vaccinations) { vaccination in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        TextField("Vaccine", text: element(\.vaccinations, vaccination.id, \.name, fallback: ""), prompt: Text("Vaccine"))
                            .labelsHidden()
                        removeButton("Remove this dose") {
                            edit { $0.vaccinations.removeAll { $0.id == vaccination.id } }
                        }
                    }
                    HStack(spacing: 8) {
                        TextField("Manufacturer", text: optionalElement(\.vaccinations, vaccination.id, \.manufacturer), prompt: Text("Manufacturer"))
                            .labelsHidden()
                        TextField("Dose", text: optionalElement(\.vaccinations, vaccination.id, \.dose), prompt: Text("Dose"))
                            .labelsHidden()
                            .frame(width: 90)
                        TextField("Batch", text: optionalElement(\.vaccinations, vaccination.id, \.batchNumber), prompt: Text("Batch"))
                            .labelsHidden()
                            .frame(width: 110)
                    }
                    BoosterField(schedule: element(\.vaccinations, vaccination.id, \.booster, fallback: nil))
                }
                .padding(.vertical, 2)
            }
            Button("Add Vaccination") { edit { $0.vaccinations.append(Vaccination(name: "")) } }
        }
    }

    // MARK: - Documents

    private var documentsSection: some View {
        Section {
            ForEach(archive.attachments(for: record)) { attachment in
                attachmentRow(attachment)
            }
            HStack(spacing: 12) {
                Button("Attach from Library…", action: onAttachFromLibrary)
                Button("Import a File…", action: onImport)
            }
        } header: {
            Text("Documents")
        } footer: {
            Text("Leave pages empty for the whole document, or name the pages this record is about, such as 15-17, 42-43, 58.")
                .font(.caption)
                .foregroundStyle(Palette.secondaryText)
        }
    }

    private func attachmentRow(_ attachment: AttachedDocument) -> some View {
        let referenceID = attachment.reference.id
        let typed = state.pageDrafts[referenceID] ?? attachment.reference.pages.storedText
        let isValid = PageSelection.parse(typed) != nil

        return HStack(spacing: 10) {
            Image(systemName: attachment.document.kind.symbol)
                .foregroundStyle(Palette.secondaryText)
            VStack(alignment: .leading, spacing: 1) {
                Text(attachment.document.displayName).lineLimit(1)
                Text([attachment.document.fileExtension, attachment.document.pageCountText].compactMap(\.self).joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
            }
            Spacer(minLength: 8)
            if !isValid {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Palette.warning)
                    .help("Not a page range")
            }
            TextField("Pages", text: Binding(
                get: { state.pageDrafts[referenceID] ?? attachment.reference.pages.storedText },
                set: { text in
                    state.pageDrafts[referenceID] = text
                    // Only what parses is written; half-typed input waits here.
                    if let pages = PageSelection.parse(text) {
                        edit { record in
                            if let index = record.attachments.firstIndex(where: { $0.id == referenceID }) {
                                record.attachments[index].pages = pages
                            }
                        }
                    }
                }
            ), prompt: Text("All pages"))
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .frame(width: 110)
            removeButton("Detach this document") {
                edit { $0.attachments.removeAll { $0.id == referenceID } }
            }
        }
    }

    // MARK: - Notes and tags

    private var notesSection: some View {
        Section("Notes") {
            ForEach(record.notes) { note in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        TextField("Title", text: optionalElement(\.notes, note.id, \.title), prompt: Text("Title (optional)"))
                            .labelsHidden()
                            .textFieldStyle(.plain)
                            .font(.headline)
                        removeButton("Delete this note") {
                            edit { $0.notes.removeAll { $0.id == note.id } }
                        }
                    }
                    TextEditor(text: element(\.notes, note.id, \.body, fallback: ""))
                        .font(.body)
                        .frame(minHeight: 60)
                }
            }
            Button("Add Note") { edit { $0.notes.append(Note(body: "")) } }
        }
    }

    private var tagsSection: some View {
        Section {
            TextField("Tags", text: $state.tags, prompt: Text("Comma-separated"))
                .focused($focus, equals: .tags)
                .onSubmit { state.commit(to: store) }
        }
    }
}
