import Foundation

/// The incoming folder (SPEC F2, DECISIONS п. 17): a folder Medical watches and
/// empties into the library's inbox, so a page photographed on an iPhone and
/// saved to iCloud Drive arrives without anyone opening the Mac.
///
/// This part decides *which* folder and *which* files in it are ready. Taking
/// them is `ArchiveStore.takeIncoming`; watching is `IncomingInbox`.
nonisolated enum IncomingFolder {

    /// The folder to watch for this run instead of the setting, the way
    /// `MEDICAL_LIBRARY` names the library. Experiments on a copy point it at
    /// a folder in `build/`, never at the real one in iCloud Drive.
    static let overrideVariable = "MEDICAL_INCOMING"

    /// What the folder is called when Medical makes it in iCloud Drive.
    static let defaultName = "Medical Inbox"

    // MARK: - Which folder

    enum Choice: Equatable, Sendable {
        /// Nothing is watched. The default: the folder in iCloud Drive is made
        /// when the owner asks for it, not by a launch.
        case off
        /// `iCloud Drive/Medical Inbox`, the folder an iPhone sees in Files.
        case iCloudDrive
        /// Any other folder the owner chose.
        case folder(URL)
    }

    /// Kept per library folder, like the person shown (DECISIONS п. 15): a copy
    /// of a library is a different folder, so it never inherits the real
    /// library's incoming folder and empties it into itself.
    static func settingKey(for library: URL) -> String {
        LibrarySettings.incomingFolder.key(for: library)
    }

    static func choice(for library: URL, in defaults: UserDefaults = .standard) -> Choice {
        guard let stored = defaults.string(forKey: settingKey(for: library)) else { return .off }
        if stored == "icloud" { return .iCloudDrive }
        if stored.hasPrefix("path:") {
            let path = String(stored.dropFirst("path:".count))
            if !path.isEmpty { return .folder(URL(fileURLWithPath: path, isDirectory: true)) }
        }
        return .off
    }

    static func setChoice(_ choice: Choice, for library: URL, in defaults: UserDefaults = .standard) {
        let key = settingKey(for: library)
        switch choice {
        case .off: defaults.removeObject(forKey: key)
        case .iCloudDrive: defaults.set("icloud", forKey: key)
        case .folder(let url): defaults.set("path:" + url.standardizedFileURL.path(percentEncoded: false), forKey: key)
        }
    }

    /// The folder `MEDICAL_INCOMING` names, or `nil` when it is unset or empty.
    static var override: URL? {
        ArchiveLocation.overridePath(getenv(overrideVariable).map { String(cString: $0) })
    }

    /// iCloud Drive on this Mac, or `nil` when it is turned off.
    static var iCloudDrive: URL? {
        let root = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appending(path: "Library/Mobile Documents/com~apple~CloudDocs", directoryHint: .isDirectory)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path(percentEncoded: false), isDirectory: &isDirectory),
              isDirectory.boolValue else { return nil }
        return root
    }

    static var iCloudDriveFolder: URL? {
        iCloudDrive?.appending(path: defaultName, directoryHint: .isDirectory)
    }

    /// The folder to watch for a library: the run's override, else the
    /// owner's choice. `nil` means nothing is watched.
    static func folder(for library: URL, in defaults: UserDefaults = .standard) -> URL? {
        if let override { return override }
        switch choice(for: library, in: defaults) {
        case .off: return nil
        case .iCloudDrive: return iCloudDriveFolder
        case .folder(let url): return url
        }
    }

    /// Makes the folder if it is missing and its parent exists — a chosen
    /// folder deleted on the iPhone comes back; a folder on a disk that is not
    /// connected does not get recreated somewhere it was never meant to be.
    static func prepare(_ folder: URL) throws {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: folder.path(percentEncoded: false), isDirectory: &isDirectory) {
            if isDirectory.boolValue { return }
            throw CocoaError(.fileWriteFileExists)
        }
        let parent = folder.deletingLastPathComponent()
        guard fileManager.fileExists(atPath: parent.path(percentEncoded: false)) else {
            throw CocoaError(.fileNoSuchFile)
        }
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: false)
    }

    // MARK: - Which files are ready

    /// What a file looked like at the last look. A file is taken only once it
    /// looks the same twice: an upload from iCloud or a copy from Finder is
    /// written over seconds, and the first sight of it may be half a page.
    struct Observation: Equatable, Sendable {
        var size: Int
        var modified: Date
    }

    struct Look: Equatable, Sendable {
        /// Files that stopped changing, oldest first.
        var ready: [URL] = []
        /// Files still being written or downloaded from iCloud.
        var waiting = 0
        /// Files Medical does not keep (not a PDF or a picture): left alone.
        var ignored: [String] = []
    }

    /// Looks at the folder and remembers what it saw for next time.
    struct Sieve: Sendable {
        private(set) var seen: [String: Observation] = [:]

        init() {}

        mutating func look(at folder: URL, fileManager: FileManager = .default) -> Look {
            let keys: [URLResourceKey] = [
                .isRegularFileKey, .fileSizeKey, .contentModificationDateKey,
                .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey,
            ]
            guard let items = try? fileManager.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: keys, options: []
            ) else {
                seen = [:]
                return Look()
            }

            var look = Look()
            var now: [String: Observation] = [:]
            var ready: [(url: URL, modified: Date)] = []

            for item in items {
                let name = item.lastPathComponent
                // iCloud's older placeholder for a file not downloaded yet:
                // ".Scan.pdf.icloud". Ask for the file; it shows up later.
                if name.hasPrefix("."), name.hasSuffix(".icloud") {
                    let real = String(name.dropFirst().dropLast(".icloud".count))
                    if IncomingFolder.accepts(real) {
                        try? fileManager.startDownloadingUbiquitousItem(at: folder.appending(path: real))
                        look.waiting += 1
                    }
                    continue
                }
                guard !name.hasPrefix(".") else { continue }

                let values = try? item.resourceValues(forKeys: Set(keys))
                guard values?.isRegularFile == true else { continue }
                guard IncomingFolder.accepts(name) else {
                    look.ignored.append(name)
                    continue
                }

                if values?.isUbiquitousItem == true,
                   let status = values?.ubiquitousItemDownloadingStatus, status != .current {
                    try? fileManager.startDownloadingUbiquitousItem(at: item)
                    look.waiting += 1
                    continue
                }

                let observation = Observation(
                    size: values?.fileSize ?? 0,
                    modified: values?.contentModificationDate ?? .distantPast
                )
                let key = item.standardizedFileURL.path(percentEncoded: false)
                now[key] = observation
                if observation.size > 0, seen[key] == observation {
                    ready.append((item, observation.modified))
                } else {
                    look.waiting += 1
                }
            }

            seen = now
            look.ready = ready.sorted { $0.modified < $1.modified }.map(\.url)
            look.ignored.sort()
            return look
        }

        /// Forgets a file, so that if it is still there next time (it could
        /// not be taken) it has to settle again before another try.
        mutating func forget(_ url: URL) {
            seen[url.standardizedFileURL.path(percentEncoded: false)] = nil
        }
    }

    /// PDFs and pictures: what a scan or a photo of a page is.
    static func accepts(_ filename: String) -> Bool {
        StoredDocument.Kind.inferred(from: URL(fileURLWithPath: filename)) != .other
    }

    // MARK: - Taking

    /// What one pass over the ready files did.
    struct Outcome: Equatable, Sendable {
        /// Now in the library's inbox.
        var added: [StoredDocument] = []
        /// Already in the library (same SHA-256): not added a second time.
        var duplicates: [String] = []
        /// Left in the folder, with the reason.
        var failures: [Failure] = []

        struct Failure: Equatable, Sendable {
            var filename: String
            var reason: String
        }
    }

    /// The default for a taken file: the Trash. iCloud carries only what has
    /// not been taken yet (DECISIONS п. 8, п. 17); the Trash keeps it for a
    /// while if the owner wants it back.
    static func moveToTrash(_ url: URL) throws {
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }
}
