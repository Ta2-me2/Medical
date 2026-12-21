import Foundation

/// The incoming folder (SPEC F2, DECISIONS п. 17): which folder, which files
/// in it are ready, and taking them — file first, record second, the source
/// last and only when the copy is safe. Made-up files in a temporary folder;
/// taken files go to a folder of the check's own, never to the Trash.
func checkIncoming() async {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appending(path: "medical-incoming-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? fileManager.removeItem(at: root) }
    let folder = root.appending(path: "Medical Inbox", directoryHint: .isDirectory)
    let taken = root.appending(path: "taken", directoryHint: .isDirectory)
    try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
    try? fileManager.createDirectory(at: taken, withIntermediateDirectories: true)

    func put(_ name: String, _ text: String, in directory: URL? = nil) -> URL {
        let url = (directory ?? folder).appending(path: name)
        try? Data(text.utf8).write(to: url)
        return url
    }
    func exists(_ url: URL) -> Bool { fileManager.fileExists(atPath: url.path(percentEncoded: false)) }
    let moveAside: (URL) throws -> Void = { url in
        try fileManager.moveItem(at: url, to: taken.appending(path: UUID().uuidString + "-" + url.lastPathComponent))
    }

    section("Incoming folder: which folder")

    let defaults = UserDefaults.standard
    let libraryA = root.appending(path: "libraries/real", directoryHint: .isDirectory)
    let libraryB = root.appending(path: "libraries/copy", directoryHint: .isDirectory)
    unsetenv(IncomingFolder.overrideVariable)
    check("off until the owner chooses", IncomingFolder.choice(for: libraryA, in: defaults) == .off)
    check("so nothing is watched", IncomingFolder.folder(for: libraryA, in: defaults) == nil)
    IncomingFolder.setChoice(.folder(folder), for: libraryA, in: defaults)
    check("a chosen folder is kept", IncomingFolder.choice(for: libraryA, in: defaults) == .folder(folder))
    check("for that library only: a copy is not given it", IncomingFolder.choice(for: libraryB, in: defaults) == .off)
    IncomingFolder.setChoice(.iCloudDrive, for: libraryB, in: defaults)
    check("iCloud Drive is a choice of its own", IncomingFolder.choice(for: libraryB, in: defaults) == .iCloudDrive)
    let other = root.appending(path: "elsewhere", directoryHint: .isDirectory)
    setenv(IncomingFolder.overrideVariable, other.path(percentEncoded: false), 1)
    check("MEDICAL_INCOMING wins for the run",
          IncomingFolder.folder(for: libraryA, in: defaults).map(FilePath.normalised) == FilePath.normalised(other))
    unsetenv(IncomingFolder.overrideVariable)
    IncomingFolder.setChoice(.off, for: libraryA, in: defaults)
    IncomingFolder.setChoice(.off, for: libraryB, in: defaults)
    check("off forgets the choice", defaults.string(forKey: IncomingFolder.settingKey(for: libraryA)) == nil)

    let made = root.appending(path: "made/Inbox", directoryHint: .isDirectory)
    check("a missing folder is made when its parent exists", (try? IncomingFolder.prepare(root.appending(path: "Fresh"))) != nil && exists(root.appending(path: "Fresh")))
    check("not when its parent is missing too", (try? IncomingFolder.prepare(made)) == nil && !exists(made))

    section("Incoming folder: which files are ready")

    var sieve = IncomingFolder.Sieve()
    let scan = put("Scan 1.pdf", "%PDF-1.4 first page")
    let photo = put("IMG_0001.HEIC", "a photo of a page")
    _ = put(".DS_Store", "finder")
    _ = put("notes.docx", "a word file")
    _ = put("empty.pdf", "")
    try? fileManager.createDirectory(at: folder.appending(path: "Subfolder"), withIntermediateDirectories: true)

    var look = sieve.look(at: folder)
    check("nothing is taken at first sight", look.ready.isEmpty)
    check("the PDF, the photo and the empty file wait", look.waiting == 3)
    check("a Word file is left alone and named", look.ignored == ["notes.docx"])

    look = sieve.look(at: folder)
    check("unchanged at the second look: ready", Set(look.ready.map(\.lastPathComponent)) == ["Scan 1.pdf", "IMG_0001.HEIC"])
    check("hidden files, folders and empty files are not", !look.ready.contains { ["empty.pdf", ".DS_Store", "Subfolder"].contains($0.lastPathComponent) })

    try? Data("%PDF-1.4 first page and a second".utf8).write(to: scan)
    look = sieve.look(at: folder)
    check("a file still growing waits again", look.ready.map(\.lastPathComponent) == [photo.lastPathComponent])
    var fresh = IncomingFolder.Sieve()
    check("a missing folder is an empty look", fresh.look(at: root.appending(path: "nope")).ready.isEmpty)
    for name in ["Scan 1.pdf", "IMG_0001.HEIC", ".DS_Store", "notes.docx", "empty.pdf"] {
        try? fileManager.removeItem(at: folder.appending(path: name))
    }

    section("Incoming folder: taking files into the inbox")

    let library = root.appending(path: "libraries/stage", directoryHint: .isDirectory)
    let store = ArchiveStore(persistence: FileArchivePersistence(root: library), acceptsAssistantChanges: false)
    await store.load()

    let first = put("Discharge.pdf", "%PDF-1.4 made-up discharge summary")
    let second = put("Blood test.jpg", "made-up photo of a blood test")
    var outcome = await store.takeIncoming([first, second], dispose: moveAside)
    check("both are added", outcome.added.count == 2 && outcome.failures.isEmpty)
    check("both wait in the inbox", store.archive.documents.allSatisfy { store.archive.status(of: $0) == .notProcessed } && store.archive.documents.count == 2)
    check("and belong to the owner", store.archive.documents.allSatisfy { $0.personIDs == [store.archive.patient.id] })
    check("the copies are in Originals with the file's SHA-256",
          outcome.added.allSatisfy { doc in
              (try? Data(contentsOf: store.fileURL(for: doc))).map(FileArchivePersistence.hash(of:)) == doc.contentHash
          })
    check("and read-only", outcome.added.allSatisfy { doc in
        ((try? fileManager.attributesOfItem(atPath: store.fileURL(for: doc).path(percentEncoded: false)))?[.posixPermissions] as? Int) == 0o444
    })
    let onDisk = (try? String(contentsOf: library.appending(path: ArchiveLocation.archiveFilename), encoding: .utf8)) ?? ""
    check("the archive on disk names them before the sources go", outcome.added.allSatisfy { onDisk.contains($0.contentHash) })
    check("the sources left the folder", !exists(first) && !exists(second))
    check("and went where they were sent, unchanged",
          ((try? fileManager.contentsOfDirectory(atPath: taken.path(percentEncoded: false))) ?? []).count == 2)
    check("the original name is kept", Set(outcome.added.map(\.originalFilename)) == ["Discharge.pdf", "Blood test.jpg"])

    let again = put("Discharge copy.pdf", "%PDF-1.4 made-up discharge summary")
    outcome = await store.takeIncoming([again], dispose: moveAside)
    check("the same file again is not added", outcome.added.isEmpty && outcome.duplicates == ["Discharge copy.pdf"])
    check("the library still has two", store.archive.documents.count == 2)
    check("and the duplicate leaves the folder too", !exists(again))

    let twins = [put("Twin A.pdf", "%PDF-1.4 same content"), put("Twin B.pdf", "%PDF-1.4 same content")]
    outcome = await store.takeIncoming(twins, dispose: moveAside)
    check("two equal files in one batch are one document", outcome.added.count == 1 && outcome.duplicates.count == 1)

    let stuck = put("Stuck.pdf", "%PDF-1.4 cannot be moved")
    outcome = await store.takeIncoming([stuck], dispose: { _ in throw CocoaError(.fileWriteNoPermission) })
    check("a source that cannot be moved: the document is still added", outcome.added.count == 1)
    check("the problem is said", outcome.failures.first?.filename == "Stuck.pdf")
    check("and the file stays", exists(stuck))
    outcome = await store.takeIncoming([stuck], dispose: moveAside)
    check("next time it is a duplicate and goes", outcome.added.isEmpty && outcome.duplicates == ["Stuck.pdf"] && !exists(stuck))

    let locked = put("Locked.pdf", "%PDF-1.4 unreadable")
    try? fileManager.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path(percentEncoded: false))
    let countBefore = store.archive.documents.count
    outcome = await store.takeIncoming([locked], dispose: moveAside)
    check("an unreadable file is not added", outcome.added.isEmpty && store.archive.documents.count == countBefore)
    check("it stays in the folder with a reason", exists(locked) && outcome.failures.first?.filename == "Locked.pdf")
    try? fileManager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path(percentEncoded: false))
    try? fileManager.removeItem(at: locked)

    section("Incoming folder: watched while the library is open")

    let watchedLibrary = root.appending(path: "libraries/watched", directoryHint: .isDirectory)
    let watchedFolder = root.appending(path: "build/incoming/stage", directoryHint: .isDirectory)
    try? fileManager.createDirectory(at: watchedFolder.deletingLastPathComponent(), withIntermediateDirectories: true)
    setenv(ArchiveLocation.overrideVariable, watchedLibrary.path(percentEncoded: false), 1)
    setenv(IncomingFolder.overrideVariable, watchedFolder.path(percentEncoded: false), 1)
    defer {
        unsetenv(ArchiveLocation.overrideVariable)
        unsetenv(IncomingFolder.overrideVariable)
    }

    let app = ArchiveStore()
    app.incoming.dispose = moveAside
    app.incoming.settleDelay = .milliseconds(200)
    await app.load()
    check("opening the library starts watching its folder",
          app.incoming.folder.map(FilePath.normalised) == FilePath.normalised(watchedFolder))
    check("the folder is made", exists(watchedFolder))

    let arriving = put("From iPhone.pdf", "%PDF-1.4 made-up scan from a phone", in: watchedFolder)
    var waited = 0
    while app.archive.documents.isEmpty && waited < 50 {
        try? await Task.sleep(for: .milliseconds(100))
        waited += 1
    }
    check("a file put in the folder arrives in the inbox by itself", app.archive.documents.count == 1)
    check("its source left the folder", !exists(arriving))
    check("the arrival is announced", app.incoming.arrival?.count == 1)

    section("Renaming the open library: nothing stops listening")

    let person = UUID().uuidString
    defaults.set(person, forKey: LibrarySettings.selectedPerson.key(for: watchedLibrary))
    defaults.set(["a|b"], forKey: LibrarySettings.dismissedLabDuplicates.key(for: watchedLibrary))
    let renamed = try? await app.rename(watchedLibrary, to: "Renamed", using: LibraryDirectory())
    guard let renamed else { return check("the open library can be renamed", false) }
    check("the store is at the new folder", FilePath.normalised(app.libraryURL) == FilePath.normalised(renamed) && !exists(watchedLibrary))
    check("the archive stays on screen", app.loadState == .ready && app.archive.documents.count == 1)
    check("the settings came along",
          defaults.string(forKey: LibrarySettings.selectedPerson.key(for: renamed)) == person
            && defaults.stringArray(forKey: LibrarySettings.dismissedLabDuplicates.key(for: renamed)) == ["a|b"])
    check("and left the old name", defaults.object(forKey: LibrarySettings.selectedPerson.key(for: watchedLibrary)) == nil)

    _ = put("Second page.pdf", "%PDF-1.4 another made-up scan", in: watchedFolder)
    var fields = DraftFields()
    fields.title = "Written after the rename"
    fields.category = .consultation
    fields.date = DateValue(.now, precision: .day)
    let change = AssistantChange(
        source: RecordSource(kind: .assistant, name: "Example"), kind: .createDraft, recordID: UUID(), fields: fields
    )
    check("an assistant finds the library open at its new name", AssistantQueue.isAppOpen(on: renamed))
    _ = try? AssistantQueue.enqueue(change, in: renamed)
    waited = 0
    while (app.archive.documents.count < 2 || app.archive.events.isEmpty) && waited < 50 {
        try? await Task.sleep(for: .milliseconds(100))
        waited += 1
    }
    check("a file put in the folder still arrives by itself", app.archive.documents.count == 2)
    check("an assistant's draft is still taken by itself", app.archive.events.map(\.title) == ["Written after the rename"])
    check("and nothing recreated the old folder", !exists(watchedLibrary))
    for setting in LibrarySettings.allCases { defaults.removeObject(forKey: setting.key(for: renamed)) }

    await app.close()
    check("closing stops watching", app.incoming.folder == nil)
}
