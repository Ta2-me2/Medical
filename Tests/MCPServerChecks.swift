import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The MCP server (`MedicalMCP/`, ROADMAP этап 4): what its tools answer on a
/// made-up library, and that it never changes a file in it.
///
/// The library is built here in a temporary folder: two people, confirmed and
/// draft records, lab results over time, a PDF with a text layer, a photo and
/// a document no record cites. Everything in it is made up. The server is
/// driven through `MCPServer.handle(line:)`, the same function that serves
/// standard input; when `MEDICAL_MCP_BINARY` names a built `medical-mcp`, the
/// same conversation is also held with that process over a pipe.
func checkMCPServer() async {
    section("MCP server")

    let folder = FileManager.default.temporaryDirectory
        .appending(path: "medicalid-mcp-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: folder) }

    let library = folder.appending(path: "Library", directoryHint: .isDirectory)
    let made = makeMCPLibrary(at: library)
    let before = mcpFileStamps(in: library)
    check("the made-up library has its files", before.count == 4)

    let server = MCPServer(tools: ReadTools(reader: ArchiveReader(root: library)))
    checkMCPProtocol(server)
    checkMCPTools(server, made)

    check("no file in the library changed, appeared or went", mcpFileStamps(in: library) == before)

    checkMCPFormatTwo(in: folder)
    checkMCPMissingLibrary(in: folder)
    checkMCPLibraryLocation()
    await checkMCPProcess(library: library)
    check("the process left the library as it was", mcpFileStamps(in: library) == before)
}

// MARK: - A made-up library

private struct MadeUpLibrary {
    var owner: Person
    var child: Person
    var labRecord: MedicalEvent
    var draft: MedicalEvent
    var pdf: StoredDocument
    var photo: StoredDocument
    var inbox: StoredDocument
}

private func mcpDay(_ text: String, _ precision: DateValue.Precision = .day) -> DateValue {
    DateValue(DateValue.calendarDate(from: text)!, precision: precision)
}

private func makeMCPLibrary(at library: URL) -> MadeUpLibrary {
    let originals = library.appending(path: "Originals/2024", directoryHint: .isDirectory)
    try? FileManager.default.createDirectory(at: originals, withIntermediateDirectories: true)

    let pdfURL = originals.appending(path: "a1-blood-test.pdf")
    writeMCPTestPDF(to: pdfURL)
    let photoURL = originals.appending(path: "b2-referral.png")
    writeMCPTestImage(to: photoURL, width: 3000, height: 2000)
    let inboxURL = originals.appending(path: "c3-new-scan.png")
    writeMCPTestImage(to: inboxURL, width: 800, height: 1200)

    func stored(_ url: URL, kind: StoredDocument.Kind, pages: Int, title: String?, owners: [UUID]) -> StoredDocument {
        StoredDocument(
            originalFilename: url.lastPathComponent,
            relativePath: "Originals/2024/\(url.lastPathComponent)",
            contentHash: "made-up",
            byteSize: (try? Data(contentsOf: url).count) ?? 0,
            kind: kind,
            pageCount: pages,
            title: title,
            personIDs: owners
        )
    }

    let owner = Person(
        fullName: "John Appleseed",
        sex: .male,
        bloodType: .aPositive,
        emergencyContacts: [EmergencyContact(name: "Jane Appleseed", phone: "+1 555 0100")],
        allergies: [Allergy(substance: "Penicillin", severity: .severe, reaction: "Hives")],
        chronicConditions: [ChronicCondition(name: "Mild asthma", since: mcpDay("2009-01-01", .year))]
    )
    let child = Person(fullName: "Lily Appleseed", sex: .female)

    let pdf = stored(pdfURL, kind: .pdf, pages: 2, title: "Blood test", owners: [owner.id])
    let photo = stored(photoURL, kind: .image, pages: 1, title: nil, owners: [child.id])
    let inbox = stored(inboxURL, kind: .image, pages: 1, title: "New scan", owners: [owner.id])

    let clinic = Facility(name: "Harbor Point Laboratory", kind: .laboratory)
    let doctor = Doctor(name: "Dr. Helen Carter", phone: "+1 555 0199")

    var earlier = MedicalEvent(
        personID: owner.id, date: mcpDay("2021-03-01", .month), category: .laboratory, title: "Blood count 2021"
    )
    earlier.observations = [
        LabObservation(name: "Haemoglobin", originalName: "Гемоглобин", value: "150", unit: "g/L", referenceRange: "130-170", panel: "CBC"),
    ]

    var labRecord = MedicalEvent(
        personID: owner.id, date: mcpDay("2024-05-22"), category: .laboratory, title: "Blood panel",
        summary: "Vitamin D low, rest within range.", doctorID: doctor.id, facilityID: clinic.id
    )
    labRecord.observations = [
        LabObservation(name: "Haemoglobin", value: "14.1", unit: "g/dL", referenceRange: "13-17", panel: "CBC"),
        LabObservation(name: "Vitamin D (25-OH)", value: "42", unit: "nmol/L", referenceRange: "75-200", isAbnormal: true, loinc: "1989-3"),
    ]
    labRecord.attachments = [DocumentReference(documentID: pdf.id, pages: PageSelection.parse("1-2")!)]
    labRecord.diagnoses = [Diagnosis(name: "Vitamin D deficiency", code: "E55.9")]
    labRecord.medications = [Medication(name: "Cholecalciferol", dosage: "2000 IU", isOngoing: true)]

    let surgery = MedicalEvent(
        personID: owner.id, date: mcpDay("2016-01-01", .year), category: .surgery, title: "Knee arthroscopy"
    )

    var draft = MedicalEvent(
        personID: child.id, state: .draft, source: .assistant("Claude"), date: mcpDay("2025-02-10"),
        category: .consultation, title: "Paediatric check-up", originalLanguage: "ka", transcript: "Made-up transcript."
    )
    draft.attachments = [DocumentReference(documentID: photo.id)]

    var archive = Archive(people: [owner, child])
    archive.facilities = [clinic]
    archive.doctors = [doctor]
    archive.documents = [pdf, photo, inbox]
    archive.events = [earlier, labRecord, surgery, draft]

    let fileEncoder = JSONEncoder()
    fileEncoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    fileEncoder.dateEncodingStrategy = .iso8601
    try? fileEncoder.encode(archive).write(to: library.appending(path: "Archive.json"))

    return MadeUpLibrary(owner: owner, child: child, labRecord: labRecord, draft: draft, pdf: pdf, photo: photo, inbox: inbox)
}

/// Two A4 pages, the first with a line of real text, so the text layer can be
/// checked.
private func writeMCPTestPDF(to url: URL) {
    var box = CGRect(x: 0, y: 0, width: 595, height: 842)
    guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else { return }
    for page in 1...2 {
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(red: 0.9, green: 0.9, blue: 1, alpha: 1))
        context.fill(CGRect(x: 40, y: 700, width: 200, height: 40))
        let font = CTFontCreateWithName("Helvetica" as CFString, 14, nil)
        let text = NSAttributedString(
            string: "Haemoglobin 14.1 g/dL page \(page)",
            attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]
        )
        context.textPosition = CGPoint(x: 50, y: 650)
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
        context.endPDFPage()
    }
    context.closePDF()
}

private func writeMCPTestImage(to url: URL, width: Int, height: Int) {
    guard let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ) else { return }
    context.setFillColor(CGColor(red: 0.8, green: 0.9, blue: 0.8, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    guard let image = context.makeImage(),
          let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { return }
    CGImageDestinationAddImage(destination, image, nil)
    CGImageDestinationFinalize(destination)
}

/// Every file under the folder with its size, modification time and bytes.
private func mcpFileStamps(in folder: URL) -> [String: String] {
    var stamps: [String: String] = [:]
    let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isDirectoryKey]
    guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { return [:] }
    for case let url as URL in walker {
        guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isDirectory != true else { continue }
        let bytes = (try? Data(contentsOf: url)) ?? Data()
        stamps[url.path(percentEncoded: false)] =
            "\(values.fileSize ?? -1) \(values.contentModificationDate?.timeIntervalSince1970 ?? -1) \(FileArchivePersistence.hash(of: bytes))"
    }
    return stamps
}

// MARK: - Talking to the server

private var nextMCPRequestID = 100

private func mcpRequest(_ server: MCPServer, _ method: String, _ params: JSONValue = .object([:])) -> JSONValue? {
    nextMCPRequestID += 1
    let line = MCPServer.encode(["jsonrpc": "2.0", "id": .number(Double(nextMCPRequestID)), "method": .string(method), "params": params])
    guard let reply = server.handle(line: line) else { return nil }
    return try? JSONDecoder().decode(JSONValue.self, from: Data(reply.utf8))
}

/// The tool's reply: its content, whether it is an error, and its first text
/// parsed as JSON when it is JSON.
private func mcpCall(_ server: MCPServer, _ tool: String, _ arguments: JSONValue = .object([:]))
    -> (content: [JSONValue], isError: Bool, json: JSONValue?) {
    let reply = mcpRequest(server, "tools/call", ["name": .string(tool), "arguments": arguments])
    let content = reply?["result"]?["content"]?.array ?? []
    let text = content.first?["text"]?.string ?? ""
    return (content, reply?["result"]?["isError"]?.bool ?? false,
            try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)))
}

// MARK: - Protocol

private func checkMCPProtocol(_ server: MCPServer) {
    let hello = mcpRequest(server, "initialize", ["protocolVersion": "2025-06-18", "capabilities": [:], "clientInfo": ["name": "checks", "version": "1"]])
    check("initialize answers with the version asked for", hello?["result"]?["protocolVersion"]?.string == "2025-06-18")
    check("an unknown version gets the newest one",
          mcpRequest(server, "initialize", ["protocolVersion": "1999-01-01"])?["result"]?["protocolVersion"]?.string
            == MCPServer.supportedProtocolVersions[0])
    check("the server names itself", hello?["result"]?["serverInfo"]?["name"]?.string == "medical")
    check("it offers tools and resources",
          hello?["result"]?["capabilities"]?["tools"] != nil && hello?["result"]?["capabilities"]?["resources"] != nil)

    let instructions = hello?["result"]?["instructions"]?.string ?? ""
    check("instructions explain date precision", instructions.contains("2019-05"))
    check("instructions explain drafts", instructions.contains("draft"))
    check("instructions say: observations and questions, not diagnoses", instructions.contains("not diagnoses"))
    check("instructions say: no passport or policy numbers", instructions.contains("passport"))

    check("a notification gets no reply",
          server.handle(line: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
    check("ping answers", mcpRequest(server, "ping")?["result"] == .object([:]))
    check("an unknown method is 'method not found'",
          mcpRequest(server, "server/discover")?["error"]?["code"]?.int == -32601)
    check("broken JSON is a parse error",
          server.handle(line: "{not json").map { $0.contains("-32700") } == true)
    check("replies are one line", server.handle(line: #"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#)?.contains("\n") == false)

    let tools = mcpRequest(server, "tools/list")?["result"]?["tools"]?.array ?? []
    let names = Set(tools.compactMap { $0["name"]?.string })
    check("every read tool is listed", names == [
        "list_people", "get_summary", "list_records", "get_record", "search",
        "list_lab_tests", "get_lab_history", "list_unprocessed_documents", "get_document",
        "get_report_texts",
    ])
    check("every tool says it only reads", tools.allSatisfy { $0["annotations"]?["readOnlyHint"] == true })
    check("no tool writes", !names.contains { $0.hasPrefix("create") || $0.hasPrefix("update") || $0.hasPrefix("delete") })
    check("an unknown tool is an error",
          mcpRequest(server, "tools/call", ["name": "delete_everything"])?["error"]?["code"]?.int == -32602)

    let guide = mcpRequest(server, "resources/read", ["uri": .string(ArchiveGuide.uri)])
    check("the guide is a resource too", guide?["result"]?["contents"]?.array?.first?["text"]?.string == ArchiveGuide.text)

    // Rules the stage 6 pilot showed a model needs spelled out (ROADMAP, Итоги спайков).
    for rule in ["[number omitted]", "text layer", "max_size", "list_lab_tests", "Latin letters (г/л → g/L",
                 "without surrounding brackets", "Print dates", "Never for a document that is hard to read",
                 "queued drafts cite", "Measurement / Value / Unit", "the language the person writes to you in",
                 "panel` \"Vital signs\"", "not printed on the form", "clearance for vaccination", "[number hidden]"] {
        check("the guide says: \(rule)", ArchiveGuide.text.contains(rule))
    }
}

// MARK: - Tools

private func checkMCPTools(_ server: MCPServer, _ made: MadeUpLibrary) {
    // People
    let people = mcpCall(server, "list_people").json?["people"]?.array ?? []
    check("both people are listed, owner first",
          people.map { $0["name"]?.string ?? "" } == ["John Appleseed", "Lily Appleseed"] && people.first?["isOwner"] == true)
    check("each with their own records", people.map { $0["records"]?.int ?? -1 } == [3, 1])
    check("no emergency phone numbers anywhere", !mcpCall(server, "get_summary").content.description.contains("555 01"))

    // Summary
    let summary = mcpCall(server, "get_summary").json
    check("the summary is the owner's by default", summary?["person"]?["name"]?.string == "John Appleseed")
    check("with allergies", summary?["allergies"]?.array?.first?["substance"]?.string == "Penicillin")
    check("with a chronic condition dated to the year", summary?["chronicConditions"]?.array?.first?["since"]?.string == "2009")
    check("with diagnoses and their code", summary?["diagnoses"]?.array?.first?["code"]?.string == "E55.9")
    check("with operations", summary?["operationsAndHospitalStays"]?.array?.first?["title"]?.string == "Knee arthroscopy")
    check("a year-only date has no month or day", summary?["operationsAndHospitalStays"]?.array?.first?["date"]?.string == "2016")
    check("with the ongoing medication", summary?["medications"]?.array?.first?["ongoing"] == true)
    let latest = summary?["latestLabResults"]?.array ?? []
    check("one latest value per test", latest.count == 2)
    check("the latest haemoglobin is the newer one",
          latest.first { $0["name"]?.string == "Haemoglobin" }?["value"]?.string == "14.1")
    check("an unprocessed document is counted", summary?["counts"]?["unprocessedDocuments"]?.int == 1)
    let childSummary = mcpCall(server, "get_summary", ["person": "lily"]).json
    check("a person by part of the name", childSummary?["person"]?["name"]?.string == "Lily Appleseed")
    check("her drafts are counted", childSummary?["counts"]?["drafts"]?.int == 1)
    check("an unknown person is an error", mcpCall(server, "get_summary", ["person": "Nobody"]).isError)

    // Records
    let all = mcpCall(server, "list_records").json
    check("all records, both people", all?["total"]?.int == 4)
    check("newest first", all?["records"]?.array?.first?["title"]?.string == "Paediatric check-up")
    check("a month-precision date stays a month",
          all?["records"]?.array?.contains { $0["date"]?.string == "2021-03" } == true)
    check("by category", mcpCall(server, "list_records", ["category": "laboratory"]).json?["total"]?.int == 2)
    check("by dates", mcpCall(server, "list_records", ["from": "2024", "to": "2024-12"]).json?["total"]?.int == 1)
    check("a year range includes a month-precision record",
          mcpCall(server, "list_records", ["from": "2021", "to": "2021"]).json?["total"]?.int == 1)
    check("drafts only", mcpCall(server, "list_records", ["state": "draft"]).json?["records"]?.array?.first?["state"]?.string == "draft")
    check("by person", mcpCall(server, "list_records", ["person": "John Appleseed"]).json?["total"]?.int == 3)
    let paged = mcpCall(server, "list_records", ["limit": 2]).json
    check("paged, with where to go next", paged?["records"]?.array?.count == 2 && paged?["nextOffset"]?.int == 2)
    check("a bad date is an error", mcpCall(server, "list_records", ["from": "May"]).isError)
    check("a bad category is an error", mcpCall(server, "list_records", ["category": "magic"]).isError)

    let record = mcpCall(server, "get_record", ["id": .string(made.labRecord.id.uuidString)]).json
    check("a record in full: lab results", record?["labResults"]?.array?.count == 2)
    check("with the doctor, without the phone",
          record?["doctor"]?["name"]?.string == "Dr. Helen Carter" && record?["doctor"]?["phone"] == nil)
    check("with the clinic", record?["facility"]?["name"]?.string == "Harbor Point Laboratory")
    check("with the cited document and pages",
          record?["documents"]?.array?.first?["documentID"]?.string == made.pdf.id.uuidString
            && record?["documents"]?.array?.first?["pages"]?.string == "1-2")
    let draft = mcpCall(server, "get_record", ["id": .string(made.draft.id.uuidString)]).json
    check("a draft says it is a draft and who wrote it",
          draft?["state"]?.string == "draft" && draft?["source"]?.string == "assistant: Claude")
    check("with the original's language and transcript",
          draft?["originalLanguage"]?.string == "ka" && draft?["transcript"]?.string == "Made-up transcript.")
    check("an unknown record is an error", mcpCall(server, "get_record", ["id": .string(UUID().uuidString)]).isError)

    // Search
    let found = mcpCall(server, "search", ["query": "VITAMIN deficiency"]).json
    check("search finds a record by every word, any case", found?["recordsFound"]?.int == 1)
    check("search by ICD-10 code", mcpCall(server, "search", ["query": "e55.9"]).json?["recordsFound"]?.int == 1)
    check("search by the clinic", mcpCall(server, "search", ["query": "harbor point"]).json?["recordsFound"]?.int == 1)
    check("search by the original name of a test",
          mcpCall(server, "search", ["query": "гемоглобин"]).json?["recordsFound"]?.int == 1)
    check("search finds documents by name", mcpCall(server, "search", ["query": "new scan"]).json?["documentsFound"]?.int == 1)
    check("search within one person", mcpCall(server, "search", ["query": "check-up", "person": "John"]).json?["recordsFound"]?.int == 0)

    // Lab results
    let tests = mcpCall(server, "list_lab_tests").json?["tests"]?.array ?? []
    check("lab tests are listed once each", tests.compactMap { $0["name"]?.string } == ["Haemoglobin", "Vitamin D (25-OH)"])
    check("with how many results", tests.first?["results"]?.int == 2)
    let history = mcpCall(server, "get_lab_history", ["test": "haemoglobin"]).json
    check("history is oldest first",
          history?["results"]?.array?.compactMap { $0["value"]?.string } == ["150", "14.1"])
    check("mixed units are pointed out", history?["warning"] != nil)
    check("each result names its record",
          history?["results"]?.array?.last?["recordID"]?.string == made.labRecord.id.uuidString)
    check("by LOINC code", mcpCall(server, "get_lab_history", ["test": "1989-3"]).json?["match"]?.string == "exact")
    check("by the name on the form", mcpCall(server, "get_lab_history", ["test": "Гемоглобин"]).json?["results"]?.array?.count == 1)
    check("by part of a name", mcpCall(server, "get_lab_history", ["test": "vitamin d"]).json?["match"]?.string == "partial")
    check("an unknown test is an error", mcpCall(server, "get_lab_history", ["test": "Unobtainium"]).isError)

    // Documents
    let inbox = mcpCall(server, "list_unprocessed_documents").json?["documents"]?.array ?? []
    check("only the uncited document is unprocessed",
          inbox.count == 1 && inbox.first?["id"]?.string == made.inbox.id.uuidString)

    let pdf = mcpCall(server, "get_document", ["id": .string(made.pdf.id.uuidString)])
    let images = pdf.content.filter { $0["type"]?.string == "image" }
    check("a PDF opens as page images", images.count == 2 && images.allSatisfy { $0["mimeType"]?.string == "image/jpeg" })
    let firstPage = images.first?["data"]?.string.flatMap { Data(base64Encoded: $0) }
    let size = firstPage.flatMap(mcpImageSize)
    check("pages are drawn upright at a readable size", size.map { $0.height == DocumentPages.defaultMaxPixels && $0.width < $0.height } == true)
    check("with the PDF's text layer", pdf.content.contains { $0["text"]?.string?.contains("Haemoglobin 14.1 g/dL page 1") == true })
    check("with the records that cite it", pdf.json?["citedBy"]?.array?.first?["recordID"]?.string == made.labRecord.id.uuidString)
    check("only the pages asked for",
          mcpCall(server, "get_document", ["id": .string(made.pdf.id.uuidString), "pages": "2"]).content
            .filter { $0["type"]?.string == "image" }.count == 1)
    check("a page past the end is an error",
          mcpCall(server, "get_document", ["id": .string(made.pdf.id.uuidString), "pages": "9"]).isError)
    let detailsOnly = mcpCall(server, "get_document", ["id": .string(made.pdf.id.uuidString), "include_images": false])
    check("details without pictures when asked", detailsOnly.content.count == 1 && detailsOnly.json?["pageCount"]?.int == 2)

    let photo = mcpCall(server, "get_document", ["id": .string(made.photo.id.uuidString), "max_size": 1000])
    let photoSize = photo.content.first { $0["type"]?.string == "image" }?["data"]?.string
        .flatMap { Data(base64Encoded: $0) }.flatMap(mcpImageSize)
    check("a photo is scaled to the size asked for", photoSize.map { $0.width == 1000 && $0.height < 1000 } == true)
    check("an unknown document is an error", mcpCall(server, "get_document", ["id": .string(UUID().uuidString)]).isError)
}

private func mcpImageSize(_ data: Data) -> (width: Int, height: Int)? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { return nil }
    return (image.width, image.height)
}

// MARK: - A format 2 library is read in memory

private func checkMCPFormatTwo(in folder: URL) {
    let library = folder.appending(path: "Format2", directoryHint: .isDirectory)
    try? FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
    // Run from Tests/, as `run.sh` does.
    let fixture = URL(fileURLWithPath: "Fixtures/demo-archive-format-2.json")
    try? FileManager.default.copyItem(at: fixture, to: library.appending(path: "Archive.json"))
    let before = mcpFileStamps(in: library)

    let server = MCPServer(tools: ReadTools(reader: ArchiveReader(root: library)))
    let summary = mcpCall(server, "get_summary").json
    check("a format 2 library is read", summary?["person"]?["name"]?.string == "John Appleseed")
    check("its lab tables read as lab results", (summary?["latestLabResults"]?.array?.count ?? 0) > 0)
    check("format 2 is not converted on disk: no snapshot, no copy", mcpFileStamps(in: library) == before)
}

// MARK: - No library

private func checkMCPMissingLibrary(in folder: URL) {
    let nowhere = folder.appending(path: "Nowhere", directoryHint: .isDirectory)
    let server = MCPServer(tools: ReadTools(reader: ArchiveReader(root: nowhere)))
    let reply = mcpCall(server, "list_people")
    check("a missing library is a tool error", reply.isError)
    check("which says how to fix it", reply.content.first?["text"]?.string?.contains("MEDICAL_LIBRARY") == true)
    check("and nothing is created", !FileManager.default.fileExists(atPath: nowhere.path(percentEncoded: false)))
}

private func checkMCPLibraryLocation() {
    check("MEDICAL_LIBRARY names the library",
          ArchiveReader.libraryLocation(environment: "/tmp/somewhere").path(percentEncoded: false).hasPrefix("/tmp/somewhere"))
    check("an empty MEDICAL_LIBRARY is ignored",
          !ArchiveReader.libraryLocation(environment: "  ").path(percentEncoded: false).contains("somewhere"))
}

// MARK: - The real executable

private func checkMCPProcess(library: URL) async {
    guard let path = ProcessInfo.processInfo.environment["MEDICAL_MCP_BINARY"], !path.isEmpty else {
        print("  ----  medical-mcp not built for this run; process checks skipped")
        return
    }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    var environment = ProcessInfo.processInfo.environment
    environment["MEDICAL_LIBRARY"] = library.path(percentEncoded: false)
    process.environment = environment
    let input = Pipe(), output = Pipe(), errors = Pipe()
    process.standardInput = input
    process.standardOutput = output
    process.standardError = errors

    do { try process.run() } catch {
        check("medical-mcp starts", false)
        return
    }
    let lines = [
        #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"checks","version":"1"}}}"#,
        #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
        #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#,
        #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"list_unprocessed_documents","arguments":{}}}"#,
    ]
    input.fileHandleForWriting.write(Data((lines.joined(separator: "\n") + "\n").utf8))
    try? input.fileHandleForWriting.close()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    let diagnostics = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()

    let replies = String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    let parsed = replies.compactMap { try? JSONDecoder().decode(JSONValue.self, from: Data($0.utf8)) }
    check("medical-mcp answers every request and nothing else", replies.count == 3 && parsed.count == 3)
    check("in order", parsed.compactMap { $0["id"]?.int } == [1, 2, 3])
    check("over the library it was pointed at", diagnostics.contains(library.lastPathComponent))
    check("and exits when its input closes", process.terminationStatus == 0)
}
