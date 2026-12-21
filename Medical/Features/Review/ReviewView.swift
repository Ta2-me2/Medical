import SwiftUI

// File scope: see `BoosterField` on nested types passed through bindings.
enum ReviewList: Hashable {
    case drafts, suggestions
}

/// The review screen (SPEC F5): the scan on the left, the record's fields on
/// the right, "Mark as Checked" moving on to the next draft.
///
/// One screen for three jobs. In the Review section it works through the
/// drafts, an assistant's and those started by hand (SPEC С2, С3). Opened on
/// a record ("Edit"), it is the editor of that record, confirmed or not. It
/// replaces the 1.0 "New Medical Record" sheet, which hid the document while
/// the form was filled in (AUDIT А-002).
struct ReviewView: View {
    enum Mode: Hashable {
        /// The Review section: the drafts, one after another.
        case queue
        /// One record, from its page.
        case record(UUID)
    }

    @Environment(ArchiveStore.self) private var store
    @Environment(Router.self) private var router

    let mode: Mode

    @State private var form = ReviewFormState()
    @State private var isChoosingFromLibrary = false
    @State private var isChoosingFiles = false
    @State private var isConfirmingDelete = false
    /// The draft just checked, for Undo.
    @State private var checked: (id: UUID, title: String)?
    /// The Review section shows drafts, or orders suggested for checked
    /// records. Nil until chosen: drafts while there are any.
    @State private var chosenList: ReviewList?

    private var archive: Archive { store.archive }

    /// The chosen person's drafts: the queue, its order and what is left to read.
    private var mine: Archive { store.shown }

    /// The record on screen.
    private var currentID: UUID? {
        switch mode {
        case .record(let id):
            return archive.event(id: id) == nil ? nil : id
        case .queue:
            if let id = router.reviewedDraftID, archive.event(id: id)?.isDraft == true { return id }
            return mine.reviewQueue.first?.id
        }
    }

    private var list: ReviewList {
        guard mode == .queue else { return .drafts }
        if router.reviewedDraftID == nil, let chosenList { return chosenList }
        if router.reviewedDraftID != nil { return .drafts }
        return mine.draftCount == 0 && mine.proposalCount > 0 ? .suggestions : .drafts
    }

    var body: some View {
        VStack(spacing: 0) {
            if mode == .queue, mine.proposalCount > 0 || list == .suggestions { listBar }

            if list == .suggestions {
                if mine.proposalCount > 0 { SuggestionsView() } else { noSuggestions }
            } else if let id = currentID, let record = archive.event(id: id) {
                HSplitView {
                    ScanPane(
                        attachments: archive.attachments(for: record),
                        onAttachFromLibrary: { isChoosingFromLibrary = true },
                        onImport: { isChoosingFiles = true }
                    )
                    .frame(minWidth: 260, idealWidth: 540, maxWidth: .infinity, maxHeight: .infinity)

                    VStack(spacing: 0) {
                        header(record)
                        Divider()
                        ReviewForm(
                            record: record,
                            state: form,
                            onAttachFromLibrary: { isChoosingFromLibrary = true },
                            onImport: { isChoosingFiles = true }
                        )
                        // A new record starts at the top of the form.
                        .id(record.id)
                    }
                    .frame(minWidth: 420, idealWidth: 500, maxWidth: .infinity, maxHeight: .infinity)
                }
                .toolbar { toolbar(record) }
            } else if case .record = mode {
                ContentUnavailableView(
                    "Record Not Found",
                    systemImage: "questionmark.folder",
                    description: Text("It may have been deleted from the archive.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                allChecked
            }
        }
        .background(Palette.page)
        .navigationTitle(title)
        .onAppear {
            guard mode == .queue, router.wantsSuggestions else { return }
            router.wantsSuggestions = false
            chosenList = .suggestions
        }
        .task(id: currentID) { form.load(currentID, from: store) }
        .onDisappear { form.leave(store) }
        .sheet(isPresented: $isChoosingFromLibrary) {
            DocumentPickerSheet(alreadyAttached: Set(currentRecord?.attachments.map(\.documentID) ?? [])) { document in
                attach([document.id])
            }
            .environment(store)
        }
        .fileImporter(
            isPresented: $isChoosingFiles,
            allowedContentTypes: [.pdf, .image, .tiff, .heic],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result { importAndAttach(urls) }
        }
        .confirmationDialog("Delete this draft?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete Draft", role: .destructive) { deleteCurrent() }
        } message: {
            Text("Its documents stay in the library and become unread again unless another record uses them.")
        }
    }

    /// Above the page, not in the toolbar: there it pushed "Mark as Checked"
    /// out of sight in a small window.
    private var listBar: some View {
        Picker("Show", selection: Binding(get: { list }, set: { choose($0) })) {
            Text("Drafts (\(mine.draftCount))").tag(ReviewList.drafts)
            Text("Suggestions (\(mine.proposalCount))").tag(ReviewList.suggestions)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .help("Drafts to check, and orders suggested for records already checked")
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(Palette.page)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var currentRecord: MedicalEvent? { currentID.flatMap { archive.event(id: $0) } }

    private var title: LocalizedStringResource {
        switch mode {
        case .queue: "Review"
        case .record: currentRecord?.isDraft == true ? "Review Draft" : "Edit Record"
        }
    }

    // MARK: - Header

    /// Who read it and when, and — after a check — the way back.
    private func header(_ record: MedicalEvent) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let checked, checked.id != record.id {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Palette.complete)
                    Text("“\(checked.title)” is checked.")
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Button("Undo") { undoCheck(checked.id) }
                        .buttonStyle(.link)
                }
                .font(.callout)
            }

            HStack(spacing: 8) {
                if record.isDraft {
                    Chip("Draft")
                }
                Text(record.source.localizedTitle)
                Text("·").foregroundStyle(Palette.tertiaryText)
                Text("added \(record.createdAt.formatted(date: .abbreviated, time: .shortened))")
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.caption)
            .foregroundStyle(Palette.secondaryText)
        }
        .padding(.horizontal, Metrics.cardPadding)
        .padding(.vertical, 10)
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func toolbar(_ record: MedicalEvent) -> some ToolbarContent {
        if mode == .queue {
            let queue = mine.reviewQueue
            let position = (queue.firstIndex { $0.id == record.id } ?? 0) + 1

            ToolbarItem(id: "review.previous") {
                Button { step(-1, in: queue, from: record.id) } label: {
                    Label("Previous Draft", systemImage: "chevron.left")
                }
                .disabled(position <= 1)
                .keyboardShortcut("[", modifiers: .command)
                .help("Previous Draft")
            }
            ToolbarItem(id: "review.position") {
                Menu("\(position) of \(queue.count)") {
                    ForEach(Array(queue.enumerated()), id: \.element.id) { index, draft in
                        Button("\(index + 1). \(draft.title) · \(draft.date.medium)") { show(draft.id) }
                    }
                }
                .menuIndicator(.visible)
                .fixedSize()
                .help("Drafts waiting to be checked")
            }
            ToolbarItem(id: "review.next") {
                Button { step(1, in: queue, from: record.id) } label: {
                    Label("Next Draft", systemImage: "chevron.right")
                }
                .disabled(position >= queue.count)
                .keyboardShortcut("]", modifiers: .command)
                .help("Next Draft")
            }
        }

        if record.isDraft {
            ToolbarItem(id: "review.delete") {
                Button(role: .destructive) { isConfirmingDelete = true } label: {
                    Label("Delete Draft", systemImage: "trash")
                }
                .help("Delete Draft")
            }
            ToolbarItem(id: "review.check") {
                Button {
                    check(record)
                } label: {
                    Label("Mark as Checked", systemImage: "checkmark")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(record.title.nilIfEmpty == nil)
                .help("The record is right: it leaves the drafts and can go into the doctor's report (⌘↩)")
            }
        } else {
            ToolbarItem(id: "review.done") {
                Button("Done") { finishEditing() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
    }

    // MARK: - Empty

    private var noSuggestions: some View {
        ContentUnavailableView(
            "No Suggestions",
            systemImage: "checkmark.circle",
            description: Text("When an assistant finds tests, referrals or visits ordered in a record you have checked, it suggests adding them here.")
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var allChecked: some View {
        ContentUnavailableView {
            Label(checked == nil ? "Nothing to Check" : "All Drafts Checked", systemImage: "checkmark.circle")
        } description: {
            Text("Drafts appear here when an assistant reads your documents, or when you start a record yourself. Each one waits here until you check it against its scan.")
        } actions: {
            if let checked {
                Button("Undo “\(checked.title)”") { undoCheck(checked.id) }
            }
            Button("Start a Record by Hand") { router.newRecord() }
            if store.assistantJournal.isEmpty {
                Button("Connect an AI Assistant") { router.show(.assistants) }
            }
            if mine.inboxCount > 0 {
                Button("Show Unread Documents (\(mine.inboxCount))") { router.showUnprocessedDocuments() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Actions

    private func choose(_ list: ReviewList) {
        form.leave(store)
        router.reviewedDraftID = nil
        chosenList = list
    }

    private func show(_ id: UUID) {
        form.leave(store)
        router.reviewedDraftID = id
    }

    private func step(_ offset: Int, in queue: [MedicalEvent], from id: UUID) {
        guard let index = queue.firstIndex(where: { $0.id == id }), queue.indices.contains(index + offset) else { return }
        show(queue[index + offset].id)
    }

    private func check(_ record: MedicalEvent) {
        form.leave(store)
        var next: UUID?
        store.update { next = $0.confirm(record.id) }
        checked = (record.id, record.title)
        switch mode {
        case .queue:
            router.reviewedDraftID = next
        case .record:
            if !router.path.isEmpty { router.path.removeLast() }
        }
    }

    private func undoCheck(_ id: UUID) {
        form.leave(store)
        store.update { $0.reopen(id) }
        checked = nil
        if mode == .queue { router.reviewedDraftID = id }
        form.reset()
        form.load(currentID, from: store)
    }

    private func finishEditing() {
        form.leave(store)
        if !router.path.isEmpty { router.path.removeLast() }
    }

    private func deleteCurrent() {
        guard let id = currentID else { return }
        let next = mode == .queue ? mine.draft(after: id) : nil
        form.reset()
        store.deleteEvent(id: id)
        switch mode {
        case .queue: router.reviewedDraftID = next
        case .record: if !router.path.isEmpty { router.path.removeLast() }
        }
    }

    private func attach(_ documentIDs: [UUID]) {
        guard let id = currentID else { return }
        store.update { archive in
            archive.edit(id) { record in
                for documentID in documentIDs where !record.attachments.contains(where: { $0.documentID == documentID }) {
                    record.attachments.append(DocumentReference(documentID: documentID))
                }
            }
        }
    }

    private func importAndAttach(_ urls: [URL]) {
        let year = currentRecord?.date.year ?? Calendar.current.component(.year, from: .now)
        Task {
            do {
                var stored: [StoredDocument] = []
                for url in urls {
                    stored.append(try await store.storeOriginal(from: url, year: year, title: nil))
                }
                // Theirs whose record it is.
                let owner = currentRecord.map { store.archive.ownerID(of: $0) }
                store.update { $0.addDocuments(stored, for: owner) }
                attach(stored.map(\.id))
            } catch {
                store.announcement = .init(title: String(localized: "Import Failed"), message: error.localizedDescription)
            }
        }
    }
}
