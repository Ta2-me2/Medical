import SwiftUI

/// The translations a report prints (SPEC F8): the English on the left, the
/// doctor's language on the right, to be corrected and checked.
struct ReportTranslationsSheet: View {
    @Environment(ArchiveStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let request: DoctorReportRequest

    @State private var scope: ReportText.State = .waiting
    @State private var hasCopied = false
    @State private var isConfirmingAll = false

    private var language: String { ReportLanguage.name(request.language) }

    var body: some View {
        let texts = store.shown.reportTexts(request)
        let shown = texts.filter { $0.state == scope }
        // Numbers that differ are looked at one by one.
        let sound = shown.filter { !$0.numbersDiffer }

        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Translations into \(language)").font(.title2.weight(.semibold))
                Text("The report prints a translation once you have checked it, and English until then. It always says the translation is not certified.")
                    .foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Picker("Show", selection: $scope) {
                    Text("To Check (\(count(.waiting, texts)))").tag(ReportText.State.waiting)
                    Text("Not Translated (\(count(.missing, texts)))").tag(ReportText.State.missing)
                    Text("Checked (\(count(.checked, texts)))").tag(ReportText.State.checked)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            Divider()

            if shown.isEmpty {
                ContentUnavailableView(emptyTitle, systemImage: scope == .missing ? "checkmark.circle" : "character.bubble", description: Text(emptyHint))
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(shown) { item in
                            TranslationRow(item: item, language: request.language) { text in
                                store.update { $0.setReportTranslation(text, for: item, in: request.language) }
                            }
                            Divider().padding(.leading, 20)
                        }
                    }
                }
                .id(scope)
            }

            Divider()
            HStack(spacing: 12) {
                if scope == .missing, !shown.isEmpty {
                    Button(hasCopied ? "Copied" : "Copy Request for the AI") { copyRequest() }
                    Text("Paste it to Claude with Medical connected.")
                        .font(.caption)
                        .foregroundStyle(Palette.secondaryText)
                }
                if scope == .waiting, !sound.isEmpty {
                    Button("Mark All as Checked…") { isConfirmingAll = true }
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(16)
        }
        .frame(width: 860, height: 620)
        .onAppear {
            if count(.waiting, texts) == 0 { scope = count(.missing, texts) > 0 ? .missing : .checked }
        }
        .confirmationDialog("Mark \(sound.count) translations as checked?", isPresented: $isConfirmingAll) {
            Button("Mark as Checked") {
                store.update { archive in
                    for item in sound {
                        archive.setReportTranslation(item.translation ?? "", for: item, in: request.language)
                    }
                }
            }
        } message: {
            Text(shown.count > sound.count
                 ? "They will be printed in the report. \(shown.count - sound.count) whose numbers differ from the English stay here for you to look at."
                 : "They will be printed in the report.")
        }
    }

    private func count(_ state: ReportText.State, _ texts: [ReportText]) -> Int { texts.count { $0.state == state } }

    private var emptyTitle: LocalizedStringKey {
        switch scope {
        case .waiting: "Nothing to Check"
        case .missing: "Everything Is Translated"
        case .checked: "Nothing Checked Yet"
        }
    }

    private var emptyHint: LocalizedStringKey {
        switch scope {
        case .waiting: "Translations an AI suggests appear here."
        case .missing: "Every text of this report has a translation."
        case .checked: "Translations you have checked or typed appear here."
        }
    }

    private func copyRequest() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(
            String(localized: "Prepare the doctor's report in Medical for \(store.person.shownName), language \(language): take the texts from get_report_texts (language \"\(request.language)\"), translate them and send them with propose_translations, until nothing is left. I will check them in Medical."),
            forType: .string
        )
        hasCopied = true
    }
}

private struct TranslationRow: View {
    let item: ReportText
    let language: String
    /// Saves the text as checked; empty removes it.
    let save: (String) -> Void

    @State private var text: String

    init(item: ReportText, language: String, save: @escaping (String) -> Void) {
        self.item = item
        self.language = language
        self.save = save
        _text = State(initialValue: item.translation ?? "")
    }

    private var isChanged: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines) != (item.translation ?? "") }
    private var numbersDiffer: Bool { text.nilIfEmpty != nil && ReportTranslation.numbersDiffer(item.original, text) }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                if let hint = item.hint {
                    Text(hint).font(.caption).foregroundStyle(Palette.secondaryText)
                }
                Text(item.original).textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 6) {
                TextField("Translation", text: $text, prompt: Text("Not translated"), axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...14)
                    // Return checks the row, so a list can be gone through by keyboard.
                    .onSubmit { if text.nilIfEmpty != nil { save(text) } }
                if numbersDiffer {
                    Label("The numbers differ from the English", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .labelStyle(.tone(Palette.warning))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Group {
                if item.state == .checked, !isChanged {
                    Button("Remove", systemImage: "trash") { save("") }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Remove this translation; the report prints the English")
                } else {
                    Button(item.state == .checked ? "Save" : "Mark Checked") { save(text) }
                        .disabled(text.nilIfEmpty == nil)
                        .help("The report prints this translation")
                }
            }
            .frame(width: 104, alignment: .trailing)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .onChange(of: item.translation) { _, new in text = new ?? "" }
    }
}
