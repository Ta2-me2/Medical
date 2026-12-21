import AppKit
import UniformTypeIdentifiers

/// Leaving the application, however it is asked to leave.
///
/// Two things must happen on the way out: the last edits are written (the
/// autosave waits a moment after typing, and the review screen is all typing),
/// and the library's `Assistant/App.json` mark is taken away, so the MCP server
/// stops reporting Medical as open (DECISIONS п. 12, п. 14).
///
/// Quitting from the menu reaches `applicationShouldTerminate`. Medical run
/// from Terminal — the way copies are opened — is more often stopped with
/// Control-C or by closing the Terminal window, which sends a signal and,
/// left alone, ends the process on the spot. Those signals are caught here
/// and turned into an ordinary quit.
///
/// AppKit ignores a request to quit while a sheet is open. Here a sheet with
/// nothing typed in it is no reason to stay, and one holding something unsaved
/// (`holdsUnsavedInput`) makes Quit ask first (DECISIONS п. 23). The question
/// is asked in `quit`, before AppKit hears of it: once it may terminate, AppKit
/// closes the sheets and only then asks `applicationShouldTerminate`, when
/// there is nothing left to go back to. Quitting from the Dock or logging out
/// does not pass through `quit`, so there an unsaved sheet still stops it.
final class AppLifecycle: NSObject, NSApplicationDelegate {

    /// Set by the window once the store exists.
    var store: ArchiveStore?
    /// Set with the store: Continuity Camera hands its pages to Documents.
    var router: Router?

    private var signalSources: [any DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        for number in [SIGINT, SIGTERM, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { [weak self] in
                // Nobody may be there to answer a question.
                self?.leaveWithOpenSheets()
            }
            source.resume()
            signalSources.append(source)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(sheetWillBegin), name: NSWindow.willBeginSheetNotification, object: nil
        )
    }

    /// The notification names the parent, and comes before the sheet is on it.
    @objc private func sheetWillBegin(_ notification: Notification) {
        guard let parent = notification.object as? NSWindow else { return }
        DispatchQueue.main.async {
            for sheet in parent.sheets {
                sheet.preventsApplicationTerminationWhenModal = sheet.isDocumentEdited
            }
        }
    }

    /// Coming back to Medical is a good moment to look in the incoming folder:
    /// the phone was probably what the owner just put down (DECISIONS п. 17).
    func applicationDidBecomeActive(_ notification: Notification) {
        guard let store else { return }
        Task { await store.incoming.look() }
    }

    // MARK: - Continuity Camera, the AppKit way (DECISIONS п. 17)
    //
    // SwiftUI's `importsItemProviders` (RootView) takes pages from File ›
    // Import from iPhone or iPad only while it is in the key window's
    // responder chain, and a `Toggle` anywhere in the window switches it off
    // (SPEC sources, п. 8). The application's delegate is the last stop of the
    // responder chain, so answering here keeps the menu working whatever the
    // window shows.

    @objc func validRequestor(
        forSendType sendType: NSPasteboard.PasteboardType?,
        returnType: NSPasteboard.PasteboardType?
    ) -> Any? {
        guard sendType == nil, let returnType, router != nil,
              let type = UTType(returnType.rawValue),
              DeviceImport.contentTypes.contains(where: { type.conforms(to: $0) }) else { return nil }
        return self
    }

    @objc func readSelection(from pasteboard: NSPasteboard) -> Bool {
        guard let router else { return false }
        let providers = (pasteboard.pasteboardItems ?? []).compactMap { item -> NSItemProvider? in
            guard let raw = item.types.first(where: { pasteType in
                UTType(pasteType.rawValue).map { t in DeviceImport.contentTypes.contains { t.conforms(to: $0) } } ?? false
            }), let data = item.data(forType: raw), let type = UTType(raw.rawValue) else { return nil }
            let provider = NSItemProvider()
            provider.registerDataRepresentation(for: type) { completion in
                completion(data, nil)
                return nil
            }
            return provider
        }
        guard !providers.isEmpty else { return false }
        Task { @MainActor in
            router.importFromDevice(await DeviceImport.files(from: providers))
        }
        return true
    }

    /// Set once the store is written and closed: the second request to quit
    /// goes through.
    private var isClosed = false

    /// The Quit command.
    func quit() {
        guard NSApplication.shared.windows.contains(where: { $0.isSheet && $0.isDocumentEdited }) else {
            return NSApplication.shared.terminate(nil)
        }
        let alert = NSAlert()
        alert.messageText = String(localized: "Quit without saving?")
        alert.informativeText = String(localized: "What you typed in the open window is not saved yet and will be lost.")
        alert.addButton(withTitle: String(localized: "Go Back"))
        alert.addButton(withTitle: String(localized: "Quit Without Saving")).hasDestructiveAction = true
        if alert.runModal() == .alertSecondButtonReturn { leaveWithOpenSheets() }
    }

    private func leaveWithOpenSheets() {
        for window in NSApplication.shared.windows where window.isSheet {
            window.preventsApplicationTerminationWhenModal = false
        }
        NSApplication.shared.terminate(nil)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let store, !isClosed else { return .terminateNow }
        // Not `.terminateLater`: while AppKit waits for that reply it runs the
        // main run loop in a mode that does not drain the main queue, so the
        // save below would never run. Cancel, close, then quit again.
        Task { @MainActor in
            await store.close()
            isClosed = true
            sender.terminate(nil)
        }
        return .terminateCancel
    }
}
