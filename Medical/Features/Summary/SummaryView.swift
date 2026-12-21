import AppKit
import SwiftUI

/// One person at a glance (SPEC F9): who they are, what waits, and what a
/// doctor would want to know first.
///
/// Replaces Dashboard and Patient of 1.0. The medical part reads only checked
/// records, like the report for a doctor: what is here is what a doctor will
/// see. Drafts are a line at the top that leads to checking them.
struct SummaryView: View {
    @Environment(ArchiveStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(LibraryActions.self) private var library

    @State private var isChoosingPhoto = false
    @State private var croppedImage: NSImage?
    @State private var isHoveringAvatar = false
    @State private var showsAllProblems = false
    @State private var showsLaterVaccinations = false

    var body: some View {
        let summary = PersonSummary(archive: store.shown)
        let person = summary.person

        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.sectionSpacing) {
                identity(person)

                if !store.integrityIssues.isEmpty {
                    IntegrityBanner(issues: store.integrityIssues)
                }

                if let notice = libraryMoveNotice {
                    Label(notice, systemImage: "exclamationmark.triangle.fill")
                        .labelStyle(.tone(Palette.warning))
                        .fixedSize(horizontal: false, vertical: true)
                        .cardSurface()
                }

                let suggestions = store.shown.proposalCount
                if summary.drafts > 0 || summary.unprocessed > 0 || suggestions > 0 {
                    VStack(spacing: Metrics.rowSpacing) {
                        if summary.drafts > 0 { draftsBanner(summary.drafts) }
                        if suggestions > 0 { suggestionsBanner(suggestions) }
                        if summary.unprocessed > 0 { unprocessedBanner(summary.unprocessed) }
                    }
                }

                warnings(person)

                let plan = CarePlan(archive: store.shown)
                if !plan.isEmpty { WhatsDueSection(plan: plan) }
                problems(summary.problems)
                if !summary.procedures.isEmpty { procedures(summary.procedures) }
                medications(summary.medications)
                let outside = store.shown.latestOutOfRange
                if !outside.isEmpty { outOfRange(outside) }
                if !(summary.vaccinationsDue + summary.vaccinationsLater).isEmpty {
                    vaccinations(due: summary.vaccinationsDue, later: summary.vaccinationsLater)
                }
                if !summary.pinned.isEmpty {
                    eventSection("Pinned", summary.pinned, symbol: "pin.fill", showAll: false)
                }
                if !summary.recentEvents.isEmpty {
                    eventSection("Recently Added", summary.recentEvents, symbol: nil, showAll: true)
                } else if !summary.hasDocuments {
                    gettingStarted
                }
                profileDetails(person)
            }
            .frame(maxWidth: Metrics.readableWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
            .pageInsets()
        }
        .background(Palette.page)
        .navigationTitle("Summary")
        .toolbar {
            // Everything that takes the history out of the archive: for a
            // doctor, for an AI chat, for another Mac (SPEC §4).
            ToolbarItem(id: "summary.share") {
                Menu {
                    Button("Doctor Report", systemImage: "doc.text") { router.showReport() }
                    Button("File for AI Chat", systemImage: "text.bubble") { router.showDigest() }
                    Divider()
                    Button("Back Up Library…", systemImage: "externaldrive") { library.backUp() }
                        .disabled(library.isWorking)
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .help("Report for a doctor, file for an AI chat, backup")
            }
            ToolbarItem(id: "summary.edit") {
                Button("Edit Profile") { router.editingPersonID = store.person.id }
            }
        }
        .fileImporter(isPresented: $isChoosingPhoto, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            croppedImage = NSImage(contentsOf: url)
        }
        .sheet(item: Binding(
            get: { croppedImage.map { LoadedImage(image: $0) } },
            set: { if $0 == nil { croppedImage = nil } }
        )) { loaded in
            let id = person.id
            AvatarEditor(image: loaded.image) { png in
                Task { _ = await store.setAvatar(png, for: id) }
            }
        }
    }

    /// Said out loud only when the library was meant to move into Application
    /// Support at launch and did not. Silence would let the owner believe their
    /// records had left Documents — and left iCloud — when they had not.
    private var libraryMoveNotice: String? {
        switch store.libraryMove {
        case .notNeeded, .moved:
            nil
        case .waitingForDownload:
            String(localized: "This library is still being downloaded from iCloud. Medical will move it out of Documents once every file is on this Mac.")
        case .failed(_, let reason):
            String(localized: "Medical could not move this library out of Documents, and keeps using it there. \(reason)")
        }
    }

    // MARK: - Who

    private func identity(_ person: Person) -> some View {
        HStack(alignment: .center, spacing: 18) {
            PatientAvatar(patient: person, url: store.avatarURL(for: person), size: Metrics.avatarLarge)
                .overlay {
                    if isHoveringAvatar {
                        Circle()
                            .fill(.black.opacity(0.45))
                            .overlay { Image(systemName: "camera").foregroundStyle(.white) }
                    }
                }
                .onHover { isHoveringAvatar = $0 }
                .onTapGesture { isChoosingPhoto = true }
                .contextMenu {
                    Button("Choose Photo…") { isChoosingPhoto = true }
                    if person.avatarFilename != nil {
                        Button("Remove Photo", role: .destructive) {
                            let id = person.id
                            Task { await store.clearAvatar(for: id) }
                        }
                    }
                }
                .help("Click to choose a photo")
                .animation(.easeOut(duration: 0.12), value: isHoveringAvatar)

            VStack(alignment: .leading, spacing: 5) {
                Text(person.shownName)
                    .font(.system(size: 28, weight: .semibold))
                    .textSelection(.enabled)

                if let facts = facts(person) {
                    Text(facts)
                        .font(.callout)
                        .foregroundStyle(Palette.secondaryText)
                }
                if !person.languages.isEmpty {
                    Text(person.languages.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(Palette.secondaryText)
                }
            }

            Spacer(minLength: 0)
        }
    }

    /// `12 May 1980 · 46 years old · Blood type A+`
    private func facts(_ person: Person) -> String? {
        var parts: [String] = []
        if let birth = person.formattedDateOfBirth {
            parts.append(birth)
            if let age = person.age { parts.append(String(localized: "\(age) years old")) }
        }
        if let sex = person.sex { parts.append(sex.title.localized("sex")) }
        if let blood = person.bloodType { parts.append(String(localized: "Blood type \(blood.title)")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: - What waits

    private func draftsBanner(_ count: Int) -> some View {
        banner(
            symbol: "checklist",
            tint: Palette.selection,
            text: "\(count) drafts are waiting to be checked",
            action: LocalizedStringResource("Review (button)", defaultValue: "Review")
        ) { router.show(.review) }
    }

    private func suggestionsBanner(_ count: Int) -> some View {
        banner(
            symbol: "checklist",
            tint: Palette.selection,
            text: "Orders are suggested for \(count) checked records",
            action: LocalizedStringResource("Review (button)", defaultValue: "Review")
        ) { router.showSuggestions() }
    }

    private func unprocessedBanner(_ count: Int) -> some View {
        banner(
            symbol: "text.document",
            tint: Palette.warning,
            text: "\(count) documents are waiting to be read",
            action: "Show"
        ) { router.showUnprocessedDocuments() }
    }

    private func banner(symbol: String, tint: Color, text: LocalizedStringResource, action: LocalizedStringResource, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 10) {
                Image(systemName: symbol).foregroundStyle(tint)
                Text(text).font(.body.weight(.medium))
                Spacer(minLength: 8)
                Text(action).foregroundStyle(Palette.selection)
            }
            .cardSurface()
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Medical

    /// Alerts and allergies always have their place: "none recorded" is a
    /// different statement from a missing section.
    @ViewBuilder
    private func warnings(_ person: Person) -> some View {
        section("Alerts and Allergies") {
            VStack(spacing: Metrics.rowSpacing) {
                ForEach(person.alerts) { alert in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: alert.level.symbol).foregroundStyle(alert.level.color)
                        Text(alert.text).font(.body.weight(.medium))
                        Spacer(minLength: 0)
                    }
                    .padding(Metrics.cardPadding)
                    .background(alert.level.color.opacity(0.06), in: .rect(cornerRadius: Metrics.cardRadius, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                            .strokeBorder(alert.level.color.opacity(0.25), lineWidth: 1)
                    }
                }

                GroupedRows {
                    if person.allergies.isEmpty {
                        GroupedRow(showsDivider: false) { emptyRow("No allergies recorded") }
                    }
                    ForEach(Array(person.allergies.enumerated()), id: \.element.id) { index, allergy in
                        GroupedRow(showsDivider: index < person.allergies.count - 1) {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(allergy.substance)
                                    if let reaction = allergy.reaction {
                                        Text(reaction).font(.caption).foregroundStyle(Palette.secondaryText)
                                    }
                                }
                                Spacer(minLength: 12)
                                Chip(text: allergy.severity.title.localized(), tint: allergy.severity.color)
                            }
                        }
                    }
                }
            }
        }
    }

    private func problems(_ all: [PersonSummary.Problem]) -> some View {
        // Up to ten fit; past that, the first eight and a way to the rest.
        let problems = showsAllProblems || all.count <= 10 ? all : Array(all.prefix(8))
        return section("Current Problems") {
            GroupedRows {
                if problems.isEmpty {
                    GroupedRow(showsDivider: false) { emptyRow("No conditions or active diagnoses recorded") }
                }
                ForEach(Array(problems.enumerated()), id: \.element.id) { index, problem in
                    GroupedRow(showsDivider: index < problems.count - 1) {
                        rowButton(problem.eventID) {
                            HStack(spacing: 10) {
                                Text(problem.name).lineLimit(2)
                                if let code = problem.code {
                                    Text(code)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(Palette.secondaryText)
                                }
                                Spacer(minLength: 12)
                                if let date = problem.date {
                                    Text(problem.eventID == nil ? String(localized: "since \(date.medium)") : date.medium)
                                        .font(.caption)
                                        .foregroundStyle(Palette.secondaryText)
                                        .monospacedDigit()
                                }
                            }
                        }
                    }
                }
            }
            if all.count > 10 {
                Button(showsAllProblems ? "Show Fewer" : "Show All \(all.count)") {
                    showsAllProblems.toggle()
                }
                .buttonStyle(.link)
                .font(.subheadline)
            }
        }
    }

    private func procedures(_ events: [MedicalEvent]) -> some View {
        eventSection("Operations and Hospital Stays", Array(events.prefix(PersonSummary.limit)), symbol: nil, showAll: events.count > PersonSummary.limit)
    }

    private func medications(_ medications: [PersonSummary.CurrentMedication]) -> some View {
        section("Current Medications") {
            GroupedRows {
                if medications.isEmpty {
                    GroupedRow(showsDivider: false) { emptyRow("No ongoing medications recorded") }
                }
                ForEach(Array(medications.enumerated()), id: \.element.id) { index, entry in
                    GroupedRow(showsDivider: index < medications.count - 1) {
                        rowButton(entry.eventID) {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.medication.name)
                                    let dose = [entry.medication.dosage, entry.medication.frequency]
                                        .compactMap { $0?.nilIfEmpty }.joined(separator: " · ")
                                    if !dose.isEmpty {
                                        Text(dose).font(.caption).foregroundStyle(Palette.secondaryText)
                                    }
                                }
                                Spacer(minLength: 12)
                                Text((entry.medication.startDate ?? entry.eventDate).medium)
                                    .font(.caption)
                                    .foregroundStyle(Palette.secondaryText)
                                    .monospacedDigit()
                            }
                        }
                    }
                }
            }
        }
    }

    /// Tests whose latest checked result was outside its range (F9, "latest
    /// key results"): what a doctor would ask about first.
    private func outOfRange(_ tests: [LabTestHistory]) -> some View {
        let shown = Array(tests.prefix(8))
        return section("Outside Range", showAll: { router.show(.labs) }) {
            GroupedRows {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, test in
                    GroupedRow(showsDivider: index < shown.count - 1) {
                        Button { router.showLab(named: test.name) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(Palette.warning)
                                    .frame(width: 14)
                                Text(test.name).lineLimit(1)
                                Spacer(minLength: 12)
                                if let latest = test.latest {
                                    Text([latest.observation.value, latest.observation.unit].compactMap(\.self).joined(separator: " "))
                                        .monospacedDigit()
                                    if let range = latest.observation.referenceRange {
                                        Text("range \(range)")
                                            .font(.caption)
                                            .foregroundStyle(Palette.secondaryText)
                                            .monospacedDigit()
                                    }
                                    Text(latest.date.medium)
                                        .font(.caption)
                                        .foregroundStyle(Palette.secondaryText)
                                        .monospacedDigit()
                                }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func vaccinations(due: [VaccinationDue], later: [VaccinationDue]) -> some View {
        let shown = showsLaterVaccinations ? due + later : due
        return section("Vaccinations Due", showAll: { router.showHistory(of: .vaccination) }) {
            GroupedRows {
                if shown.isEmpty {
                    GroupedRow(showsDivider: false) { emptyRow("None in the next year") }
                }
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, entry in
                    GroupedRow(showsDivider: index < shown.count - 1) {
                        rowButton(entry.eventID) {
                            HStack(spacing: 10) {
                                Image(systemName: "syringe")
                                    .foregroundStyle(Palette.secondaryText)
                                    .frame(width: 14)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.name).lineLimit(1)
                                    Text("last given \(entry.lastGiven.medium)")
                                        .font(.caption)
                                        .foregroundStyle(Palette.secondaryText)
                                }
                                Spacer(minLength: 12)
                                BoosterDueLabel(due: entry)
                            }
                        }
                    }
                }
            }
            if !later.isEmpty {
                Button(showsLaterVaccinations ? "Hide Later" : "Show \(later.count) Later") {
                    showsLaterVaccinations.toggle()
                }
                .buttonStyle(.link)
                .font(.subheadline)
                .help("Not due for another year or more")
            }
        }
    }

    private func eventSection(_ title: LocalizedStringResource, _ events: [MedicalEvent], symbol: String?, showAll: Bool) -> some View {
        section(title, showAll: showAll ? { router.show(.history) } : nil) {
            GroupedRows {
                ForEach(Array(events.enumerated()), id: \.element.id) { index, event in
                    GroupedRow(showsDivider: index < events.count - 1) {
                        eventRow(event, symbol: symbol)
                    }
                }
            }
        }
    }

    private func eventRow(_ event: MedicalEvent, symbol: String?) -> some View {
        Button {
            if event.isDraft { router.review(event.id) } else { router.open(event: event.id) }
        } label: {
            HStack(spacing: 10) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.caption)
                        .foregroundStyle(Palette.tertiaryText)
                        .frame(width: 14)
                } else {
                    Image(systemName: event.category.symbol)
                        .foregroundStyle(Palette.secondaryText)
                        .frame(width: 14)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title).lineLimit(1)
                    Text("\(event.category.localizedTitle) · \(event.date.medium)")
                        .font(.caption)
                        .foregroundStyle(Palette.secondaryText)
                        .monospacedDigit()
                }

                Spacer(minLength: 12)

                if event.isDraft { DraftChip(source: event.source) }
                StatusLabel(status: event.status, forcesLabel: false)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Profile

    /// The rest of the passport page: what someone else needs if the person
    /// cannot speak for themselves.
    private func profileDetails(_ person: Person) -> some View {
        section("Profile") {
            VStack(alignment: .leading, spacing: Metrics.rowSpacing) {
                GroupedRows {
                    GroupedRow { InfoRow("Height", person.heightText ?? "—") }
                    GroupedRow { InfoRow("Weight", person.weightText ?? "—") }
                    if person.emergencyContacts.isEmpty {
                        GroupedRow(showsDivider: false) { InfoRow("Emergency Contacts", String(localized: "None recorded")) }
                    }
                    ForEach(Array(person.emergencyContacts.enumerated()), id: \.element.id) { index, contact in
                        GroupedRow(showsDivider: index < person.emergencyContacts.count - 1) {
                            InfoRow(
                                index == 0 ? "Emergency Contacts" : "",
                                [contact.name, contact.relationship, contact.phone]
                                    .compactMap { $0?.nilIfEmpty }.joined(separator: " · ")
                            )
                        }
                    }
                }

                if let text = person.summary.nilIfEmpty {
                    Text(text)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardSurface()
                }
            }
        }
    }

    private var gettingStarted: some View {
        HStack(spacing: 12) {
            Button {
                router.startImport()
            } label: {
                Label("Import Documents", systemImage: "arrow.down.document")
                    .frame(minWidth: 190)
            }
            .buttonStyle(.borderedProminent)

            Button {
                router.newRecord()
            } label: {
                Label("New Medical Record", systemImage: "plus")
            }
        }
        .controlSize(.extraLarge)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.top, 8)
    }

    // MARK: - Scaffolding

    private func emptyRow(_ text: LocalizedStringResource) -> some View {
        HStack {
            Text(text).foregroundStyle(Palette.secondaryText)
            Spacer(minLength: 12)
        }
    }

    /// A row that opens the record it came from, if it came from one.
    @ViewBuilder
    private func rowButton<Label: View>(_ eventID: UUID?, @ViewBuilder label: () -> Label) -> some View {
        if let eventID {
            Button { router.open(event: eventID) } label: { label().contentShape(.rect) }
                .buttonStyle(.plain)
        } else {
            label()
        }
    }

    private func section<Content: View>(
        _ title: LocalizedStringResource,
        showAll: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: Metrics.headerSpacing) {
            SectionHeader(title) {
                if let showAll {
                    Button("Show All", action: showAll)
                        .buttonStyle(.link)
                        .font(.subheadline)
                }
            }
            content()
        }
    }
}

/// Shown only when a stored original no longer matches what was imported.
/// The one place on this page allowed to raise its voice.
struct IntegrityBanner: View {
    let issues: [IntegrityIssue]

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Palette.critical)

            VStack(alignment: .leading, spacing: 3) {
                Text("\(issues.count) original files need attention")
                    .font(.body.weight(.medium))
                Text(issues.prefix(3).map(\.documentName).joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
                    .lineLimit(2)
            }

            Spacer(minLength: 0)
        }
        .padding(Metrics.cardPadding)
        .background(Palette.critical.opacity(0.06), in: .rect(cornerRadius: Metrics.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                .strokeBorder(Palette.critical.opacity(0.25), lineWidth: 1)
        }
    }
}
