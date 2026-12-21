import CoreFoundation
import Foundation

/// The library, read and never written.
///
/// The server's only way into the library. It opens `Archive.json` and the
/// originals for reading and has no code that writes, creates or moves a
/// file: no snapshot, no upgrade copy, no `Library.json`. A format 2 file is
/// converted to format 3 in memory by the model's own decoder and left on
/// disk as it is — the application converts it, with its copy, when it next
/// opens the library.
///
/// The archive is read again whenever the file on disk changes, so a record
/// saved in the application is visible on the next tool call.
final class ArchiveReader {

    let root: URL

    private var cached: (stamp: Stamp, archive: Archive)?

    private struct Stamp: Equatable {
        var modified: Date?
        var size: Int?
    }

    init(root: URL) {
        self.root = root.standardizedFileURL
    }

    // MARK: - Where the library is

    /// The library the application would open: `MEDICAL_LIBRARY` if set, else
    /// the folder in the application's `libraryFolderPath` setting, else the
    /// default location. Nothing is created if the folder is not there.
    static func libraryLocation(
        environment: String? = ProcessInfo.processInfo.environment[ArchiveLocation.overrideVariable]
    ) -> URL {
        if let override = ArchiveLocation.overridePath(environment) { return override }
        // Read from the application's domain by name. The server is a separate
        // executable, and `UserDefaults.standard` would be its own domain if it
        // were ever run from outside the bundle.
        if let stored = CFPreferencesCopyAppValue(
            ArchiveLocation.libraryPathKey as CFString,
            ArchiveLocation.applicationDomain as CFString
        ) as? String, !stored.isEmpty {
            return URL(fileURLWithPath: stored, isDirectory: true)
        }
        return ArchiveLocation.defaultLocation
    }

    // MARK: - Reading

    enum ReadError: Error, CustomStringConvertible {
        case noLibrary(URL)
        case unreadable(String)
        case newerFormat(Int)

        var description: String {
            switch self {
            case .noLibrary(let url):
                "There is no Medical library at \(url.path(percentEncoded: false)) (Archive.json is missing). Open Medical once, or set MEDICAL_LIBRARY to a library folder."
            case .unreadable(let reason):
                "Archive.json could not be read: \(reason)"
            case .newerFormat(let version):
                "Archive.json is in format \(version), newer than this server reads (\(Archive.currentFormatVersion)). Update Medical."
            }
        }
    }

    var archiveURL: URL { root.appending(path: ArchiveLocation.archiveFilename) }

    func archive() throws -> Archive {
        let path = archiveURL.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else { throw ReadError.noLibrary(root) }

        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        let stamp = Stamp(
            modified: attributes?[.modificationDate] as? Date,
            size: (attributes?[.size] as? NSNumber)?.intValue
        )
        if let cached, cached.stamp == stamp { return cached.archive }

        let data: Data
        do {
            data = try Data(contentsOf: archiveURL)
        } catch {
            throw ReadError.unreadable(error.localizedDescription)
        }
        if let version = Archive.formatVersion(of: data), version > Archive.currentFormatVersion {
            throw ReadError.newerFormat(version)
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let archive: Archive
        do {
            archive = try decoder.decode(Archive.self, from: data)
        } catch {
            throw ReadError.unreadable(error.localizedDescription)
        }
        cached = (stamp, archive)
        return archive
    }

    /// The archive as Medical will have it once the changes waiting in its
    /// queue are applied, and how many of them there are.
    ///
    /// While Medical is closed its queue only grows. Reading `Archive.json`
    /// alone would show a document a queued draft already cites as still
    /// unprocessed, and a queued draft as missing; with the queue laid over
    /// it, every answer agrees with what the assistant has already done. A
    /// change the rules would refuse is left out, as Medical will leave it.
    /// Nothing is written: the queue is read, the copy stays in memory.
    func archiveWithQueue() throws -> (archive: Archive, queued: Int) {
        var archive = try archive()
        var queued = 0
        for pending in AssistantQueue.pending(in: root) {
            guard let change = pending.change else { continue }
            if (try? archive.apply(change)) != nil { queued += 1 }
        }
        return (archive, queued)
    }

    /// An original by its path in the archive, only if it is inside the
    /// library folder: a path in the file is data, and data may be wrong.
    func originalURL(for document: StoredDocument) -> URL? {
        guard !document.relativePath.isEmpty else { return nil }
        let candidate = root.appending(path: document.relativePath).standardizedFileURL
        let rootPath = root.path(percentEncoded: false)
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard candidate.path(percentEncoded: false).hasPrefix(prefix) else { return nil }
        return candidate
    }
}
