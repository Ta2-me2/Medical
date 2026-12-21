import Foundation
import Observation

extension ArchiveStore {

    /// Takes files from the incoming folder into the inbox (SPEC F2,
    /// DECISIONS п. 17).
    ///
    /// The order is the library's rule — the file first, then the record — with
    /// one step more: a source file leaves its folder only once the archive
    /// that names its copy is on disk and the copy reads back with the same
    /// SHA-256. Anything that goes wrong on the way leaves the source where it
    /// was, to be tried again.
    ///
    /// A file already in the library (same SHA-256) is not added again; its
    /// source goes the same way as a taken one, since the library has it.
    /// New documents belong to the owner: nobody chose a person for a page
    /// that arrived from a phone, and the owner is who the archive gives
    /// everything unclaimed to (DECISIONS п. 15).
    func takeIncoming(
        _ files: [URL],
        dispose: (URL) throws -> Void = IncomingFolder.moveToTrash
    ) async -> IncomingFolder.Outcome {
        var outcome = IncomingFolder.Outcome()
        guard !files.isEmpty, loadState == .ready else { return outcome }

        var known = Set(archive.documents.map(\.contentHash).filter { !$0.isEmpty })
        var taken: [(source: URL, document: StoredDocument)] = []
        var duplicates: [URL] = []
        let year = Calendar.current.component(.year, from: .now)

        for file in files {
            let name = file.lastPathComponent
            let data: Data
            do {
                data = try Data(contentsOf: file)
            } catch {
                outcome.failures.append(.init(filename: name, reason: error.localizedDescription))
                continue
            }
            let hash = FileArchivePersistence.hash(of: data)
            if known.contains(hash) {
                duplicates.append(file)
                continue
            }
            do {
                let stored = try await storeOriginal(from: file, year: year)
                guard stored.contentHash == hash else {
                    // It changed between the two reads: still being written.
                    try? await discardOriginalFile(stored)
                    outcome.failures.append(.init(filename: name, reason: String(localized: "The file changed while it was being read.")))
                    continue
                }
                known.insert(hash)
                taken.append((file, stored))
            } catch {
                outcome.failures.append(.init(filename: name, reason: error.localizedDescription))
            }
        }

        if !taken.isEmpty {
            let documents = taken.map(\.document)
            update { $0.addDocuments(documents, for: nil) }
            await saveNow()
            if case .failed(let reason) = saveState {
                // The records are in memory and will be written with the next
                // save; the sources stay until that is certain.
                for item in taken {
                    outcome.failures.append(.init(filename: item.source.lastPathComponent, reason: String(localized: "The library could not be saved: \(reason)")))
                }
                return outcome
            }
        }

        for item in taken {
            let name = item.source.lastPathComponent
            let copy = fileURL(for: item.document)
            guard let data = try? Data(contentsOf: copy),
                  FileArchivePersistence.hash(of: data) == item.document.contentHash else {
                outcome.failures.append(.init(filename: name, reason: String(localized: "The copy in the library does not match the file; the file was left in the folder.")))
                continue
            }
            outcome.added.append(item.document)
            do {
                try dispose(item.source)
            } catch {
                outcome.failures.append(.init(filename: name, reason: String(localized: "Added, but could not be moved to the Trash: \(error.localizedDescription)")))
            }
        }

        for file in duplicates {
            outcome.duplicates.append(file.lastPathComponent)
            do {
                try dispose(file)
            } catch {
                outcome.failures.append(.init(filename: file.lastPathComponent, reason: String(localized: "Already in the library, but could not be moved to the Trash: \(error.localizedDescription)")))
            }
        }
        return outcome
    }
}

/// Watches the incoming folder of the open library and takes what settles in
/// it (DECISIONS п. 17). Owned by the store; the window reads its state.
///
/// Three things make it look: the folder changing (the kernel says so), a
/// look every half minute (iCloud can finish a download without the folder
/// changing again), and the store asking — when the library opens and when
/// the application comes to the front.
@Observable
final class IncomingInbox {

    /// When files arrived, for the banner in Documents.
    struct Arrival: Equatable {
        var count: Int
        var duplicates: Int
        var at: Date
    }

    /// The folder being watched; `nil` when none is.
    private(set) var folder: URL?
    /// Why the folder cannot be watched (missing disk, iCloud Drive off).
    private(set) var unavailable: String?
    private(set) var waiting = 0
    private(set) var ignored: [String] = []
    private(set) var failures: [IncomingFolder.Outcome.Failure] = []
    /// The last arrival the owner has not dismissed.
    var arrival: Arrival?

    @ObservationIgnored private weak var store: ArchiveStore?
    @ObservationIgnored private var watcher: FolderWatcher?
    @ObservationIgnored private var sieve = IncomingFolder.Sieve()
    @ObservationIgnored private var heartbeat: Task<Void, Never>?
    @ObservationIgnored private var settleCheck: Task<Void, Never>?
    @ObservationIgnored private var isLooking = false
    @ObservationIgnored private var lookAgain = false

    /// How long a file has to stay the same before it is taken.
    @ObservationIgnored var settleDelay: Duration = .seconds(2)
    @ObservationIgnored var heartbeatInterval: Duration = .seconds(30)
    /// Where a taken file goes; the Trash, except in checks.
    @ObservationIgnored var dispose: (URL) throws -> Void = IncomingFolder.moveToTrash

    /// Starts watching the folder chosen for the store's library, or stops if
    /// there is none. Called when a library opens and when the choice changes.
    func start(for store: ArchiveStore) {
        stop()
        self.store = store
        unavailable = nil
        guard let folder = IncomingFolder.folder(for: store.libraryURL) else { return }
        self.folder = folder
        do {
            try IncomingFolder.prepare(folder)
        } catch {
            unavailable = IncomingFolder.choice(for: store.libraryURL) == .iCloudDrive && IncomingFolder.iCloudDrive == nil
                ? String(localized: "iCloud Drive is turned off on this Mac.")
                : String(localized: "The folder is not available.")
            return
        }
        watcher = FolderWatcher(folder: folder) { [weak self] in
            Task { await self?.look() }
        }
        let interval = heartbeatInterval
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { return }
                await self?.look()
            }
        }
        Task { await look() }
    }

    func stop() {
        watcher?.stop()
        watcher = nil
        heartbeat?.cancel()
        heartbeat = nil
        settleCheck?.cancel()
        settleCheck = nil
        sieve = IncomingFolder.Sieve()
        folder = nil
        waiting = 0
        ignored = []
        failures = []
    }

    /// Looks at the folder now and takes what is ready.
    func look() async {
        guard let folder, let store, unavailable == nil else { return }
        if isLooking {
            lookAgain = true
            return
        }
        isLooking = true
        defer { isLooking = false }

        repeat {
            lookAgain = false
            let seen = sieve.look(at: folder)
            ignored = seen.ignored

            if !seen.ready.isEmpty {
                let outcome = await store.takeIncoming(seen.ready, dispose: dispose)
                failures = outcome.failures
                for failure in outcome.failures {
                    sieve.forget(folder.appending(path: failure.filename))
                }
                if !outcome.added.isEmpty || !outcome.duplicates.isEmpty {
                    let previous = arrival.map { $0.count } ?? 0
                    let previousDuplicates = arrival.map { $0.duplicates } ?? 0
                    arrival = Arrival(
                        count: previous + outcome.added.count,
                        duplicates: previousDuplicates + outcome.duplicates.count,
                        at: .now
                    )
                }
            }
            waiting = seen.waiting

            // Something is still being written: look again once it may have
            // settled, rather than waiting for the half-minute look.
            if seen.waiting > 0 || !seen.ready.isEmpty { scheduleSettleCheck() }
        } while lookAgain
    }

    private func scheduleSettleCheck() {
        guard settleCheck == nil else { return }
        let delay = settleDelay
        settleCheck = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.settleCheck = nil
            await self?.look()
        }
    }
}
