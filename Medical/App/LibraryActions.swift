import AppKit
import Observation
import UniformTypeIdentifiers

/// What is done to a library as a whole: backing it up, restoring one,
/// checking its originals (SPEC §4). Asked for from the menu bar and the
/// Share button, answered by the window.
@Observable
final class LibraryActions {

    /// What is being done now, shown at the foot of the sidebar.
    private(set) var activity: String?
    var isWorking: Bool { activity != nil }

    private let store: ArchiveStore

    init(store: ArchiveStore) {
        self.store = store
    }

    /// Ask first, write second. See `SavePanel`.
    func backUp() {
        let library = store.libraryURL
        let stamp = DateValue.calendarString(from: .now)
        guard let url = SavePanel.destination(
            suggestedName: "\(library.lastPathComponent) \(stamp).zip",
            contentType: .zip
        ) else { return }

        perform(String(localized: "Backing up…"), failure: String(localized: "Backup Failed")) { [store] in
            await store.saveNow()
            try await Task.detached(priority: .userInitiated) {
                try LibraryBackup.export(from: library, to: url)
            }.value
            store.announcement = .init(
                title: String(localized: "Backup Ready"),
                message: String(localized: "The whole library is in “\(url.lastPathComponent)”: records, originals and earlier versions."),
                file: url
            )
        }
    }

    func restore() {
        guard let backup = SavePanel.fileToOpen(contentType: .zip) else { return }
        let previous = store.libraryURL.lastPathComponent

        perform(String(localized: "Restoring…"), failure: String(localized: "Restore Failed")) { [store] in
            let restored = try await Task.detached(priority: .userInitiated) {
                // Into the folder of libraries, not beside whichever one
                // happens to be open — a restored library belongs with the
                // others, or the list will not find it again.
                try LibraryBackup.restore(from: backup, into: ArchiveLocation.container)
            }.value
            await store.relocate(to: restored)
            store.announcement = .init(
                title: String(localized: "Library Restored"),
                message: String(localized: "“\(restored.lastPathComponent)” is now open. “\(previous)” is unchanged, and both are in Libraries.")
            )
        }
    }

    /// Reads every original again and compares it with what was imported.
    /// Damaged files stay listed on the Summary; here the answer is said
    /// either way, because silence would look like nothing had happened.
    func verify() {
        perform(String(localized: "Checking originals…"), failure: String(localized: "Check Failed")) { [store] in
            await store.verifyIntegrity()
            let broken = store.integrityIssues.count
            store.announcement = broken == 0
                ? .init(
                    title: String(localized: "All Originals Are Intact"),
                    message: String(localized: "\(store.archive.documentCount) files match what was imported.")
                )
                : .init(
                    title: String(localized: "Some Originals Need Attention"),
                    message: String(localized: "\(broken) files are missing or changed. They are listed on the Summary.")
                )
        }
    }

    func revealInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([store.libraryURL])
    }

    private func perform(_ activity: String, failure title: String, _ work: @escaping () async throws -> Void) {
        guard !isWorking else { return }
        self.activity = activity
        Task {
            do {
                try await work()
            } catch {
                store.announcement = .init(title: title, message: error.localizedDescription)
            }
            self.activity = nil
        }
    }
}
