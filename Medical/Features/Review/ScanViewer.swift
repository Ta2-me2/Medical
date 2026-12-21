import PDFKit
import SwiftUI

/// The left half of the review screen: the document the record is read from.
///
/// PDFKit rather than Quick Look, because checking a record means moving
/// between pages and zooming into a value, and PDFKit gives page numbers,
/// zoom and text selection for scans and PDFs alike — an image is shown as a
/// one-page document. A record citing several documents shows one at a time,
/// with a switcher above it; a citation of some pages opens at the first.
struct ScanPane: View {
    @Environment(ArchiveStore.self) private var store

    let attachments: [AttachedDocument]
    var onAttachFromLibrary: () -> Void
    var onImport: () -> Void

    @State private var selectedID: UUID?
    @State private var viewer = ScanViewerState()

    private var selected: AttachedDocument? {
        attachments.first { $0.id == selectedID } ?? attachments.first
    }

    var body: some View {
        VStack(spacing: 0) {
            if let selected {
                bar(for: selected)
                Divider()
                ScanView(url: store.fileURL(for: selected.document), firstPage: selected.reference.pages.pageNumbers.first, state: viewer)
                    .id(selected.id)
            } else {
                ContentUnavailableView {
                    Label("No Document", systemImage: "doc.viewfinder")
                } description: {
                    Text("Attach the scan this record is written from, and it appears here beside the fields.")
                } actions: {
                    Button("Attach from Library…", action: onAttachFromLibrary)
                    Button("Import a File…", action: onImport)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Palette.page)
        .onChange(of: attachments.map(\.id)) { _, ids in
            if let selectedID, !ids.contains(selectedID) { self.selectedID = nil }
        }
    }

    private func bar(for current: AttachedDocument) -> some View {
        HStack(spacing: 10) {
            if attachments.count > 1 {
                Picker("Document", selection: Binding(get: { current.id }, set: { selectedID = $0 })) {
                    ForEach(attachments) { attachment in
                        Text(attachment.document.displayName).tag(attachment.id)
                    }
                }
                .labelsHidden()
                .fixedSize()
            } else {
                Label(current.document.displayName, systemImage: current.document.kind.symbol)
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            if !current.reference.pages.isWholeDocument {
                Text(current.reference.pages.localizedText)
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if viewer.pageCount > 1 {
                Text("\(viewer.pageIndex + 1) of \(viewer.pageCount)")
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
                    .monospacedDigit()
                ControlGroup {
                    Button { viewer.go(by: -1) } label: { Label("Previous Page", systemImage: "chevron.up").labelStyle(.iconOnly) }
                        .disabled(viewer.pageIndex == 0)
                    Button { viewer.go(by: 1) } label: { Label("Next Page", systemImage: "chevron.down").labelStyle(.iconOnly) }
                        .disabled(viewer.pageIndex + 1 >= viewer.pageCount)
                }
                .fixedSize()
            }

            ControlGroup {
                Button { viewer.zoom(in: false) } label: { Label("Zoom Out", systemImage: "minus.magnifyingglass").labelStyle(.iconOnly) }
                Button { viewer.fit() } label: { Label("Fit", systemImage: "arrow.up.left.and.down.right.magnifyingglass").labelStyle(.iconOnly) }
                Button { viewer.zoom(in: true) } label: { Label("Zoom In", systemImage: "plus.magnifyingglass").labelStyle(.iconOnly) }
            }
            .fixedSize()

            Button {
                NSWorkspace.shared.open(store.fileURL(for: current.document))
            } label: {
                Label("Open in Preview", systemImage: "arrow.up.forward.app")
                    .labelStyle(.iconOnly)
            }
            .help("Open in the default app")
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

/// Page and zoom of the scan on screen, for the controls above it.
@Observable
final class ScanViewerState {
    fileprivate weak var view: PDFView?
    var pageIndex = 0
    var pageCount = 0

    func go(by step: Int) {
        guard let view, let document = view.document else { return }
        let index = min(max(pageIndex + step, 0), document.pageCount - 1)
        if let page = document.page(at: index) { view.go(to: page) }
    }

    func zoom(in zoomIn: Bool) {
        guard let view else { return }
        zoomIn ? view.zoomIn(nil) : view.zoomOut(nil)
    }

    func fit() {
        guard let view else { return }
        view.autoScales = true
    }

    fileprivate func sync() {
        guard let view, let document = view.document else {
            pageCount = 0
            pageIndex = 0
            return
        }
        pageCount = document.pageCount
        if let page = view.currentPage { pageIndex = document.index(for: page) }
    }
}

/// PDFKit's view, holding the original as a document: a PDF as it is, an
/// image as pages (several for a multi-page TIFF).
struct ScanView: NSViewRepresentable {
    let url: URL
    var firstPage: Int?
    let state: ScanViewerState

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.backgroundColor = .windowBackgroundColor
        view.document = Self.document(at: url)
        state.view = view
        context.coordinator.observe(view)
        if let firstPage, firstPage > 1, let page = view.document?.page(at: firstPage - 1) {
            // After layout, or PDFKit scrolls back to the top.
            DispatchQueue.main.async { view.go(to: page) }
        }
        state.sync()
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        state.view = view
    }

    func makeCoordinator() -> Coordinator { Coordinator(state: state) }

    final class Coordinator: NSObject {
        let state: ScanViewerState

        init(state: ScanViewerState) { self.state = state }

        /// Selector-based, so the centre drops it with the coordinator.
        func observe(_ view: PDFView) {
            NotificationCenter.default.addObserver(self, selector: #selector(pageChanged), name: .PDFViewPageChanged, object: view)
        }

        @objc private func pageChanged(_ notification: Notification) {
            state.sync()
        }
    }

    static func document(at url: URL) -> PDFDocument? {
        if let pdf = PDFDocument(url: url) { return pdf }
        guard let image = NSImage(contentsOf: url) else { return nil }
        let document = PDFDocument()
        let frames = image.representations.compactMap { $0 as? NSBitmapImageRep }
        if frames.count > 1 {
            for (index, frame) in frames.enumerated() {
                let page = NSImage(size: frame.size)
                page.addRepresentation(frame)
                if let pdfPage = PDFPage(image: page) { document.insert(pdfPage, at: index) }
            }
        } else if let page = PDFPage(image: image) {
            document.insert(page, at: 0)
        }
        return document.pageCount > 0 ? document : nil
    }
}
