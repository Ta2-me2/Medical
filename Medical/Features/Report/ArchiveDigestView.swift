import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The file for an AI chat (SPEC F11): what goes in on the left, the very text
/// on the right. What is copied, saved or shared is the text shown, so nothing
/// leaves that the person could not read first.
struct ArchiveDigestView: View {
    @Environment(ArchiveStore.self) private var store

    /// `nil` until chosen: the person the window shows.
    @State private var who: Who?
    @State private var period = PeriodChoice.all
    @State private var since = Calendar.current.date(byAdding: .year, value: -1, to: .now) ?? .now
    @State private var request = ArchiveDigestRequest()

    @State private var made: Made?
    @State private var saved: URL?
    @State private var failure: String?
    @State private var isCopied = false
    /// The file to share; gone when the screen closes.
    @State private var folder = URL.temporaryDirectory.appending(path: "Medical AI File \(UUID().uuidString)", directoryHint: .isDirectory)

    private enum Who: Hashable { case person(UUID), everyone }

    private struct Input: Equatable {
        var archive: Archive
        var request: ArchiveDigestRequest
    }

    private struct Made {
        var input: Input
        var digest: ArchiveDigest
        var url: URL
    }

    private var chosen: Who { who ?? .person(store.person.id) }

    private var input: Input {
        var request = request
        request.period = period.period(since: since)
        if case .person(let id) = chosen { request.personID = id } else { request.personID = nil }
        return Input(archive: store.archive, request: request)
    }

    private var name: String {
        if case .person(let id) = chosen, let person = store.archive.person(id: id) { return person.displayName }
        return "Family"
    }

    var body: some View {
        let input = input
        let ready = made.flatMap { $0.input == input ? $0 : nil }

        HStack(spacing: 0) {
            settings
                .frame(width: 320)
            Divider()
            ZStack {
                if let made { DigestText(text: made.digest.text).opacity(ready == nil ? 0.5 : 1) }
                if ready == nil { ProgressView().controlSize(.large) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Palette.page)
        .navigationTitle("File for AI Chat")
        .navigationSubtitle(name)
        .toolbar {
            ToolbarItemGroup {
                if let ready { ShareLink(item: ready.url) } else {
                    Button("Share", systemImage: "square.and.arrow.up") {}.disabled(true)
                }
                Button(isCopied ? "Copied" : "Copy Text") { if let ready { copy(ready.digest.text) } }
                    .disabled(ready == nil)
                Button("Save File…") { if let ready { save(ready) } }
                    .buttonStyle(.borderedProminent)
                    .disabled(ready == nil)
            }
        }
        .task(id: input) { await make(input) }
        .onDisappear { try? FileManager.default.removeItem(at: folder) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            try? FileManager.default.removeItem(at: folder)
        }
        .alert("File Saved", isPresented: Binding(get: { saved != nil }, set: { if !$0 { saved = nil } })) {
            Button("Show in Finder") { if let saved { NSWorkspace.shared.activateFileViewerSelecting([saved]) } }
            Button("Done", role: .cancel) {}
        } message: {
            Text("Add \(saved?.lastPathComponent ?? "") to a new chat and ask your question.")
        }
        .alert("File Failed", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") {}
        } message: {
            Text(failure ?? "")
        }
    }

    // MARK: - Settings

    private var settings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if store.archive.people.count > 1 {
                    group("Person") {
                        Picker("Person", selection: Binding(get: { chosen }, set: { who = $0 })) {
                            ForEach(store.archive.people) { Text($0.shownName).tag(Who.person($0.id)) }
                            Divider()
                            Text("Everyone").tag(Who.everyone)
                        }
                        .labelsHidden()
                    }
                }

                group("Size") {
                    size
                    TickBox(isOn: $request.isCompact) { Text("Compact") }
                    note("A line for each record. Lab results stay complete.")
                }

                group("Period") {
                    PeriodPicker(choice: $period, since: $since)
                    if period != .all {
                        note("Lab results and records. Diagnoses, medications, vaccinations, operations and what is due are always complete.")
                    }
                }

                group("Sections") {
                    ForEach(ArchiveDigestRequest.Section.allCases) { section in
                        let count = made?.digest.counts[section] ?? 0
                        let isPossible = section != .transcripts || (!request.isCompact && request.sections.contains(.records))
                        TickBox(isOn: included(section)) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(section.title.localized())
                                Spacer(minLength: 8)
                                Text(count == 0 ? "empty" : "\(count)")
                                    .monospacedDigit()
                                    .foregroundStyle(Palette.secondaryText)
                            }
                        }
                        .disabled(!isPossible)
                        .opacity(isPossible ? 1 : 0.5)
                    }
                    if let drafts = made?.digest.drafts, drafts > 0 {
                        TickBox(isOn: $request.includesDrafts) {
                            Text("\(drafts) unchecked drafts, marked")
                        }
                    }
                }

                group("Before You Send It") {
                    note("The file goes to the company behind the chat. It holds the name, the birth date, doctors and clinics. Passport, insurance and other document numbers are hidden, but look through the text first.")
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var size: some View {
        if let digest = made?.digest {
            Text("\(digest.characters.formatted()) characters, about \(digest.approximateTokens.formatted()) tokens")
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
            switch digest.fit {
            case .anyChat:
                Label("Fits an ordinary chat", systemImage: "checkmark.circle.fill").labelStyle(.tone(Palette.complete))
            case .largerChat:
                note("Fits a chat with a subscription. A free one may read only a part: choose Compact for it.")
            case .tooLong:
                Label("A chat may read only a part. Leave out Original Texts, choose a shorter period or Compact.", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .labelStyle(.tone(Palette.warning))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func group(_ title: LocalizedStringResource, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title)
            content()
        }
    }

    private func note(_ text: LocalizedStringResource) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(Palette.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func included(_ section: ArchiveDigestRequest.Section) -> Binding<Bool> {
        Binding(
            get: { request.includes(section) },
            set: { if $0 { request.sections.insert(section) } else { request.sections.remove(section) } }
        )
    }

    // MARK: - Actions

    private func make(_ input: Input) async {
        guard made?.input != input else { return }
        let url = folder.appending(path: ArchiveDigest.filename(for: name) + ".md")
        do {
            let digest = try await Task.detached(priority: .userInitiated) {
                let digest = ArchiveDigest(archive: input.archive, request: input.request)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(digest.text.utf8).write(to: url, options: .atomic)
                return digest
            }.value
            guard !Task.isCancelled else { return }
            made = Made(input: input, digest: digest, url: url)
            isCopied = false
        } catch {
            if !Task.isCancelled { failure = error.localizedDescription }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        isCopied = NSPasteboard.general.setString(text, forType: .string)
    }

    private func save(_ made: Made) {
        let type = UTType(filenameExtension: "md") ?? .plainText
        guard let url = SavePanel.destination(suggestedName: made.url.lastPathComponent, contentType: type) else { return }
        do {
            try Data(made.digest.text.utf8).write(to: url, options: .atomic)
            saved = url
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// Plain text of any length: SwiftUI's `Text` lays out all of it at once.
private struct DigestText: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        if let view = scroll.documentView as? NSTextView {
            view.isEditable = false
            view.isRichText = false
            view.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            view.textColor = .labelColor
            view.textContainerInset = NSSize(width: 16, height: 16)
            view.usesFindBar = true
            view.setAccessibilityLabel(String(localized: "Text of the file"))
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView, view.string != text else { return }
        // Stay where the person was reading when a tick changes the text.
        let place = scroll.contentView.bounds.origin
        view.string = text
        view.layoutSubtreeIfNeeded()
        scroll.contentView.scroll(to: place)
        scroll.reflectScrolledClipView(scroll.contentView)
    }
}
