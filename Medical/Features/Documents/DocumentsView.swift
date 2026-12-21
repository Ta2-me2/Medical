import SwiftUI
import UniformTypeIdentifiers

/// Every original the chosen person has, in one list (SPEC F3).
///
/// 2.0 merges the Inbox and the document library of 1.0: they showed the same
/// documents through different filters. What is still to be read is the
/// default view while there is any; otherwise everything, newest first.
///
/// A row has to say which document it is without opening it (AUDIT А-003): a
/// scanner names every file "Scanned Document 17", so the row leads with what
/// the archive knows — the record that cites it, its type, date, clinic and
/// person — and a picture of the first page, with the filename underneath.
struct DocumentsView: View {
    @Environment(ArchiveStore.self) private var store
    @Environment(Router.self) private var router

    @State private var model = DocumentListModel()
    @State private var importer = DocumentImporter()
    @State private var isChoosingFiles = false
    @State private var opened: StoredDocument?
    @State private var renaming: StoredDocument?
    @State private var removal: DocumentRemoval?

    var body: some View {
        let archive = store.shown
        let scope = model.scope ?? DocumentListModel.defaultScope(in: archive)
        let groups = model.groups(from: archive, scope: scope)

        VStack(spacing: 0) {
            scopeBar(archive, scope: scope)

            if importer.isImporting || importer.importedCount != nil {
                ImportBanner(importer: importer)
            }

            if store.incoming.arrival != nil || !store.incoming.failures.isEmpty {
                IncomingBanner(incoming: store.incoming) { router.isSettingUpIncoming = true }
            }

            if archive.documents.isEmpty {
                empty
            } else if groups.isEmpty {
                nothingInScope(scope)
            } else {
                list(groups, archive: archive)
            }
        }
        .background(Palette.page)
        .navigationTitle("Documents")
        .toolbar { toolbar }
        .dropDestination(for: URL.self) { urls, _ in
            importFiles(urls)
            return true
        }
        .fileImporter(
            isPresented: $isChoosingFiles,
            allowedContentTypes: [.pdf, .image, .tiff, .heic],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result { importFiles(urls) }
        }
        .sheet(item: $opened) { document in
            DocumentDetailSheet(documentID: document.id)
        }
        .sheet(item: $renaming) { document in
            DocumentRenameSheet(document: document) { newTitle in
                store.update { $0.setTitle(newTitle, forDocument: document.id) }
            }
        }
        .documentRemoval($removal, store: store)
        .onChange(of: router.pendingImport, initial: true) { _, isPending in
            if isPending {
                router.pendingImport = false
                isChoosingFiles = true
            }
        }
        .onChange(of: router.pendingDeviceFiles, initial: true) { _, files in
            guard !files.isEmpty else { return }
            router.pendingDeviceFiles = []
            importFiles(files, thenRemove: true)
        }
        .onChange(of: store.incoming.arrival) { _, arrival in
            // What arrives from the phone is unread: show it.
            if arrival != nil { model.scope = .notProcessed }
        }
        .onChange(of: router.pendingDocumentScope, initial: true) { _, scope in
            if let scope {
                router.pendingDocumentScope = nil
                model.scope = scope
            }
        }
        // Someone else's documents are a different list: start it afresh.
        .onChange(of: store.person.id) {
            model.scope = nil
            model.selection = []
        }
    }

    // MARK: - Chrome

    private func scopeBar(_ archive: Archive, scope: DocumentScope) -> some View {
        let counts = archive.documentStatusCounts
        return FilterBar(searchText: $model.searchText, prompt: "Filter by name, record or clinic") {
            let picker = Picker("Show", selection: Binding(get: { scope }, set: { model.scope = $0 })) {
                ForEach(DocumentScope.allCases) { option in
                    let count = option.status.map { counts[$0] ?? 0 } ?? archive.documents.count
                    Text("\(option.title) \(count)").tag(option)
                }
            }
            .labelsHidden()
            .fixedSize()

            // Four segments in Russian are wider than the smallest window.
            ViewThatFits(in: .horizontal) {
                picker.pickerStyle(.segmented)
                picker.pickerStyle(.menu)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if !model.selection.isEmpty {
            ToolbarItem(id: "documents.remove") {
                Button(role: .destructive) {
                    removal = removalRequest(for: model.selection)
                } label: {
                    Label("Remove", systemImage: "trash")
                }
                .help("Remove")
            }
        }

        ToolbarItem(id: "documents.iphone") {
            Button {
                router.isSettingUpIncoming = true
            } label: {
                Label("Add from iPhone", systemImage: "iphone.and.arrow.forward")
            }
            .help("Add pages from an iPhone: incoming folder, shortcut, camera")
        }

        ToolbarItem(id: "documents.import") {
            Button {
                isChoosingFiles = true
            } label: {
                Label("Import", systemImage: "arrow.down.document")
            }
            .help("Import documents for \(store.person.shownName)")
        }
    }

    // MARK: - List

    private func list(_ groups: [DocumentListModel.Group], archive: Archive) -> some View {
        let showsPeople = archive.people.count > 1
        let records = groups.flatMap(\.rows)

        return List(selection: $model.selection) {
            ForEach(groups) { group in
                Section(group.title) {
                    ForEach(group.rows) { row in
                        DocumentListRow(
                            row: row,
                            url: store.fileURL(for: row.record.document),
                            showsPeople: showsPeople
                        ) {
                            router.newRecord(from: row.record.document.id)
                        } onOpenRecord: { eventID in
                            open(eventID, in: archive)
                        } onUnarchive: {
                            store.update { $0.setArchived(false, forDocument: row.id) }
                        }
                        .tag(row.id)
                    }
                }
            }
        }
        .listStyle(.inset)
        .contextMenu(forSelectionType: UUID.self) { ids in
            menu(for: ids, in: records, archive: archive)
        } primaryAction: { ids in
            if let row = records.first(where: { ids.contains($0.id) }) {
                opened = row.record.document
            }
        }
    }

    /// A draft opens where drafts are checked; a checked record, as a page.
    private func open(_ eventID: UUID, in archive: Archive) {
        if archive.event(id: eventID)?.isDraft == true {
            router.review(eventID)
        } else {
            router.open(event: eventID)
        }
    }

    @ViewBuilder
    private func menu(for ids: Set<UUID>, in rows: [DocumentListModel.Row], archive: Archive) -> some View {
        let chosen = rows.filter { ids.contains($0.id) }.map(\.record)

        if chosen.count == 1, let record = chosen.first {
            Button("Open") { opened = record.document }
            Button("Rename…") { renaming = record.document }
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([store.fileURL(for: record.document)])
            }

            Divider()

            Button(record.events.isEmpty ? "Create Record…" : "Create Another Record…") {
                router.newRecord(from: record.document.id)
            }
            ForEach(record.events) { event in
                Button("Open “\(event.title)”") { open(event.id, in: archive) }
            }
        }

        if !chosen.isEmpty {
            if archive.people.count > 1 {
                Divider()
                peopleMenu(for: chosen.map(\.document), archive: archive)
            }

            Divider()

            if chosen.allSatisfy(\.document.isArchived) {
                Button("Move Back to Not Processed") { setArchived(false, for: chosen) }
            } else if chosen.allSatisfy({ !$0.document.isArchived }) {
                Button("Archive") { setArchived(true, for: chosen) }
            }

            Divider()

            Button("Remove from Library…", role: .destructive) {
                removal = removalRequest(for: ids)
            }
        }
    }

    /// Whose documents these are (SPEC С6: a scan with two people belongs to
    /// both). Ticking someone adds them; unticking removes them, never the last.
    private func peopleMenu(for documents: [StoredDocument], archive: Archive) -> some View {
        Menu("Belongs To") {
            ForEach(archive.people) { person in
                let all = documents.allSatisfy { archive.belongs($0, to: person.id) }
                Toggle(person.displayName, isOn: Binding(
                    get: { all },
                    set: { isOn in
                        store.update { whole in
                            for document in documents {
                                guard let current = whole.document(id: document.id) else { continue }
                                var ids = whole.owners(of: current).map(\.id)
                                if isOn { if !ids.contains(person.id) { ids.append(person.id) } }
                                else { ids.removeAll { $0 == person.id } }
                                whole.setPeople(ids, forDocument: document.id)
                            }
                        }
                    }
                ))
            }
        }
    }

    // MARK: - Actions

    /// `thenRemove`: temporary copies (Continuity Camera) are deleted once
    /// the library has its own.
    private func importFiles(_ urls: [URL], thenRemove: Bool = false) {
        // What arrives is unread: show it.
        model.scope = .notProcessed
        Task {
            await importer.importFiles(urls, into: store)
            if thenRemove {
                for url in urls { try? FileManager.default.removeItem(at: url) }
            }
        }
    }

    private func setArchived(_ isArchived: Bool, for records: [DocumentRecord]) {
        store.update { archive in
            for record in records {
                archive.setArchived(isArchived, forDocument: record.document.id)
            }
        }
    }

    private func removalRequest(for ids: Set<UUID>) -> DocumentRemoval {
        DocumentRemoval(documents: store.archive.documents.filter { ids.contains($0.id) })
    }

    // MARK: - Empty states

    private var empty: some View {
        VStack(spacing: 20) {
            ArchiveEmptyState(
                title: "No Documents",
                message: "Scans and PDFs wait here, unchanged, until a record is written from them.",
                symbol: "text.document"
            )

            DropZone {
                isChoosingFiles = true
            } onDrop: { urls in
                importFiles(urls)
            }
            .frame(maxWidth: 420)
            .padding(.bottom, 60)
        }
    }

    @ViewBuilder
    private func nothingInScope(_ scope: DocumentScope) -> some View {
        if !model.searchText.isEmpty {
            ContentUnavailableView.search(text: model.searchText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ArchiveEmptyState(
                title: scope == .notProcessed ? "Nothing Left to Read" : "Nothing Here",
                message: scope == .notProcessed
                    ? "Every document is in a record or archived."
                    : "No documents in this list.",
                symbol: scope == .notProcessed ? "checkmark.circle" : "tray"
            )
        }
    }
}

// MARK: - Model

/// Scope, filter and selection for the document list.
@Observable
final class DocumentListModel {

    /// `nil` until someone picks one: then the default for the archive shown.
    var scope: DocumentScope?
    var searchText = ""
    var selection: Set<UUID> = []

    /// What is left to read, while anything is; otherwise everything.
    static func defaultScope(in archive: Archive) -> DocumentScope {
        archive.inboxCount > 0 ? .notProcessed : .all
    }

    /// One document as the list shows it, with what the archive knows about it.
    nonisolated struct Row: Identifiable, Hashable {
        let record: DocumentRecord
        /// The record it belongs to: the earliest that cites it.
        let event: MedicalEvent?
        let clinic: String?
        let people: [String]

        var id: UUID { record.id }

        var title: String {
            if let title = record.document.title?.nilIfEmpty { return title }
            return event?.title ?? record.document.originalFilename
        }
    }

    nonisolated struct Group: Identifiable, Hashable {
        let title: String
        let rows: [Row]
        var isUnread = false
        var id: String { title }
    }

    func groups(from archive: Archive, scope: DocumentScope) -> [Group] {
        var records = archive.allDocuments
        if let status = scope.status {
            records = records.filter { $0.status == status }
        }

        var rows = records.map { record in
            let event = record.events.min { $0.date < $1.date }
            return Row(
                record: record,
                event: event,
                clinic: event.flatMap { archive.facility(for: $0)?.name },
                people: archive.owners(of: record.document).map(\.shownName)
            )
        }

        if let query = searchText.trimmingCharacters(in: .whitespaces).nilIfEmpty {
            rows = rows.filter { row in
                let fields = [row.title, row.record.document.originalFilename, row.clinic ?? "",
                              row.event?.category.title ?? "", row.event?.category.localizedTitle ?? ""] + row.record.events.map(\.title)
                return fields.contains { $0.localizedStandardContains(query) }
            }
        }

        // A backlog is worked from the bottom of the pile, in one block; the
        // rest reads like the history, newest first, by year.
        if scope == .notProcessed {
            let ordered = rows.sorted { $0.record.document.importedAt < $1.record.document.importedAt }
            return ordered.isEmpty ? [] : [Group(title: String(localized: "Waiting to Be Read"), rows: ordered, isUnread: true)]
        }
        let ordered = rows.sorted { $0.record.sortDate > $1.record.sortDate }
        var groups: [Group] = []
        for row in ordered {
            let isUnread = row.record.status == .notProcessed && row.record.date == nil
            let title = isUnread
                ? DocumentStatus.notProcessed.title.localized()
                : String(Calendar.current.component(.year, from: row.record.sortDate))
            if groups.last?.title == title {
                groups[groups.count - 1] = Group(title: title, rows: groups[groups.count - 1].rows + [row], isUnread: isUnread)
            } else {
                groups.append(Group(title: title, rows: [row], isUnread: isUnread))
            }
        }
        // Unread documents have no medical date: they come first, together.
        return groups.filter(\.isUnread) + groups.filter { !$0.isUnread }
    }
}

// MARK: - Row

/// One document: a picture of its first page, what it is, and the one thing to
/// do with it.
struct DocumentListRow: View {
    let row: DocumentListModel.Row
    let url: URL
    var showsPeople: Bool
    var onCreateRecord: () -> Void
    var onOpenRecord: (UUID) -> Void
    var onUnarchive: () -> Void

    var body: some View {
        let document = row.record.document

        HStack(alignment: .center, spacing: 12) {
            DocumentThumbnail(document: document, url: url, size: CGSize(width: 38, height: 50))

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(row.title)
                        .font(.headline)
                        .lineLimit(1)
                    if row.record.status == .used, row.record.events.allSatisfy(\.isDraft) {
                        DraftChip(source: row.event?.source)
                    }
                }

                if let facts = facts {
                    Text(facts)
                        .font(.callout)
                        .foregroundStyle(Palette.secondaryText)
                        .lineLimit(1)
                }

                Text(fileLine(document))
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            action
        }
        .padding(.vertical, 4)
        .contentShape(.rect)
    }

    /// `Laboratory · 3 May 2019 · City Clinic · Anna` — only what is known.
    private var facts: String? {
        var parts: [String] = []
        if let event = row.event {
            parts.append(event.category.localizedTitle)
            parts.append(event.date.medium)
        }
        if let clinic = row.clinic?.nilIfEmpty { parts.append(clinic) }
        if row.record.events.count > 1 { parts.append(String(localized: "\(row.record.events.count) records")) }
        if showsPeople, !row.people.isEmpty { parts.append(row.people.joined(separator: ", ")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func fileLine(_ document: StoredDocument) -> String {
        var parts: [String] = []
        // The filename only when the title above is not already it.
        if row.title != document.originalFilename { parts.append(document.originalFilename) }
        else { parts.append(document.fileExtension) }
        if let pages = document.pageCountText { parts.append(pages) }
        parts.append(String(localized: "added \(document.importedAt.formatted(date: .abbreviated, time: .omitted))"))
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var action: some View {
        switch row.record.status {
        case .notProcessed:
            Button("Create Record…", action: onCreateRecord)
        case .used:
            if let event = row.event {
                Button { onOpenRecord(event.id) } label: {
                event.isDraft ? Text(LocalizedStringResource("Review (button)", defaultValue: "Review")) : Text("Open Record")
            }
            }
        case .archived:
            Text("Archived")
                .font(.caption)
                .foregroundStyle(Palette.secondaryText)
        }
    }
}

/// Progress and result of an import, shown where the files are landing.
struct ImportBanner: View {
    let importer: DocumentImporter

    var body: some View {
        HStack(spacing: 10) {
            if importer.isImporting {
                ProgressView(value: importer.progress)
                    .progressViewStyle(.linear)
                    .frame(width: 160)
                Text("Importing…")
                    .foregroundStyle(Palette.secondaryText)
            } else if let count = importer.importedCount {
                Image(systemName: count > 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(count > 0 ? Palette.complete : Palette.warning)
                Text("\(count) documents added")
            }

            if let failure = importer.failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .labelStyle(.tone(Palette.critical))
                    .lineLimit(2)
            }

            Spacer(minLength: 8)

            if !importer.isImporting {
                Button("Dismiss") { importer.dismissResult() }
                    .buttonStyle(.link)
            }
        }
        .font(.callout)
        .padding(.horizontal, Metrics.gutter)
        .padding(.vertical, 10)
        .background(Palette.card)
        .overlay(alignment: .bottom) { Divider() }
    }
}

/// What came in through the incoming folder (DECISIONS п. 17), and what could
/// not be taken from it.
struct IncomingBanner: View {
    let incoming: IncomingInbox
    var showDetails: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if let arrival = incoming.arrival, arrival.count > 0 {
                Image(systemName: "iphone.and.arrow.forward")
                    .foregroundStyle(Palette.complete)
                Text("\(arrival.count) documents arrived from the incoming folder")
                if arrival.duplicates > 0 {
                    Text("\(arrival.duplicates) were already here")
                        .foregroundStyle(Palette.secondaryText)
                }
            } else if let arrival = incoming.arrival, arrival.duplicates > 0 {
                Image(systemName: "checkmark.circle")
                    .foregroundStyle(Palette.secondaryText)
                Text("\(arrival.duplicates) files in the incoming folder were already here")
            }
            if !incoming.failures.isEmpty {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Palette.warning)
                Text("\(incoming.failures.count) files could not be taken")
                Button("Details…", action: showDetails)
                    .buttonStyle(.link)
            }

            Spacer(minLength: 8)

            if incoming.arrival != nil {
                Button("Dismiss") { incoming.arrival = nil }
                    .buttonStyle(.link)
            }
        }
        .font(.callout)
        .padding(.horizontal, Metrics.gutter)
        .padding(.vertical, 10)
        .background(Palette.card)
        .overlay(alignment: .bottom) { Divider() }
    }
}

/// Renaming a document changes only how the archive refers to it. The file on
/// disk keeps the name it arrived with, because that name is evidence.
struct DocumentRenameSheet: View {
    @Environment(\.dismiss) private var dismiss

    let document: StoredDocument
    var onSave: (String?) -> Void

    @State private var text: String

    init(document: StoredDocument, onSave: @escaping (String?) -> Void) {
        self.document = document
        self.onSave = onSave
        _text = State(initialValue: document.title ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rename Document").font(.headline)

            TextField("Name", text: $text, prompt: Text(document.originalFilename))
                .textFieldStyle(.roundedBorder)

            Text("The original file keeps its own name: \(document.originalFilename)")
                .font(.caption)
                .foregroundStyle(Palette.secondaryText)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Save") {
                    onSave(text.nilIfEmpty)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}
