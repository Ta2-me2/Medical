import AppKit
import SwiftUI

/// A table typed into like a spreadsheet (AUDIT А-001, SPEC F7).
///
/// Tab and Shift-Tab move along a row, Return and the arrow keys down and up a
/// column; Return (or Tab) past the last row starts a new one. ⌘V with several
/// cells on the clipboard pastes the block where the cursor is, adding rows as
/// needed. Delete removes the selected rows. Columns are as wide as what they
/// hold.
///
/// The grid owns no data: every change is handed out as it is made, by row id,
/// and the rows come back in. That is what lets the review screen write each
/// cell to the archive at once (DECISIONS п. 14).
struct SpreadsheetGrid: NSViewRepresentable {

    struct Column: Hashable {
        enum Kind: Hashable { case text, check }
        var title: String
        var kind: Kind = .text
        /// The narrowest it gets, however short its contents.
        var minWidth: CGFloat = 60
        var maxWidth: CGFloat = 320
        var placeholder: String = ""
        var monospaced = false
    }

    struct Row: Hashable {
        var id: UUID
        /// One per text column, in column order (check columns skipped).
        var cells: [String]
        /// One per check column.
        var checks: [Bool] = []
    }

    var columns: [Column]
    var rows: [Row]
    var onEdit: (_ row: UUID, _ column: Int, _ text: String) -> Void
    var onCheck: (_ row: UUID, _ column: Int, _ on: Bool) -> Void = { _, _, _ in }
    /// A block of cells at a row (nil: after the last) and text column.
    var onPaste: (_ row: Int?, _ column: Int, _ cells: [[String]]) -> Void
    var onDelete: (_ rows: [UUID]) -> Void
    /// A new empty row at the end; returns its id so typing can go on there.
    var onAddRow: () -> UUID?

    static let rowHeight: CGFloat = 24

    /// What the grid needs in height to show every row without scrolling.
    static func height(rows: Int) -> CGFloat {
        CGFloat(max(rows, 1)) * (rowHeight + 2) + 28
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let table = GridTableView()
        table.coordinator = context.coordinator
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.allowsColumnReordering = false
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.rowHeight = Self.rowHeight
        table.intercellSpacing = NSSize(width: 6, height: 2)
        table.gridStyleMask = [.solidVerticalGridLineMask]
        table.style = .plain
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.focusRingType = .none

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = false
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        scroll.drawsBackground = false
        context.coordinator.table = table
        context.coordinator.apply(self, force: true)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.apply(self, force: false)
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
        var grid: SpreadsheetGrid
        weak var table: GridTableView?
        /// The rows as last shown, with the edits typed since.
        private var rows: [Row] = []
        private var columns: [Column] = []
        /// Where typing goes on after the rows come back: a row just added.
        private var pendingEdit: (row: UUID, column: Int)?
        /// The cell being typed in.
        private(set) var editing: (row: Int, column: Int)?
        /// The column the cursor was last in, for a paste with nothing editing.
        var lastColumn = 0

        init(_ grid: SpreadsheetGrid) { self.grid = grid }

        /// The text column a table column shows, or nil for a check column.
        func textIndex(ofColumn column: Int) -> Int? {
            guard columns.indices.contains(column), columns[column].kind == .text else { return nil }
            return columns[..<column].count { $0.kind == .text }
        }

        func checkIndex(ofColumn column: Int) -> Int? {
            guard columns.indices.contains(column), columns[column].kind == .check else { return nil }
            return columns[..<column].count { $0.kind == .check }
        }

        func apply(_ grid: SpreadsheetGrid, force: Bool) {
            self.grid = grid
            guard let table else { return }
            if force || grid.columns != columns {
                columns = grid.columns
                for column in table.tableColumns { table.removeTableColumn(column) }
                for (index, column) in columns.enumerated() {
                    let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("c\(index)"))
                    tableColumn.title = column.kind == .check ? "" : column.title
                    tableColumn.headerToolTip = column.title
                    if column.kind == .check {
                        tableColumn.headerCell.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: column.title)
                    }
                    table.addTableColumn(tableColumn)
                }
            }
            guard force || grid.rows != rows else { return }
            let sameShape = grid.rows.map(\.id) == rows.map(\.id)
            rows = grid.rows
            if let editing, sameShape {
                // Typing goes on: refresh every other row, leave this one be.
                let others = IndexSet(rows.indices).subtracting([editing.row])
                table.reloadData(forRowIndexes: others, columnIndexes: IndexSet(columns.indices))
            } else {
                table.reloadData()
            }
            sizeColumns()
            if let pending = pendingEdit, let row = rows.firstIndex(where: { $0.id == pending.row }) {
                pendingEdit = nil
                DispatchQueue.main.async { [weak self] in self?.beginEditing(row: row, column: pending.column) }
            }
        }

        /// As wide as the widest cell, within the column's bounds; the first
        /// text column takes what is left.
        private func sizeColumns() {
            guard let table else { return }
            let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
            for (index, column) in columns.enumerated() {
                let tableColumn = table.tableColumns[index]
                if column.kind == .check {
                    tableColumn.width = 22; tableColumn.minWidth = 22; tableColumn.maxWidth = 22
                    continue
                }
                let text = textIndex(ofColumn: index) ?? 0
                let samples = [column.title, column.placeholder] + rows.map { $0.cells.indices.contains(text) ? $0.cells[text] : "" }
                let widest = samples.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
                tableColumn.minWidth = column.minWidth
                tableColumn.maxWidth = column.maxWidth
                tableColumn.width = min(max(widest + 18, column.minWidth), column.maxWidth)
            }
        }

        // MARK: Data

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let tableColumn, let column = tableView.tableColumns.firstIndex(of: tableColumn), rows.indices.contains(row) else { return nil }
            if let check = checkIndex(ofColumn: column) {
                let box = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggled(_:)))
                box.state = rows[row].checks.indices.contains(check) && rows[row].checks[check] ? .on : .off
                box.tag = row * 100 + column
                box.toolTip = columns[column].title
                return box
            }
            let text = textIndex(ofColumn: column) ?? 0
            let field = GridCellField()
            field.isBordered = false
            field.drawsBackground = false
            field.isEditable = true
            field.lineBreakMode = .byTruncatingTail
            field.cell?.usesSingleLineMode = true
            field.font = columns[column].monospaced
                ? .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
                : .systemFont(ofSize: NSFont.systemFontSize)
            field.placeholderString = columns[column].placeholder
            field.stringValue = rows[row].cells.indices.contains(text) ? rows[row].cells[text] : ""
            field.delegate = self
            field.tag = row * 100 + column
            field.toolTip = field.stringValue.count > 24 ? field.stringValue : nil
            return field
        }

        @objc private func toggled(_ sender: NSButton) {
            let row = sender.tag / 100, column = sender.tag % 100
            guard rows.indices.contains(row), let check = checkIndex(ofColumn: column) else { return }
            while rows[row].checks.count <= check { rows[row].checks.append(false) }
            rows[row].checks[check] = sender.state == .on
            grid.onCheck(rows[row].id, check, sender.state == .on)
        }

        // MARK: Typing

        func controlTextDidBeginEditing(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            editing = (field.tag / 100, field.tag % 100)
            lastColumn = field.tag % 100
        }

        /// Every keystroke is written: a click on a button elsewhere does not
        /// end typing, and nothing typed may be lost.
        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            let row = field.tag / 100, column = field.tag % 100
            guard rows.indices.contains(row), let text = textIndex(ofColumn: column) else { return }
            while rows[row].cells.count <= text { rows[row].cells.append("") }
            rows[row].cells[text] = field.stringValue
            grid.onEdit(rows[row].id, text, field.stringValue)
        }

        func controlTextDidEndEditing(_ note: Notification) {
            editing = nil
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            let row = control.tag / 100, column = control.tag % 100
            switch selector {
            case #selector(NSResponder.insertTab(_:)):
                move(fromRow: row, column: column, by: 1); return true
            case #selector(NSResponder.insertBacktab(_:)):
                move(fromRow: row, column: column, by: -1); return true
            case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.moveDown(_:)):
                down(fromRow: row, column: column, adding: selector == #selector(NSResponder.insertNewline(_:))); return true
            case #selector(NSResponder.moveUp(_:)):
                if row > 0 { beginEditing(row: row - 1, column: column) }
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                table?.window?.makeFirstResponder(table); return true
            default:
                return false
            }
        }

        private var textColumns: [Int] { columns.indices.filter { columns[$0].kind == .text } }

        private func move(fromRow row: Int, column: Int, by step: Int) {
            let order = textColumns
            guard let position = order.firstIndex(of: column) else { return }
            let next = position + step
            if order.indices.contains(next) {
                beginEditing(row: row, column: order[next])
            } else if step > 0 {
                down(fromRow: row, column: order.first ?? 0, adding: true)
            } else if row > 0, let last = order.last {
                beginEditing(row: row - 1, column: last)
            }
        }

        private func down(fromRow row: Int, column: Int, adding: Bool) {
            if row + 1 < rows.count {
                beginEditing(row: row + 1, column: column)
            } else if adding, let id = grid.onAddRow() {
                pendingEdit = (id, textColumns.first ?? 0)
                table?.window?.makeFirstResponder(table)
            }
        }

        func beginEditing(row: Int, column: Int) {
            guard let table, rows.indices.contains(row), columns.indices.contains(column) else { return }
            table.selectRowIndexes([row], byExtendingSelection: false)
            table.scrollRowToVisible(row)
            table.editColumn(column, row: row, with: nil, select: true)
        }

        // MARK: Paste and delete

        /// A clipboard of one cell is ordinary text and goes into the field;
        /// more than one is a block for the grid.
        func pasteBlock(force: Bool) -> Bool {
            guard let text = NSPasteboard.general.string(forType: .string) else { return false }
            let block = PastedLabResults.rows(text)
            guard force || block.count > 1 || (block.first?.count ?? 0) > 1 else { return false }
            guard let table else { return false }
            let row = editing?.row ?? (table.selectedRow >= 0 ? table.selectedRow : nil)
            let column = textIndex(ofColumn: editing?.column ?? lastColumn) ?? 0
            table.window?.makeFirstResponder(table)
            grid.onPaste(row, column, block)
            return true
        }

        func deleteSelected() {
            guard let table else { return }
            let ids = table.selectedRowIndexes.compactMap { rows.indices.contains($0) ? rows[$0].id : nil }
            guard !ids.isEmpty else { return }
            grid.onDelete(ids)
        }
    }
}

/// The table: pastes blocks and deletes rows.
final class GridTableView: NSTableView {
    weak var coordinator: SpreadsheetGrid.Coordinator?

    /// ⌘V while a cell is being typed in reaches the field editor, not the
    /// table; a block of cells is caught here first.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "v",
           let responder = window?.firstResponder as? NSView, responder.isDescendant(of: self),
           coordinator?.pasteBlock(force: false) == true {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    @objc func paste(_ sender: Any?) {
        _ = coordinator?.pasteBlock(force: true)
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)) { return NSPasteboard.general.string(forType: .string) != nil }
        if item.action == #selector(delete(_:)) { return selectedRow >= 0 }
        return super.validateUserInterfaceItem(item)
    }

    @objc func delete(_ sender: Any?) { coordinator?.deleteSelected() }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 51, 117: // delete, forward delete
            coordinator?.deleteSelected()
        case 36, 76: // return, enter: type in the selected row
            if selectedRow >= 0 { coordinator?.beginEditing(row: selectedRow, column: firstTextColumn) }
        default:
            super.keyDown(with: event)
        }
    }

    private var firstTextColumn: Int {
        guard let coordinator else { return 0 }
        return tableColumns.indices.first { coordinator.textIndex(ofColumn: $0) != nil } ?? 0
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let row = self.row(at: point)
        if row >= 0, !selectedRowIndexes.contains(row) { selectRowIndexes([row], byExtendingSelection: false) }
        let menu = NSMenu()
        menu.addItem(withTitle: String(localized: "Paste"), action: #selector(paste(_:)), keyEquivalent: "")
        if selectedRow >= 0 {
            let count = selectedRowIndexes.count
            menu.addItem(withTitle: String(localized: "Delete \(count) Rows"), action: #selector(delete(_:)), keyEquivalent: "")
        }
        return menu
    }
}

/// A cell's text field. Clicking a cell starts typing in it at once, as in
/// Numbers, rather than first selecting the row.
final class GridCellField: NSTextField {
    override var acceptsFirstResponder: Bool { true }
    override func mouseDown(with event: NSEvent) {
        if let table = superview?.superview?.superview as? NSTableView ?? enclosingTable {
            let row = table.row(for: self), column = table.column(for: self)
            if row >= 0, column >= 0 {
                table.selectRowIndexes([row], byExtendingSelection: false)
                table.editColumn(column, row: row, with: event, select: false)
                return
            }
        }
        super.mouseDown(with: event)
    }

    private var enclosingTable: NSTableView? {
        var view = superview
        while let current = view, !(current is NSTableView) { view = current.superview }
        return view as? NSTableView
    }
}
