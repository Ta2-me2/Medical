import Foundation

/// Calls back on the main queue whenever a folder changes — a file renamed
/// into it, or taken out. No polling: the kernel says when. Watches the
/// assistant queue (DECISIONS п. 12) and the incoming folder (п. 17).
///
/// The application's alone; the server has no reason to watch anything.
final class FolderWatcher {

    private var source: (any DispatchSourceFileSystemObject)?

    /// `nil` when the folder cannot be opened.
    init?(folder: URL, onChange: @escaping @MainActor () -> Void) {
        let descriptor = open(folder.path(percentEncoded: false), O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .rename, .delete],
            queue: .main
        )
        source.setEventHandler {
            MainActor.assumeIsolated { onChange() }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        self.source = source
    }

    func stop() {
        source?.cancel()
        source = nil
    }
}
