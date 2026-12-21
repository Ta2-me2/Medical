import Foundation

/// The tools a model can call. All of them only read (SPEC F12, ROADMAP 4).
///
/// Replies are JSON text: ids stay exact for the next call, and models read it
/// as easily as prose. Dates are written with only the parts that are known
/// (`2019`, `2019-05`, `2019-05-03`). Phone numbers, e-mail addresses and
/// street addresses of people, doctors and clinics are left out — no answer
/// about health needs them.
final class ReadTools {

    let reader: ArchiveReader

    init(reader: ArchiveReader) {
        self.reader = reader
    }

    // MARK: - Definitions

    struct Definition {
        var name: String
        var title: String
        var description: String
        var properties: [String: JSONValue]
        var required: [String] = []
        /// Write tools (`WriteTools`) only queue a change; none of them deletes.
        var readOnly = true

        var json: JSONValue {
            [
                "name": .string(name),
                "title": .string(title),
                "description": .string(description),
                "inputSchema": [
                    "type": "object",
                    "properties": .object(properties),
                    "required": .array(required.map(JSONValue.string)),
                    "additionalProperties": false,
                ],
                "annotations": [
                    "title": .string(title),
                    "readOnlyHint": .bool(readOnly),
                    "destructiveHint": false,
                    "idempotentHint": .bool(readOnly),
                    "openWorldHint": false,
                ],
            ]
        }
    }

    static let personProperty: JSONValue = [
        "type": "string",
        "description": "A person's name (or part of it) or id. Optional: see list_people.",
    ]

    static let definitions: [Definition] = [
        Definition(
            name: "list_people",
            title: "People in the archive",
            description: "Everyone whose records are kept in this Medical library, with ids, birth dates and how many records and documents each has. The first is the owner.",
            properties: [:]
        ),
        Definition(
            name: "get_summary",
            title: "Health summary of a person",
            description: "One person's overview: profile, allergies, chronic conditions, alerts, diagnoses, operations and hospital stays, medications, vaccinations with boosters due, tests, referrals and visits doctors ordered that are not done yet, and the latest value of every lab test. Without `person`, the owner of the library.",
            properties: ["person": personProperty]
        ),
        Definition(
            name: "list_records",
            title: "Medical records",
            description: "Records (medical events), newest first, in short form. Filter by person, category, dates and state. Use get_record for everything in one record.",
            properties: [
                "person": personProperty,
                "category": [
                    "type": "string",
                    "description": "One category, or several separated by commas.",
                    "enum": .array(EventCategory.allCases.map { .string($0.rawValue) }),
                ],
                "from": ["type": "string", "description": "Earliest date, inclusive: 2019, 2019-05 or 2019-05-03."],
                "to": ["type": "string", "description": "Latest date, inclusive: 2019, 2019-05 or 2019-05-03."],
                "state": [
                    "type": "string",
                    "enum": ["all", "confirmed", "draft"],
                    "description": "confirmed = checked by the person; draft = not yet checked. Default all.",
                ],
                "limit": ["type": "integer", "minimum": 1, "maximum": 200, "description": "Default 50."],
                "offset": ["type": "integer", "minimum": 0, "description": "Skip this many, for the next page."],
            ]
        ),
        Definition(
            name: "get_record",
            title: "One record in full",
            description: "Everything in one record: dates, doctor, clinic, summary, diagnoses, medications, vaccinations, lab results, tables, what the doctor ordered and what came of it, notes, the original's transcript and translations, and which documents and pages it was written from.",
            properties: ["id": ["type": "string", "description": "The record's id."]],
            required: ["id"]
        ),
        Definition(
            name: "search",
            title: "Search the archive",
            description: "Finds records and documents containing every word of the query: titles, summaries, diagnoses and ICD-10 codes, medications, vaccines, lab tests, notes, transcripts, doctors, clinics and document names. Case and accents are ignored.",
            properties: [
                "query": ["type": "string", "description": "Words to look for."],
                "person": personProperty,
                "limit": ["type": "integer", "minimum": 1, "maximum": 100, "description": "Default 25."],
            ],
            required: ["query"]
        ),
        Definition(
            name: "list_lab_tests",
            title: "Lab tests on record",
            description: "Every lab test with results in the archive: its name, how many results there are, the first and last date, and the latest value. Use the name with get_lab_history.",
            properties: ["person": personProperty]
        ),
        Definition(
            name: "get_lab_history",
            title: "A lab test over time",
            description: "All results of one lab test, oldest first, each with its date, value, unit, reference range as printed, the abnormal mark, and the record it is in. Matches the English name, the name on the form or the LOINC code; an exact match wins over a partial one.",
            properties: [
                "test": ["type": "string", "description": "The test's name (e.g. Haemoglobin), its name on the form, or LOINC code."],
                "person": personProperty,
            ],
            required: ["test"]
        ),
        Definition(
            name: "get_report_texts",
            title: "Texts of the doctor's report to translate",
            description: "The English texts the report for a doctor prints that have no translation into the doctor's language yet: record summaries, titles, diagnoses, lab test names, orders. Translate them and send them with propose_translations, copying `text` (or `record`) exactly. Ask again until nothing is left.",
            properties: [
                "person": personProperty,
                "language": ["type": "string", "description": "The doctor's language, ISO 639: ka, de, ru, fr…"],
                "limit": ["type": "integer", "minimum": 1, "maximum": 300, "description": "Default 100."],
                "offset": ["type": "integer", "minimum": 0, "description": "Skip this many. Not needed after sending translations: those texts leave the list."],
            ],
            required: ["language"]
        ),
        Definition(
            name: "list_unprocessed_documents",
            title: "Unprocessed documents",
            description: "Documents in the library that no record cites yet and that were not set aside: scans waiting to be read. Oldest import first.",
            properties: ["person": personProperty]
        ),
        Definition(
            name: "get_document",
            title: "Open a document",
            description: "A document's details, the records citing it and which pages, and its pages as images (PDF pages also with their text layer when there is one). Ask for a few pages at a time; by default the first \(defaultPages).",
            properties: [
                "id": ["type": "string", "description": "The document's id."],
                "pages": ["type": "string", "description": .string("Pages to show, e.g. \"1\", \"2-3\" or \"1, 4-5\". Default the first \(defaultPages).")],
                "max_size": [
                    "type": "integer",
                    "minimum": .number(Double(DocumentPages.maxPixelsRange.lowerBound)),
                    "maximum": .number(Double(DocumentPages.maxPixelsRange.upperBound)),
                    "description": .string("Longest side of each page image in pixels. Default \(DocumentPages.defaultMaxPixels)."),
                ],
                "include_images": ["type": "boolean", "description": "false for details only. Default true."],
            ],
            required: ["id"]
        ),
    ]

    static let defaultPages = 2
    static let maxPagesPerCall = 6

    // MARK: - Results

    struct Result {
        var content: [JSONValue]
        var isError = false

        var json: JSONValue {
            isError ? ["content": .array(content), "isError": true] : ["content": .array(content)]
        }

        static func text(_ text: String) -> Result {
            Result(content: [["type": "text", "text": .string(text)]])
        }

        static func failure(_ message: String) -> Result {
            Result(content: [["type": "text", "text": .string(message)]], isError: true)
        }
    }

    struct ToolError: Error {
        var message: String
        init(_ message: String) { self.message = message }
    }

    /// Changes waiting in Medical's queue that the current call's archive
    /// already includes (see `ArchiveReader.archiveWithQueue`).
    private var queuedChanges = 0

    func call(_ name: String, arguments: [String: JSONValue]) -> Result {
        do {
            let (archive, queued) = try reader.archiveWithQueue()
            queuedChanges = queued
            switch name {
            case "list_people": return try json(listPeople(archive))
            case "get_summary": return try json(summary(archive, arguments))
            case "list_records": return try json(listRecords(archive, arguments))
            case "get_record": return try json(record(archive, arguments))
            case "search": return try json(search(archive, arguments))
            case "list_lab_tests": return try json(labTests(archive, arguments))
            case "get_lab_history": return try json(labHistory(archive, arguments))
            case "get_report_texts": return try json(reportTexts(archive, arguments))
            case "list_unprocessed_documents": return try json(unprocessed(archive, arguments))
            case "get_document": return try document(archive, arguments)
            default: return .failure("Unknown tool: \(name)")
            }
        } catch let error as ToolError {
            return .failure(error.message)
        } catch let error as ArchiveReader.ReadError {
            return .failure(error.description)
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    func json(_ value: JSONValue) throws -> Result {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return .text(String(decoding: try encoder.encode(value), as: UTF8.self))
    }

    // MARK: - People

    private func listPeople(_ archive: Archive) -> JSONValue {
        let inbox = archive.inbox
        return ["people": .array(archive.people.enumerated().map { index, person in
            var entry = personHeader(person)
            entry["isOwner"] = .bool(index == 0)
            entry["records"] = .number(Double(events(of: person, in: archive).count))
            entry["drafts"] = .number(Double(events(of: person, in: archive).filter(\.isDraft).count))
            entry["documents"] = .number(Double(archive.documents.filter { belongs($0, to: person, in: archive) }.count))
            entry["unprocessedDocuments"] = .number(Double(
                inbox.filter { belongs($0.document, to: person, in: archive) }.count
            ))
            return .object(entry)
        })]
    }

    private func personHeader(_ person: Person) -> [String: JSONValue] {
        var entry: [String: JSONValue] = ["id": .string(person.id.uuidString), "name": .string(person.displayName)]
        if let birth = person.dateOfBirth { entry["dateOfBirth"] = .string(DateValue.calendarString(from: birth)) }
        if let age = person.age { entry["age"] = .number(Double(age)) }
        if let sex = person.sex { entry["sex"] = .string(sex.rawValue) }
        return entry
    }

    /// The person named by `person`, or `nil` for everyone. `fallbackToOwner`
    /// gives the owner instead of everyone.
    func person(_ arguments: [String: JSONValue], in archive: Archive, fallbackToOwner: Bool = false) throws -> Person? {
        guard let needle = arguments["person"]?.string?.trimmingCharacters(in: .whitespaces).nilIfEmpty else {
            return fallbackToOwner ? archive.patient : nil
        }
        if let id = UUID(uuidString: needle), let match = archive.person(id: id) { return match }
        let folded = Self.fold(needle)
        let exact = archive.people.filter { Self.fold($0.displayName) == folded }
        if exact.count == 1 { return exact[0] }
        let partial = archive.people.filter { Self.fold($0.displayName).contains(folded) }
        if partial.count == 1 { return partial[0] }
        let names = archive.people.map(\.displayName).joined(separator: ", ")
        throw ToolError(partial.isEmpty
            ? "No person called \"\(needle)\". People in the archive: \(names)."
            : "\"\(needle)\" matches more than one person: \(partial.map(\.displayName).joined(separator: ", ")). Use the id from list_people.")
    }

    /// Records without an owner are the owner's, as the application treats them.
    private func events(of person: Person?, in archive: Archive) -> [MedicalEvent] {
        guard let person else { return archive.events }
        return archive.events.filter { archive.ownerID(of: $0) == person.id }
    }

    private func belongs(_ document: StoredDocument, to person: Person?, in archive: Archive) -> Bool {
        guard let person else { return true }
        return archive.belongs(document, to: person.id)
    }

    // MARK: - Summary

    private func summary(_ archive: Archive, _ arguments: [String: JSONValue]) throws -> JSONValue {
        guard let person = try person(arguments, in: archive, fallbackToOwner: true) else { return nil }
        let records = events(of: person, in: archive).sorted { $0.date > $1.date }

        var profile = personHeader(person)
        if let blood = person.bloodType { profile["bloodType"] = .string(blood.rawValue) }
        if let height = person.heightCM { profile["heightCM"] = .number(height) }
        if let weight = person.weightKG { profile["weightKG"] = .number(weight) }
        if !person.languages.isEmpty { profile["languages"] = .array(person.languages.map(JSONValue.string)) }
        if let text = person.summary.nilIfEmpty { profile["summary"] = .string(text) }

        let allergies: [JSONValue] = person.allergies.map { allergy in
            compact([
                "substance": .string(allergy.substance),
                "severity": .string(allergy.severity.rawValue),
                "reaction": allergy.reaction.nilIfEmpty.map(JSONValue.string),
                "notes": allergy.notes.nilIfEmpty.map(JSONValue.string),
            ])
        }
        let conditions: [JSONValue] = person.chronicConditions.map { condition in
            compact([
                "name": .string(condition.name),
                "since": condition.since.map(Self.date),
                "notes": condition.notes.nilIfEmpty.map(JSONValue.string),
            ])
        }
        let alerts: [JSONValue] = person.alerts.map { ["level": .string($0.level.rawValue), "text": .string($0.text)] }

        let diagnoses: [JSONValue] = records.flatMap { record in
            record.diagnoses.map { diagnosis in
                compact([
                    "name": .string(diagnosis.name),
                    "code": diagnosis.code.nilIfEmpty.map(JSONValue.string),
                    "status": .string(diagnosis.status.rawValue),
                    "date": Self.date(record.date),
                    "recordID": .string(record.id.uuidString),
                    "recordTitle": .string(record.title),
                    "state": .string(record.state.rawValue),
                ])
            }
        }

        let procedures: [JSONValue] = records
            .filter { $0.category == .surgery || $0.category == .hospitalization }
            .map { shortRecord($0, archive: archive) }

        let medications: [JSONValue] = records.flatMap { record in
            record.medications.map { medication in
                compact([
                    "name": .string(medication.name),
                    "dosage": medication.dosage.nilIfEmpty.map(JSONValue.string),
                    "frequency": medication.frequency.nilIfEmpty.map(JSONValue.string),
                    "start": medication.startDate.map(Self.date),
                    "end": medication.endDate.map(Self.date),
                    "ongoing": .bool(medication.isOngoing && medication.endDate == nil),
                    "notes": medication.notes.nilIfEmpty.map(JSONValue.string),
                    "recordDate": Self.date(record.date),
                    "recordID": .string(record.id.uuidString),
                    "state": .string(record.state.rawValue),
                ])
            }
        }

        // The model's own grouping and booster rules, on this person's records.
        var own = archive
        own.events = records
        let series: [JSONValue] = own.vaccinationSeries.map { series in
            [
                "name": .string(series.name),
                "doses": .array(series.records.map { dose in
                    compact([
                        "date": Self.date(dose.date),
                        "vaccine": .string(dose.vaccination.name),
                        "dose": dose.vaccination.dose.nilIfEmpty.map(JSONValue.string),
                        "recordID": .string(dose.event.id.uuidString),
                    ])
                }),
            ]
        }
        let due: [JSONValue] = own.vaccinationsDue().map { due in
            compact([
                "name": .string(due.name),
                "lastGiven": Self.date(due.lastGiven),
                "dueOn": .string(DateValue.calendarString(from: due.dueOn)),
                "overdue": .bool(due.isOverdue()),
            ])
        }

        let latest = labTestIndex(records).map { test in
            compact([
                "name": .string(test.name),
                "value": .string(test.latest.observation.value),
                "unit": test.latest.observation.unit.map(JSONValue.string),
                "referenceRange": test.latest.observation.referenceRange.map(JSONValue.string),
                "isAbnormal": .bool(test.latest.observation.isAbnormal),
                "date": Self.date(test.latest.record.date),
                "results": .number(Double(test.count)),
                "recordID": .string(test.latest.record.id.uuidString),
            ])
        }

        let openOrders = own.careItems().filter { $0.state != .settled }.map { item in
            var entry = order(item).object ?? [:]
            entry["orderedOn"] = Self.date(item.orderedOn)
            entry["recordID"] = .string(item.recordID.uuidString)
            entry["recordTitle"] = .string(item.recordTitle)
            return JSONValue.object(entry)
        }

        let inbox = archive.inbox.filter { belongs($0.document, to: person, in: archive) }
        return [
            "person": .object(profile),
            "allergies": .array(allergies),
            "chronicConditions": .array(conditions),
            "alerts": .array(alerts),
            "diagnoses": .array(diagnoses),
            "operationsAndHospitalStays": .array(procedures),
            "medications": .array(medications),
            "vaccinations": .array(series),
            "vaccinationsDue": .array(due),
            "openOrders": .array(openOrders),
            "latestLabResults": .array(latest),
            "counts": [
                "records": .number(Double(records.count)),
                "drafts": .number(Double(records.filter(\.isDraft).count)),
                "documents": .number(Double(archive.documents.filter { belongs($0, to: person, in: archive) }.count)),
                "unprocessedDocuments": .number(Double(inbox.count)),
                "newestRecord": records.first.map { Self.date($0.date) } ?? nil,
                "oldestRecord": records.last.map { Self.date($0.date) } ?? nil,
            ],
        ]
    }

    // MARK: - Records

    private func listRecords(_ archive: Archive, _ arguments: [String: JSONValue]) throws -> JSONValue {
        let person = try person(arguments, in: archive)
        var records = events(of: person, in: archive)

        if let text = arguments["category"]?.string?.nilIfEmpty {
            var wanted = Set<EventCategory>()
            for part in text.split(separator: ",") {
                let name = part.trimmingCharacters(in: .whitespaces)
                guard let category = EventCategory.allCases.first(where: {
                    $0.rawValue.lowercased() == name.lowercased() || $0.title.lowercased() == name.lowercased()
                }) else {
                    throw ToolError("Unknown category \"\(name)\". Categories: \(EventCategory.allCases.map(\.rawValue).joined(separator: ", ")).")
                }
                wanted.insert(category)
            }
            records = records.filter { wanted.contains($0.category) }
        }
        if let from = arguments["from"]?.string?.nilIfEmpty {
            guard let start = Self.bound(from, end: false) else { throw ToolError("\"from\" must look like 2019, 2019-05 or 2019-05-03.") }
            records = records.filter { ($0.endDate ?? $0.date).date >= start }
        }
        if let to = arguments["to"]?.string?.nilIfEmpty {
            guard let end = Self.bound(to, end: true) else { throw ToolError("\"to\" must look like 2019, 2019-05 or 2019-05-03.") }
            records = records.filter { $0.date.date < end }
        }
        switch arguments["state"]?.string?.lowercased() ?? "all" {
        case "all": break
        case "draft", "drafts": records = records.filter(\.isDraft)
        case "confirmed": records = records.filter { !$0.isDraft }
        case let other: throw ToolError("Unknown state \"\(other)\": use all, confirmed or draft.")
        }

        records.sort { $0.date == $1.date ? $0.createdAt > $1.createdAt : $0.date > $1.date }
        let limit = min(max(arguments["limit"]?.int ?? 50, 1), 200)
        let offset = max(arguments["offset"]?.int ?? 0, 0)
        let page = records.dropFirst(offset).prefix(limit)

        var reply: [String: JSONValue] = [
            "total": .number(Double(records.count)),
            "offset": .number(Double(offset)),
            "records": .array(page.map { shortRecord($0, archive: archive) }),
        ]
        if offset + page.count < records.count {
            reply["nextOffset"] = .number(Double(offset + page.count))
        }
        return .object(reply)
    }

    private func shortRecord(_ record: MedicalEvent, archive: Archive) -> JSONValue {
        compact([
            "id": .string(record.id.uuidString),
            "date": Self.date(record.date),
            "endDate": record.endDate.map(Self.date),
            "category": .string(record.category.rawValue),
            "title": .string(record.title),
            "state": .string(record.state.rawValue),
            "person": archive.people.count > 1
                ? archive.person(id: record.personID ?? archive.primaryPersonID).map { .string($0.displayName) }
                : nil,
            "doctor": archive.doctor(for: record).map { .string($0.name) },
            "facility": archive.facility(for: record).map { .string($0.name) },
            "summary": record.summary.nilIfEmpty.map { .string(Self.clip($0, 240)) },
            "diagnoses": record.diagnoses.isEmpty ? nil : .array(record.diagnoses.map { .string($0.name) }),
            "labResults": record.observations.isEmpty ? nil : .number(Double(record.observations.count)),
            "documents": record.attachments.isEmpty ? nil : .number(Double(record.attachments.count)),
        ])
    }

    private func record(_ archive: Archive, _ arguments: [String: JSONValue]) throws -> JSONValue {
        guard let text = arguments["id"]?.string, let id = UUID(uuidString: text.trimmingCharacters(in: .whitespaces)),
              let record = archive.event(id: id)
        else { throw ToolError("No record with that id. Find ids with list_records or search.") }

        var reply: [String: JSONValue] = [
            "id": .string(record.id.uuidString),
            "date": Self.date(record.date),
            "datePrecision": .string(record.date.precision.rawValue),
            "category": .string(record.category.rawValue),
            "title": .string(record.title),
            "state": .string(record.state.rawValue),
            "source": .string(record.source.kind == .assistant ? "assistant: \(record.source.name ?? "unnamed")" : "person"),
            "status": .string(record.status.rawValue),
            "person": .string(archive.person(id: record.personID ?? archive.primaryPersonID)?.displayName ?? "Unknown"),
            "updatedAt": .string(DateValue.calendarString(from: record.updatedAt)),
        ]
        if let end = record.endDate { reply["endDate"] = Self.date(end) }
        if let specialty = record.specialty { reply["specialty"] = .string(specialty.title) }
        if let text = record.summary.nilIfEmpty { reply["summary"] = .string(text) }
        if !record.translations.isEmpty { reply["translations"] = .object(record.translations.mapValues(JSONValue.string)) }
        if let language = record.originalLanguage { reply["originalLanguage"] = .string(language) }
        if let transcript = record.transcript { reply["transcript"] = .string(transcript) }
        if let doctor = archive.doctor(for: record) {
            reply["doctor"] = compact(["name": .string(doctor.name), "specialty": doctor.specialty.map { .string($0.title) }])
        }
        if let facility = archive.facility(for: record) {
            reply["facility"] = compact([
                "name": .string(facility.name),
                "kind": .string(facility.kind.rawValue),
                "city": facility.city.nilIfEmpty.map(JSONValue.string),
                "country": facility.country.nilIfEmpty.map(JSONValue.string),
            ])
        }
        if !record.diagnoses.isEmpty {
            reply["diagnoses"] = .array(record.diagnoses.map { diagnosis in
                compact([
                    "name": .string(diagnosis.name),
                    "code": diagnosis.code.nilIfEmpty.map(JSONValue.string),
                    "status": .string(diagnosis.status.rawValue),
                    "notes": diagnosis.notes.nilIfEmpty.map(JSONValue.string),
                ])
            })
        }
        if !record.medications.isEmpty {
            reply["medications"] = .array(record.medications.map { medication in
                compact([
                    "name": .string(medication.name),
                    "dosage": medication.dosage.nilIfEmpty.map(JSONValue.string),
                    "frequency": medication.frequency.nilIfEmpty.map(JSONValue.string),
                    "start": medication.startDate.map(Self.date),
                    "end": medication.endDate.map(Self.date),
                    "ongoing": .bool(medication.isOngoing),
                    "notes": medication.notes.nilIfEmpty.map(JSONValue.string),
                ])
            })
        }
        if !record.vaccinations.isEmpty {
            reply["vaccinations"] = .array(record.vaccinations.map { vaccination in
                compact([
                    "name": .string(vaccination.name),
                    "manufacturer": vaccination.manufacturer.nilIfEmpty.map(JSONValue.string),
                    "dose": vaccination.dose.nilIfEmpty.map(JSONValue.string),
                    "site": vaccination.site.nilIfEmpty.map(JSONValue.string),
                    "notes": vaccination.notes.nilIfEmpty.map(JSONValue.string),
                ])
            })
        }
        if !record.observations.isEmpty {
            reply["labResults"] = .array(record.observations.map(Self.observation))
        }
        if !record.tables.isEmpty {
            reply["tables"] = .array(record.tables.map { table in
                compact([
                    "title": table.title.nilIfEmpty.map(JSONValue.string),
                    "columns": .array(table.columns.map(JSONValue.string)),
                    "rows": .array(table.rows.map { row in
                        row.isAbnormal
                            ? ["cells": .array(row.cells.map(JSONValue.string)), "isAbnormal": true]
                            : ["cells": .array(row.cells.map(JSONValue.string))]
                    }),
                    "note": table.note.nilIfEmpty.map(JSONValue.string),
                ])
            })
        }
        if !record.orders.isEmpty {
            reply["orders"] = .array(archive.careItems().filter { $0.recordID == record.id }.map(order))
        }
        let answered: [JSONValue] = record.answers.compactMap { id in
            archive.order(id: id).map { found in
                ["orderID": .string(id.uuidString), "name": .string(found.order.name),
                 "recordID": .string(found.record.id.uuidString), "recordTitle": .string(found.record.title)]
            }
        }
        if !answered.isEmpty { reply["answers"] = .array(answered) }
        if let waiting = archive.proposals.first(where: { $0.recordID == record.id }) {
            reply["suggestionWaiting"] = .string(
                "\(waiting.orders.count) orders and \(waiting.links.count) result links wait for the person to add them: "
                    + waiting.orders.map(\.name).joined(separator: ", ")
            )
        }
        if !record.notes.isEmpty {
            reply["notes"] = .array(record.notes.map { note in
                compact(["title": note.title.nilIfEmpty.map(JSONValue.string), "text": .string(note.body)])
            })
        }
        let tags = archive.tags(ids: record.tagIDs)
        if !tags.isEmpty { reply["tags"] = .array(tags.map { .string($0.name) }) }
        let attachments = archive.attachments(for: record)
        if !attachments.isEmpty {
            reply["documents"] = .array(attachments.map { attached in
                compact([
                    "documentID": .string(attached.document.id.uuidString),
                    "name": .string(attached.document.displayName),
                    "pages": attached.reference.pages.isWholeDocument ? "all" : .string(attached.reference.pages.storedText),
                    "pageCount": attached.document.pageCount.map { .number(Double($0)) },
                ])
            })
        }
        return .object(reply)
    }

    private func order(_ item: CareItem) -> JSONValue {
        compact([
            "orderID": .string(item.order.id.uuidString),
            "kind": .string(item.order.kind.rawValue),
            "name": .string(item.order.name),
            "originalName": item.order.originalName.map(JSONValue.string),
            "due": item.due.map(Self.date),
            "timing": item.order.timing.map(JSONValue.string),
            "everyMonths": item.order.everyMonths.map { .number(Double($0)) },
            "notes": item.order.notes.map(JSONValue.string),
            "status": .string(item.statusText),
            "results": item.results.isEmpty ? nil : .array(item.results.map { result in
                ["recordID": .string(result.id.uuidString), "title": .string(result.title),
                 "date": Self.date(result.date), "state": .string(result.isDraft ? "draft" : "confirmed")]
            }),
        ])
    }

    // MARK: - Search

    private func search(_ archive: Archive, _ arguments: [String: JSONValue]) throws -> JSONValue {
        guard let query = arguments["query"]?.string?.nilIfEmpty else { throw ToolError("Give a query.") }
        let words = Self.fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { throw ToolError("Give a query.") }
        let person = try person(arguments, in: archive)
        let limit = min(max(arguments["limit"]?.int ?? 25, 1), 100)

        func matches(_ text: String) -> Bool {
            let folded = Self.fold(text)
            return words.allSatisfy(folded.contains)
        }

        let records = events(of: person, in: archive)
            .filter { record in
                matches([
                    record.searchableText,
                    archive.doctor(for: record)?.name ?? "",
                    archive.facility(for: record)?.name ?? "",
                    record.category.rawValue,
                ].joined(separator: " "))
            }
            .sorted { $0.date > $1.date }

        let documents = archive.documents
            .filter { belongs($0, to: person, in: archive) }
            .filter { matches("\($0.displayName) \($0.originalFilename)") }

        return [
            "query": .string(query),
            "recordsFound": .number(Double(records.count)),
            "records": .array(records.prefix(limit).map { shortRecord($0, archive: archive) }),
            "documentsFound": .number(Double(documents.count)),
            "documents": .array(documents.prefix(limit).map { shortDocument($0, archive: archive) }),
        ]
    }

    // MARK: - Lab results

    private struct LabResult {
        var observation: LabObservation
        var record: MedicalEvent
    }

    private struct LabTest {
        var name: String
        var count: Int
        var first: LabResult
        var latest: LabResult
    }

    /// Every result of every test, grouped by the English name (case and
    /// accents ignored), named as in the newest result.
    private func labTestIndex(_ records: [MedicalEvent]) -> [LabTest] {
        var groups: [String: [LabResult]] = [:]
        for record in records {
            for observation in record.observations where !observation.name.isEmpty {
                groups[Self.fold(observation.name), default: []].append(LabResult(observation: observation, record: record))
            }
        }
        return groups.values.compactMap { results in
            let ordered = results.sorted { $0.record.date < $1.record.date }
            guard let first = ordered.first, let latest = ordered.last else { return nil }
            return LabTest(name: latest.observation.name, count: ordered.count, first: first, latest: latest)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func labTests(_ archive: Archive, _ arguments: [String: JSONValue]) throws -> JSONValue {
        let person = try person(arguments, in: archive)
        let tests = labTestIndex(events(of: person, in: archive))
        return [
            "tests": .array(tests.map { test in
                compact([
                    "name": .string(test.name),
                    "results": .number(Double(test.count)),
                    "first": Self.date(test.first.record.date),
                    "latest": Self.date(test.latest.record.date),
                    "latestValue": .string(test.latest.observation.value),
                    "unit": test.latest.observation.unit.map(JSONValue.string),
                    "latestIsAbnormal": .bool(test.latest.observation.isAbnormal),
                ])
            }),
        ]
    }

    // MARK: - The doctor's report

    private func reportTexts(_ archive: Archive, _ arguments: [String: JSONValue]) throws -> JSONValue {
        guard let person = try person(arguments, in: archive, fallbackToOwner: true) else { return nil }
        let language: String
        do {
            language = try Archive.checkedLanguage(arguments["language"]?.string ?? "", field: "language")
        } catch let refusal as AssistantChangeRefusal {
            throw ToolError(refusal.reason)
        }
        guard language != "en" else { throw ToolError("The archive is in English already; give the language of the doctor.") }

        var request = DoctorReportRequest(language: language)
        request.sections = Set(DoctorReportRequest.Section.allCases)
        let texts = archive.focused(on: person.id).reportTexts(request)
        let missing = texts.filter { $0.state == .missing }
        let offset = max(arguments["offset"]?.int ?? 0, 0)
        let limit = min(max(arguments["limit"]?.int ?? 100, 1), 300)
        let page = missing.dropFirst(offset).prefix(limit)
        return compact([
            "person": .string(person.displayName),
            "language": .string(language),
            "notTranslated": .number(Double(missing.count)),
            "waitingForThePerson": .number(Double(texts.count { $0.state == .waiting })),
            "checked": .number(Double(texts.count { $0.state == .checked })),
            "texts": .array(page.map { item in
                compact([
                    "text": .string(item.original),
                    "record": item.recordID.map { .string($0.uuidString) },
                    "about": item.hint.map(JSONValue.string),
                ])
            }),
            "nextOffset": offset + page.count < missing.count ? .number(Double(offset + page.count)) : nil,
        ])
    }

    private func labHistory(_ archive: Archive, _ arguments: [String: JSONValue]) throws -> JSONValue {
        guard let test = arguments["test"]?.string?.nilIfEmpty else { throw ToolError("Name the test.") }
        let person = try person(arguments, in: archive)
        let needle = Self.fold(test)
        let all = events(of: person, in: archive).flatMap { record in
            record.observations.map { LabResult(observation: $0, record: record) }
        }

        func keys(_ observation: LabObservation) -> [String] {
            [observation.name, observation.originalName ?? "", observation.loinc ?? ""].map(Self.fold).filter { !$0.isEmpty }
        }
        var found = all.filter { keys($0.observation).contains(needle) }
        let exact = !found.isEmpty
        if found.isEmpty {
            found = all.filter { keys($0.observation).contains { $0.contains(needle) } }
        }
        guard !found.isEmpty else {
            throw ToolError("No results for \"\(test)\". See list_lab_tests for the names in the archive.")
        }
        found.sort { $0.record.date < $1.record.date }
        let names = Array(Set(found.map(\.observation.name))).sorted()
        let units = Set(found.map { $0.observation.unit ?? "" })

        var reply: [String: JSONValue] = [
            "test": .string(test),
            "match": exact ? "exact" : "partial",
            "names": .array(names.map(JSONValue.string)),
            "results": .array(found.map { result in
                var entry = Self.observation(result.observation).object ?? [:]
                entry["date"] = Self.date(result.record.date)
                entry["recordID"] = .string(result.record.id.uuidString)
                entry["recordTitle"] = .string(result.record.title)
                entry["state"] = .string(result.record.state.rawValue)
                // Ranges differ by laboratory: say whose range it is.
                if let clinic = archive.facility(for: result.record)?.name { entry["clinic"] = .string(clinic) }
                return .object(entry)
            }),
        ]
        if units.count > 1 {
            reply["warning"] = "Results are in more than one unit; convert before comparing."
        }
        if names.count > 1 {
            reply["note"] = "The query matched more than one test; they are listed together."
        }
        return .object(reply)
    }

    // MARK: - Documents

    private func unprocessed(_ archive: Archive, _ arguments: [String: JSONValue]) throws -> JSONValue {
        let person = try person(arguments, in: archive)
        let inbox = archive.inbox
            .map(\.document)
            .filter { belongs($0, to: person, in: archive) }
            .sorted { $0.importedAt < $1.importedAt }
        return Self.compact([
            "total": .number(Double(inbox.count)),
            "documents": .array(inbox.map { shortDocument($0, archive: archive) }),
            "waitingInQueue": queuedChanges > 0 ? .number(Double(queuedChanges)) : nil,
            "note": queuedChanges > 0
                ? .string("\(queuedChanges) change\(queuedChanges == 1 ? "" : "s") wait in Medical's queue and are counted as applied: documents that queued drafts cite are not listed.")
                : nil,
        ])
    }

    private func shortDocument(_ document: StoredDocument, archive: Archive) -> JSONValue {
        compact([
            "id": .string(document.id.uuidString),
            "name": .string(document.displayName),
            "originalFilename": document.title.nilIfEmpty == nil ? nil : .string(document.originalFilename),
            "kind": .string(document.kind.rawValue),
            "pageCount": document.pageCount.map { .number(Double($0)) },
            "imported": .string(DateValue.calendarString(from: document.importedAt)),
            "status": .string(Self.status(archive.status(of: document))),
            "people": archive.people.count > 1
                ? .array(document.personIDs.compactMap { archive.person(id: $0).map { .string($0.displayName) } })
                : nil,
        ])
    }

    private func document(_ archive: Archive, _ arguments: [String: JSONValue]) throws -> Result {
        guard let text = arguments["id"]?.string, let id = UUID(uuidString: text.trimmingCharacters(in: .whitespaces)),
              let document = archive.document(id: id)
        else { throw ToolError("No document with that id. Find ids with list_unprocessed_documents, get_record or search.") }

        var details = shortDocument(document, archive: archive).object ?? [:]
        details["sizeBytes"] = .number(Double(document.byteSize))
        details["citedBy"] = .array(archive.citations(of: document.id).map { citation in
            [
                "recordID": .string(citation.eventID.uuidString),
                "recordTitle": .string(citation.eventTitle),
                "date": Self.date(citation.date),
                "pages": citation.pages.isWholeDocument ? "all" : .string(citation.pages.storedText),
            ]
        })

        guard let url = reader.originalURL(for: document),
              FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
        else {
            details["problem"] = "The original file is missing from the library."
            return try json(.object(details))
        }

        let pageCount = DocumentPages.pageCount(of: url, kind: document.kind)
        if let pageCount { details["pageCount"] = .number(Double(pageCount)) }

        guard arguments["include_images"]?.bool ?? true else { return try json(.object(details)) }
        guard document.kind != .other || url.pathExtension.lowercased() == "pdf" || pageCount != nil else {
            details["problem"] = "This kind of file has no pages to show."
            return try json(.object(details))
        }

        var numbers: [Int]
        if let wanted = arguments["pages"]?.string?.nilIfEmpty {
            guard let selection = PageSelection.parse(wanted) else {
                throw ToolError("\"pages\" must look like 1, 2-3 or 1, 4-5.")
            }
            numbers = selection.pageNumbers
        } else {
            numbers = Array(1...Self.defaultPages)
        }
        if let pageCount { numbers = numbers.filter { $0 <= pageCount } }
        var skipped: [Int] = []
        if numbers.count > Self.maxPagesPerCall {
            skipped = Array(numbers.dropFirst(Self.maxPagesPerCall))
            numbers = Array(numbers.prefix(Self.maxPagesPerCall))
        }
        guard !numbers.isEmpty else {
            throw ToolError("The document has \(pageCount ?? 0) page(s); none of those asked for exist.")
        }

        let pages = try DocumentPages.render(
            url, kind: document.kind, pages: numbers,
            maxPixels: arguments["max_size"]?.int ?? DocumentPages.defaultMaxPixels
        )
        details["pagesShown"] = .array(pages.map { .number(Double($0.number)) })
        if let pageCount, let last = numbers.last, last < pageCount, skipped.isEmpty {
            details["morePages"] = .string("Pages \(last + 1)-\(pageCount) not shown; ask with \"pages\".")
        }
        if !skipped.isEmpty {
            details["morePages"] = .string("At most \(Self.maxPagesPerCall) pages per call; ask again for the rest.")
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var content: [JSONValue] = [["type": "text", "text": .string(String(decoding: try encoder.encode(JSONValue.object(details)), as: UTF8.self))]]
        for page in pages {
            var caption = "Page \(page.number)"
            if let pageCount { caption += " of \(pageCount)" }
            if let text = page.text { caption += " — text layer of the PDF:\n\(text)" }
            content.append(["type": "text", "text": .string(caption)])
            content.append(["type": "image", "data": .string(page.jpeg.base64EncodedString()), "mimeType": "image/jpeg"])
        }
        return Result(content: content)
    }

    // MARK: - Formatting

    /// A date with only the parts that are known.
    static func date(_ value: DateValue) -> JSONValue {
        let full = DateValue.calendarString(from: value.date)
        switch value.precision {
        case .day: return .string(full)
        case .month: return .string(String(full.prefix(7)))
        case .year: return .string(String(full.prefix(4)))
        }
    }

    /// `2019`, `2019-05` or `2019-05-03` as the start of that period, or as
    /// the start of the next one when `end` is set.
    static func bound(_ text: String, end: Bool) -> Date? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: "-").map { Int($0) }
        guard (1...3).contains(parts.count), parts.allSatisfy({ $0 != nil }) else { return nil }
        let numbers = parts.compactMap { $0 }
        var components = DateComponents(year: numbers[0], month: numbers.count > 1 ? numbers[1] : 1, day: numbers.count > 2 ? numbers[2] : 1)
        guard let start = Calendar.current.date(from: components) else { return nil }
        guard end else { return start }
        components = DateComponents()
        switch numbers.count {
        case 1: components.year = 1
        case 2: components.month = 1
        default: components.day = 1
        }
        return Calendar.current.date(byAdding: components, to: start)
    }

    static func observation(_ observation: LabObservation) -> JSONValue {
        compact([
            "name": .string(observation.name),
            "originalName": observation.originalName.map(JSONValue.string),
            "value": .string(observation.value),
            "unit": observation.unit.map(JSONValue.string),
            "referenceRange": observation.referenceRange.map(JSONValue.string),
            "isAbnormal": .bool(observation.isAbnormal),
            "loinc": observation.loinc.map(JSONValue.string),
            "panel": observation.panel.map(JSONValue.string),
        ])
    }

    static func status(_ status: DocumentStatus) -> String {
        switch status {
        case .notProcessed: "unprocessed"
        case .used: "used"
        case .archived: "set aside"
        }
    }

    /// Lower case, without accents: how search and names are compared.
    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespaces)
    }

    static func clip(_ text: String, _ length: Int) -> String {
        text.count > length ? String(text.prefix(length)) + "…" : text
    }

    /// An object without the fields that have nothing in them.
    static func compact(_ fields: [String: JSONValue?]) -> JSONValue {
        .object(fields.compactMapValues { $0 })
    }

    private func compact(_ fields: [String: JSONValue?]) -> JSONValue { Self.compact(fields) }
}
