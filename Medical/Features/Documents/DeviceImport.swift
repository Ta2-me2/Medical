import Foundation
import UniformTypeIdentifiers

/// What Continuity Camera hands over, turned into files the importer can take
/// (SPEC F2, DECISIONS п. 17).
///
/// "Scan Documents" on the iPhone arrives as a PDF, "Take Photo" as a picture.
/// Each is written to a temporary folder under a name that says where it came
/// from — the camera gives none — and imported like a chosen file; Documents
/// removes the temporary copy afterwards.
enum DeviceImport {

    static let contentTypes: [UTType] = [.pdf, .image]

    static func files(from providers: [NSItemProvider]) async -> [URL] {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "Medical Device Import \(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let stamp = formatter.string(from: .now)

        var files: [URL] = []
        for (index, provider) in providers.enumerated() {
            guard let type = preferredType(of: provider),
                  let data = await load(type, from: provider) else { continue }
            let kind = type.conforms(to: .pdf) ? "iPhone Scan" : "iPhone Photo"
            let suffix = providers.count > 1 ? " \(index + 1)" : ""
            let ext = type.preferredFilenameExtension ?? (type.conforms(to: .pdf) ? "pdf" : "jpg")
            let url = folder.appending(path: "\(kind) \(stamp)\(suffix).\(ext)")
            do {
                try data.write(to: url)
                files.append(url)
            } catch {
                continue
            }
        }
        return files
    }

    /// A PDF if there is one, else the picture as the camera gave it.
    private static func preferredType(of provider: NSItemProvider) -> UTType? {
        let types = provider.registeredTypeIdentifiers.compactMap(UTType.init)
        return types.first { $0.conforms(to: .pdf) } ?? types.first { $0.conforms(to: .image) }
    }

    private static func load(_ type: UTType, from provider: NSItemProvider) async -> Data? {
        await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(for: type) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }
}
