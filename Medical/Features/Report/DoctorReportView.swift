import PDFKit
import SwiftUI

/// The report for a doctor (SPEC С4, F10): what goes in on the left, the very
/// PDF on the right. What is saved, printed or shared is the file shown.
struct DoctorReportView: View {
    @Environment(ArchiveStore.self) private var store
    @Environment(Router.self) private var router

    @AppStorage("report.language") private var language = "en"
    @AppStorage("report.includesEnglish") private var includesEnglish = true

    @State private var period = PeriodChoice.all
    @State private var since = Calendar.current.date(byAdding: .year, value: -1, to: .now) ?? .now
    @State private var sections = DoctorReportRequest().sections

    @State private var rendered: Rendered?
    @State private var failure: String?
    @State private var isShowingTranslations = false
    @State private var saved: URL?
    /// The files of this screen; gone when it closes.
    @State private var folder = URL.temporaryDirectory.appending(path: "Medical Report \(UUID().uuidString)", directoryHint: .isDirectory)

    /// Everything the PDF depends on.
    private struct Input: Equatable {
        var archive: Archive
        var request: DoctorReportRequest
        var library: URL
    }

    private struct Rendered {
        var input: Input
        var url: URL
        var document: PDFDocument
        var summary: DoctorSummary
    }

    private var request: DoctorReportRequest {
        var request = DoctorReportRequest(language: language, includesEnglish: includesEnglish)
        request.sections = sections
        request.period = period.period(since: since)
        return request
    }

    var body: some View {
        let input = Input(archive: store.shown, request: request, library: store.libraryURL)
        let ready = rendered.flatMap { $0.input == input ? $0 : nil }

        HStack(spacing: 0) {
            settings
                .frame(width: 320)
            Divider()
            preview(isCurrent: ready != nil)
        }
        .background(Palette.page)
        .navigationTitle("Doctor Report")
        .navigationSubtitle(store.person.displayName)
        .toolbar {
            ToolbarItemGroup {
                if let ready { ShareLink(item: ready.url) } else {
                    Button("Share", systemImage: "square.and.arrow.up") {}.disabled(true)
                }
                Button("Print…", systemImage: "printer") { if let ready { printReport(ready) } }
                    .disabled(ready == nil)
                Button("Save PDF…") { if let ready { save(ready) } }
                    .buttonStyle(.borderedProminent)
                    .disabled(ready == nil)
            }
        }
        .task(id: input) { await render(input) }
        .onDisappear { try? FileManager.default.removeItem(at: folder) }
        // Quitting does not close the screen first, and a report must not stay behind.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            try? FileManager.default.removeItem(at: folder)
        }
        .sheet(isPresented: $isShowingTranslations) {
            ReportTranslationsSheet(request: request)
                .environment(store)
        }
        .alert("Report Saved", isPresented: Binding(get: { saved != nil }, set: { if !$0 { saved = nil } })) {
            Button("Show in Finder") { if let saved { NSWorkspace.shared.activateFileViewerSelecting([saved]) } }
            Button("Done", role: .cancel) {}
        } message: {
            Text(saved?.lastPathComponent ?? "")
        }
        .alert("Report Failed", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") {}
        } message: {
            Text(failure ?? "")
        }
    }

    // MARK: - Settings

    private var settings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                group("Doctor's Language") {
                    Picker("Doctor's Language", selection: $language) {
                        ForEach(ReportLanguage.builtIn, id: \.self) { Text(ReportLanguage.name($0)).tag($0) }
                        Divider()
                        ForEach(ReportLanguage.others, id: \.self) { Text(ReportLanguage.name($0)).tag($0) }
                    }
                    .labelsHidden()
                    if language != "en" {
                        TickBox(isOn: $includesEnglish) { Text("English beside it") }
                        translationStatus
                    }
                }

                group("Period") {
                    PeriodPicker(choice: $period, since: $since)
                    if period != .all {
                        note("Results, past problems and visits. Allergies, medications, vaccinations, procedures and the plan are always complete.")
                    }
                }

                group("Sections") {
                    ForEach(rendered?.summary.parts ?? []) { part in
                        TickBox(isOn: included(part.section)) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(part.section.localizedTitle)
                                Spacer(minLength: 8)
                                Text(part.count == 0 ? "empty" : "\(part.count)")
                                    .monospacedDigit()
                                    .foregroundStyle(Palette.secondaryText)
                            }
                        }
                    }
                    if sections.contains(.originals) {
                        Label("Scans can show passport and policy numbers. Look through the pages before you send them.", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .labelStyle(.tone(Palette.warning))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                let drafts = store.shown.drafts.count
                if drafts > 0 {
                    group("Not in the Report") {
                        note("\(drafts) drafts you have not checked yet.")
                        Button("Review Drafts") { router.show(.review) }.buttonStyle(.link)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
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

    private func included(_ section: DoctorReportRequest.Section) -> Binding<Bool> {
        Binding(
            get: { sections.contains(section) },
            set: { if $0 { sections.insert(section) } else { sections.remove(section) } }
        )
    }

    @ViewBuilder
    private var translationStatus: some View {
        if let rendered, rendered.input.request.language == language {
            let texts = rendered.summary.texts
            let waiting = texts.count { $0.state == .waiting }
            let missing = texts.count { $0.state == .missing }
            VStack(alignment: .leading, spacing: 6) {
                if waiting + missing == 0 {
                    Label("Everything is translated and checked", systemImage: "checkmark.circle.fill")
                        .labelStyle(.tone(Palette.complete))
                } else {
                    if waiting > 0 { Text("\(waiting) to check") }
                    if missing > 0 { Text("\(missing) not translated") }
                    note("These are printed in English until translated and checked.")
                }
            }
            Button("Translations…") { isShowingTranslations = true }
        }
    }

    // MARK: - Preview

    private func preview(isCurrent: Bool) -> some View {
        ZStack {
            if let rendered {
                ReportPreview(document: rendered.document)
                    .opacity(isCurrent ? 1 : 0.5)
            }
            if !isCurrent { ProgressView().controlSize(.large) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func render(_ input: Input) async {
        guard rendered?.input != input else { return }
        // Several ticks in a row are one report.
        if rendered != nil { try? await Task.sleep(for: .milliseconds(250)) }
        guard !Task.isCancelled else { return }
        // A folder for each, so the file keeps the name the doctor will see.
        let url = folder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            .appending(path: DoctorReport.filename(for: input.archive.patient, request: input.request) + ".pdf")
        do {
            let summary = try await Task.detached(priority: .userInitiated) {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                return try DoctorReport(libraryURL: input.library).write(input.archive, request: input.request, to: url)
            }.value
            guard !Task.isCancelled, let document = PDFDocument(url: url) else {
                try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
                return
            }
            let previous = rendered?.url
            rendered = Rendered(input: input, url: url, document: document, summary: summary)
            if let previous { try? FileManager.default.removeItem(at: previous.deletingLastPathComponent()) }
        } catch {
            if !Task.isCancelled { failure = error.localizedDescription }
        }
    }

    // MARK: - Actions

    private func save(_ report: Rendered) {
        guard let url = SavePanel.destination(suggestedName: report.url.lastPathComponent, contentType: .pdf) else { return }
        do {
            try Data(contentsOf: report.url).write(to: url, options: .atomic)
            saved = url
        } catch {
            failure = error.localizedDescription
        }
    }

    private func printReport(_ report: Rendered) {
        let info = NSPrintInfo.shared.copy() as? NSPrintInfo ?? .shared
        guard let operation = report.document.printOperation(for: info, scalingMode: .pageScaleDownToFit, autoRotate: true) else { return }
        operation.jobTitle = report.url.deletingPathExtension().lastPathComponent
        if let window = NSApp.keyWindow {
            operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            operation.run()
        }
    }
}

/// Languages offered for a report. The first have the report's own words built
/// in; for the rest those are translated along with the records.
enum ReportLanguage {
    static let builtIn = ReportLabels.languages
    static let others = ["az", "cs", "da", "el", "es", "et", "fi", "fr", "hu", "hy", "it", "kk", "lt", "lv", "nl", "no", "pl", "pt", "ro", "sr", "sv", "tr", "uk"]
        .sorted { name($0).localizedStandardCompare(name($1)) == .orderedAscending }
    static func name(_ code: String) -> String {
        LanguageName.of(code)
    }
}

private struct ReportPreview: NSViewRepresentable {
    let document: PDFDocument

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.backgroundColor = .underPageBackgroundColor
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        guard view.document !== document else { return }
        // Stay on the page being read when a tick redraws the report.
        let page = view.currentPage.flatMap { view.document?.index(for: $0) }
        view.document = document
        if let page, page > 0, let same = document.page(at: min(page, document.pageCount - 1)) { view.go(to: same) }
    }
}
