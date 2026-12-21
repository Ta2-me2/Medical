import Foundation

/// Connecting an AI assistant on this Mac to the archive (SPEC F12,
/// DECISIONS п. 21).
///
/// Assistants keep the path of the program they start. The server lives inside
/// `Medical.app`, which people move, so what they are given is a small script
/// with a place of its own — the **launcher** — that starts the server wherever
/// the application was last opened. Medical rewrites it at launch; no
/// assistant's settings have to change.
///
/// Nothing here runs until the person presses a button, except that rewrite,
/// and it only happens when the launcher is already there.
nonisolated struct AssistantConnection: Sendable {

    /// What the assistants call it. A run on a copy (`MEDICAL_LIBRARY`) has a
    /// name and a launcher of its own, so trying things out never replaces the
    /// connection to the real library.
    var name: String
    var displayName: String
    /// `medical-mcp` inside the application that is running.
    var server: URL
    var launcher: URL
    /// The library the launcher names; `nil` to follow the application's setting.
    var library: URL?
    /// Where the assistants keep their settings.
    var home: URL
    var codexHome: URL

    static let launcherName = "medical-mcp"

    static func current(
        bundle: URL = Bundle.main.bundleURL,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> AssistantConnection {
        let copy = ArchiveLocation.override
        let folder = copy.map(AssistantQueue.folder(in:)) ?? ArchiveLocation.container
        return AssistantConnection(
            name: copy == nil ? "medical" : "medical-copy",
            displayName: copy == nil ? "Medical" : "Medical (Copy)",
            server: bundle.appending(path: "Contents/MacOS/medical-mcp"),
            launcher: folder.appending(path: launcherName),
            library: copy,
            home: home,
            // The variable ChatGPT's own tools read.
            codexHome: environment["CODEX_HOME"].flatMap(\.nilIfEmpty).map { URL(fileURLWithPath: $0, isDirectory: true) }
                ?? home.appending(path: ".codex", directoryHint: .isDirectory)
        )
    }

    struct Problem: LocalizedError, Equatable {
        var message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    // MARK: - The launcher

    var launcherPath: String { launcher.path(percentEncoded: false) }
    private var serverPath: String { server.path(percentEncoded: false) }

    var launcherScript: String {
        var lines = [
            "#!/bin/sh",
            "# Starts Medical's server for an AI assistant on this Mac.",
            "# Written by Medical, which puts the right path here each time it opens.",
            "server=\(Self.shellQuoted(serverPath))",
        ]
        if let library {
            lines.append("MEDICAL_LIBRARY=\(Self.shellQuoted(library.path(percentEncoded: false)))")
            lines.append("export MEDICAL_LIBRARY")
        }
        lines += [
            "if [ ! -x \"$server\" ]; then",
            "  echo \"Medical is not where it was. Open Medical once, then restart this assistant.\" >&2",
            "  exit 1",
            "fi",
            "exec \"$server\" \"$@\"",
        ]
        return lines.joined(separator: "\n") + "\n"
    }

    /// A place the application will not be at tomorrow: a mounted disk image,
    /// or the random folder macOS runs a quarantined download from.
    var isTemporaryPlace: Bool {
        serverPath.contains("/AppTranslocation/") || serverPath.hasPrefix("/Volumes/")
    }

    func installLauncher() throws {
        guard !isTemporaryPlace else {
            throw Problem(String(localized: "Medical is running from a disk image or a temporary place. Move it to Applications, open it from there and connect again."))
        }
        guard FileManager.default.isExecutableFile(atPath: serverPath) else {
            throw Problem(String(localized: "This copy of Medical has no server inside it. Download or build Medical again."))
        }
        try writeLauncher()
    }

    /// At launch: the application may have moved since the launcher was made.
    /// Only an existing launcher is touched, and only when it would change.
    @discardableResult
    func refreshLauncher() -> Bool {
        guard let existing = try? String(contentsOf: launcher, encoding: .utf8), existing != launcherScript,
              !isTemporaryPlace, FileManager.default.isExecutableFile(atPath: serverPath)
        else { return false }
        return (try? writeLauncher()) != nil
    }

    private func writeLauncher() throws {
        try FileManager.default.createDirectory(at: launcher.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(launcherScript.utf8).write(to: launcher, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: launcherPath)
    }

    // MARK: - Claude Desktop: an MCP bundle

    /// Writes `Medical.mcpb`, which Claude opens and offers to install. The
    /// bundle carries no server, only a script that starts the launcher: a
    /// server packed inside would stay old when Medical is updated.
    func makeClaudeBundle(in folder: URL, version: String, icon: Data? = nil) throws -> URL {
        let fileManager = FileManager.default
        let contents = folder.appending(path: "bundle", directoryHint: .isDirectory)
        try? fileManager.removeItem(at: contents)
        try fileManager.createDirectory(at: contents.appending(path: "server"), withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(manifest(version: version, hasIcon: icon != nil))
            .write(to: contents.appending(path: "manifest.json"))
        try Data(bundledScript.utf8).write(to: contents.appending(path: "server/medical-mcp"))
        try icon?.write(to: contents.appending(path: "icon.png"))

        let bundle = folder.appending(path: "\(displayName).mcpb")
        try Zip.compress(contentsOf: contents, to: bundle)
        try? fileManager.removeItem(at: contents)
        return bundle
    }

    private var bundledScript: String {
        """
        #!/bin/sh
        launcher=\(Self.shellQuoted(launcherPath))
        if [ ! -x "$launcher" ]; then
          echo "Medical's launcher is missing. In Medical, open AI Assistants and connect again." >&2
          exit 1
        fi
        exec "$launcher" "$@"

        """
    }

    private struct Manifest: Codable {
        struct Author: Codable { var name: String; var url: String }
        struct Server: Codable {
            struct Config: Codable { var command: String; var args: [String] }
            var type: String
            var entry_point: String
            var mcp_config: Config
        }
        struct Compatibility: Codable { var platforms: [String] }
        var manifest_version = "0.3"
        var name: String
        var display_name: String
        var version: String
        var description: String
        var long_description: String
        var author: Author
        var homepage: String
        var icon: String?
        var server: Server
        var tools_generated = true
        var license = "MIT"
        var compatibility = Compatibility(platforms: ["darwin"])
    }

    private func manifest(version: String, hasIcon: Bool) -> Manifest {
        Manifest(
            name: name,
            display_name: displayName,
            version: version,
            description: "Read your medical archive and write drafts for you to check.",
            long_description: "Connects Claude to the Medical application on this Mac. Claude can read the archive and write drafts. It cannot delete anything or change a record you have checked.",
            author: .init(name: "Ta2", url: "https://github.com/Ta2-me2"),
            homepage: "https://github.com/Ta2-me2/Medical",
            icon: hasIcon ? "icon.png" : nil,
            // Through `sh`, so it does not matter whether unpacking keeps the
            // script's permission to run.
            server: .init(type: "binary", entry_point: "server/medical-mcp",
                          mcp_config: .init(command: "/bin/sh", args: ["${__dirname}/server/medical-mcp"]))
        )
    }

    // MARK: - ChatGPT: a section of its settings file

    var chatGPTConfig: URL { codexHome.appending(path: "config.toml") }

    var chatGPTSection: String {
        "# Added by Medical\n[mcp_servers.\(name)]\ncommand = \(Self.tomlQuoted(launcherPath))\n"
    }

    /// Adds the section at the end of the file and returns the copy made of
    /// the file before that (`nil` when there was no file). Only appends:
    /// nothing already in the file is rewritten.
    @discardableResult
    func connectChatGPT(now: Date = .now) throws -> URL? {
        let fileManager = FileManager.default
        // A settings file kept elsewhere through a link stays a link.
        let config = chatGPTConfig.resolvingSymlinksInPath()
        let path = config.path(percentEncoded: false)

        guard fileManager.fileExists(atPath: path) else {
            try installLauncher()
            try fileManager.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(chatGPTSection.utf8).write(to: config, options: .withoutOverwriting)
            return nil
        }

        guard let text = try? String(contentsOf: config, encoding: .utf8) else {
            throw Problem(String(localized: "ChatGPT's settings file could not be read, so it was left alone."))
        }
        switch chatGPTState(of: text) {
        case .connected: return nil
        case .elsewhere:
            throw Problem(String(localized: "ChatGPT already has a server named “\(name)” that starts something else. Remove it in ChatGPT › Settings › MCP servers, then connect again."))
        case .notConnected: break
        }
        // `mcp_servers = { … }` cannot be added to from outside the braces.
        guard text.firstMatch(of: /(?m)^\s*mcp_servers\s*[.=]/) == nil else {
            throw Problem(String(localized: "ChatGPT's settings file is written in a way Medical does not change. Add the server in ChatGPT › Settings › MCP servers."))
        }

        try installLauncher()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = "config.before-medical-\(formatter.string(from: now))"
        var backup = config.deletingLastPathComponent().appending(path: "\(stamp).toml")
        var number = 2
        while fileManager.fileExists(atPath: backup.path(percentEncoded: false)) {
            backup = config.deletingLastPathComponent().appending(path: "\(stamp)-\(number).toml")
            number += 1
        }
        try fileManager.copyItem(at: config, to: backup)

        let handle = try FileHandle(forWritingTo: config)
        defer { try? handle.close() }
        try handle.seekToEnd()
        let gap = text.isEmpty ? "" : text.hasSuffix("\n") ? "\n" : "\n\n"
        try handle.write(contentsOf: Data((gap + chatGPTSection).utf8))
        return backup
    }

    // MARK: - Others: text to copy

    var claudeCodeCommand: String {
        "claude mcp add --scope user \(name) -- \(Self.shellQuoted(launcherPath))"
    }

    /// The form most other clients read.
    var json: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = (try? encoder.encode(["mcpServers": [name: ["command": launcherPath]]])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Who is connected

    enum State: Equatable, Sendable {
        case notConnected
        case connected
        /// The same name starts something else: another copy of the library.
        case elsewhere
    }

    struct States: Equatable, Sendable {
        var claudeDesktop = State.notConnected
        var chatGPT = State.notConnected
        var claudeCode = State.notConnected
    }

    /// Looks in the assistants' own settings; changes nothing there.
    func states() -> States {
        States(
            claudeDesktop: claudeDesktopState(),
            chatGPT: (try? String(contentsOf: chatGPTConfig, encoding: .utf8)).map(chatGPTState(of:)) ?? .notConnected,
            claudeCode: jsonState(of: home.appending(path: ".claude.json"))
        )
    }

    private func claudeDesktopState() -> State {
        let claude = home.appending(path: "Library/Application Support/Claude", directoryHint: .isDirectory)
        let extensions = claude.appending(path: "Claude Extensions", directoryHint: .isDirectory)
        let folders = (try? FileManager.default.contentsOfDirectory(at: extensions, includingPropertiesForKeys: nil)) ?? []
        for folder in folders {
            guard let data = try? Data(contentsOf: folder.appending(path: "manifest.json")),
                  let manifest = try? JSONDecoder().decode(Manifest.self, from: data), manifest.name == name
            else { continue }
            let script = try? String(contentsOf: folder.appending(path: "server/medical-mcp"), encoding: .utf8)
            return script == bundledScript ? .connected : .elsewhere
        }
        return jsonState(of: claude.appending(path: "claude_desktop_config.json"))
    }

    private func jsonState(of file: URL) -> State {
        guard let data = try? Data(contentsOf: file),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let servers = root["mcpServers"] as? [String: Any]
        else { return .notConnected }
        let commands = servers.mapValues { ($0 as? [String: Any])?["command"] as? String }
        if commands.values.contains(launcherPath) { return .connected }
        return commands[name] == nil ? .notConnected : .elsewhere
    }

    func chatGPTState(of text: String) -> State {
        var isOurs = false
        var found = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = line.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                let header = line.prefix { $0 != "#" }.filter { !" \t\"'".contains($0) }
                isOurs = header == "[mcp_servers.\(name)]"
                if isOurs { found = true }
            } else if isOurs, let match = line.wholeMatch(of: /command\s*=\s*(.+?)\s*/) {
                let value = match.1
                return value == Self.tomlQuoted(launcherPath) || value == "'\(launcherPath)'" ? .connected : .elsewhere
            }
        }
        return found ? .elsewhere : .notConnected
    }

    // MARK: - Quoting

    static func shellQuoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func tomlQuoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
