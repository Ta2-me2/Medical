import SwiftUI

/// Everything recorded about one event, in the order a person reads it:
/// what happened, what was found, what was prescribed, what was filed.
struct EventDetailView: View {
    @Environment(ArchiveStore.self) private var store
    @Environment(Router.self) private var router

    let eventID: UUID

    @State private var isAddingNote = false
    @State private var noteDraft = ""
    @State private var isConfirmingDelete = false
    @State private var previewedDocument: StoredDocument?
    @State private var editedTable: ResultTable?
    @State private var editedTableIsNew = false
    @State private var deletedTable: (eventID: UUID, table: ResultTable)?
    @State private var editedNote: Note?
    @State private var deletedNote: (eventID: UUID, note: Note)?

    var body: some View {
        Group {
            if let event = store.archive.event(id: eventID) {
                content(for: event)
            } else {
                ContentUnavailableView(
                    "Record Not Found",
                    systemImage: "questionmark.folder",
                    description: Text("It may have been deleted from the archive.")
                )
            }
        }
        .background(Palette.page)
        .navigationTitle(store.archive.event(id: eventID)?.title ?? String(localized: "Record"))
    }

    private func content(for event: MedicalEvent) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.sectionSpacing) {
                header(event)
                summary(event)
                translations(event)
                diagnoses(event)
                medications(event)
                orders(event)
                vaccinations(event)
                results(event)
                documents(event)
                notes(event)
                tags(event)
            }
            .frame(maxWidth: Metrics.readableWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
            .pageInsets()
        }
        .toolbar {
            ToolbarItem(id: "event.status") {
                Menu {
                    StatusPicker(status: Binding(
                        get: { event.status },
                        set: { newStatus in
                            store.update { $0.setStatus(newStatus, forEvent: event.id) }
                        }
                    ))
                    .pickerStyle(.inline)
                } label: {
                    Label {
                        Text("Status")
                    } icon: {
                        Image(systemName: "circle.fill")
                            .foregroundStyle(event.status.color)
                    }
                }
                .menuIndicator(.hidden)
                .help("Status")
            }

            ToolbarItem(id: "event.pin") {
                Button {
                    store.update { $0.setPinned(!event.isPinned, forEvent: event.id) }
                } label: {
                    Label(
                        event.isPinned ? "Unpin" : "Pin",
                        systemImage: event.isPinned ? "pin.fill" : "pin"
                    )
                }
                .help(event.isPinned ? "Unpin" : "Pin")
            }

            ToolbarItem(id: "event.edit") {
                Button {
                    router.edit(eventID: event.id)
                } label: {
                    // A draft is checked on the same screen it is edited on.
                    Label {
                        event.isDraft ? Text(LocalizedStringResource("Review (button)", defaultValue: "Review")) : Text("Edit")
                    } icon: {
                        Image(systemName: event.isDraft ? "checklist" : "pencil")
                    }
                }
                .help(event.isDraft ? Text(LocalizedStringResource("Review (button)", defaultValue: "Review")) : Text("Edit"))
            }

            ToolbarItem(id: "event.addNote") {
                Button {
                    noteDraft = ""
                    isAddingNote = true
                } label: {
                    Label("Add Note", systemImage: "note.text.badge.plus")
                }
                .help("Add Note")
            }
            ToolbarItem(id: "event.delete") {
                Button(role: .destructive) {
                    isConfirmingDelete = true
                } label: {
                    Label("Delete Record", systemImage: "trash")
                }
                .help("Delete Record")
            }
        }
        .sheet(isPresented: $isAddingNote) {
            NoteComposer(title: "New Note", text: $noteDraft) {
                addNote(to: event)
            }
        }
        .sheet(item: $editedNote) { note in
            NoteEditor(note: note) { updated in
                store.update { archive in
                    guard let index = archive.events.firstIndex(where: { $0.id == event.id }),
                          let noteIndex = archive.events[index].notes.firstIndex(where: { $0.id == note.id })
                    else { return }
                    archive.events[index].notes[noteIndex] = updated
                    archive.events[index].updatedAt = .now
                }
            }
        }
        .sheet(item: $previewedDocument) { document in
            DocumentDetailSheet(documentID: document.id)
        }
        .sheet(item: $editedTable) { table in
            ResultTableEditor(table: table) { saved in
                store.update { archive in
                    guard let index = archive.events.firstIndex(where: { $0.id == event.id }) else { return }
                    // Lab tables are stored as observations; see `saveResultTable`.
                    archive.events[index].saveResultTable(saved)
                }
            }
        }
        .confirmationDialog(
            "Delete this table?",
            isPresented: Binding(get: { deletedTable != nil }, set: { if !$0 { deletedTable = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete Table", role: .destructive) {
                if let pending = deletedTable {
                    store.update { archive in
                        guard let index = archive.events.firstIndex(where: { $0.id == pending.eventID })
                        else { return }
                        archive.events[index].removeResultTable(id: pending.table.id)
                    }
                }
                deletedTable = nil
            }
            Button("Cancel", role: .cancel) { deletedTable = nil }
        } message: {
            Text("“\(deletedTable?.table.displayTitle ?? "")” and everything typed into it will be removed from this record.")
        }
        .confirmationDialog(
            "Delete this note?",
            isPresented: Binding(get: { deletedNote != nil }, set: { if !$0 { deletedNote = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete Note", role: .destructive) {
                if let pending = deletedNote {
                    store.update { archive in
                        guard let index = archive.events.firstIndex(where: { $0.id == pending.eventID })
                        else { return }
                        archive.events[index].notes.removeAll { $0.id == pending.note.id }
                        archive.events[index].updatedAt = .now
                    }
                }
                deletedNote = nil
            }
            Button("Cancel", role: .cancel) { deletedNote = nil }
        }
        .confirmationDialog(
            "Delete this record?",
            isPresented: $isConfirmingDelete,
            titleVisibility: .visible
        ) {
            Button("Delete Record", role: .destructive) {
                store.deleteEvent(id: event.id)
                router.path.removeLast()
            }
        } message: {
            Text("Its notes and tables go with it. Its documents stay in the library.")
        }
    }

    // MARK: - Sections

    private func header(_ event: MedicalEvent) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                CategoryLabel(category: event.category)
                if let specialty = event.specialty {
                    Text("·").foregroundStyle(Palette.tertiaryText)
                    Text(specialty.title.localized())
                        .font(.caption)
                        .foregroundStyle(Palette.secondaryText)
                }
                Spacer(minLength: 12)
                if event.isDraft {
                    DraftChip(source: event.source)
                    Text(event.source.localizedTitle)
                        .font(.caption)
                        .foregroundStyle(Palette.secondaryText)
                }
                StatusLabel(status: event.status, forcesLabel: true)
            }

            Text(event.title)
                .font(.largeTitle.weight(.semibold))

            HStack(spacing: 8) {
                Text(event.dateRangeDescription)
                if let attribution = store.archive.attribution(for: event) {
                    Text("·").foregroundStyle(Palette.tertiaryText)
                    Text(attribution)
                }
            }
            .font(.callout)
            .foregroundStyle(Palette.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func summary(_ event: MedicalEvent) -> some View {
        if let text = event.summary.nilIfEmpty {
            Text(text)
                .font(.body)
                .lineSpacing(3)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func translations(_ event: MedicalEvent) -> some View {
        if !event.translations.isEmpty {
            section("Translations") {
                GroupedRows {
                    let keys = event.translations.keys.sorted()
                    ForEach(Array(keys.enumerated()), id: \.element) { index, code in
                        GroupedRow(showsDivider: index < keys.count - 1) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(LanguageName.of(code))
                                    .font(.caption)
                                    .foregroundStyle(Palette.secondaryText)
                                Text(event.translations[code] ?? "")
                                    .textSelection(.enabled)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                Button("Edit Translations…") { router.edit(eventID: event.id) }
                    .buttonStyle(.link)
            }
        }
    }

    @ViewBuilder
    private func diagnoses(_ event: MedicalEvent) -> some View {
        if !event.diagnoses.isEmpty {
            section("Diagnoses") {
                GroupedRows {
                    ForEach(Array(event.diagnoses.enumerated()), id: \.element.id) { index, diagnosis in
                        GroupedRow(showsDivider: index < event.diagnoses.count - 1) {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(diagnosis.name)
                                    if let code = diagnosis.code {
                                        Text(code)
                                            .font(.caption.monospaced())
                                            .foregroundStyle(Palette.secondaryText)
                                    }
                                }
                                Spacer(minLength: 12)
                                Chip(text: diagnosis.status.title.localized(), tint: diagnosis.status.color)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func medications(_ event: MedicalEvent) -> some View {
        if !event.medications.isEmpty {
            section("Medications") {
                GroupedRows {
                    ForEach(Array(event.medications.enumerated()), id: \.element.id) { index, medication in
                        GroupedRow(showsDivider: index < event.medications.count - 1) {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(medication.name)
                                    if !medication.summary.isEmpty {
                                        Text(medication.summary)
                                            .font(.caption)
                                            .foregroundStyle(Palette.secondaryText)
                                    }
                                }
                                Spacer(minLength: 12)
                                if medication.isOngoing {
                                    Chip("Ongoing", tint: Palette.complete)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// What was ordered at this visit and what came of it; and, on a result,
    /// which order it answers.
    @ViewBuilder
    private func orders(_ event: MedicalEvent) -> some View {
        if !event.orders.isEmpty {
            section("Ordered") {
                GroupedRows {
                    let owner = store.archive.focused(on: store.archive.ownerID(of: event))
                    let items = owner.careItems().filter { $0.recordID == event.id }
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        GroupedRow(showsDivider: index < items.count - 1) { orderRow(item) }
                    }
                }
            }
        }
        let answered = event.answers.compactMap { store.archive.order(id: $0) }
        if !answered.isEmpty {
            section("Result of an Order") {
                GroupedRows {
                    ForEach(Array(answered.enumerated()), id: \.element.order.id) { index, found in
                        GroupedRow(showsDivider: index < answered.count - 1) {
                            Button { router.open(event: found.record.id) } label: {
                                HStack(spacing: 10) {
                                    Text(found.order.name)
                                    Spacer(minLength: 12)
                                    Text("\(found.record.title) · \(found.record.date.medium)")
                                        .font(.caption)
                                        .foregroundStyle(Palette.secondaryText)
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func orderRow(_ item: CareItem) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.order.kind.symbol)
                .foregroundStyle(Palette.secondaryText)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.order.name)
                if let detail = [item.order.originalName, item.order.timing, item.order.repeatText?.lowercased(), item.order.notes]
                    .compactMap(\.self).nilIfEmptyJoined {
                    Text(detail).font(.caption).foregroundStyle(Palette.secondaryText)
                }
                ForEach(item.results) { result in
                    Button("\(result.title) · \(result.date.medium)") { router.open(event: result.id) }
                        .buttonStyle(.link)
                        .font(.caption)
                }
            }
            Spacer(minLength: 12)
            OrderStateLabel(item: item)
            OrderMenu(item: item)
        }
    }

    @ViewBuilder
    private func vaccinations(_ event: MedicalEvent) -> some View {
        if !event.vaccinations.isEmpty {
            section("Vaccinations") {
                VStack(spacing: Metrics.rowSpacing) {
                    ForEach(event.vaccinations) { vaccination in
                        VaccinationCard(
                            vaccination: vaccination,
                            heading: vaccination.name,
                            date: event.date
                        )
                    }
                }
            }
        }
    }

    /// The tables the owner has typed out. The reason this record is worth
    /// handing to anyone.
    @ViewBuilder
    private func results(_ event: MedicalEvent) -> some View {
        VStack(alignment: .leading, spacing: Metrics.headerSpacing) {
            SectionHeader("Results") {
                Button("Add Table") {
                    editedTable = ResultTable()
                    editedTableIsNew = true
                }
                .buttonStyle(.link)
                .font(.subheadline)
            }

            let tables = event.resultTables
            if tables.isEmpty {
                GroupedRows {
                    GroupedRow(showsDivider: false) {
                        Text("Numbers from the document, typed in English, for the doctor’s report.")
                            .foregroundStyle(Palette.secondaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: Metrics.sectionSpacing) {
                    ForEach(tables) { table in
                        ResultTableView(table: table) {
                            editedTable = table
                            editedTableIsNew = false
                        } onDelete: {
                            deletedTable = (event.id, table)
                        }
                        .contextMenu {
                            Button("Edit Table…") {
                                editedTable = table
                                editedTableIsNew = false
                            }
                            Button("Delete Table…", role: .destructive) {
                                deletedTable = (event.id, table)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func documents(_ event: MedicalEvent) -> some View {
        let attached = store.archive.attachments(for: event)
        if !attached.isEmpty {
            section("Source Documents") {
                GroupedRows {
                    ForEach(Array(attached.enumerated()), id: \.element.id) { index, attachment in
                        GroupedRow(showsDivider: index < attached.count - 1) {
                            Button {
                                previewedDocument = attachment.document
                            } label: {
                                // The pages this record uses, and whether other
                                // records use the same file, so detaching is
                                // never a surprise.
                                DocumentRow(
                                    document: attachment.document,
                                    pages: attachment.reference.pages,
                                    usage: sharedUsage(of: attachment.document, excluding: event)
                                )
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Detach from This Record") {
                                    store.update { $0.detach(referenceID: attachment.reference.id, from: event.id) }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// `also in 2 other records`, or nothing when this is the only one.
    private func sharedUsage(of document: StoredDocument, excluding event: MedicalEvent) -> String? {
        let others = store.archive.events(using: document.id).filter { $0.id != event.id }
        guard !others.isEmpty else { return nil }
        return String(localized: "also in \(others.count) other records")
    }

    @ViewBuilder
    private func notes(_ event: MedicalEvent) -> some View {
        if !event.notes.isEmpty {
            section("Notes") {
                VStack(spacing: Metrics.rowSpacing) {
                    ForEach(event.notes) { note in
                        NoteCard(note: note) {
                            editedNote = note
                        } onDelete: {
                            deletedNote = (event.id, note)
                        }
                        .contextMenu {
                            Button("Edit Note…") { editedNote = note }
                            Button("Delete Note…", role: .destructive) {
                                deletedNote = (event.id, note)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func tags(_ event: MedicalEvent) -> some View {
        let eventTags = store.archive.tags(ids: event.tagIDs)
        if !eventTags.isEmpty {
            section("Tags") {
                HStack(spacing: 6) {
                    ForEach(eventTags) { tag in
                        Chip(text: tag.name)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func section<Content: View>(_ title: LocalizedStringResource, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Metrics.headerSpacing) {
            SectionHeader(title)
            content()
        }
    }

    // MARK: - Actions

    private func addNote(to event: MedicalEvent) {
        guard let body = noteDraft.nilIfEmpty else { return }
        store.update { archive in
            guard let index = archive.events.firstIndex(where: { $0.id == event.id }) else { return }
            archive.events[index].notes.append(Note(body: body))
            archive.events[index].updatedAt = .now
        }
        noteDraft = ""
    }
}

/// A note card with its own controls.
///
/// The same reasoning as the result tables: an entry the owner typed must be
/// visibly changeable, or they will assume it is not.
struct NoteCard: View {
    let note: Note
    var onEdit: () -> Void
    var onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(note.shownTitle)
                    .font(.headline)
                    .textSelection(.enabled)

                Spacer(minLength: 8)

                Button("Edit", action: onEdit)
                    .buttonStyle(.link)
                    .font(.subheadline)

                RowActionButton(symbol: "trash", help: "Delete this note", action: onDelete)
            }

            if let rest = note.previewBelowTitle {
                Text(rest)
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondaryText)
                    .textSelection(.enabled)
            }

            Text(stamp)
                .font(.caption)
                .foregroundStyle(Palette.secondaryText)
        }
        .cardSurface()
    }

    /// Says when it was last touched once that stops being when it was written.
    private var stamp: String {
        let written = note.createdAt.formatted(date: .abbreviated, time: .shortened)
        guard note.updatedAt.timeIntervalSince(note.createdAt) > 60 else { return written }
        let edited = note.updatedAt.formatted(date: .abbreviated, time: .shortened)
        return String(localized: "\(written) · edited \(edited)")
    }
}

/// Writing a note. Plain text on purpose — rich text is one more format to
/// still be able to open in thirty years.
struct NoteComposer: View {
    @Environment(\.dismiss) private var dismiss

    var title: LocalizedStringResource = "New Note"
    @Binding var text: String
    /// What the field opened with, so quitting knows whether anything is new.
    var original = ""
    var onSave: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.headline)

            TextEditor(text: $text)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: 200)
                .background(Palette.card, in: .rect(cornerRadius: Metrics.smallRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Metrics.smallRadius, style: .continuous)
                        .strokeBorder(Palette.separator, lineWidth: 1)
                }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Save") {
                    onSave()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(text.nilIfEmpty == nil)
            }
        }
        .padding(20)
        .frame(width: 460)
        .holdsUnsavedInput(text != original)
    }
}

/// Editing an existing note. Works on a copy, so an abandoned edit changes
/// nothing, and stamps `updatedAt` only when the text actually differs.
struct NoteEditor: View {
    @Environment(\.dismiss) private var dismiss

    let note: Note
    var onSave: (Note) -> Void

    @State private var text: String

    init(note: Note, onSave: @escaping (Note) -> Void) {
        self.note = note
        self.onSave = onSave
        _text = State(initialValue: note.body)
    }

    var body: some View {
        NoteComposer(title: "Edit Note", text: $text, original: note.body) {
            guard let body = text.nilIfEmpty, body != note.body else { return }
            var updated = note
            updated.body = body
            updated.updatedAt = .now
            onSave(updated)
        }
    }
}
