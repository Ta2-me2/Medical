import Foundation

/// One thing in the first aid kit of version 1.0.
///
/// Version 2.0 has no screen for it (SPEC §5, DECISIONS п. 6, 22), and nothing
/// in the application changes it. The type stays for one reason: what the owner
/// wrote there is read from the file and written back, word for word. Text
/// stays text — a direction this version no longer knows is still kept.
nonisolated struct Medicine: Identifiable, Hashable, Codable, Sendable {
    var id = UUID()
    var name: String
    var purpose: String?
    var emoji: String?
    var expiry: DateValue?
    var quantity: String?
    var instructions: String?

    /// Photographs or PDFs of the leaflet. A document cited here counts as
    /// used, so it neither returns to the unprocessed ones nor reads as spare.
    var attachments: [DocumentReference] = []

    /// The directions 1.0 filed it under, by their names in the file.
    var kinds: [String] = []
    var addedAt: Date = .now

    init(name: String, attachments: [DocumentReference] = []) {
        self.name = name
        self.attachments = attachments
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, purpose, emoji, expiry, quantity, instructions
        case attachments, kinds, addedAt
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, or: UUID())
        name = c.value(.name, or: "Unnamed medicine")
        purpose = c.value(.purpose)
        emoji = c.value(.emoji)
        expiry = c.value(.expiry)
        quantity = c.value(.quantity)
        instructions = c.value(.instructions)
        attachments = c.value(.attachments, or: [])
        kinds = c.value(.kinds, or: [])
        addedAt = c.value(.addedAt, or: .now)
    }
}

/// The first aid kit of version 1.0, kept in the file and shown nowhere.
nonisolated struct FirstAidKit: Codable, Hashable, Sendable {
    var medicines: [Medicine] = []

    /// Recommendations the owner had set aside, by their names in the file.
    var hiddenKinds: [String] = []

    /// Whether a medicine cites this document as its leaflet.
    func cites(_ documentID: UUID) -> Bool {
        medicines.contains { $0.attachments.contains { $0.documentID == documentID } }
    }

    private enum CodingKeys: String, CodingKey { case medicines, hiddenKinds }

    init(medicines: [Medicine] = [], hiddenKinds: [String] = []) {
        self.medicines = medicines
        self.hiddenKinds = hiddenKinds
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        medicines = c.value(.medicines, or: [])
        hiddenKinds = c.value(.hiddenKinds, or: [])
    }
}
