import Foundation

/// Connecting an assistant (SPEC F12, DECISIONS п. 21): the launcher, the
/// bundle for Claude, the section for ChatGPT and who is connected. A home and
/// an application of the checks' own; no real settings are touched.
func checkConnections() async {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appending(path: "medical-connect-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? fileManager.removeItem(at: root) }
    func text(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }
    func exists(_ url: URL) -> Bool { fileManager.fileExists(atPath: url.path(percentEncoded: false)) }
    func make(_ url: URL, _ content: String, executable: Bool = false) {
        try? fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(content.utf8).write(to: url)
        if executable { try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path(percentEncoded: false)) }
    }
    func run(_ executable: String, _ arguments: [String]) -> (status: Int32, output: String, errors: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let output = Pipe(), errors = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = errors
        do { try process.run() } catch { return (-1, "", "\(error)") }
        let out = output.fileHandleForReading.readDataToEndOfFile()
        let err = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: out, as: UTF8.self), String(decoding: err, as: UTF8.self))
    }

    section("Connecting: the launcher")

    // A name with a space and an apostrophe: every path here gets quoted.
    let home = root.appending(path: "Mary's home", directoryHint: .isDirectory)
    let app = home.appending(path: "Applications/Medical.app", directoryHint: .isDirectory)
    let echo = "#!/bin/sh\necho \"server=$0 library=$MEDICAL_LIBRARY\"\n"
    make(app.appending(path: "Contents/MacOS/medical-mcp"), echo, executable: true)
    var connection = AssistantConnection(
        name: "medical", displayName: "Medical",
        server: app.appending(path: "Contents/MacOS/medical-mcp"),
        launcher: home.appending(path: "Library/Application Support/Medical/medical-mcp"),
        library: nil, home: home, codexHome: home.appending(path: ".codex")
    )
    check("opening Medical makes no launcher by itself", !connection.refreshLauncher() && !exists(connection.launcher))
    check("connecting makes it", (try? connection.installLauncher()) != nil && exists(connection.launcher))
    var answer = run(connection.launcherPath, [])
    check("it starts the server inside the application", answer.status == 0 && answer.output.contains("Mary's home/Applications/Medical.app"))
    check("and names no library: the server follows the setting", answer.output.contains("library=\n"))
    check("nothing to refresh while nothing moved", !connection.refreshLauncher())

    let moved = home.appending(path: "Desktop/My Medical.app", directoryHint: .isDirectory)
    try? fileManager.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? fileManager.moveItem(at: app, to: moved)
    answer = run(connection.launcherPath, [])
    check("moved and not opened since: it says what to do", answer.status == 1 && answer.errors.contains("Open Medical once"))
    connection.server = moved.appending(path: "Contents/MacOS/medical-mcp")
    check("opening the moved application repairs it", connection.refreshLauncher())
    answer = run(connection.launcherPath, [])
    check("at the same path the assistants know", answer.status == 0 && answer.output.contains("Desktop/My Medical.app"))

    let working = text(connection.launcher)
    var temporary = connection
    temporary.server = URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/ABC/d/Medical.app/Contents/MacOS/medical-mcp")
    check("a quarantined download cannot connect", (try? temporary.installLauncher()) == nil)
    temporary.server = URL(fileURLWithPath: "/Volumes/Medical/Medical.app/Contents/MacOS/medical-mcp")
    check("nor one opened from its disk image", (try? temporary.installLauncher()) == nil && !temporary.refreshLauncher())
    temporary.server = root.appending(path: "nothing/medical-mcp")
    check("nor one without a server", (try? temporary.installLauncher()) == nil)
    check("and the working launcher is left alone", text(connection.launcher) == working)

    var copy = connection
    copy.name = "medical-copy"
    copy.library = root.appending(path: "a copy", directoryHint: .isDirectory)
    copy.launcher = root.appending(path: "a copy/Assistant/medical-mcp")
    check("a copy's launcher names the copy",
          (try? copy.installLauncher()) != nil && run(copy.launcherPath, []).output.contains("library=" + copy.library!.path(percentEncoded: false)))

    let kept = getenv(ArchiveLocation.overrideVariable).map { String(cString: $0) }
    setenv(ArchiveLocation.overrideVariable, copy.library!.path(percentEncoded: false), 1)
    let onCopy = AssistantConnection.current(home: home, environment: [:])
    check("a run on a copy has its own name and launcher, inside the copy",
          onCopy.name == "medical-copy" && onCopy.launcher.path.hasSuffix("a copy/Assistant/medical-mcp") && onCopy.library != nil)
    unsetenv(ArchiveLocation.overrideVariable)
    let ordinary = AssistantConnection.current(home: home, environment: ["CODEX_HOME": "/tmp/codex"])
    check("an ordinary run does not", ordinary.name == "medical" && ordinary.library == nil && ordinary.launcher.deletingLastPathComponent().lastPathComponent == "Medical")
    check("CODEX_HOME is respected", ordinary.codexHome.path == "/tmp/codex")
    if let kept { setenv(ArchiveLocation.overrideVariable, kept, 1) }

    section("Connecting: Claude")

    check("nobody is connected at first", connection.states() == .init())
    let made = try? connection.makeClaudeBundle(in: root.appending(path: "out"), version: "2.0.0", icon: Data("png".utf8))
    check("a bundle is made", made?.lastPathComponent == "Medical.mcpb")
    let installed = home.appending(path: "Library/Application Support/Claude/Claude Extensions/local.mcpb.ta2.medical", directoryHint: .isDirectory)
    if let made { try? Zip.expand(archive: made, into: installed) }
    let manifest = (try? JSONSerialization.jsonObject(with: Data(contentsOf: installed.appending(path: "manifest.json")))) as? [String: Any]
    check("with its manifest at the top", manifest?["name"] as? String == "medical" && manifest?["version"] as? String == "2.0.0")
    let server = manifest?["server"] as? [String: Any]
    let config = server?["mcp_config"] as? [String: Any]
    check("an icon only when there is one", manifest?["icon"] as? String == "icon.png" && exists(installed.appending(path: "icon.png")))
    let arguments = (config?["args"] as? [String] ?? []).map {
        $0.replacingOccurrences(of: "${__dirname}", with: String(installed.path(percentEncoded: false).dropLast()))
    }
    answer = run(config?["command"] as? String ?? "", arguments)
    check("the command in it reaches the server", answer.output.contains("Desktop/My Medical.app"))
    check("installed, Claude counts as connected", connection.states().claudeDesktop == .connected)
    check("but not to the copy", copy.states().claudeDesktop == .notConnected)
    var other = connection
    other.launcher = root.appending(path: "other/medical-mcp")
    check("the same name with another launcher is said", other.states().claudeDesktop == .elsewhere)
    try? fileManager.removeItem(at: installed)
    make(home.appending(path: "Library/Application Support/Claude/claude_desktop_config.json"), connection.json)
    check("an entry pasted into Claude's settings counts too", connection.states().claudeDesktop == .connected)

    section("Connecting: ChatGPT and Claude Code")

    let toml = connection.chatGPTConfig
    check("without a settings file one is made, with no copy", (try? connection.connectChatGPT()) == .some(nil) && text(toml) == connection.chatGPTSection)
    check("and ChatGPT counts as connected", connection.states().chatGPT == .connected)

    let before = "model = \"x\"\n\n[mcp_servers.other]\ncommand = \"/bin/other\"\n[mcp_servers.other.env]\nKEY = \"1\""
    make(toml, before)
    try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: toml.path(percentEncoded: false))
    check("other servers are not ours", connection.states().chatGPT == .notConnected)
    let backup = (try? connection.connectChatGPT()) ?? nil
    check("the file is copied first", backup.map(text) == before)
    check("what was there stays, byte for byte", text(toml) == before + "\n\n" + connection.chatGPTSection)
    check("and who may read it", ((try? fileManager.attributesOfItem(atPath: toml.path(percentEncoded: false)))?[.posixPermissions] as? Int) == 0o600)
    let once = text(toml)
    check("connecting twice adds nothing", (try? connection.connectChatGPT()) == .some(nil) && text(toml) == once)
    check("connecting twice in a second keeps both copies of the file", (try? copy.connectChatGPT(now: .distantPast)) != nil
          && { make(toml, before); return (try? copy.connectChatGPT(now: .distantPast)) }() != nil
          && ((try? fileManager.contentsOfDirectory(atPath: connection.codexHome.path(percentEncoded: false))) ?? []).filter { $0.contains("before-medical-0001") }.count == 2)
    make(toml, once)
    check("a copy connects beside it", (try? copy.connectChatGPT()) != nil && connection.states().chatGPT == .connected && copy.states().chatGPT == .connected)

    for (label, content) in [
        ("a server of the same name that starts something else", "[mcp_servers.\"medical\"] # mine\ncommand = \"/bin/else\"\n"),
        ("servers written as one value", "mcp_servers = { a = { command = \"b\" } }\n"),
    ] {
        make(toml, content)
        check("\(label): refused, file untouched", (try? connection.connectChatGPT()) == nil && text(toml) == content)
    }

    check("the command for Claude Code quotes the path",
          run("/bin/sh", ["-c", "claude() { for a in \"$@\"; do last=$a; done; echo \"$last\"; }; " + connection.claudeCodeCommand]).output == connection.launcherPath + "\n")
    make(home.appending(path: ".claude.json"), connection.json)
    check("Claude Code counts as connected", connection.states().claudeCode == .connected)

    section("Connecting: the journal on screen")

    let library = root.appending(path: "library", directoryHint: .isDirectory)
    let persistence = FileArchivePersistence(root: library)
    var archive = Archive(people: [Person(fullName: "John Appleseed")])
    let checked = MedicalEvent(personID: archive.people[0].id, date: DateValue(isoText: "2020")!, category: .other, title: "Checked")
    archive.events = [checked]
    try? await persistence.save(archive)
    let old = AssistantQueue.JournalEntry(at: .now, changeID: UUID(), kind: "createDraft", source: "Claude Desktop", outcome: .applied, message: "Earlier")
    try? AssistantQueue.appendToJournal([old], in: library)
    let source = RecordSource(kind: .assistant, name: "Claude Desktop")
    _ = try? AssistantQueue.enqueue(AssistantChange(source: source, kind: .createDraft, recordID: UUID(),
        fields: DraftFields(date: DateValue(isoText: "2021-02")!, title: "Blood test")), in: library)

    setenv(ArchiveLocation.overrideVariable, library.path(percentEncoded: false), 1)
    let opened = ArchiveStore(persistence: persistence)
    await opened.load()
    check("it has the old lines and what waited", opened.assistantJournal.map(\.message).first == "Earlier" && opened.assistantJournal.count == 2)
    _ = try? AssistantQueue.enqueue(AssistantChange(source: source, kind: .updateDraft, recordID: checked.id,
        fields: DraftFields(title: "Changed")), in: library)
    await opened.applyAssistantChanges()
    let last = opened.assistantJournal.last
    check("a refusal is there with its reason and who asked",
          last?.outcome == .refused && last?.source == "Claude Desktop" && last?.message.isEmpty == false && last?.recordID == checked.id)
    await opened.close()
    if let kept { setenv(ArchiveLocation.overrideVariable, kept, 1) } else { unsetenv(ArchiveLocation.overrideVariable) }
    check("every kind of change has a name on screen",
          AssistantChange.Kind.allCases.allSatisfy { AssistantChange.journalTitle(forKind: $0.rawValue) != "Unreadable Change" }
          && AssistantChange.journalTitle(forKind: "unknown") == "Unreadable Change")
}
