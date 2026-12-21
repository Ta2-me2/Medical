import Foundation
import Observation

/// The sections listed in the sidebar (SPEC §4).
///
/// There is no Settings item by design. Library maintenance lives in the
/// application menu, where macOS users already look for it.
///
/// Raw values are kept from 1.0 where a section only changed its name, so a
/// window restored from an older session still lands somewhere sensible.
enum SidebarItem: String, CaseIterable, Identifiable, Hashable, Codable {
    case summary = "dashboard"
    case history = "timeline"
    case labs
    case documents
    case review
    /// Connecting an AI assistant, and what it has done (SPEC F12).
    case assistants

    var id: String { rawValue }

    /// The sections of 2.0, in the order a document travels: what the person
    /// is like now, what happened, the tests over time, the originals, and
    /// what waits to be checked.
    static let mainItems: [SidebarItem] = [.summary, .history, .labs, .documents, .review]

    var title: LocalizedStringResource {
        switch self {
        case .summary: "Summary"
        case .history: "History"
        case .labs: "Lab Results"
        case .documents: "Documents"
        case .review: "Review"
        case .assistants: "AI Assistants"
        }
    }

    var symbol: String {
        switch self {
        case .summary: "heart.text.clipboard"
        case .history: "calendar"
        case .labs: "chart.xyaxis.line"
        case .documents: "text.document"
        case .review: "checklist"
        case .assistants: "sparkles"
        }
    }
}

/// Which documents the Documents section lists (SPEC F3).
enum DocumentScope: String, CaseIterable, Identifiable, Hashable {
    case notProcessed
    case used
    case archived
    case all

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .notProcessed: "Not Processed"
        case .used: "In Records"
        case .archived: "Archived"
        case .all: "All"
        }
    }

    var status: DocumentStatus? {
        switch self {
        case .notProcessed: .notProcessed
        case .used: .used
        case .archived: .archived
        case .all: nil
        }
    }
}

/// A page pushed on top of a section.
enum Destination: Hashable {
    case event(UUID)
    /// The review screen on one record: its editor.
    case edit(UUID)
    /// The report for a doctor, about the person shown.
    case report
    /// The file for an AI chat.
    case digest
}

/// Where the interface currently is.
///
/// One navigation path, sitting on top of whichever section is open. Back is
/// therefore never a guess: it removes the last thing that was pushed, and what
/// is underneath is the page you were on when you pushed it.
@Observable
final class Router {

    var selection: SidebarItem? = .summary {
        didSet {
            if oldValue != selection { path.removeAll() }
        }
    }

    var path: [Destination] = []

    /// Searching swaps the root of the stack, so a new query has to bring the
    /// stack down with it — otherwise the answer arrives underneath whatever
    /// was already open and the search appears to have done nothing. Emptying
    /// the field is left alone: it should not yank a reader out of the page
    /// they are reading.
    var searchText: String = "" {
        didSet {
            if !searchText.isEmpty, oldValue != searchText { path.removeAll() }
        }
    }

    /// Set when something elsewhere asks for the file chooser. Documents owns
    /// importing, so every entry point routes there and raises this rather than
    /// each screen growing its own copy of the import machinery.
    var pendingImport = false

    /// Asks the window for the list of libraries (Library → Libraries…).
    var isChoosingLibrary = false

    var isSearching: Bool { !searchText.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Opens a record from anywhere: a document, a search result, an order.
    ///
    /// Pushed onto the section already open, never onto a different one, so
    /// Back returns to where the person was.
    func open(event id: UUID) {
        guard path.last != .event(id) else { return }
        path.append(.event(id))
    }

    /// Opens the doctor's report on top of the section, so Back returns to it.
    func showReport() {
        searchText = ""
        if path.last != .report { path.append(.report) }
    }

    /// Opens the file for an AI chat the same way.
    func showDigest() {
        searchText = ""
        if path.last != .digest { path.append(.digest) }
    }

    func show(_ item: SidebarItem) {
        searchText = ""
        selection = item
        path.removeAll()
    }

    /// The draft the Review section shows; `nil` for the first in the queue.
    var reviewedDraftID: UUID?

    /// Opens the Review section on a draft.
    func review(_ id: UUID) {
        searchText = ""
        reviewedDraftID = id
        selection = .review
        path.removeAll()
    }

    /// Set when the Review section should open on suggestions, not drafts.
    var wantsSuggestions = false

    func showSuggestions() {
        reviewedDraftID = nil
        wantsSuggestions = true
        show(.review)
    }

    /// Asks for a new record or the editor of one. The window answers it
    /// (`RootView`): a new record is a draft made in the archive and shown on
    /// the review screen, an existing one opens there in place.
    var newRecordSource: NewRecordSource?

    enum NewRecordSource: Identifiable, Hashable {
        /// Start by choosing a document, or none at all.
        case chooseSource
        /// Start from a document already in the inbox.
        case document(UUID)
        /// Edit a record that already exists.
        case existing(UUID)

        var id: String {
            switch self {
            case .chooseSource: "new"
            case .document(let id): "doc-\(id)"
            case .existing(let id): "event-\(id)"
            }
        }
    }

    /// Asks the window for the "Add from iPhone" sheet (SPEC F2), from the
    /// File menu or Documents.
    var isSettingUpIncoming = false

    /// Pages Continuity Camera handed over, waiting for Documents to import
    /// them the way it imports chosen files.
    var pendingDeviceFiles: [URL] = []

    /// Takes pages from an iPhone near the Mac to Documents (DECISIONS п. 17).
    func importFromDevice(_ files: [URL]) {
        guard !files.isEmpty else { return }
        searchText = ""
        selection = .documents
        path.removeAll()
        pendingDeviceFiles += files
    }

    /// Takes the user to Documents with the file chooser open.
    func startImport() {
        searchText = ""
        selection = .documents
        path.removeAll()
        pendingImport = true
    }

    func newRecord() {
        newRecordSource = .chooseSource
    }

    func newRecord(from documentID: UUID) {
        newRecordSource = .document(documentID)
    }

    func edit(eventID: UUID) {
        newRecordSource = .existing(eventID)
    }

    /// Set to ask the window for the "Add Person" sheet, from the menu bar or
    /// the sidebar.
    var isAddingPerson = false

    /// The person whose removal waits for a yes (File → Remove…).
    var removingPersonID: UUID?

    /// The person whose profile sheet is open (switcher → Edit…, Summary → Edit Profile).
    var editingPersonID: UUID?

    /// Documents opens on a scope; others ask for one (the Summary's "waiting
    /// to be read" banner asks for the unprocessed ones).
    var pendingDocumentScope: DocumentScope?

    /// The test Lab Results opens on, asked for by the Summary.
    var pendingLabTest: String?

    func showLab(named name: String) {
        pendingLabTest = name
        show(.labs)
    }

    /// The one category History opens on, asked for by the Summary.
    var pendingHistoryCategory: EventCategory?

    func showHistory(of category: EventCategory) {
        pendingHistoryCategory = category
        show(.history)
    }

    func showUnprocessedDocuments() {
        pendingDocumentScope = .notProcessed
        show(.documents)
    }
}
