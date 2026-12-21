import AppKit
import SwiftUI

/// AI assistants (SPEC F12): connecting one the person already pays for, what
/// it may and may not do, and everything it has done.
struct AssistantsView: View {
    @Environment(ArchiveStore.self) private var store
    @Environment(Router.self) private var router

    private let connection = AssistantConnection.current()

    @State private var states = AssistantConnection.States()
    @State private var isAskingAboutChatGPT = false
    @State private var isShowingOthers = false
    @State private var isShowingAll = false
    @State private var note: Note?
    @State private var copied: String?

    private struct Note: Identifiable {
        var title: String
        var message: String
        var id: String { title + message }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.sectionSpacing) {
                PageHeader(
                    title: "AI Assistants",
                    subtitle: "Let the assistant you already use read your documents and fill in records for you to check."
                )
                connect
                examples
                rules
                activity
            }
            .frame(maxWidth: Metrics.readableWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
            .pageInsets()
        }
        .background(Palette.page)
        .navigationTitle("AI Assistants")
        .task { await look() }
        // Back from Claude's or ChatGPT's window, where the rest is done.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await look() }
        }
        .alert("Connect ChatGPT?", isPresented: $isAskingAboutChatGPT) {
            Button("Connect") { connectChatGPT() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Medical adds itself to the end of ChatGPT's settings file, \(shortPath(connection.chatGPTConfig)). A copy of the file as it is now is kept beside it.")
        }
        .alert(note?.title ?? "", isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil } })) {
            Button("OK") {}
        } message: {
            Text(note?.message ?? "")
        }
    }

    // MARK: - Connect

    private var connect: some View {
        VStack(alignment: .leading, spacing: Metrics.headerSpacing) {
            SectionHeader("Connect")
            GroupedRows {
                GroupedRow {
                    client(
                        "Claude", state: states.claudeDesktop, entry: connection.displayName,
                        elsewhere: "Claude has a “\(connection.name)” that starts something else. Connect to use this library, then remove the older one in Claude's settings if both are listed.",
                        detail: claudeApp == nil
                            ? "The Claude app is not on this Mac. Install it from claude.com/download."
                            : "Claude asks whether to install Medical. Choose Install, then start a new chat."
                    ) {
                        Button("Connect…", action: connectClaude).disabled(claudeApp == nil)
                    }
                }
                GroupedRow {
                    client(
                        "ChatGPT", state: states.chatGPT, entry: connection.name,
                        detail: chatGPTApp == nil
                            ? "The ChatGPT app is not on this Mac. Install it from chatgpt.com/download."
                            : "Works in the ChatGPT app for tasks that run on this Mac, not in chatgpt.com or on a phone. Restart ChatGPT after connecting."
                    ) {
                        Button("Connect…") { isAskingAboutChatGPT = true }.disabled(chatGPTApp == nil)
                    }
                }
                GroupedRow {
                    client("Claude Code", state: states.claudeCode, entry: connection.name, detail: "Copy the command and run it once in Terminal.") {
                        copyButton("Copy Command", connection.claudeCodeCommand)
                    }
                }
                GroupedRow(showsDivider: false) {
                    DisclosureGroup("Other Apps", isExpanded: $isShowingOthers) { others }
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("Using an assistant in a browser or on a phone?")
                    .foregroundStyle(Palette.secondaryText)
                Button("Make a File for AI Chat") { router.showDigest() }
                    .buttonStyle(.link)
            }
            .font(.callout)
        }
    }

    private func client(
        _ name: String, state: AssistantConnection.State, entry: String, elsewhere: LocalizedStringResource? = nil, detail: LocalizedStringResource,
        @ViewBuilder button: () -> some View
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.body.weight(.medium))
                Group {
                    switch state {
                    case .connected: Text("Connected to this library. To disconnect, remove “\(entry)” in \(name)'s settings.")
                    case .elsewhere:
                        if let elsewhere { Text(elsewhere) }
                        else { Text("“\(entry)” in \(name) starts something else. Remove it there, then connect again.") }
                    case .notConnected: Text(detail)
                    }
                }
                .font(.callout)
                .foregroundStyle(Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if state == .connected {
                Label("Connected", systemImage: "checkmark.circle.fill")
                    .labelStyle(.tone(Palette.complete))
                    .font(.callout)
                    .accessibilityLabel("\(name) is connected")
            } else {
                button()
            }
        }
    }

    private var others: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Any app that starts local MCP servers (STDIO) can connect. Give it this command, with no arguments:")
                .foregroundStyle(Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Text(connection.launcherPath)
                .font(.callout.monospaced())
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                copyButton("Copy Path", connection.launcherPath)
                copyButton("Copy JSON", connection.json)
            }
        }
        .font(.callout)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Examples

    private static let requests = [
        String(localized: "Read the new documents in Medical and write drafts"),
        String(localized: "How have my lab results in Medical changed over the years?"),
        String(localized: "Use Medical to prepare questions for my next doctor's visit"),
    ]

    private var examples: some View {
        VStack(alignment: .leading, spacing: Metrics.headerSpacing) {
            SectionHeader("Try Asking")
            GroupedRows {
                ForEach(Self.requests, id: \.self) { request in
                    GroupedRow(showsDivider: request != Self.requests.last) {
                        HStack {
                            Text(request).textSelection(.enabled)
                            Spacer(minLength: 12)
                            copyButton("Copy", request)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Rules

    private var rules: some View {
        VStack(alignment: .leading, spacing: Metrics.headerSpacing) {
            SectionHeader("What It Can Do")
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 24) {
                    list("It can", symbol: "checkmark", [
                        "Read the records, lab results and scans of everyone in this library",
                        "Write drafts, which wait in Review until you check them",
                        "Suggest orders and translations",
                        "Set aside a document with nothing medical in it",
                    ])
                    list("It cannot", symbol: "xmark", [
                        "Delete a record or a document",
                        "Change a record you have checked",
                        "Change anyone's profile",
                    ])
                }
                Divider()
                Text("What an assistant reads goes to the company that runs it, under your account there. It sees scans as they are, with any passport or insurance numbers printed on them.")
                    .font(.callout)
                    .foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .cardSurface()
        }
    }

    private func list(_ title: LocalizedStringResource, symbol: String, _ items: [LocalizedStringResource]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            ForEach(items, id: \.key) { item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: symbol)
                        .imageScale(.small)
                        .foregroundStyle(Palette.secondaryText)
                        .frame(width: 14)
                        .accessibilityHidden(true)
                    Text(item).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Activity

    private static let shownAtFirst = 20

    private var activity: some View {
        let entries = Array(store.assistantJournal.reversed())
        let shown = isShowingAll ? entries : Array(entries.prefix(Self.shownAtFirst))

        return VStack(alignment: .leading, spacing: Metrics.headerSpacing) {
            SectionHeader("Activity")
            if entries.isEmpty {
                Text("Nothing yet. What an assistant writes appears here as it happens.")
                    .foregroundStyle(Palette.secondaryText)
                    .cardSurface()
            } else {
                GroupedRows {
                    ForEach(Array(shown.enumerated()), id: \.offset) { index, entry in
                        GroupedRow(showsDivider: index < shown.count - 1) { row(entry) }
                    }
                }
                if entries.count > shown.count {
                    Button("Show All \(entries.count)") { isShowingAll = true }
                }
            }
            Text("Every change an assistant made or tried to make is listed here. Reading is not recorded.")
                .font(.callout)
                .foregroundStyle(Palette.secondaryText)
        }
    }

    private func row(_ entry: AssistantQueue.JournalEntry) -> some View {
        let record = entry.recordID.flatMap { store.archive.event(id: $0) }
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(AssistantChange.journalTitle(forKind: entry.kind).localized()).font(.body.weight(.medium))
                    if entry.outcome == .refused {
                        Label("Refused", systemImage: "exclamationmark.triangle.fill")
                            .labelStyle(.tone(Palette.warning))
                            .font(.callout)
                    } else {
                        Text("Applied").foregroundStyle(Palette.secondaryText).font(.callout)
                    }
                }
                Text(entry.message)
                    .font(.callout)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(entry.source), \(entry.at.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
            }
            Spacer(minLength: 12)
            if let record {
                Button("Open") { router.open(event: record.id) }
                    .accessibilityLabel("Open \(record.title)")
            }
        }
    }

    // MARK: - Actions

    private var claudeApp: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop")
    }

    private var chatGPTApp: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex")
    }

    private func look() async {
        let connection = connection
        states = await Task.detached { connection.states() }.value
    }

    private func connectClaude() {
        guard let claudeApp else { return }
        do {
            try connection.installLauncher()
            let folder = URL.temporaryDirectory.appending(path: "Medical for Claude", directoryHint: .isDirectory)
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.0.0"
            let bundle = try connection.makeClaudeBundle(in: folder, version: version, icon: Self.icon)
            NSWorkspace.shared.open([bundle], withApplicationAt: claudeApp, configuration: .init()) { _, error in
                guard let message = error?.localizedDescription else { return }
                Task { @MainActor in note = Note(title: String(localized: "Claude Did Not Open"), message: message) }
            }
        } catch {
            note = Note(title: String(localized: "Claude Is Not Connected"), message: error.localizedDescription)
        }
    }

    private func connectChatGPT() {
        do {
            let backup = try connection.connectChatGPT()
            let next = String(localized: "Quit ChatGPT and open it again, then ask it about Medical.")
            let kept = backup.map { String(localized: "The earlier settings are in \(shortPath($0)).") }
            note = Note(title: String(localized: "ChatGPT Is Connected"), message: [next, kept].compactMap(\.self).joined(separator: " "))
        } catch {
            note = Note(title: String(localized: "ChatGPT Is Not Connected"), message: error.localizedDescription)
        }
        Task { await look() }
    }

    private func copyButton(_ title: LocalizedStringResource, _ text: String) -> some View {
        Button { copy(text) } label: { Text(copied == text ? "Copied" : title) }
    }

    private func copy(_ text: String) {
        // What is copied may start the launcher, so it has to be there.
        if text.contains(connection.launcherPath) || text == connection.claudeCodeCommand {
            do { try connection.installLauncher() } catch {
                note = Note(title: String(localized: "Not Ready to Connect"), message: error.localizedDescription)
                return
            }
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = text
        Task {
            try? await Task.sleep(for: .seconds(2))
            if copied == text { copied = nil }
        }
    }

    private func shortPath(_ url: URL) -> String {
        (url.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath
    }

    private static var icon: Data? {
        guard let image = NSApp.applicationIconImage,
              let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 512, pixelsHigh: 512, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(x: 0, y: 0, width: 512, height: 512))
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .png, properties: [:])
    }
}
