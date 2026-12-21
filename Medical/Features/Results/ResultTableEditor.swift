import SwiftUI

/// Typing a table out of a scanned form.
///
/// The columns are the owner's to choose. Presets exist because most tables are
/// one of three shapes and nobody should have to build a lab report's header by
/// hand every time — but any of them can be renamed or thrown away.
struct ResultTableEditor: View {
    @Environment(\.dismiss) private var dismiss

    @State private var table: ResultTable
    private let original: ResultTable
    private let onSave: (ResultTable) -> Void

    init(table: ResultTable, onSave: @escaping (ResultTable) -> Void) {
        _table = State(initialValue: table)
        original = table
        self.onSave = onSave
    }

    /// Column sets that cover most of what a personal archive contains.
    private static let presets: [(name: LocalizedStringResource, columns: [String])] = [
        ("Laboratory", ["Test", "Result", "Reference"]),
        ("Measurements", ["Measure", "Value", "Unit"]),
        ("Findings", ["Finding", "Detail"]),
    ]

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
            Divider()
            footer
        }
        .frame(width: 780, height: 640)
        .background(Palette.page)
        .holdsUnsavedInput(table != original)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("Result Table").font(.headline)
            Spacer()
            Menu {
                ForEach(Array(Self.presets.enumerated()), id: \.offset) { _, preset in
                    Button(preset.name) { applyPreset(preset.columns) }
                }
            } label: {
                Label("Columns", systemImage: "tablecells")
            }
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Title").font(.caption).foregroundStyle(Palette.secondaryText)
                    TextField("", text: $table.title, prompt: Text("Complete blood count"))
                        .textFieldStyle(.roundedBorder)
                }

                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader("Columns") {
                        Button("Add Column") { table.addColumn() }
                            .buttonStyle(.link)
                            .font(.subheadline)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(table.columns.indices), id: \.self) { index in
                                HStack(spacing: 4) {
                                    TextField("", text: binding(forColumn: index), prompt: Text("Column"))
                                        .textFieldStyle(.roundedBorder)
                                        .frame(width: 130)
                                    RowActionButton(help: "Remove this column") { table.removeColumn(at: index) }
                                    .disabled(table.columns.count <= 1)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader("Rows") {
                        Button("Add Row") { table.addRow() }
                            .buttonStyle(.link)
                            .font(.subheadline)
                    }

                    grid
                    Text("Tab and Return move on, ⌘V pastes a block of cells where the cursor is, Delete removes the selected rows.")
                        .font(.caption)
                        .foregroundStyle(Palette.secondaryText)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Note").font(.caption).foregroundStyle(Palette.secondaryText)
                    TextField(
                        "",
                        text: Binding(get: { table.note ?? "" }, set: { table.note = $0.nilIfEmpty }),
                        prompt: Text("Units, laboratory, original language")
                    )
                    .textFieldStyle(.roundedBorder)
                }
            }
            .padding(20)
        }
    }

    private var footer: some View {
        HStack {
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }
            Button("Save") {
                table.squareUp()
                table.rows.removeAll(where: \.isBlank)
                onSave(table)
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .disabled(table.columns.isEmpty)
        }
        .controlSize(.large)
        .padding(16)
    }

    // MARK: - The grid (AUDIT А-001)

    private var grid: some View {
        var columns = table.columns.map { SpreadsheetGrid.Column(title: $0.nilIfEmpty ?? String(localized: "Column"), minWidth: 80, maxWidth: 300) }
        // Marked by hand: reference ranges vary by laboratory and by patient,
        // so the app has no business deciding this.
        columns.append(.init(title: String(localized: "Outside the reference range"), kind: .check))
        let rows = table.rows.map { row in
            SpreadsheetGrid.Row(
                id: row.id,
                cells: table.columns.indices.map { row.cells.indices.contains($0) ? row.cells[$0] : "" },
                checks: [row.isAbnormal]
            )
        }
        return SpreadsheetGrid(
            columns: columns,
            rows: rows,
            onEdit: { id, column, text in
                guard let index = table.rows.firstIndex(where: { $0.id == id }) else { return }
                while table.rows[index].cells.count <= column { table.rows[index].cells.append("") }
                table.rows[index].cells[column] = text
            },
            onCheck: { id, _, on in
                if let index = table.rows.firstIndex(where: { $0.id == id }) { table.rows[index].isAbnormal = on }
            },
            onPaste: { row, column, block in table.paste(block, row: row, column: column) },
            onDelete: { ids in table.rows.removeAll { ids.contains($0.id) } },
            onAddRow: {
                table.addRow()
                return table.rows.last?.id
            }
        )
        .frame(height: SpreadsheetGrid.height(rows: table.rows.count))
    }

    // MARK: - Bindings

    private func binding(forColumn index: Int) -> Binding<String> {
        Binding(
            get: { table.columns.indices.contains(index) ? table.columns[index] : "" },
            set: { if table.columns.indices.contains(index) { table.columns[index] = $0 } }
        )
    }

    private func applyPreset(_ columns: [String]) {
        table.columns = columns
        table.squareUp()
    }
}
