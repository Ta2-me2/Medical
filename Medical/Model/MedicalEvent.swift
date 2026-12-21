import Foundation

/// The one object everything else hangs from.
///
/// Documents, notes, vaccinations, diagnoses and medications are all owned by an
/// event rather than stored in parallel lists. The Documents, Notes and
/// Vaccinations pages are projections over events. That is why the archive has
/// no way to drift out of sync with itself: there is only ever one copy of
/// anything.
nonisolated struct MedicalEvent: Identifiable, Hashable, Codable, Sendable {

    var id = UUID()

    /// Whose record this is: an id from `Archive.people`. Set for every record
    /// of a format 3 archive; `nil` only on one not yet filed by `Archive`.
    var personID: UUID?

    /// Drafts wait for a person to check them; see `RecordState`.
    var state: RecordState = .confirmed

    /// Who made the record: the owner by hand, or an assistant.
    var source: RecordSource = .human

    var date: DateValue
    /// Set for things that span time — a hospital stay, a course of treatment.
    var endDate: DateValue?

    var category: EventCategory = .consultation
    var specialty: Specialty?

    /// Set by hand. Drives the colour this event shows everywhere it appears.
    var status: EventStatus = .normal

    /// Kept in reach on the dashboard — an operation, a diagnosis, the things
    /// worth finding again without scrolling twenty years.
    var isPinned: Bool = false

    var title: String
    var summary: String = ""

    /// Translations of the summary, keyed by ISO 639 language code.
    ///
    /// The record itself is kept once, in English; these are what a doctor in
    /// another country reads. Stored with the record so they can be read and
    /// corrected, rather than produced afresh each time a report is made. The
    /// app does not translate on its own: a person or an assistant writes them.
    var translations: [String: String] = [:]

    /// The language of the source document, as an ISO 639 code (`ru`, `ka`).
    var originalLanguage: String?

    /// The source document's text in its own language, as read off the scan.
    var transcript: String?

    var doctorID: UUID?
    var facilityID: UUID?

    var diagnoses: [Diagnosis] = []
    var medications: [Medication] = []
    var vaccinations: [Vaccination] = []

    /// Citations into the archive's document library: which file, and which
    /// pages of it. The record does not own the file — several records may cite
    /// the same one, at different pages.
    var attachments: [DocumentReference] = []

    /// Lab results, one per test. See `LabObservation`.
    var observations: [LabObservation] = []

    /// Tables the owner typed out from those documents, in English, for what
    /// is not a lab result — measurements, findings. Lab tables of format 2
    /// became `observations`.
    var tables: [ResultTable] = []

    /// What the doctor ordered at this visit: tests, examinations, referrals,
    /// the next visit. See `CareOrder`.
    var orders: [CareOrder] = []

    /// Orders of other records that this one is the result of.
    var answers: [UUID] = []

    var notes: [Note] = []
    var tagIDs: [UUID] = []

    var createdAt: Date = .now
    var updatedAt: Date = .now

    /// Only ever non-empty while reading an archive written by an older version.
    /// Never encoded; `Archive` empties it during migration.
    var legacyDocuments: [StoredDocument] = []

    init(
        id: UUID = UUID(),
        personID: UUID? = nil,
        state: RecordState = .confirmed,
        source: RecordSource = .human,
        date: DateValue,
        endDate: DateValue? = nil,
        category: EventCategory = .consultation,
        specialty: Specialty? = nil,
        status: EventStatus = .normal,
        isPinned: Bool = false,
        title: String,
        summary: String = "",
        translations: [String: String] = [:],
        originalLanguage: String? = nil,
        transcript: String? = nil,
        doctorID: UUID? = nil,
        facilityID: UUID? = nil,
        diagnoses: [Diagnosis] = [],
        medications: [Medication] = [],
        vaccinations: [Vaccination] = [],
        attachments: [DocumentReference] = [],
        observations: [LabObservation] = [],
        tables: [ResultTable] = [],
        orders: [CareOrder] = [],
        answers: [UUID] = [],
        notes: [Note] = [],
        tagIDs: [UUID] = [],
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.personID = personID
        self.state = state
        self.source = source
        self.date = date
        self.endDate = endDate
        self.category = category
        self.specialty = specialty
        self.status = status
        self.isPinned = isPinned
        self.title = title
        self.summary = summary
        self.translations = translations
        self.originalLanguage = originalLanguage?.nilIfEmpty
        self.transcript = transcript?.nilIfEmpty
        self.doctorID = doctorID
        self.facilityID = facilityID
        self.diagnoses = diagnoses
        self.medications = medications
        self.vaccinations = vaccinations
        self.attachments = attachments
        self.observations = observations
        self.tables = tables
        self.orders = orders
        self.answers = answers
        self.notes = notes
        self.tagIDs = tagIDs
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    // MARK: - Derived

    var year: Int { date.year }

    /// `14 Mar 2007` or `14 Mar – 21 Mar 2007` for events that span time.
    var dateRangeDescription: String {
        guard let endDate else { return date.formatted }
        return "\(date.formatted) – \(endDate.formatted)"
    }

    var attachmentCount: Int { attachments.count }
    var tableCount: Int { resultTables.count }
    var isDraft: Bool { state == .draft }
    var noteCount: Int { notes.count }

    /// Everything a text search should look at for this event, flattened once.
    var searchableText: String {
        var parts: [String] = [title, summary, category.title, status.title]
        if let specialty { parts.append(specialty.title) }
        parts.append(contentsOf: translations.values)
        if let transcript { parts.append(transcript) }
        parts.append(contentsOf: diagnoses.flatMap { [$0.name, $0.code ?? ""] })
        parts.append(contentsOf: medications.map(\.name))
        parts.append(contentsOf: vaccinations.flatMap { [$0.name, $0.manufacturer ?? "", $0.batchNumber ?? ""] })
        parts.append(contentsOf: notes.map { "\($0.displayTitle) \($0.body)" })
        parts.append(contentsOf: observations.map(\.searchableText))
        parts.append(contentsOf: tables.map(\.searchableText))
        parts.append(contentsOf: orders.map(\.searchableText))
        parts.append(date.formatted)
        return parts.joined(separator: " ")
    }

    // MARK: - Tolerant decoding

    // See `KeyedDecodingContainer.value(_:or:)`. Fields added in later versions
    // must keep this initialiser exhaustive, and must supply a default here.

    private enum CodingKeys: String, CodingKey {
        case id, personID, state, source
        case date, endDate, category, specialty, status, isPinned, title, summary
        case translations, originalLanguage, transcript
        case doctorID, facilityID, diagnoses, medications, vaccinations
        case attachments, observations, tables, orders, answers, notes, tagIDs, createdAt, updatedAt
    }

    /// Archives written before the document library existed nested whole
    /// documents inside the event. Kept in its own key set so the encoder,
    /// which is synthesised from `CodingKeys`, never sees a key it has no
    /// property for.
    private enum LegacyCodingKeys: String, CodingKey {
        case documents
        /// Before page ranges existed, a record cited whole documents by id.
        case documentIDs
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, or: UUID())
        personID = c.value(.personID)
        // Absent in format 2, where every record was typed by its owner.
        state = c.value(.state, or: .confirmed)
        source = c.value(.source, or: .human)
        date = try c.decode(DateValue.self, forKey: .date)
        endDate = c.value(.endDate)
        category = c.value(.category, or: .other)
        specialty = c.value(.specialty)
        status = c.value(.status, or: .normal)
        isPinned = c.value(.isPinned, or: false)
        title = c.value(.title, or: "Untitled")
        summary = c.value(.summary, or: "")
        translations = c.value(.translations, or: [:])
        originalLanguage = c.value(.originalLanguage)
        transcript = c.value(.transcript)
        doctorID = c.value(.doctorID)
        facilityID = c.value(.facilityID)
        diagnoses = c.value(.diagnoses, or: [])
        medications = c.value(.medications, or: [])
        vaccinations = c.value(.vaccinations, or: [])
        notes = c.value(.notes, or: [])

        // Documents used to be nested inside the event. Read them here and let
        // `Archive` lift them into the library, so an archive written before the
        // document library existed opens without losing a single file.
        let legacy = try? decoder.container(keyedBy: LegacyCodingKeys.self)
        legacyDocuments = legacy?.value(.documents, or: []) ?? []
        observations = c.value(.observations, or: [])
        tables = c.value(.tables, or: [])
        orders = c.value(.orders, or: [])
        answers = c.value(.answers, or: [])

        // Newest form first, then each older one. A citation without pages means
        // the whole document, which is exactly what every reference written
        // before page ranges meant.
        let citations: [DocumentReference] = c.value(.attachments, or: [])
        if !citations.isEmpty {
            attachments = citations
        } else {
            let legacyIDs: [UUID] = legacy?.value(.documentIDs, or: []) ?? []
            let ids = legacyIDs.isEmpty ? legacyDocuments.map(\.id) : legacyIDs
            attachments = ids.map { DocumentReference(documentID: $0) }
        }
        tagIDs = c.value(.tagIDs, or: [])
        createdAt = c.value(.createdAt, or: .now)
        updatedAt = c.value(.updatedAt, or: .now)
    }

    // MARK: - Result tables
    //
    // The 1.0 screens and the report draw and edit tables. Lab results are
    // observations in the archive; here they are shown as one table per panel
    // and turned back into observations when saved.

    /// Every table this record shows: lab panels first, then free tables.
    var resultTables: [ResultTable] {
        ObservationTables.tables(from: observations) + tables
    }

    /// Saves a table edited on screen, new or existing.
    ///
    /// A lab table (see `ObservationTables`) is stored as observations, in the
    /// place its panel had; anything else as a free table. A note typed under a
    /// lab table becomes a note of the record, titled after the table: an
    /// observation has nowhere to keep it, and nothing typed is dropped.
    mutating func saveResultTable(_ table: ResultTable, notedAt date: Date = .now) {
        var table = table
        table.squareUp()

        // Take the old version out, remembering where it stood.
        var observationSlot: Int?
        if let group = ObservationTables.groups(of: observations).first(where: { $0.id == table.id }) {
            let ids = Set(group.observations.map(\.id))
            observationSlot = observations.firstIndex { ids.contains($0.id) }
            observations.removeAll { ids.contains($0.id) }
        }
        let tableSlot = tables.firstIndex { $0.id == table.id }
        tables.removeAll { $0.id == table.id }

        if let converted = ObservationTables.observations(from: table) {
            observations.insert(contentsOf: converted, at: min(observationSlot ?? observations.count, observations.count))
            if let note = table.note?.nilIfEmpty {
                notes.append(Note(title: table.title.nilIfEmpty, body: note, createdAt: date, updatedAt: date))
            }
        } else {
            tables.insert(table, at: min(tableSlot ?? tables.count, tables.count))
        }
        // Blood pressure, pulse and the like are followed over time like lab
        // results (DECISIONS п. 16), wherever they were typed.
        liftVitalSigns()
        updatedAt = .now
    }

    /// Removes a table shown on screen — a free table, or a lab panel with all
    /// its observations.
    mutating func removeResultTable(id: UUID) {
        if let group = ObservationTables.groups(of: observations).first(where: { $0.id == id }) {
            let ids = Set(group.observations.map(\.id))
            observations.removeAll { ids.contains($0.id) }
        }
        tables.removeAll { $0.id == id }
        updatedAt = .now
    }

    /// Format 2 → 3: lab tables become observations, by the same rule a saved
    /// table follows. Leaves `updatedAt` alone — the record did not change,
    /// only the way it is written down.
    mutating func convertLabTables() {
        let kept = updatedAt
        for table in tables where ObservationTables.observations(from: table) != nil {
            saveResultTable(table, notedAt: kept)
        }
        updatedAt = kept
    }
}
