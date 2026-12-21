import Darwin
import Foundation

/// The folder through which assistants' changes reach the application
/// (DECISIONS п. 12).
///
///     <library>/Assistant/Queue/      changes waiting, one JSON file each — written by medical-mcp
///     <library>/Assistant/Failed/     changes the application refused, kept as they came
///     <library>/Assistant/Journal.jsonl   one line per change handled — written by the application
///     <library>/Assistant/App.json    the application's process while it has this library open
///
/// Shared by the server and the application. The server only ever calls
/// `enqueue` (and reads); everything that removes, moves or journals is the
/// application's, the library's one writer.
nonisolated enum AssistantQueue {

    static let folderName = "Assistant"
    static let queueFolderName = "Queue"
    static let failedFolderName = "Failed"
    static let journalFilename = "Journal.jsonl"
    static let appFilename = "App.json"

    static func folder(in root: URL) -> URL { root.appending(path: folderName, directoryHint: .isDirectory) }
    static func queueFolder(in root: URL) -> URL { folder(in: root).appending(path: queueFolderName, directoryHint: .isDirectory) }
    static func failedFolder(in root: URL) -> URL { folder(in: root).appending(path: failedFolderName, directoryHint: .isDirectory) }
    static func journalURL(in root: URL) -> URL { folder(in: root).appending(path: journalFilename) }
    static func appURL(in root: URL) -> URL { folder(in: root).appending(path: appFilename) }

    // MARK: - Coding

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    /// One line per value, for the journal.
    static var lineEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    // MARK: - The server's side

    enum QueueError: Error, CustomStringConvertible {
        case noLibrary(URL)
        case unwritable(String)

        var description: String {
            switch self {
            case .noLibrary(let url):
                "There is no Medical library at \(url.path(percentEncoded: false)) (Archive.json is missing). Open Medical once, or set MEDICAL_LIBRARY to a library folder."
            case .unwritable(let reason):
                "The change could not be put in Medical's queue: \(reason)"
            }
        }
    }

    /// Puts a change in the queue and returns its file.
    ///
    /// Written under a hidden name and then renamed, so the application never
    /// reads half a file. Only into an existing library: a folder without
    /// `Archive.json` is not one, and the queue is not a way of making one.
    @discardableResult
    static func enqueue(_ change: AssistantChange, in root: URL) throws -> URL {
        let archive = root.appending(path: ArchiveLocation.archiveFilename)
        guard FileManager.default.fileExists(atPath: archive.path(percentEncoded: false)) else {
            throw QueueError.noLibrary(root)
        }
        let folder = queueFolder(in: root)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let data = try encoder.encode(change)
            let name = fileName(for: change)
            let temporary = folder.appending(path: ".\(name).tmp")
            try data.write(to: temporary, options: .atomic)
            let destination = folder.appending(path: name)
            try FileManager.default.moveItem(at: temporary, to: destination)
            return destination
        } catch {
            throw QueueError.unwritable(error.localizedDescription)
        }
    }

    /// `20261217-213012-345-000000123456789012-<id>.json`: the time in UTC to
    /// the millisecond, then the machine's uptime in nanoseconds, which only
    /// grows — so changes from one server sort in the order they were made,
    /// even within one millisecond.
    static func fileName(for change: AssistantChange) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let order = String(format: "%020llu", DispatchTime.now().uptimeNanoseconds)
        return "\(formatter.string(from: change.createdAt))-\(order)-\(change.id.uuidString.lowercased()).json"
    }

    // MARK: - Reading the queue

    struct Pending: Sendable {
        var url: URL
        /// `nil` when the file could not be read as a change.
        var change: AssistantChange?
        var problem: String?
    }

    /// Changes waiting, oldest first. Hidden files (half-written ones) are skipped.
    static func pending(in root: URL) -> [Pending] {
        let folder = queueFolder(in: root)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        return names
            .filter { !$0.hasPrefix(".") && $0.hasSuffix(".json") }
            .sorted()
            .map { name in
                let url = folder.appending(path: name)
                do {
                    let change = try decoder.decode(AssistantChange.self, from: Data(contentsOf: url))
                    return Pending(url: url, change: change)
                } catch {
                    return Pending(url: url, change: nil, problem: "The change file could not be read: \(error.localizedDescription)")
                }
            }
    }

    // MARK: - The journal

    struct JournalEntry: Codable, Hashable, Sendable {
        enum Outcome: String, Codable, Sendable {
            case applied
            case refused
        }

        var at: Date
        var changeID: UUID?
        var kind: String
        var source: String
        var outcome: Outcome
        var message: String
        var recordID: UUID?
        var documentID: UUID?
        /// The queue file, for a change that could not be read at all.
        var file: String?
    }

    /// The last `limit` lines of the journal, oldest first. Only the tail of
    /// the file is read: the journal only grows.
    static func journal(in root: URL, limit: Int = 200) -> [JournalEntry] {
        guard let handle = try? FileHandle(forReadingFrom: journalURL(in: root)) else { return [] }
        defer { try? handle.close() }
        let tail: UInt64 = 512 * 1024
        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > tail ? size - tail : 0
        try? handle.seek(toOffset: start)
        let data = (try? handle.readToEnd()) ?? Data()
        var lines = data.split(separator: UInt8(ascii: "\n"))
        if start > 0, !lines.isEmpty { lines.removeFirst() }  // probably cut in half
        let entries = lines.compactMap { try? decoder.decode(JournalEntry.self, from: Data($0)) }
        return Array(entries.suffix(limit))
    }

    // MARK: - The application's side

    /// Appends lines to the journal. The application's alone.
    static func appendToJournal(_ entries: [JournalEntry], in root: URL) throws {
        guard !entries.isEmpty else { return }
        try FileManager.default.createDirectory(at: folder(in: root), withIntermediateDirectories: true)
        var data = Data()
        for entry in entries {
            data.append(try lineEncoder.encode(entry))
            data.append(UInt8(ascii: "\n"))
        }
        let url = journalURL(in: root)
        if !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            try data.write(to: url, options: .atomic)
            return
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
    }

    /// A handled change leaves the queue: applied ones are removed (the
    /// archive and its snapshot hold them now), refused ones are kept in
    /// `Failed/` for whoever wants to see what was sent.
    static func finish(_ pending: Pending, refused: Bool, in root: URL) {
        let fileManager = FileManager.default
        guard refused else {
            try? fileManager.removeItem(at: pending.url)
            return
        }
        let failed = failedFolder(in: root)
        try? fileManager.createDirectory(at: failed, withIntermediateDirectories: true)
        let destination = failed.appending(path: pending.url.lastPathComponent)
        try? fileManager.removeItem(at: destination)
        if (try? fileManager.moveItem(at: pending.url, to: destination)) == nil {
            try? fileManager.removeItem(at: pending.url)
        }
    }

    /// Makes the queue folder, so there is something to watch.
    static func prepare(in root: URL) {
        try? FileManager.default.createDirectory(at: queueFolder(in: root), withIntermediateDirectories: true)
    }

    // MARK: - Is the application open on this library?

    struct AppMarker: Codable, Hashable, Sendable {
        var pid: Int32
        var executable: String
        var openedAt: Date
    }

    /// Written by the application when it has opened the library.
    static func markOpen(in root: URL, pid: Int32 = ProcessInfo.processInfo.processIdentifier) {
        let marker = AppMarker(pid: pid, executable: executablePath(of: pid) ?? "", openedAt: .now)
        guard let data = try? encoder.encode(marker) else { return }
        try? FileManager.default.createDirectory(at: folder(in: root), withIntermediateDirectories: true)
        try? data.write(to: appURL(in: root), options: .atomic)
    }

    /// Removed when the application leaves the library — only its own mark.
    static func markClosed(in root: URL, pid: Int32 = ProcessInfo.processInfo.processIdentifier) {
        let url = appURL(in: root)
        guard let data = try? Data(contentsOf: url),
              let marker = try? decoder.decode(AppMarker.self, from: data),
              marker.pid == pid
        else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Whether the process that marked the library is still that program. A
    /// mark left by a crash, a forced quit or a killed Terminal names a
    /// process that is gone, or a number since reused — by another program,
    /// or by another copy of Medical started later; none of them is the
    /// application that wrote it.
    static func isAppOpen(on root: URL) -> Bool {
        guard let data = try? Data(contentsOf: appURL(in: root)),
              let marker = try? decoder.decode(AppMarker.self, from: data)
        else { return false }
        return isLive(marker)
    }

    static func isLive(_ marker: AppMarker) -> Bool {
        guard marker.pid > 0 else { return false }
        guard kill(marker.pid, 0) == 0 || errno == EPERM else { return false }
        // A process that started after the mark was written did not write it.
        if let started = startTime(of: marker.pid), started > marker.openedAt.addingTimeInterval(2) {
            return false
        }
        guard !marker.executable.isEmpty else { return true }
        return executablePath(of: marker.pid) == marker.executable
    }

    /// Takes away a mark whose process is gone. Called by the application
    /// before it opens a library, so a mark left by a crash or a killed
    /// Terminal never outlives the next launch — even one that then fails to
    /// read the archive. Returns whether there was one.
    @discardableResult
    static func removeStaleMark(in root: URL) -> Bool {
        let url = appURL(in: root)
        guard let data = try? Data(contentsOf: url) else { return false }
        if let marker = try? decoder.decode(AppMarker.self, from: data), isLive(marker) { return false }
        try? FileManager.default.removeItem(at: url)
        return true
    }

    /// When a process started, from the kernel's own record of it.
    static func startTime(of pid: Int32) -> Date? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1_000_000)
    }

    static func executablePath(of pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}
