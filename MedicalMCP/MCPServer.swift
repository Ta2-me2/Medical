import Foundation

/// The Model Context Protocol, as much of it as a read-only archive needs.
///
/// One JSON-RPC message per line on standard input, one reply per line on
/// standard output (the stdio transport). The server answers `initialize`,
/// `ping`, `tools/list`, `tools/call`, `resources/list` and `resources/read`;
/// everything else is "method not found", which is also how a client trying a
/// newer handshake first learns to fall back to `initialize`.
///
/// Written here rather than taken from the official Swift SDK: see DECISIONS
/// п. 11. Nothing in it touches the network. The read tools only read the
/// library; the write tools (`WriteTools`, DECISIONS п. 12) only put changes
/// in its queue for Medical to apply.
final class MCPServer {

    /// Revisions of the protocol this server speaks, newest first. The
    /// messages it uses did not change between them.
    static let supportedProtocolVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    static let name = "medical"

    let tools: ReadTools
    let writeTools: WriteTools?

    /// Without `writeTools` the server only reads.
    init(tools: ReadTools, writeTools: WriteTools? = nil) {
        self.tools = tools
        self.writeTools = writeTools
    }

    private var definitions: [ReadTools.Definition] {
        ReadTools.definitions + (writeTools == nil ? [] : WriteTools.definitions)
    }

    // MARK: - Transport

    /// Reads requests until standard input closes.
    func run() {
        while let line = readLine(strippingNewline: true) {
            if let reply = handle(line: line) {
                FileHandle.standardOutput.write(Data((reply + "\n").utf8))
            }
        }
    }

    /// One line in, at most one line out. Notifications get no reply.
    func handle(line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        guard let message = try? JSONDecoder().decode(JSONValue.self, from: Data(trimmed.utf8)) else {
            return Self.encode(Self.error(id: .null, code: -32700, message: "Parse error"))
        }

        // Batches were allowed by one revision of the protocol. Answer them in
        // kind rather than reject a client that sends one.
        if case .array(let batch) = message {
            let replies = batch.compactMap(handle(message:))
            return replies.isEmpty ? nil : Self.encode(.array(replies))
        }
        return handle(message: message).map(Self.encode)
    }

    private func handle(message: JSONValue) -> JSONValue? {
        guard let method = message["method"]?.string else {
            // A reply to something this server never asks, or not a request
            // at all. Requests without a method get an error; the rest nothing.
            if let id = message["id"], message["result"] == nil, message["error"] == nil {
                return Self.error(id: id, code: -32600, message: "Invalid request")
            }
            return nil
        }
        let params = message["params"] ?? .object([:])

        guard let id = message["id"] else {
            // Notifications — `notifications/initialized`, cancellations —
            // need no answer, and a read-only server has nothing to undo.
            return nil
        }

        do {
            let result = try respond(to: method, params: params)
            return ["jsonrpc": "2.0", "id": id, "result": result]
        } catch let failure as RPCFailure {
            return Self.error(id: id, code: failure.code, message: failure.message)
        } catch {
            return Self.error(id: id, code: -32603, message: error.localizedDescription)
        }
    }

    // MARK: - Methods

    private func respond(to method: String, params: JSONValue) throws -> JSONValue {
        switch method {
        case "initialize":
            // Who is asking: kept as the source of every change it makes.
            writeTools?.clientName = params["clientInfo"]?["name"]?.string
            writeTools?.clientTitle = params["clientInfo"]?["title"]?.string
            let requested = params["protocolVersion"]?.string ?? ""
            let version = Self.supportedProtocolVersions.contains(requested)
                ? requested
                : Self.supportedProtocolVersions[0]
            return [
                "protocolVersion": .string(version),
                "capabilities": [
                    "tools": ["listChanged": false],
                    "resources": ["listChanged": false, "subscribe": false],
                ],
                "serverInfo": [
                    "name": .string(Self.name),
                    "title": "Medical",
                    "version": .string(Self.version),
                ],
                "instructions": .string(ArchiveGuide.text),
            ]

        case "ping":
            return .object([:])

        case "tools/list":
            return ["tools": .array(definitions.map(\.json))]

        case "tools/call":
            guard let name = params["name"]?.string else {
                throw RPCFailure(code: -32602, message: "A tool name is required.")
            }
            guard definitions.contains(where: { $0.name == name }) else {
                throw RPCFailure(code: -32602, message: "Unknown tool: \(name)")
            }
            let arguments = params["arguments"]?.object ?? [:]
            if let writeTools, WriteTools.definitions.contains(where: { $0.name == name }) {
                return writeTools.call(name, arguments: arguments).json
            }
            return tools.call(name, arguments: arguments).json

        case "resources/list":
            return ["resources": [ArchiveGuide.resource, ArchiveGuide.archiveResource]]

        case "resources/templates/list":
            return ["resourceTemplates": []]

        case "resources/read":
            let text: String
            switch params["uri"]?.string {
            case ArchiveGuide.uri:
                text = ArchiveGuide.text
            case ArchiveGuide.archiveURI:
                do {
                    text = ArchiveDigest(archive: try tools.reader.archiveWithQueue().archive).text
                } catch let error as ArchiveReader.ReadError {
                    throw RPCFailure(code: -32603, message: error.description)
                }
            default:
                throw RPCFailure(code: -32002, message: "Resource not found")
            }
            return ["contents": [[
                "uri": params["uri"] ?? .null,
                "mimeType": "text/markdown",
                "text": .string(text),
            ]]]

        default:
            throw RPCFailure(code: -32601, message: "Method not found: \(method)")
        }
    }

    // MARK: - Helpers

    struct RPCFailure: Error {
        var code: Int
        var message: String
    }

    private static func error(id: JSONValue, code: Int, message: String) -> JSONValue {
        ["jsonrpc": "2.0", "id": id, "error": ["code": .number(Double(code)), "message": .string(message)]]
    }

    /// One line: the stdio transport forbids newlines inside a message.
    static func encode(_ value: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        guard let data = try? encoder.encode(value) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// The application's version when the server runs from inside its bundle.
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }
}
