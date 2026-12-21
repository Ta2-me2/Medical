import Charts
import SwiftUI

/// Lab results over time (SPEC F6, ROADMAP stage 10): every test of the person
/// on the left, the chosen one's history on the right — a chart with each
/// laboratory's own range, and the results by date.
///
/// Values are never converted: a test measured in two units is drawn as two
/// charts. Drafts are shown, marked, as on the review screen.
struct LabsView: View {
    @Environment(ArchiveStore.self) private var store
    @Environment(Router.self) private var router

    @State private var selection: String?
    @State private var query = ""
    @State private var filter: Filter = .all
    @State private var renaming: LabTestHistory?
    @State private var undo: Undo?
    @State private var dismissed: Set<String> = []

    enum Filter: String, CaseIterable, Identifiable {
        case all, outside

        var title: LocalizedStringResource { self == .all ? "All" : "Outside Range" }
        var id: String { rawValue }
    }

    struct Undo: Equatable {
        var message: String
        var previous: [UUID: String]
    }

    var body: some View {
        let tests = store.shown.labTests
        Group {
            if tests.isEmpty {
                ContentUnavailableView {
                    Label("No Lab Results Yet", systemImage: "chart.xyaxis.line")
                } description: {
                    Text("Results appear here as records with lab results are added: paste a table on the Review screen, or ask an assistant to read the forms.")
                }
            } else {
                HStack(spacing: 0) {
                    list(tests)
                        .frame(width: 300)
                    Divider()
                    detail(tests)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .background(Palette.page)
        .navigationTitle("Lab Results")
        .onAppear {
            dismissed = Set(UserDefaults.standard.stringArray(forKey: dismissedKey) ?? [])
            takePendingTest(tests)
        }
        .onChange(of: router.pendingLabTest) { _, _ in takePendingTest(tests) }
        .sheet(item: $renaming) { test in
            RenameLabTestSheet(test: test, names: store.archive.labTests.map(\.name)) { newName in
                rename(test.name, to: newName)
            }
        }
    }

    private var dismissedKey: String { LibrarySettings.dismissedLabDuplicates.key(for: store.libraryURL) }

    private func takePendingTest(_ tests: [LabTestHistory]) {
        guard let name = router.pendingLabTest else { return }
        router.pendingLabTest = nil
        selection = LabNames.key(name)
        query = ""
        filter = .all
    }

    // MARK: - The list

    private func filtered(_ tests: [LabTestHistory]) -> [LabTestHistory] {
        let words = LabNames.key(query).split(separator: " ").map(String.init)
        return tests.filter { test in
            (filter == .all || test.latest?.observation.isAbnormal == true)
                && (words.isEmpty || words.allSatisfy { word in
                    test.names.contains { LabNames.key($0).contains(word) }
                        || test.results.contains { LabNames.key($0.observation.originalName ?? "").contains(word) }
                })
        }
    }

    private func list(_ tests: [LabTestHistory]) -> some View {
        let shown = filtered(tests)
        let duplicates = store.archive.labDuplicates(dismissed: dismissed)
            .filter { duplicate in tests.contains { $0.name == duplicate.name } }
        return VStack(spacing: 0) {
            VStack(spacing: 8) {
                SearchField(text: $query, prompt: "Find a test")
                Picker("Show", selection: $filter) {
                    ForEach(Filter.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .padding(12)

            if let undo {
                undoBanner(undo)
            }
            if !duplicates.isEmpty {
                DuplicatesBanner(duplicates: duplicates) { duplicate in
                    rename(duplicate.name, to: duplicate.sameAs)
                } onDismiss: { duplicate in
                    dismissed.insert(duplicate.id)
                    UserDefaults.standard.set(Array(dismissed), forKey: dismissedKey)
                }
            }

            List(selection: $selection) {
                ForEach(shown) { test in
                    LabTestRow(test: test)
                        .tag(test.id)
                        .contextMenu {
                            Button("Rename…") { renaming = test }
                        }
                }
            }
            .listStyle(.inset)
            .overlay {
                if shown.isEmpty {
                    Text(filter == .outside ? "No latest result is outside its range." : "No test matches.")
                        .foregroundStyle(Palette.secondaryText)
                }
            }
        }
    }

    private func undoBanner(_ undo: Undo) -> some View {
        HStack(spacing: 8) {
            Text(undo.message)
                .font(.callout)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button("Undo") {
                let previous = undo.previous
                store.update { $0.restoreLabNames(previous) }
                self.undo = nil
            }
            Button {
                self.undo = nil
            } label: {
                Image(systemName: "xmark").imageScale(.small)
            }
            .buttonStyle(.plain)
            .help("Dismiss")
        }
        .padding(10)
        .background(Palette.subtleFill, in: .rect(cornerRadius: Metrics.smallRadius))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private func rename(_ name: String, to newName: String) {
        var previous: [UUID: String] = [:]
        store.update { previous = $0.renameLabTest(name, to: newName) }
        guard !previous.isEmpty else { return }
        selection = LabNames.key(newName)
        let count = previous.count
        undo = Undo(message: String(localized: "\(count) results renamed to “\(newName)”."), previous: previous)
    }

    // MARK: - One test

    @ViewBuilder
    private func detail(_ tests: [LabTestHistory]) -> some View {
        if let test = tests.first(where: { $0.id == selection }) {
            LabTestDetail(test: test) { renaming = test } onOpen: { id in
                router.open(event: id)
            }
        } else {
            ContentUnavailableView {
                Label("Choose a Test", systemImage: "chart.xyaxis.line")
            } description: {
                Text("Each result is shown with the range printed by its own laboratory.")
            }
        }
    }
}

// MARK: - A row of the list

private struct LabTestRow: View {
    let test: LabTestHistory

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(test.name)
                    .lineLimit(2)
                if let latest = test.latest {
                    let value = [latest.observation.value, latest.observation.unit].compactMap(\.self).joined(separator: " ")
                    Text([value, latest.date.medium].joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
                    .monospacedDigit()
                }
            }
            Spacer(minLength: 4)
            if test.latest?.observation.isAbnormal == true {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Palette.warning)
                    .help("The latest result is outside its range")
            }
            Sparkline(test: test)
                .frame(width: 44, height: 18)
        }
        .padding(.vertical, 2)
    }
}

/// The shape of a test's history in the list: numeric results of its newest
/// unit only — two units on one line would draw a jump that is not there.
private struct Sparkline: View {
    let test: LabTestHistory

    var body: some View {
        let unit = test.latest?.observation.unit
        let points = test.results.filter { $0.observation.unit == unit }
            .compactMap { point in LabValue.number(point.observation.value).map { (point.date.date, $0) } }
        if points.count > 1 {
            Chart(points, id: \.0) { point in
                LineMark(x: .value("Date", point.0), y: .value("Value", point.1))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(Palette.secondaryText)
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartLegend(.hidden)
        } else {
            Color.clear
        }
    }
}

// MARK: - Possible duplicates

private struct DuplicatesBanner: View {
    let duplicates: [LabDuplicate]
    var onMerge: (LabDuplicate) -> Void
    var onDismiss: (LabDuplicate) -> Void
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.merge")
                    Text("\(duplicates.count) tests may have another name")
                        .font(.callout.weight(.medium))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .imageScale(.small)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            if expanded {
                ForEach(duplicates) { duplicate in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("“\(duplicate.name)” may be “\(duplicate.sameAs)”.")
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Button("Merge") { onMerge(duplicate) }
                                .help("Renames every result of “\(duplicate.name)” to “\(duplicate.sameAs)”")
                            Button("Not the Same") { onDismiss(duplicate) }
                        }
                        .controlSize(.small)
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(10)
        .background(Palette.subtleFill, in: .rect(cornerRadius: Metrics.smallRadius))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }
}

// MARK: - One test, over time

private struct LabTestDetail: View {
    let test: LabTestHistory
    var onRename: () -> Void
    var onOpen: (UUID) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.sectionSpacing) {
                header
                ForEach(test.units, id: \.self) { unit in
                    LabChart(test: test, unit: unit)
                }
                results
            }
            .frame(maxWidth: Metrics.readableWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
            .pageInsets()
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(test.name)
                    .font(.system(size: 22, weight: .semibold))
                    .textSelection(.enabled)
                let originals = Set(test.results.compactMap(\.observation.originalName)).sorted()
                let facts = [
                    String(localized: "\(test.results.count) results"),
                    test.results.first.map { first in
                        test.results.count > 1 ? "\(first.date.medium) – \(test.latest?.date.medium ?? "")" : first.date.medium
                    },
                    test.units.count > 1 ? String(localized: "in \(test.units.count) units, not converted") : nil,
                ].compactMap(\.self)
                Text(facts.joined(separator: " · "))
                    .font(.callout)
                    .foregroundStyle(Palette.secondaryText)
                if !originals.isEmpty {
                    Text("On the forms: \(originals.joined(separator: ", "))")
                        .font(.caption)
                        .foregroundStyle(Palette.secondaryText)
                        .textSelection(.enabled)
                }
            }
            Spacer()
            Button("Rename…", action: onRename)
                .help("Renames it in every record. A name already in use merges the two.")
        }
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: Metrics.headerSpacing) {
            SectionHeader("Results")
            GroupedRows {
                ForEach(Array(test.results.reversed().enumerated()), id: \.element.id) { index, point in
                    GroupedRow(showsDivider: index < test.results.count - 1) {
                        Button {
                            onOpen(point.recordID)
                        } label: {
                            resultRow(point)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func resultRow(_ point: LabResultPoint) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(point.date.medium)
                .foregroundStyle(Palette.secondaryText)
                .monospacedDigit()
                .frame(width: 96, alignment: .leading)
            HStack(spacing: 4) {
                Text(point.observation.value)
                    .fontWeight(point.observation.isAbnormal ? .semibold : .regular)
                if let unit = point.observation.unit {
                    Text(unit).foregroundStyle(Palette.secondaryText)
                }
                if point.observation.isAbnormal {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .imageScale(.small)
                        .foregroundStyle(Palette.warning)
                        .help("Outside the reference range")
                }
            }
            .monospacedDigit()
            .frame(width: 120, alignment: .leading)
            Text(point.observation.referenceRange.map { String(localized: "range \($0)") } ?? String(localized: "no range"))
                .font(.callout)
                .foregroundStyle(Palette.secondaryText)
                .monospacedDigit()
                .frame(width: 100, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(point.recordTitle).lineLimit(1)
                if let clinic = point.clinic {
                    Text(clinic).font(.caption).foregroundStyle(Palette.secondaryText).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if point.isDraft { DraftChip() }
            Image(systemName: "chevron.right")
                .imageScale(.small)
                .foregroundStyle(Palette.tertiaryText)
        }
        .contentShape(.rect)
    }
}

/// One unit's results on a time axis. Behind each point, a bar spans the range
/// its own laboratory printed; points outside it are marked. Blood pressure is
/// drawn as two lines.
private struct LabChart: View {
    let test: LabTestHistory
    let unit: String

    private struct Point: Identifiable {
        var id: String
        var date: Date
        var value: Double
        var series: String
        var isAbnormal: Bool
        var low: Double?
        var high: Double?
    }

    private var points: [Point] {
        test.results.filter { ($0.observation.unit ?? "") == unit }.flatMap { result -> [Point] in
            let range = LabValue.range(result.observation.referenceRange)
            let base = result.observation
            if let number = LabValue.number(base.value) {
                return [Point(id: result.id.uuidString, date: result.date.date, value: number, series: test.name,
                              isAbnormal: base.isAbnormal, low: range?.low, high: range?.high)]
            }
            if let (upper, lower) = LabValue.pair(base.value) {
                return [
                    Point(id: result.id.uuidString + "s", date: result.date.date, value: upper, series: String(localized: "Systolic"), isAbnormal: base.isAbnormal),
                    Point(id: result.id.uuidString + "d", date: result.date.date, value: lower, series: String(localized: "Diastolic"), isAbnormal: base.isAbnormal),
                ]
            }
            return []
        }
    }

    var body: some View {
        let points = points
        let skipped = test.results.count { ($0.observation.unit ?? "") == unit } - Set(points.map(\.date)).count
        VStack(alignment: .leading, spacing: Metrics.headerSpacing) {
            SectionHeader(verbatim: unit.isEmpty ? String(localized: "Without a unit") : unit) {
                if skipped > 0 {
                    Text("\(skipped) not a number, in the list below")
                        .font(.caption)
                        .foregroundStyle(Palette.secondaryText)
                }
            }
            if points.isEmpty {
                Text("No numeric results to draw.")
                    .foregroundStyle(Palette.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Metrics.cardPadding)
                    .modifier(CardSurface())
            } else {
                chart(points)
                    .frame(height: 220)
                    .padding(Metrics.cardPadding)
                    .modifier(CardSurface())
            }
        }
    }

    private func chart(_ points: [Point]) -> some View {
        let values = points.map(\.value) + points.compactMap(\.low) + points.compactMap(\.high)
        let lowest = values.min() ?? 0, highest = values.max() ?? 1
        let pad = max((highest - lowest) * 0.12, abs(highest) * 0.05, 0.1)
        let domain = (lowest - pad)...(highest + pad)
        let series = Set(points.map(\.series))

        return Chart {
            ForEach(points.filter { $0.low != nil || $0.high != nil }) { point in
                RuleMark(
                    x: .value("Date", point.date),
                    yStart: .value("Low", point.low ?? domain.lowerBound),
                    yEnd: .value("High", point.high ?? domain.upperBound)
                )
                .lineStyle(StrokeStyle(lineWidth: 10, lineCap: .round))
                .foregroundStyle(Palette.complete.opacity(0.18))
            }
            ForEach(points) { point in
                LineMark(x: .value("Date", point.date), y: .value("Value", point.value), series: .value("Series", point.series))
                    .foregroundStyle(by: .value("Series", point.series))
                    .interpolationMethod(.linear)
                PointMark(x: .value("Date", point.date), y: .value("Value", point.value))
                    .foregroundStyle(point.isAbnormal ? Palette.warning : Color.accentColor)
                    .symbolSize(point.isAbnormal ? 70 : 40)
                    .annotation(position: .top, spacing: 4) {
                        if points.count <= 12 {
                            Text(point.value.formatted())
                                .font(.caption2)
                                .foregroundStyle(Palette.secondaryText)
                        }
                    }
            }
        }
        .chartYScale(domain: domain)
        .chartForegroundStyleScale(range: series.count > 1 ? [Color.accentColor, Color.accentColor.opacity(0.55)] : [Color.accentColor])
        .chartLegend(series.count > 1 ? .visible : .hidden)
        .accessibilityLabel("\(test.name) over time, \(unit)")
    }
}

// MARK: - Renaming

/// Renames a test in every record; picking a name already in use merges.
struct RenameLabTestSheet: View {
    @Environment(\.dismiss) private var dismiss
    let test: LabTestHistory
    let names: [String]
    var onRename: (String) -> Void

    @State private var name = ""

    var body: some View {
        let target = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let existing = names.first { LabNames.key($0) == LabNames.key(target) && LabNames.key($0) != test.id }
        VStack(alignment: .leading, spacing: 14) {
            Text("Rename “\(test.name)”").font(.headline)
            Text("The new name goes to \(test.results.count) results of this test, in every record of the library, checked ones too.")
                .font(.callout)
                .foregroundStyle(Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            TextField("Name", text: $name, prompt: Text("Name in English"))
                .textFieldStyle(.roundedBorder)
            Menu("Same Test as…") {
                ForEach(names.filter { LabNames.key($0) != test.id }, id: \.self) { other in
                    Button(other) { name = other }
                }
            }
            .fixedSize()
            if existing != nil {
                Label("A test with this name exists: the two become one.", systemImage: "arrow.triangle.merge")
                    .font(.callout)
                    .foregroundStyle(Palette.secondaryText)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(existing != nil ? "Merge" : "Rename") {
                    onRename(existing ?? target)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(target.isEmpty || target == test.name)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear { name = test.name }
    }
}
