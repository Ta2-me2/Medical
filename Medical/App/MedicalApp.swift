import SwiftUI

@main
struct MedicalApp: App {

    @State private var store: ArchiveStore
    @State private var router = Router()
    @State private var settings = AppSettings()
    @State private var library: LibraryActions
    @NSApplicationDelegateAdaptor private var lifecycle: AppLifecycle

    /// The library is put where it belongs before anything is allowed to read
    /// it, so the store is built pointing at the folder it actually ended up
    /// in rather than at one that moved out from under it a moment later.
    init() {
        // Order matters: every path below is built from the application's own
        // folder, so that folder settles on its name first.
        ArchiveLocation.adoptRenamedContainerIfNeeded()
        let move = ArchiveLocation.adoptLegacyLibraryIfNeeded()
        ArchiveLocation.flattenNestedLibraries()
        // Connected assistants start the server through a launcher that names
        // this application's place, which may have changed (DECISIONS п. 21).
        AssistantConnection.current().refreshLauncher()
        let store = ArchiveStore(libraryMove: move)
        _store = State(initialValue: store)
        _library = State(initialValue: LibraryActions(store: store))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(router)
                .environment(settings)
                .environment(library)
                .frame(
                    minWidth: Metrics.windowMinWidth,
                    minHeight: Metrics.windowMinHeight
                )
                // Applied here as well as in `init`, because AppKit does not
                // reliably keep a Dock icon set before the app finished
                // launching.
                .task {
                    settings.apply()
                    lifecycle.store = store
                    lifecycle.router = router
                }
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1180, height: 760)
        .commands {
            ArchiveCommands(store: store, router: router, library: library, quit: lifecycle.quit)
            // File › Import from iPhone or iPad (Continuity Camera, SPEC F2).
            // What arrives is taken by `importsItemProviders` in `RootView`.
            ImportFromDevicesCommands()
        }

        Window(Text(AboutWindow.title), id: AboutWindow.id) {
            AboutView()
                .environment(settings)
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .defaultPosition(.center)
        .restorationBehavior(.disabled)
    }
}

/// Menu bar commands.
///
/// Everything that would have gone in a Settings window lives here instead:
/// the library is a folder, and the things you do to it are actions, not
/// preferences.
struct ArchiveCommands: Commands {
    let store: ArchiveStore
    let router: Router
    let library: LibraryActions
    let quit: () -> Void

    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Medical") { openWindow(id: AboutWindow.id) }
        }

        // Asks before an open sheet loses what was typed in it.
        CommandGroup(replacing: .appTermination) {
            Button("Quit Medical", action: quit)
                .keyboardShortcut("q", modifiers: .command)
        }

        CommandGroup(replacing: .newItem) {
            Button("New Medical Record") { router.newRecord() }
                .keyboardShortcut("n", modifiers: .command)

            Button("New Person…") { router.isAddingPerson = true }

            Divider()

            Button("Import Documents…") { router.startImport() }
                .keyboardShortcut("i", modifiers: .command)

            Button("Add from iPhone…") { router.isSettingUpIncoming = true }

            Divider()

            Button("Doctor Report") { router.showReport() }
                .keyboardShortcut("r", modifiers: [.command, .shift])

            Button("File for AI Chat") { router.showDigest() }

            Button("AI Assistants") { router.show(.assistants) }

            Divider()

            // The owner stays: everything unowned falls back to them.
            Button("Remove \(store.person.shownName)…") { router.removingPersonID = store.person.id }
                .disabled(!store.archive.canRemovePerson(store.person.id))
        }

        // The folder itself, as a whole.
        CommandMenu("Library") {
            Button("Save Now") {
                Task { await store.saveNow() }
            }
            .keyboardShortcut("s", modifiers: .command)

            Divider()

            Button("Libraries…") { router.isChoosingLibrary = true }
            Button("Show Library in Finder") { library.revealInFinder() }

            Divider()

            Button("Back Up Library…") { library.backUp() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(library.isWorking)
            Button("Restore from Backup…") { library.restore() }
                .disabled(library.isWorking)
            Button("Verify Originals") { library.verify() }
                .disabled(library.isWorking)
        }
    }
}
