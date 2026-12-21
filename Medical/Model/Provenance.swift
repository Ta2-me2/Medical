import Foundation

/// Whether a record has been checked by a person.
///
/// A draft is what an assistant (or a half-finished manual entry) produced
/// from a document: useful, but not yet vouched for. Drafts are kept apart in
/// the interface and never reach the doctor's report until someone marks them
/// confirmed. Every record written before format 3 was typed by its owner, so
/// it reads as confirmed.
nonisolated enum RecordState: String, Codable, CaseIterable, Sendable, Identifiable {
    case draft
    case confirmed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .draft: "Draft"
        case .confirmed: "Confirmed"
        }
    }
}

/// Who made a record: the owner, or an assistant — and which one.
///
/// Stored as `{"kind": "human"}` or `{"kind": "assistant", "name": "Claude"}`.
/// The name is free text, as the assistant reports itself; the archive keeps it
/// so that, years later, it is still clear which entries a person typed and
/// which a model read off a scan.
nonisolated struct RecordSource: Hashable, Codable, Sendable {

    enum Kind: String, Codable, CaseIterable, Sendable, Identifiable {
        case human
        case assistant

        var id: String { rawValue }
    }

    var kind: Kind

    /// The assistant's name and model, e.g. `Claude Opus 5.5`. Empty for a person.
    var name: String?

    init(kind: Kind, name: String? = nil) {
        self.kind = kind
        self.name = name?.nilIfEmpty
    }

    static let human = RecordSource(kind: .human)

    static func assistant(_ name: String) -> RecordSource {
        RecordSource(kind: .assistant, name: name)
    }

    var title: String {
        switch kind {
        case .human: "Entered by hand"
        case .assistant: name.map { "Read by \($0)" } ?? "Read by an assistant"
        }
    }

    private enum CodingKeys: String, CodingKey { case kind, name }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = c.value(.kind, or: .human)
        name = c.value(.name)
    }
}
