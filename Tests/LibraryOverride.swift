import Foundation

/// Checks `MEDICAL_LIBRARY`: a run pointed at a library of its own opens that
/// library, and leaves the stored setting and every folder in Application
/// Support exactly as it found them.
///
/// Runs against the same stand-in home directory as the location checks, and
/// sets the variable in this process with `setenv`, the way a launch would.
func checkLibraryOverride() async {
    let fileManager = FileManager.default
    let key = "libraryFolderPath"
    let variable = ArchiveLocation.overrideVariable

    guard let stub = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"], !stub.isEmpty else {
        section("A library for experiments")
        check("run.sh provides a stand-in home directory", false)
        return
    }

    let home = URL(fileURLWithPath: stub, isDirectory: true)
    let documents = home.appending(path: "Documents", directoryHint: .isDirectory)
    let support = home.appending(path: "Library/Application Support", directoryHint: .isDirectory)
    let container = support.appending(path: ArchiveLocation.containerName, directoryHint: .isDirectory)
    let owners = container.appending(path: "My Library", directoryHint: .isDirectory)
    let experiments = home.appending(path: "build/libraries", directoryHint: .isDirectory)
    let copy = experiments.appending(path: "copy", directoryHint: .isDirectory)

    func exists(_ url: URL) -> Bool { fileManager.fileExists(atPath: url.path(percentEncoded: false)) }
    func stored() -> String? { UserDefaults.standard.string(forKey: key) }
    func same(_ a: URL, _ b: URL) -> Bool { FilePath.normalised(a) == FilePath.normalised(b) }

    func makeLibrary(at url: URL) {
        try? fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        try? Data("{}".utf8).write(to: url.appending(path: ArchiveLocation.archiveFilename))
    }

    func reset() {
        unsetenv(variable)
        for folder in [documents, support, home.appending(path: "build")] {
            try? fileManager.removeItem(at: folder)
        }
        try? fileManager.createDirectory(at: documents, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: support, withIntermediateDirectories: true)
        makeLibrary(at: owners)
        makeLibrary(at: copy)
        UserDefaults.standard.set(owners.path(percentEncoded: false), forKey: key)
    }

    section("A library for experiments")

    reset()
    check("unset, the stored library opens", same(ArchiveLocation.current, owners))
    check("unset, there is no override", ArchiveLocation.override == nil)

    setenv(variable, copy.path(percentEncoded: false), 1)
    check("set, the named library opens", same(ArchiveLocation.current, copy))
    check("the stored setting is not rewritten by reading it", stored() == owners.path(percentEncoded: false))
    check("its folder stands in for the folder of libraries", same(ArchiveLocation.container, experiments))

    ArchiveLocation.setCurrent(experiments.appending(path: "other", directoryHint: .isDirectory))
    check("switching libraries leaves the stored setting alone", stored() == owners.path(percentEncoded: false))
    check("and the next look still finds the named library", same(ArchiveLocation.current, copy))

    setenv(variable, "   ", 1)
    check("a blank value is no override", ArchiveLocation.override == nil)
    check("and the stored library opens", same(ArchiveLocation.current, owners))

    check("~ is expanded",
          ArchiveLocation.overridePath("~/Experiments/one").map(FilePath.normalised)
            == FilePath.normalised(NSString(string: "~/Experiments/one").expandingTildeInPath))
    check("a relative path is taken from the working directory",
          ArchiveLocation.overridePath("build/libraries/copy").map { same($0,
            URL(fileURLWithPath: fileManager.currentDirectoryPath + "/build/libraries/copy")) } == true)
    check("a path with .. is tidied",
          ArchiveLocation.overridePath("/private/tmp/a/../b").map(FilePath.normalised) == "/private/tmp/b")

    section("An experiment moves no folders")

    // Each tidy-up an ordinary launch does is staged here so that it would
    // happen without the variable — and then must not happen with it.
    reset()
    let legacy = documents.appending(path: "Medical ID Library", directoryHint: .isDirectory)
    makeLibrary(at: legacy)
    UserDefaults.standard.set(legacy.path(percentEncoded: false), forKey: key)
    setenv(variable, copy.path(percentEncoded: false), 1)
    check("a library in Documents is not adopted", ArchiveLocation.adoptLegacyLibraryIfNeeded() == .notNeeded)
    check("it stays where it was", exists(legacy))
    check("and the setting still points at it", stored() == legacy.path(percentEncoded: false))

    reset()
    let oldContainer = support.appending(path: "Medical ID", directoryHint: .isDirectory)
    try? fileManager.removeItem(at: container)
    makeLibrary(at: oldContainer.appending(path: "Medical Library", directoryHint: .isDirectory))
    setenv(variable, copy.path(percentEncoded: false), 1)
    check("the old folder is not renamed", ArchiveLocation.adoptRenamedContainerIfNeeded() == nil)
    check("it keeps its old name", exists(oldContainer) && !exists(container))

    reset()
    // An early restore left in the owner's folder of libraries, one level too deep.
    let wrapper = container.appending(path: "Unzipped", directoryHint: .isDirectory)
    makeLibrary(at: wrapper.appending(path: "Restored", directoryHint: .isDirectory))
    setenv(variable, copy.path(percentEncoded: false), 1)
    check("nested libraries are not flattened", ArchiveLocation.flattenNestedLibraries().isEmpty)
    check("the wrapper is still there", exists(wrapper.appending(path: "Restored")))

    // Without the variable the same staging does move it: the guard is what
    // kept it still, not a staging that would never have moved anything.
    unsetenv(variable)
    check("an ordinary launch would have flattened it", ArchiveLocation.flattenNestedLibraries().count == 1)

    section("The store on an experiment")

    reset()
    setenv(variable, copy.path(percentEncoded: false), 1)
    let store = ArchiveStore()
    check("the store opens the named library", same(store.libraryURL, copy))
    await store.load()
    store.update { $0.patient.fullName = "Test Owner" }
    await store.saveNow()
    check("edits are written to the named library",
          (try? String(contentsOf: copy.appending(path: ArchiveLocation.archiveFilename), encoding: .utf8))?
            .contains("Test Owner") == true)
    check("the owner's library is not written",
          (try? String(contentsOf: owners.appending(path: ArchiveLocation.archiveFilename), encoding: .utf8)) == "{}")

    let other = experiments.appending(path: "other", directoryHint: .isDirectory)
    makeLibrary(at: other)
    await store.relocate(to: other)
    check("switching in the app opens the other library", same(store.libraryURL, other))
    check("and the stored setting is still the owner's", stored() == owners.path(percentEncoded: false))

    unsetenv(variable)
    reset()
    unsetenv(variable)
    try? fileManager.removeItem(at: home.appending(path: "build"))
    UserDefaults.standard.removeObject(forKey: key)
}
