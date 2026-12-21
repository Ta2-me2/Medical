import Foundation
import Observation

/// The single in-memory copy of the archive, and the only thing the interface
/// ever mutates.
///
/// Every change goes through `update`, which applies the mutation and schedules
/// a save. Views never call the persistence layer, and never learn whether a
/// save succeeded by asking — they read `saveState`.
@Observable
final class ArchiveStore {

    enum LoadState: Equatable {
        case loading
        case ready
        case failed(String)
    }

    enum SaveState: Equatable {
        case saved
        case pending
        case saving
        case failed(String)
    }

    private(set) var archive = Archive()
    private(set) var loadState: LoadState = .loading
    private(set) var saveState: SaveState = .saved
    private(set) var lastSavedAt: Date?
    private(set) var integrityIssues: [IntegrityIssue] = []

    // MARK: - The person shown (SPEC F1)

    /// Whose history the window shows. `nil`, or someone no longer in the
    /// library, means the owner. Remembered by the window, not the library.
    var selectedPersonID: UUID?

    var person: Person { archive.person(id: selectedPersonID) ?? archive.patient }

    /// The archive as the window shows it: the chosen person's records and
    /// documents (`Archive.focused`). For reading; changes go through `update`
    /// to the whole archive, by id.
    var shown: Archive { archive.focused(on: person.id) }

    private var persistence: any ArchivePersistence
    private var pendingSave: Task<Void, Never>?

    /// Long enough that typing in a text field does not write the file on every
    /// keystroke, short enough that closing the lid right after an edit is safe.
    private let autosaveDelay: Duration = .milliseconds(1200)

    init(
        persistence: any ArchivePersistence = FileArchivePersistence(),
        libraryMove: ArchiveLocation.Adoption = .notNeeded,
        acceptsAssistantChanges: Bool = true
    ) {
        self.persistence = persistence
        self.libraryMove = libraryMove
        self.acceptsAssistantChanges = acceptsAssistantChanges
    }

    private(set) var libraryURL: URL = ArchiveLocation.current

    /// Something the owner has to be told, whatever screen is open: a backup is
    /// ready, a library restored, a change that could not be saved. The window
    /// shows it once (`RootView`).
    var announcement: Announcement?

    struct Announcement: Equatable {
        var title: String
        var message: String
        /// A file that was made, offered in Finder.
        var file: URL?
    }

    /// What happened to a library that was still in Documents at launch.
    /// Kept so the one case the owner needs to hear about — it did not move —
    /// can say so instead of passing for success.
    private(set) var libraryMove: ArchiveLocation.Adoption

    /// Points the app at a different library folder and reads it.
    ///
    /// Used by switching libraries and by restore. The library being left is
    /// written out first and then left exactly where it was: neither switching
    /// nor restoring is allowed to become a way of losing an archive.
    func relocate(to url: URL) async {
        await saveNow()
        await adopt(url)
    }

    /// Renames a library's folder, and keeps working if it is the open one.
    ///
    /// The order matters. The archive is written to the old path first, then
    /// the folder moves, then the store is pointed at the new path — saving
    /// afterwards through a stale root would quietly recreate the folder the
    /// owner had just renamed away from.
    func rename(_ url: URL, to name: String, using directory: LibraryDirectory) async throws -> URL {
        let isOpen = LibraryDirectory.identity(of: url) == LibraryDirectory.identity(of: libraryURL)
        if isOpen { await saveNow() }

        let destination = try await directory.rename(url, to: name)

        LibrarySettings.move(from: url, to: destination)
        if isOpen {
            repoint(to: destination)
            // The archive in memory is still the right one; what watched the
            // old folder has to start again at the new one, or changes from
            // assistants and pages from a phone would wait until the next
            // launch.
            if loadState == .ready { await listen() }
        }
        return destination
    }

    /// Takes up a library folder, without writing anything to the previous one.
    private func adopt(_ url: URL) async {
        repoint(to: url)
        await load()
    }

    /// Follows the same archive to a new path without re-reading it.
    ///
    /// A rename changes the folder's name and nothing inside it, so reloading
    /// would spend the time to arrive at the copy already in memory — and take
    /// the screen back to its loading state on the way, closing whatever the
    /// owner had open in front of it.
    private func repoint(to url: URL) {
        stopAssistantQueue()
        incoming.stop()
        ArchiveLocation.setCurrent(url)
        libraryURL = url
        libraryMove = .notNeeded
        persistence = FileArchivePersistence(root: url)
    }

    // MARK: - Loading

    func load() async {
        loadState = .loading
        assistantJournal = []
        if acceptsAssistantChanges { AssistantQueue.removeStaleMark(in: libraryURL) }
        do {
            archive = try await persistence.load()
            loadState = .ready
            await backfillPageCounts()
            await listen()
        } catch {
            loadState = .failed(error.localizedDescription)
        }
    }

    /// Starts taking what reaches the open library from outside: changes from
    /// assistants, then files in the incoming folder.
    private func listen() async {
        guard acceptsAssistantChanges else { return }
        await startAssistantQueue()
        incoming.start(for: self)
    }

    /// Fills in page counts for documents imported before the library counted
    /// them. Runs after the archive is on screen, so opening stays instant.
    private func backfillPageCounts() async {
        let counts = await persistence.pageCounts(missingIn: archive)
        guard !counts.isEmpty else { return }
        update { archive in
            for index in archive.documents.indices {
                if let count = counts[archive.documents[index].id] {
                    archive.documents[index].pageCount = count
                }
            }
        }
    }

    // MARK: - Mutation

    /// Applies a change and schedules a save.
    ///
    /// Synchronous on purpose: the interface must reflect the edit immediately,
    /// and durability is a separate concern that follows a moment later.
    func update(_ mutate: (inout Archive) -> Void) {
        mutate(&archive)
        scheduleSave()
    }

    func upsert(_ event: MedicalEvent) {
        update { $0.upsert(event) }
    }

    func deleteEvent(id: UUID) {
        update { $0.removeEvent(id: id) }
    }

    private func scheduleSave() {
        saveState = .pending
        pendingSave?.cancel()
        pendingSave = Task { [autosaveDelay] in
            try? await Task.sleep(for: autosaveDelay)
            guard !Task.isCancelled else { return }
            await self.saveNow()
        }
    }

    /// Writes immediately. Called on quit and before exporting, where waiting
    /// out the autosave delay would be wrong.
    func saveNow() async {
        pendingSave?.cancel()
        pendingSave = nil
        saveState = .saving
        let snapshot = archive
        do {
            try await persistence.save(snapshot)
            saveState = .saved
            lastSavedAt = .now
        } catch {
            saveState = .failed(error.localizedDescription)
        }
    }

    // MARK: - Documents

    /// Copies a file into the library. The source file is left untouched.
    func storeOriginal(from source: URL, year: Int, title: String? = nil) async throws -> StoredDocument {
        try await persistence.storeOriginal(from: source, year: year, title: title)
    }

    /// Moves a stored file out of `Originals/` without touching the archive:
    /// for a copy no record was ever written for.
    func discardOriginalFile(_ document: StoredDocument) async throws {
        try await persistence.discardOriginal(document, toTrash: false)
    }

    /// Removes a document from the archive, and moves its file out of the way.
    ///
    /// Two steps, in this order: the file first, so a failure to move it leaves
    /// the archive still pointing at something real rather than referring to a
    /// document it has already forgotten.
    func remove(_ document: StoredDocument, toTrash: Bool) async -> String? {
        do {
            try await persistence.discardOriginal(document, toTrash: toTrash)
        } catch {
            return error.localizedDescription
        }
        update { $0.removeDocument(id: document.id) }
        await saveNow()
        return nil
    }

    /// Saves a new avatar and points the person's profile at it.
    func setAvatar(_ pngData: Data, for personID: UUID) async -> String? {
        guard let previousPerson = archive.person(id: personID) else { return nil }
        let previous = previousPerson.avatarFilename
        do {
            let filename = try await persistence.storeAvatar(pngData)
            update { archive in
                guard var person = archive.person(id: personID) else { return }
                person.avatarFilename = filename
                archive.updatePerson(person)
            }
            if let previous, previous != filename {
                await persistence.removeAvatar(named: previous)
            }
            await saveNow()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func clearAvatar(for personID: UUID) async {
        guard var person = archive.person(id: personID), let filename = person.avatarFilename else { return }
        person.avatarFilename = nil
        update { $0.updatePerson(person) }
        await persistence.removeAvatar(named: filename)
        await saveNow()
    }

    /// Takes someone out of the library (`Archive.removePerson`) along with
    /// their photo, and shows the owner afterwards.
    func removePerson(_ id: UUID) async {
        guard archive.canRemovePerson(id) else { return }
        let photo = archive.person(id: id)?.avatarFilename
        update { $0.removePerson(id) }
        if selectedPersonID == id { selectedPersonID = nil }
        if let photo { await persistence.removeAvatar(named: photo) }
        await saveNow()
    }

    func avatarURL(for person: Person) -> URL? {
        person.avatarFilename.map { persistence.avatarURL(named: $0) }
    }

    func fileURL(for document: StoredDocument) -> URL {
        persistence.url(forRelativePath: document.relativePath)
    }

    // MARK: - Incoming folder (DECISIONS п. 17)

    /// The incoming folder of the open library: watched while it is open.
    let incoming = IncomingInbox()

    /// Changes the incoming folder of the open library and watches the new one.
    func setIncomingFolder(_ choice: IncomingFolder.Choice) {
        IncomingFolder.setChoice(choice, for: libraryURL)
        guard acceptsAssistantChanges, loadState == .ready else { return }
        incoming.start(for: self)
    }

    // MARK: - Assistants' changes (DECISIONS п. 12)

    /// Whether this store takes changes from the assistant queue. The
    /// application's does; a store opened only to look at a library need not.
    @ObservationIgnored private let acceptsAssistantChanges: Bool
    /// What assistants have done in this library, oldest first: the end of
    /// `Assistant/Journal.jsonl`, for the AI Assistants screen.
    private(set) var assistantJournal: [AssistantQueue.JournalEntry] = []
    @ObservationIgnored private var queueWatcher: FolderWatcher?
    @ObservationIgnored private var queueRoot: URL?
    @ObservationIgnored private var isApplyingChanges = false
    @ObservationIgnored private var changesArrivedWhileApplying = false
    @ObservationIgnored private var quitObserver: (any NSObjectProtocol)?

    /// Writes what is pending and leaves the library: the queue is no longer
    /// watched and the library no longer marked open. Called on quit.
    func close() async {
        if saveState != .saved { await saveNow() }
        stopAssistantQueue()
        incoming.stop()
    }

    /// Applies what waited while the application was closed, marks the
    /// library as open, and watches the queue from then on.
    private func startAssistantQueue() async {
        stopAssistantQueue()
        let root = libraryURL
        AssistantQueue.prepare(in: root)
        AssistantQueue.markOpen(in: root)
        queueRoot = root
        // Named rather than imported: this layer stays free of AppKit.
        quitObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name("NSApplicationWillTerminateNotification"), object: nil, queue: .main
        ) { _ in AssistantQueue.markClosed(in: root) }
        queueWatcher = FolderWatcher(folder: AssistantQueue.queueFolder(in: root)) { [weak self] in
            Task { await self?.applyAssistantChanges() }
        }
        assistantJournal = AssistantQueue.journal(in: root, limit: Self.journalLimit)
        await applyAssistantChanges()
    }

    private static let journalLimit = 500

    /// The journal as it is on disk now, if this is still the library open.
    private func rereadJournal(of root: URL) {
        guard root == libraryURL else { return }
        assistantJournal = AssistantQueue.journal(in: root, limit: Self.journalLimit)
    }

    private func stopAssistantQueue() {
        queueWatcher?.stop()
        queueWatcher = nil
        if let quitObserver { NotificationCenter.default.removeObserver(quitObserver) }
        quitObserver = nil
        if let queueRoot { AssistantQueue.markClosed(in: queueRoot) }
        queueRoot = nil
    }

    /// Applies every change waiting in the queue, in order.
    ///
    /// Each change is applied to a copy, so a refused one leaves the archive
    /// and the others alone. Accepted changes are saved together the usual
    /// way — snapshot first, then the atomic write — and only once that write
    /// is done are they journalled and taken out of the queue. When saving
    /// fails they are undone and stay queued for the next try.
    @discardableResult
    func applyAssistantChanges() async -> [AssistantQueue.JournalEntry] {
        guard loadState == .ready, acceptsAssistantChanges else { return [] }
        let root = libraryURL
        if isApplyingChanges {
            changesArrivedWhileApplying = true
            return []
        }
        isApplyingChanges = true
        defer { isApplyingChanges = false }
        defer { rereadJournal(of: root) }

        var handled: [AssistantQueue.JournalEntry] = []
        repeat {
            changesArrivedWhileApplying = false
            let pending = AssistantQueue.pending(in: root)
            guard !pending.isEmpty else { break }

            // Applied before, but the app stopped before the file was removed.
            let done = Set(AssistantQueue.journal(in: root, limit: 5_000).compactMap(\.changeID))

            var working = archive
            var results: [(item: AssistantQueue.Pending, entry: AssistantQueue.JournalEntry)] = []
            for item in pending {
                guard let change = item.change else {
                    results.append((item, AssistantQueue.JournalEntry(
                        at: .now, changeID: nil, kind: "unknown", source: "unknown",
                        outcome: .refused, message: item.problem ?? "Unreadable change.",
                        file: item.url.lastPathComponent
                    )))
                    continue
                }
                if done.contains(change.id) {
                    AssistantQueue.finish(item, refused: false, in: root)
                    continue
                }
                var entry = AssistantQueue.JournalEntry(
                    at: .now, changeID: change.id, kind: change.kind.rawValue,
                    source: change.source.name ?? "assistant",
                    outcome: .applied, message: "",
                    recordID: change.recordID, documentID: change.documentID
                )
                do {
                    let outcome = try working.apply(change)
                    entry.message = outcome.message
                    entry.recordID = outcome.recordID ?? change.recordID
                    entry.documentID = outcome.documentID ?? change.documentID
                } catch let refusal as AssistantChangeRefusal {
                    entry.outcome = .refused
                    entry.message = refusal.reason
                } catch {
                    entry.outcome = .refused
                    entry.message = error.localizedDescription
                }
                results.append((item, entry))
            }

            if results.contains(where: { $0.entry.outcome == .applied }) {
                let before = archive
                archive = working
                await saveNow()
                if case .failed(let reason) = saveState {
                    // Not on disk: undo, unless the owner has edited since,
                    // and leave the accepted changes queued for the next try.
                    if archive == working { archive = before }
                    results = results.filter { $0.entry.outcome == .refused }
                    try? AssistantQueue.appendToJournal(results.map(\.entry), in: root)
                    for result in results { AssistantQueue.finish(result.item, refused: true, in: root) }
                    announcement = Announcement(
                        title: String(localized: "Assistant’s Changes Were Not Saved"),
                        message: String(localized: "They are kept and will be tried again. \(reason)")
                    )
                    return handled + results.map(\.entry)
                }
            }

            try? AssistantQueue.appendToJournal(results.map(\.entry), in: root)
            for result in results {
                AssistantQueue.finish(result.item, refused: result.entry.outcome == .refused, in: root)
            }
            handled += results.map(\.entry)
        } while changesArrivedWhileApplying
        return handled
    }

    // MARK: - Integrity

    func verifyIntegrity() async {
        integrityIssues = await persistence.verifyIntegrity(of: archive)
    }
}
