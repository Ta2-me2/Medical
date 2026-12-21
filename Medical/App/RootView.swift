import SwiftUI

/// The window: sidebar on the left, one section at a time on the right.
struct RootView: View {
    @Environment(ArchiveStore.self) private var store
    @Environment(Router.self) private var router

    var body: some View {
        @Bindable var router = router

        NavigationSplitView {
            Sidebar(router: router)
        } detail: {
            NavigationStack(path: $router.path) {
                detail
                    .navigationDestination(for: Destination.self) { destination in
                        switch destination {
                        case .event(let id):
                            EventDetailView(eventID: id)
                        case .edit(let id):
                            ReviewView(mode: .record(id))
                        case .report:
                            DoctorReportView()
                        case .digest:
                            ArchiveDigestView()
                        }
                    }
            }
        }
        .searchable(
            text: $router.searchText,
            placement: .toolbar,
            prompt: "Search the archive"
        )
        .onChange(of: router.newRecordSource) { _, source in
            if let source { start(source) }
        }
        .onChange(of: store.selectedPersonID) { _, id in
            UserDefaults.standard.set(id?.uuidString, forKey: selectedPersonKey)
        }
        .alert(
            removalTitle,
            isPresented: Binding(
                get: { router.removingPersonID != nil },
                set: { if !$0 { router.removingPersonID = nil } }
            )
        ) {
            Button("Remove", role: .destructive) {
                if let id = router.removingPersonID {
                    router.removingPersonID = nil
                    remove(id)
                }
            }
            Button("Cancel", role: .cancel) { router.removingPersonID = nil }
        } message: {
            Text(router.removingPersonID.map(removalMessage(for:)) ?? "")
        }
        .sheet(item: Binding(
            get: { router.editingPersonID.flatMap { store.archive.person(id: $0) } },
            set: { if $0 == nil { router.editingPersonID = nil } }
        )) { person in
            PatientEditor(
                patient: person,
                removal: store.archive.canRemovePerson(person.id)
                    ? .init(name: person.shownName, message: removalMessage(for: person.id)) {
                        remove(person.id)
                    }
                    : nil
            ) { updated in
                store.update { $0.updatePerson(updated) }
            }
        }
        .sheet(isPresented: $router.isSettingUpIncoming) {
            IncomingSetupSheet()
        }
        .sheet(isPresented: $router.isChoosingLibrary) {
            LibrariesSheet()
        }
        // On a view of its own: two alerts on one view is one too many for
        // SwiftUI to show.
        .background { AnnouncementAlert() }
        // Continuity Camera: a photo or a scan from an iPhone near the Mac.
        .importsItemProviders(DeviceImport.contentTypes) { providers in
            Task {
                let files = await DeviceImport.files(from: providers)
                router.importFromDevice(files)
            }
            return true
        }
        .sheet(isPresented: $router.isAddingPerson) {
            PatientEditor(patient: Person(), title: "New Person", saveTitle: "Add Person") { person in
                var id: UUID?
                store.update { id = $0.addPerson(person) }
                if let id {
                    store.selectedPersonID = id
                    router.show(.summary)
                }
            }
        }
        .task {
            await store.load()
            store.selectedPersonID = UserDefaults.standard.string(forKey: selectedPersonKey).flatMap(UUID.init)
            await DemoArchive.seedIfNeeded(into: store)
        }
    }

    /// Whose history was shown last, per library folder: a copy of a library
    /// keeps the original's ids, so the folder, not the archive, is the key.
    private var selectedPersonKey: String { LibrarySettings.selectedPerson.key(for: store.libraryURL) }

    private var removalTitle: String {
        let name = router.removingPersonID.flatMap { store.archive.person(id: $0)?.shownName }
        return name.map { String(localized: "Remove \($0)?") } ?? ""
    }

    private func remove(_ id: UUID) {
        router.show(.summary)
        Task { await store.removePerson(id) }
    }

    /// Says where their history goes: nothing medical is deleted with them.
    private func removalMessage(for id: UUID) -> String {
        let theirs = store.archive.focused(on: id)
        let owner = store.archive.patient.shownName
        let records = theirs.events.count
        let documents = theirs.documents.count
        if records == 0 && documents == 0 {
            return String(localized: "Only the profile is removed. There are no records or documents.")
        }
        let count = [String(localized: "\(records) records"), String(localized: "\(documents) documents")].joined(separator: ", ")
        return String(localized: "The profile is removed. Records and documents are not deleted, they move to \(owner): \(count).")
    }

    /// A new record is a draft from the start, made by hand (SPEC С3), so it
    /// is filled in on the review screen beside its scan and waits with the
    /// other drafts until checked.
    private func start(_ source: Router.NewRecordSource) {
        router.newRecordSource = nil
        switch source {
        case .chooseSource:
            var id: UUID?
            let person = store.person.id
            store.update { id = $0.addManualDraft(for: person) }
            if let id { router.review(id) }
        case .document(let documentID):
            var id: UUID?
            let person = store.person.id
            store.update { id = $0.addManualDraft(citing: documentID, for: person) }
            if let id { router.review(id) }
        case .existing(let id):
            if router.path.last != .edit(id) { router.path.append(.edit(id)) }
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch store.loadState {
        case .loading:
            ArchiveLoadingState()
        case .failed(let message):
            ArchiveFailureState(message: message) {
                Task { await store.load() }
            }
        case .ready:
            if router.isSearching {
                // Search replaces whatever section is open rather than pushing
                // onto it, so leaving search always returns you where you were.
                SearchResultsView(query: router.searchText)
            } else {
                section
            }
        }
    }

    @ViewBuilder
    private var section: some View {
        switch router.selection ?? .summary {
        case .summary: SummaryView()
        case .history: TimelineView()
        case .labs: LabsView()
        case .review: ReviewView(mode: .queue)
        case .documents: DocumentsView()
        case .assistants: AssistantsView()
        }
    }
}

/// Shows what the store has to say, once, over whatever section is open.
private struct AnnouncementAlert: View {
    @Environment(ArchiveStore.self) private var store

    var body: some View {
        let announcement = store.announcement
        Color.clear
            .alert(
                announcement?.title ?? "",
                isPresented: Binding(
                    get: { store.announcement != nil },
                    set: { if !$0 { store.announcement = nil } }
                )
            ) {
                if let file = announcement?.file {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                }
                Button("OK", role: .cancel) {}
            } message: {
                Text(announcement?.message ?? "")
            }
    }
}
