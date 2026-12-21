import Foundation

/// The tools that change the archive — by asking Medical to (DECISIONS п. 12).
///
/// None of them writes `Archive.json`. Each builds an `AssistantChange`,
/// checks it with the model's own rules against the archive plus the changes
/// already queued, and puts it in the library's queue. Medical applies it: at
/// once when it is open on this library (the reply then waits for its
/// verdict), otherwise the next time it opens the library.
final class WriteTools {

    typealias Definition = ReadTools.Definition
    typealias Result = ReadTools.Result
    typealias ToolError = ReadTools.ToolError

    let reader: ArchiveReader
    let readTools: ReadTools

    /// How long to wait for an open Medical to apply a change.
    var applyTimeout: TimeInterval

    /// `clientInfo` from `initialize`: who is asking.
    var clientName: String?
    var clientTitle: String?

    init(reader: ArchiveReader, readTools: ReadTools, applyTimeout: TimeInterval = 10) {
        self.reader = reader
        self.readTools = readTools
        self.applyTimeout = applyTimeout
    }

    /// The assistant's name as the archive keeps it. Known clients by the
    /// name people know them by; others as they call themselves.
    var sourceName: String {
        if let title = clientTitle?.nilIfEmpty { return title }
        switch clientName?.nilIfEmpty?.lowercased() {
        case "claude-ai": return "Claude Desktop"
        case "claude-code": return "Claude Code"
        case nil: return "Unnamed assistant"
        default: return clientName!.nilIfEmpty!
        }
    }

    // MARK: - Definitions

    private static func text(_ description: String) -> JSONValue {
        ["type": "string", "description": .string(description)]
    }

    private static let recordID = text("The draft's id (from create_draft, list_records or get_record).")

    private static let labResult: JSONValue = [
        "type": "object",
        "properties": [
            "name": text("In English, as a doctor anywhere would call it (e.g. Haemoglobin); the name list_lab_tests already has for the same test, so its history stays together. No unit in the name."),
            "original_name": text("As printed on the form, in its language, when that differs."),
            "value": text("Exactly as printed: \"5.4\", \"<0.1\", \"negative\", \"1:160\"."),
            "unit": text("In Latin letters, e.g. g/L, mmol/L, 10^9/L (г/л → g/L). Leave out when the form prints none."),
            "reference_range": text("As printed, without surrounding brackets, e.g. \"3.5-5.0\", \"< 5.2\"."),
            "is_abnormal": ["type": "boolean", "description": "Only when the form marks it (arrow, bold, H/L, asterisk) or the value is plainly outside the printed range."],
            "loinc": text("LOINC code, only when sure."),
            "panel": text("The heading it is printed under, in English (e.g. Complete blood count)."),
        ],
        "required": ["name", "value"],
        "additionalProperties": false,
    ]

    private static let tableProperties: [String: JSONValue] = [
        "title": text("The table's heading, in English."),
        "columns": ["type": "array", "items": ["type": "string"], "description": "Column headings, in English."],
        "rows": ["type": "array", "items": ["type": "array", "items": ["type": "string"]], "description": "Rows of cells, as many as there are columns."],
        "abnormal_rows": ["type": "array", "items": ["type": "integer", "minimum": 1], "description": "Row numbers (from 1) the form marks as abnormal."],
        "note": text("A note under the table, if any."),
    ]

    private static let table: JSONValue = [
        "type": "object",
        "properties": .object(tableProperties),
        "required": ["columns", "rows"],
        "additionalProperties": false,
    ]

    private static let documentReference: JSONValue = [
        "type": "object",
        "properties": [
            "id": text("The document's id."),
            "pages": text("Pages the record is written from, e.g. \"1-2\" or \"1, 4\". Leave out for the whole document."),
        ],
        "required": ["id"],
        "additionalProperties": false,
    ]

    private static let orderProperties: [String: JSONValue] = [
        "kind": [
            "type": "string",
            "enum": .array(CareOrder.Kind.allCases.map { .string($0.rawValue) }),
            "description": "test: a laboratory test; examination: ECG, ultrasound, X-ray, MRI…; referral: another doctor to see; visit: coming back to the same doctor.",
        ],
        "name": text("In English: one test, examination or doctor per order (\"TSH\", \"Echocardiography\", \"Cardiologist\", \"Return visit\"). For a lab test, the name list_lab_tests has."),
        "original_name": text("As printed, when that differs."),
        "due": text("When it is to be done, only if the document says: 2027, 2027-01 or 2027-01-15. \"In 10 days\" is counted from the visit's date."),
        "timing": text("The document's words about when, in English: \"in 10 days\", \"with the results\"."),
        "every_months": ["type": "integer", "minimum": 1, "maximum": 600, "description": "Only when the document says to repeat it regularly: yearly is 12."],
        "notes": text("Anything else the document says about it."),
    ]

    private static let order: JSONValue = [
        "type": "object",
        "properties": .object(orderProperties),
        "required": ["kind", "name"],
        "additionalProperties": false,
    ]

    private static func list(_ item: JSONValue, _ description: String) -> JSONValue {
        ["type": "array", "items": item, "description": .string(description)]
    }

    /// The fields of a record, shared by create_draft and update_draft.
    private static let draftProperties: [String: JSONValue] = [
        "person": ReadTools.personProperty,
        "date": text("When it happened, with only the parts the document gives: 2019, 2019-05 or 2019-05-03."),
        "end_date": text("For things that lasted (a stay in hospital): 2019, 2019-05 or 2019-05-03."),
        "category": [
            "type": "string",
            "enum": .array(EventCategory.allCases.map { .string($0.rawValue) }),
            "description": "What kind of event. Default other.",
        ],
        "specialty": [
            "type": "string",
            "enum": .array(Specialty.allCases.map { .string($0.rawValue) }),
        ],
        "title": text("Short, in English: what it was (e.g. Blood test, Cardiology consultation)."),
        "summary": text("In English: what the document says — complaints, findings, conclusion, recommendations, tests and referrals ordered, follow-up — in a few sentences."),
        "doctor": text("The doctor's name as printed (transliterated to Latin letters). Empty string to clear."),
        "clinic": text("The clinic, laboratory or hospital (transliterated). Empty string to clear."),
        "clinic_kind": [
            "type": "string",
            "enum": .array(Facility.Kind.allCases.map { .string($0.rawValue) }),
            "description": "What kind of place the clinic is, from its name or letterhead — not from the record's category (a blood test taken in a hospital: hospital). Used only when the clinic is new to the archive.",
        ],
        "clinic_city": text("City of the clinic, used only when the clinic is new to the archive."),
        "clinic_country": text("Country of the clinic, used only when the clinic is new to the archive."),
        "diagnoses": list([
            "type": "object",
            "properties": [
                "name": text("In English."),
                "code": text("ICD-10 code as printed on the form (Latin letters), e.g. J06.9. Leave out when the form gives none."),
                "status": ["type": "string", "enum": .array(Diagnosis.Status.allCases.map { .string($0.rawValue) })],
                "notes": text("Anything the form adds."),
            ],
            "required": ["name"],
            "additionalProperties": false,
        ], "Diagnoses written on the document. Replaces the draft's list."),
        "medications": list([
            "type": "object",
            "properties": [
                "name": text("Drug name as printed (Latin letters)."),
                "dosage": text("e.g. 500 mg."),
                "frequency": text("e.g. twice a day, 7 days."),
                "start": text("2019, 2019-05 or 2019-05-03."),
                "end": text("2019, 2019-05 or 2019-05-03."),
                "ongoing": ["type": "boolean"],
                "notes": text("Anything else written about it."),
            ],
            "required": ["name"],
            "additionalProperties": false,
        ], "Medications prescribed or mentioned. Replaces the draft's list."),
        "vaccinations": list([
            "type": "object",
            "properties": [
                "name": text("Vaccine, as printed."),
                "manufacturer": text("Maker."),
                "dose": text("e.g. 1st dose, booster."),
                "batch_number": text("Lot number of the vaccine."),
                "site": text("Where it was given."),
                "notes": text("Anything else."),
            ],
            "required": ["name"],
            "additionalProperties": false,
        ], "Vaccines given. Replaces the draft's list."),
        "original_language": text("ISO 639 code of the document's language: ru, ka, en, de…"),
        "transcript": text("The document's text in its own language, as read, line by line, every page. Leave out passport, ID, insurance policy, social security (SNILS), patient card and similar numbers, addresses and phone numbers (write [number omitted]), and electronic-signature blocks."),
        "translations": [
            "type": "object",
            "additionalProperties": ["type": "string"],
            "description": "The summary in other languages, by ISO 639 code: {\"ru\": \"…\"}. Give the language the person writes to you in, when that is not English. Merged with the draft's; an empty text removes one.",
        ],
        "lab_results": list(labResult, "Lab results, one per test. Replaces the draft's lab results (use add_lab_results to append)."),
        "tables": list(table, "Other tables (measurements, findings) that are not lab results. Replaces the draft's tables."),
        "documents": list(documentReference, "The documents and pages this record is written from. Replaces the draft's list (use attach_document to add)."),
        "orders": list(order, "What the doctor ordered at this visit, as the document says: tests, examinations, referrals, the next visit. Never your own advice. Replaces the draft's orders."),
        "answers": list(["type": "string"], "Ids of orders in other records that this record is the result of (openOrders in get_summary). Replaces the draft's list."),
        "notes": list([
            "type": "object",
            "properties": ["title": text("Optional."), "text": text("The note.")],
            "required": ["text"],
            "additionalProperties": false,
        ], "Notes. Replaces the draft's notes."),
    ]

    static let definitions: [Definition] = [
        Definition(
            name: "create_draft",
            title: "Create a draft record",
            description: "Creates a new record from a document, as a draft for the person to check. Give at least date, category and title; usually also summary, the document and pages it comes from, original_language and transcript, diagnoses, lab results. Replies with the new record's id and whether Medical applied it or queued it. Read the archive guide (resource medical://guide, or this server's instructions) for how to fill it in.",
            properties: draftProperties,
            required: ["date", "category", "title"],
            readOnly: false
        ),
        Definition(
            name: "update_draft",
            title: "Change a draft record",
            description: "Changes fields of a draft. Only the fields given change; a list given replaces the draft's list. Confirmed records cannot be changed.",
            properties: draftProperties.merging(["id": recordID]) { first, _ in first },
            required: ["id"],
            readOnly: false
        ),
        Definition(
            name: "add_lab_results",
            title: "Add lab results to a draft",
            description: "Appends lab results (one per test) to a draft.",
            properties: ["id": recordID, "lab_results": list(labResult, "The results to add.")],
            required: ["id", "lab_results"],
            readOnly: false
        ),
        Definition(
            name: "add_table",
            title: "Add a table to a draft",
            description: "Appends a table to a draft, for what is neither a lab result nor a vital sign: measurements, findings, spirometry. A table with Test / Result / Unit / Reference columns is stored as lab results, and vital-sign rows (blood pressure, heart rate, weight…) as lab results under Vital signs, as in Medical.",
            properties: tableProperties.merging(["id": recordID]) { first, _ in first },
            required: ["id", "columns", "rows"],
            readOnly: false
        ),
        Definition(
            name: "attach_document",
            title: "Cite a document in a draft",
            description: "Adds a document (and which of its pages) to the documents a draft is written from. A document cited by a record is no longer unprocessed.",
            properties: [
                "id": recordID,
                "document": text("The document's id."),
                "pages": text("e.g. \"1-2\" or \"3, 5\". Leave out for the whole document."),
            ],
            required: ["id", "document"],
            readOnly: false
        ),
        Definition(
            name: "mark_document_processed",
            title: "Set aside a document",
            description: "Takes an unprocessed document that needs no record at all (a duplicate of one in the archive, a cover letter, an empty or administrative form with no medical content) out of the inbox. The file stays in the library. Not for a document that is hard to read: leave it in the inbox and tell the person. Not needed for a document a draft cites, queued drafts included.",
            properties: ["document": text("The document's id.")],
            required: ["document"],
            readOnly: false
        ),
        Definition(
            name: "propose_orders",
            title: "Suggest orders for a checked record",
            description: "Suggests what the doctor ordered, as written in a confirmed record's transcript or summary, and which records are the results. The record does not change: the person adds or dismisses the suggestion in Medical. A new suggestion replaces the one waiting for the same record, so send all of a record's orders at once. For a draft use update_draft.",
            properties: [
                "id": text("The id of the record the orders are written in."),
                "orders": list([
                    "type": "object",
                    "properties": .object(orderProperties.merging([
                        "order_id": text("Instead of kind and name: an order the record already has, to say what its results are."),
                        "results": ["type": "array", "items": ["type": "string"], "description": "Ids of the records that are its result. Only when it is plainly the same test, examination or doctor, on or after the order's date."],
                    ]) { first, _ in first }),
                    "additionalProperties": false,
                ], "The orders."),
            ],
            required: ["id", "orders"],
            readOnly: false
        ),
        Definition(
            name: "propose_translations",
            title: "Suggest translations for the doctor's report",
            description: "Suggests translations of texts from get_report_texts. The person checks them in Medical before any is printed; ones they have checked are not changed. Translate faithfully, as a doctor of that country would write it: add nothing, leave nothing out, keep every number, unit, code and drug name.",
            properties: [
                "language": text("The doctor's language, ISO 639: ka, de, ru, fr…"),
                "translations": list([
                    "type": "object",
                    "properties": [
                        "text": text("The English text, exactly as get_report_texts gives it. Leave out when `record` is given."),
                        "record": text("For a record's summary: the `record` id from get_report_texts, instead of the text."),
                        "translation": text("The same in the doctor's language."),
                    ],
                    "required": ["translation"],
                    "additionalProperties": false,
                ], "Up to 500 at once."),
            ],
            required: ["language", "translations"],
            readOnly: false
        ),
        Definition(
            name: "get_change_log",
            title: "Changes made by assistants",
            description: "The latest changes assistants asked for and what Medical did with each: applied, or refused and why. Also says how many changes are still waiting for Medical to open.",
            properties: ["limit": ["type": "integer", "minimum": 1, "maximum": 200, "description": "Default 20."]]
        ),
    ]

    // MARK: - Calling

    func call(_ name: String, arguments: [String: JSONValue]) -> Result {
        do {
            if name == "get_change_log" { return try readTools.json(changeLog(arguments)) }
            let archive = try reader.archive()
            let change = try makeChange(name, arguments, archive: archive)
            return try submit(change, archive: archive)
        } catch let error as ToolError {
            return .failure(error.message)
        } catch let error as ArchiveReader.ReadError {
            return .failure(error.description)
        } catch let error as AssistantQueue.QueueError {
            return .failure(error.description)
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    private func makeChange(_ name: String, _ arguments: [String: JSONValue], archive: Archive) throws -> AssistantChange {
        let source = RecordSource.assistant(sourceName)
        let allowed = Set((Self.definitions.first { $0.name == name }?.properties ?? [:]).keys)
        if let unknown = arguments.keys.sorted().first(where: { !allowed.contains($0) }) {
            throw ToolError("\(name) has no field \"\(unknown)\". Fields: \(allowed.sorted().joined(separator: ", ")).")
        }

        switch name {
        case "create_draft":
            var fields = try draftFields(arguments, archive: archive)
            if fields.personID == nil { fields.personID = archive.primaryPersonID }
            return AssistantChange(source: source, kind: .createDraft, recordID: UUID(), fields: fields)

        case "update_draft":
            let id = try uuid(arguments["id"], field: "id")
            var rest = arguments
            rest["id"] = nil
            guard !rest.isEmpty else { throw ToolError("Give at least one field to change.") }
            return AssistantChange(source: source, kind: .updateDraft, recordID: id, fields: try draftFields(rest, archive: archive))

        case "add_lab_results":
            return AssistantChange(
                source: source, kind: .addLabResults,
                recordID: try uuid(arguments["id"], field: "id"),
                observations: try labResults(arguments["lab_results"], field: "lab_results")
            )

        case "add_table":
            return AssistantChange(
                source: source, kind: .addTable,
                recordID: try uuid(arguments["id"], field: "id"),
                table: try table(.object(arguments), field: "table")
            )

        case "attach_document":
            let reference = try documentReference(arguments["document"], pages: arguments["pages"], field: "document")
            return AssistantChange(
                source: source, kind: .attachDocuments,
                recordID: try uuid(arguments["id"], field: "id"),
                attachments: [reference]
            )

        case "mark_document_processed":
            return AssistantChange(source: source, kind: .markDocumentProcessed, documentID: try uuid(arguments["document"], field: "document"))

        case "propose_orders":
            let id = try uuid(arguments["id"], field: "id")
            var proposal = OrderProposal(recordID: id, source: source)
            for item in try objects(arguments["orders"] ?? [], field: "orders") {
                let orderID: UUID
                if item["order_id"] != nil {
                    orderID = try uuid(item["order_id"], field: "orders.order_id")
                } else {
                    let new = try order(item)
                    proposal.orders.append(new)
                    orderID = new.id
                }
                for result in try ids(item["results"] ?? [], field: "orders.results") {
                    proposal.links.append(.init(orderID: orderID, recordID: result))
                }
            }
            return AssistantChange(source: source, kind: .proposeOrders, recordID: id, proposal: proposal)

        case "propose_translations":
            let language = try string(arguments["language"], field: "language") ?? ""
            let items = try objects(arguments["translations"] ?? [], field: "translations").map { item in
                let record = try item["record"].flatMap { $0 == .null ? nil : try uuid($0, field: "translations.record") }
                let original = try string(item["text"], field: "translations.text") ?? ""
                guard record != nil || original.nilIfEmpty != nil else {
                    throw ToolError("Each translation needs the English `text`, or the `record` whose summary it is.")
                }
                return ReportTranslation(
                    language: language, original: original, recordID: record,
                    text: try string(item["translation"], field: "translations.translation") ?? "", source: source
                )
            }
            return AssistantChange(source: source, kind: .proposeTranslations, translations: items)

        default:
            throw ToolError("Unknown tool: \(name)")
        }
    }

    /// Checks, queues, and waits for Medical's verdict when it is open.
    private func submit(_ change: AssistantChange, archive: Archive) throws -> Result {
        let root = reader.root

        // The archive as it will be once the queue ahead is applied, so a
        // change can refer to a draft still waiting in it.
        var preview = try reader.archiveWithQueue().archive
        let expected: AssistantChangeOutcome
        do {
            expected = try preview.apply(change)
        } catch let refusal as AssistantChangeRefusal {
            return reply(status: "refused", message: refusal.reason, change: change, isError: true)
        }

        try AssistantQueue.enqueue(change, in: root)

        guard AssistantQueue.isAppOpen(on: root) else {
            return reply(
                status: "queued",
                message: "\(expected.message) Medical is not open on this library, so the change waits in its queue and is applied the next time Medical opens it. You can keep working with this id.",
                change: change, recordID: expected.recordID, documentID: expected.documentID
            )
        }

        let deadline = Date.now.addingTimeInterval(applyTimeout)
        repeat {
            if let entry = AssistantQueue.journal(in: root, limit: 500).last(where: { $0.changeID == change.id }) {
                let applied = entry.outcome == .applied
                return reply(
                    status: applied ? "applied" : "refused",
                    message: entry.message,
                    change: change, recordID: entry.recordID, documentID: entry.documentID,
                    isError: !applied
                )
            }
            Thread.sleep(forTimeInterval: 0.1)
        } while Date.now < deadline

        return reply(
            status: "queued",
            message: "\(expected.message) Medical is open but has not applied it yet; it stays in the queue. Check get_change_log in a moment.",
            change: change, recordID: expected.recordID, documentID: expected.documentID
        )
    }

    private func reply(
        status: String, message: String, change: AssistantChange,
        recordID: UUID? = nil, documentID: UUID? = nil, isError: Bool = false
    ) -> Result {
        let value = ReadTools.compact([
            "status": .string(status),
            "message": .string(message),
            "changeID": .string(change.id.uuidString),
            "recordID": (recordID ?? (status == "refused" ? nil : change.recordID)).map { .string($0.uuidString) },
            "documentID": (documentID ?? change.documentID).map { .string($0.uuidString) },
            "state": change.kind == .markDocumentProcessed || status == "refused" ? nil
                : [.proposeOrders, .proposeTranslations].contains(change.kind) ? "waiting for the person" : "draft",
        ])
        var result = (try? readTools.json(value)) ?? .text(message)
        result.isError = isError
        return result
    }

    private func changeLog(_ arguments: [String: JSONValue]) throws -> JSONValue {
        let limit = min(max(arguments["limit"]?.int ?? 20, 1), 200)
        let root = reader.root
        let entries = AssistantQueue.journal(in: root, limit: limit).reversed()
        return [
            "waitingInQueue": .number(Double(AssistantQueue.pending(in: root).count)),
            "medicalIsOpen": .bool(AssistantQueue.isAppOpen(on: root)),
            "changes": .array(entries.map { entry in
                ReadTools.compact([
                    "at": .string(ISO8601DateFormatter().string(from: entry.at)),
                    "action": .string(entry.kind),
                    "source": .string(entry.source),
                    "outcome": .string(entry.outcome.rawValue),
                    "message": .string(entry.message),
                    "recordID": entry.recordID.map { .string($0.uuidString) },
                    "documentID": entry.documentID.map { .string($0.uuidString) },
                ])
            }),
        ]
    }

    // MARK: - Reading arguments

    private func draftFields(_ arguments: [String: JSONValue], archive: Archive) throws -> DraftFields {
        var fields = DraftFields()
        if arguments["person"]?.string?.nilIfEmpty != nil {
            fields.personID = try readTools.person(arguments, in: archive)?.id
        }
        fields.date = try arguments["date"].map { try date($0, field: "date") }
        fields.endDate = try arguments["end_date"].map { try date($0, field: "end_date") }
        if let value = arguments["category"] {
            guard let text = value.string, let category = EventCategory(rawValue: text) else {
                throw ToolError("category must be one of: \(EventCategory.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            fields.category = category
        }
        if let value = arguments["specialty"] {
            guard let text = value.string, let specialty = Specialty(rawValue: text) else {
                throw ToolError("specialty must be one of: \(Specialty.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            fields.specialty = specialty
        }
        fields.title = try string(arguments["title"], field: "title")
        fields.summary = try string(arguments["summary"], field: "summary")
        fields.doctor = try string(arguments["doctor"], field: "doctor")
        fields.clinic = try string(arguments["clinic"], field: "clinic")
        if let value = arguments["clinic_kind"] {
            guard let text = value.string, let kind = Facility.Kind(rawValue: text) else {
                throw ToolError("clinic_kind must be one of: \(Facility.Kind.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            fields.clinicKind = kind
        }
        fields.clinicCity = try string(arguments["clinic_city"], field: "clinic_city")
        fields.clinicCountry = try string(arguments["clinic_country"], field: "clinic_country")
        fields.originalLanguage = try string(arguments["original_language"], field: "original_language")
        fields.transcript = try string(arguments["transcript"], field: "transcript")
        if let value = arguments["translations"] {
            guard let object = value.object else { throw ToolError("translations must be an object: {\"ru\": \"…\"}.") }
            fields.translations = try object.mapValues { item in
                guard let text = item.string else { throw ToolError("Each translation must be text.") }
                return text
            }
        }
        if let value = arguments["diagnoses"] {
            fields.diagnoses = try objects(value, field: "diagnoses").map { item in
                var status = Diagnosis.Status.active
                if let text = try string(item["status"], field: "diagnoses.status") {
                    guard let parsed = Diagnosis.Status(rawValue: text) else {
                        throw ToolError("diagnoses.status must be one of: \(Diagnosis.Status.allCases.map(\.rawValue).joined(separator: ", ")).")
                    }
                    status = parsed
                }
                return Diagnosis(
                    name: try string(item["name"], field: "diagnoses.name") ?? "",
                    code: try string(item["code"], field: "diagnoses.code")?.nilIfEmpty,
                    status: status,
                    notes: try string(item["notes"], field: "diagnoses.notes")?.nilIfEmpty
                )
            }
        }
        if let value = arguments["medications"] {
            fields.medications = try objects(value, field: "medications").map { item in
                Medication(
                    name: try string(item["name"], field: "medications.name") ?? "",
                    dosage: try string(item["dosage"], field: "medications.dosage")?.nilIfEmpty,
                    frequency: try string(item["frequency"], field: "medications.frequency")?.nilIfEmpty,
                    startDate: try item["start"].map { try date($0, field: "medications.start") },
                    endDate: try item["end"].map { try date($0, field: "medications.end") },
                    isOngoing: item["ongoing"]?.bool ?? false,
                    notes: try string(item["notes"], field: "medications.notes")?.nilIfEmpty
                )
            }
        }
        if let value = arguments["vaccinations"] {
            fields.vaccinations = try objects(value, field: "vaccinations").map { item in
                Vaccination(
                    name: try string(item["name"], field: "vaccinations.name") ?? "",
                    manufacturer: try string(item["manufacturer"], field: "vaccinations.manufacturer")?.nilIfEmpty,
                    dose: try string(item["dose"], field: "vaccinations.dose")?.nilIfEmpty,
                    batchNumber: try string(item["batch_number"], field: "vaccinations.batch_number")?.nilIfEmpty,
                    site: try string(item["site"], field: "vaccinations.site")?.nilIfEmpty,
                    notes: try string(item["notes"], field: "vaccinations.notes")?.nilIfEmpty
                )
            }
        }
        if let value = arguments["lab_results"] {
            fields.observations = try labResults(value, field: "lab_results")
        }
        if let value = arguments["tables"] {
            fields.tables = try (value.array ?? []).enumerated().map { index, item in
                try table(item, field: "tables[\(index + 1)]")
            }
            if value.array == nil { throw ToolError("tables must be a list.") }
        }
        if let value = arguments["documents"] {
            fields.attachments = try objects(value, field: "documents").map { item in
                try documentReference(item["id"], pages: item["pages"], field: "documents.id")
            }
        }
        if let value = arguments["orders"] {
            fields.orders = try objects(value, field: "orders").map(order)
        }
        if let value = arguments["answers"] {
            fields.answers = try ids(value, field: "answers")
        }
        if let value = arguments["notes"] {
            fields.notes = try objects(value, field: "notes").map { item in
                Note(
                    title: try string(item["title"], field: "notes.title")?.nilIfEmpty,
                    body: try string(item["text"], field: "notes.text") ?? ""
                )
            }
        }
        return fields
    }

    private func labResults(_ value: JSONValue?, field: String) throws -> [LabObservation] {
        guard let value else { throw ToolError("\(field) is required.") }
        return try objects(value, field: field).map { item in
            LabObservation(
                name: try string(item["name"], field: "\(field).name") ?? "",
                originalName: try string(item["original_name"], field: "\(field).original_name"),
                value: try string(item["value"], field: "\(field).value") ?? "",
                unit: try string(item["unit"], field: "\(field).unit"),
                referenceRange: try string(item["reference_range"], field: "\(field).reference_range"),
                isAbnormal: item["is_abnormal"]?.bool ?? false,
                loinc: try string(item["loinc"], field: "\(field).loinc"),
                panel: try string(item["panel"], field: "\(field).panel")
            )
        }
    }

    private func table(_ value: JSONValue, field: String) throws -> ResultTable {
        guard let columns = value["columns"]?.array?.map({ $0.string ?? "" }), !columns.isEmpty else {
            throw ToolError("\(field) needs columns: a list of headings.")
        }
        guard let rawRows = value["rows"]?.array else { throw ToolError("\(field) needs rows: a list of rows of cells.") }
        let abnormal = Set((value["abnormal_rows"]?.array ?? []).compactMap(\.int))
        let rows = try rawRows.enumerated().map { index, row in
            // A row is a list of cells; a {cells, is_abnormal} object is read too.
            let cells = row.array ?? row["cells"]?.array
            guard let cells else { throw ToolError("\(field): row \(index + 1) is not a list of cells.") }
            return ResultRow(
                cells: cells.map { cell in
                    switch cell {
                    case .string(let text): text
                    case .number: MCPServer.encode(cell)
                    default: ""
                    }
                },
                isAbnormal: abnormal.contains(index + 1) || row["is_abnormal"]?.bool == true
            )
        }
        return ResultTable(
            title: try string(value["title"], field: "\(field).title") ?? "",
            columns: columns,
            rows: rows,
            note: try string(value["note"], field: "\(field).note")?.nilIfEmpty
        )
    }

    private func documentReference(_ id: JSONValue?, pages: JSONValue?, field: String) throws -> DocumentReference {
        let documentID = try uuid(id, field: field)
        var selection = PageSelection.wholeDocument
        if let text = try string(pages, field: "pages")?.nilIfEmpty, text.lowercased() != "all" {
            guard let parsed = PageSelection.parse(text) else {
                throw ToolError("pages \"\(text)\" is not a page list; write e.g. \"1-2\" or \"1, 4\".")
            }
            selection = parsed
        }
        return DocumentReference(documentID: documentID, pages: selection)
    }

    private func order(_ item: JSONValue) throws -> CareOrder {
        guard let text = try string(item["kind"], field: "orders.kind"), let kind = CareOrder.Kind(rawValue: text) else {
            throw ToolError("orders.kind must be one of: \(CareOrder.Kind.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        var months: Int?
        if let value = item["every_months"], value != .null {
            guard let number = value.int else { throw ToolError("orders.every_months must be a whole number of months.") }
            months = number
        }
        return CareOrder(
            kind: kind,
            name: try string(item["name"], field: "orders.name") ?? "",
            originalName: try string(item["original_name"], field: "orders.original_name"),
            due: try item["due"].map { try date($0, field: "orders.due") },
            timing: try string(item["timing"], field: "orders.timing"),
            everyMonths: months,
            notes: try string(item["notes"], field: "orders.notes")
        )
    }

    private func ids(_ value: JSONValue, field: String) throws -> [UUID] {
        guard let items = value.array else { throw ToolError("\(field) must be a list of ids.") }
        return try items.map { try uuid($0, field: field) }
    }

    private func objects(_ value: JSONValue, field: String) throws -> [JSONValue] {
        guard let items = value.array else { throw ToolError("\(field) must be a list.") }
        for item in items where item.object == nil {
            throw ToolError("Each item of \(field) must be an object.")
        }
        return items
    }

    private func string(_ value: JSONValue?, field: String) throws -> String? {
        switch value {
        case nil, .null?: return nil
        case .string(let text)?: return text
        case .number?: return MCPServer.encode(value!)
        default: throw ToolError("\(field) must be text.")
        }
    }

    private func uuid(_ value: JSONValue?, field: String) throws -> UUID {
        guard let text = value?.string?.trimmingCharacters(in: .whitespaces), !text.isEmpty else {
            throw ToolError("\(field) is required: an id.")
        }
        guard let id = UUID(uuidString: text) else { throw ToolError("\(field) \"\(text)\" is not an id.") }
        return id
    }

    private func date(_ value: JSONValue, field: String) throws -> DateValue {
        let text = value.string ?? (value.int.map(String.init) ?? "")
        guard let date = DateValue(isoText: text) else {
            throw ToolError("\(field) \"\(text)\" is not a date. Write only the parts the document gives: 2019, 2019-05 or 2019-05-03.")
        }
        return date
    }
}
