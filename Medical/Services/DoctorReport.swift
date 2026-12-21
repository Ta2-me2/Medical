import Foundation

/// The PDF a doctor is handed (SPEC F10, DECISIONS п. 19).
///
/// What it says is decided in the model (`DoctorSummary`); here it becomes one
/// file: the summary, the details, and — when asked for — the pages of the
/// originals the records cite, with the page each one landed on written in the
/// record. One PDF rather than the zip of 1.0: it can be printed, sent, or
/// shown on a phone.
nonisolated struct DoctorReport: Sendable {

    let libraryURL: URL

    /// `archive`: focused on the person. Returns what was printed.
    @discardableResult
    func write(_ archive: Archive, request: DoctorReportRequest, to destination: URL, now: Date = .now) throws -> DoctorSummary {
        var numbers: [String: Int] = [:]
        // The numbers of the original's pages depend on how long the report
        // is, and writing them in can make it longer. It settles at once
        // unless a line wraps, hence a few tries.
        func available(_ summary: DoctorSummary) -> [DoctorSummary.Original] {
            summary.originals.filter { FileManager.default.fileExists(atPath: url(of: $0).path(percentEncoded: false)) }
        }
        var summary = DoctorSummary(archive: archive, request: request, now: now)
        for _ in 1...3 where !summary.originals.isEmpty {
            let own = try PDFReport.pageCount(of: summary.blocks)
            let landed = Dictionary(uniqueKeysWithValues: available(summary).enumerated().map { ($0.element.key, own + $0.offset + 1) })
            if landed == numbers { break }
            numbers = landed
            summary = DoctorSummary(archive: archive, request: request, pageNumbers: numbers, now: now)
        }
        let printed = summary
        try PDFReport.render(
            printed.blocks,
            title: Self.filename(for: archive.patient, request: request),
            appendix: available(printed).map { original in
                PDFReport.Appendix(
                    caption: "\(printed.originalWord): \(original.document.displayName), \(printed.pageWord) \(original.page)",
                    url: url(of: original),
                    page: original.page
                )
            },
            footer: { "\(printed.footer)  ·  \(printed.pageWord) \($0) / \($1)" },
            to: destination
        )
        return printed
    }

    private func url(of original: DoctorSummary.Original) -> URL {
        libraryURL.appending(path: original.document.relativePath)
    }

    /// `John Appleseed - Patient summary (de)`: no slashes, whatever the name.
    static func filename(for person: Person, request: DoctorReportRequest) -> String {
        let name = person.displayName.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return "\(name) - Patient summary (\(request.language))"
    }
}
