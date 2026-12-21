import AppKit
import SwiftUI

/// Getting pages from an iPhone into the inbox (SPEC F2, DECISIONS п. 17).
///
/// Three ways, one sheet: the incoming folder (watched while the library is
/// open), the iPhone side of it (Files or a shortcut that saves into that
/// folder), and Continuity Camera from the File menu when the phone is near.
///
/// No `Toggle` here: one anywhere in the window disables the Continuity Camera
/// items in the File menu (SPEC sources, п. 8), so the choice is a radio group.
struct IncomingSetupSheet: View {
    @Environment(ArchiveStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var isChoosingFolder = false

    private enum Option: Hashable { case off, iCloudDrive, folder }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Add from iPhone")
                    .font(.title2.weight(.semibold))
                Text("Photograph a paper at the doctor's and it is waiting in Documents when you open Medical.")
                    .font(.callout)
                    .foregroundStyle(Palette.secondaryText)
            }
            .padding(Metrics.cardPadding + 4)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.sectionSpacing - 6) {
                    folderSection
                    iPhoneSection
                    nearbySection
                }
                .padding(Metrics.cardPadding + 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()

            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(Metrics.cardPadding)
        }
        .frame(width: 560, height: 620)
        .background(Palette.page)
        .fileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { store.setIncomingFolder(.folder(url)) }
        }
    }

    // MARK: - The folder

    private var choice: IncomingFolder.Choice { IncomingFolder.choice(for: store.libraryURL) }

    private var option: Binding<Option> {
        Binding(
            get: {
                switch choice {
                case .off: .off
                case .iCloudDrive: .iCloudDrive
                case .folder: .folder
                }
            },
            set: { newValue in
                switch newValue {
                case .off: store.setIncomingFolder(.off)
                case .iCloudDrive: store.setIncomingFolder(.iCloudDrive)
                case .folder: isChoosingFolder = true
                }
            }
        )
    }

    private var folderSection: some View {
        VStack(alignment: .leading, spacing: Metrics.headerSpacing) {
            Text("Incoming Folder")
                .font(.headline)

            if let override = IncomingFolder.override {
                Label("This run watches \(override.path(percentEncoded: false)) (MEDICAL_INCOMING).", systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(Palette.secondaryText)
            } else {
                Picker("Watch", selection: option) {
                    Text("Off").tag(Option.off)
                    Text("iCloud Drive › \(IncomingFolder.defaultName)").tag(Option.iCloudDrive)
                        .disabled(IncomingFolder.iCloudDrive == nil)
                    Text(otherFolderTitle).tag(Option.folder)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
            }

            status
        }
    }

    private var otherFolderTitle: String {
        if case .folder(let url) = choice { return String(localized: "Other Folder: \(url.lastPathComponent)…") }
        return String(localized: "Other Folder…")
    }

    @ViewBuilder
    private var status: some View {
        let incoming = store.incoming
        if let problem = incoming.unavailable {
            Label(problem, systemImage: "exclamationmark.triangle.fill")
                .labelStyle(.tone(Palette.warning))
                .font(.callout)
        } else if let folder = incoming.folder {
            VStack(alignment: .leading, spacing: 6) {
                Text("New PDFs and photos in “\(folder.lastPathComponent)” arrive in Documents within seconds while Medical is open, and when it opens. Medical keeps its own copy and moves the file to the Trash, so the folder only holds what has not arrived yet.")
                    .font(.callout)
                    .foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if incoming.waiting > 0 {
                    Text("\(incoming.waiting) files are still arriving.")
                        .font(.callout)
                }
                if !incoming.ignored.isEmpty {
                    Text("Left in the folder, not a PDF or a picture: \(incoming.ignored.prefix(3).joined(separator: ", ")).")
                        .font(.callout)
                        .foregroundStyle(Palette.secondaryText)
                }
                ForEach(incoming.failures, id: \.filename) { failure in
                    Label("\(failure.filename): \(failure.reason)", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .labelStyle(.tone(Palette.warning))
                }
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([folder])
                }
            }
        } else {
            Text("Nothing is watched. Choose iCloud Drive to use the folder from an iPhone: Medical makes “\(IncomingFolder.defaultName)” there.")
                .font(.callout)
                .foregroundStyle(Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - The iPhone

    private var iPhoneSection: some View {
        VStack(alignment: .leading, spacing: Metrics.headerSpacing) {
            Text("On iPhone")
                .font(.headline)
            Text("Without setting anything up:")
                .font(.callout.weight(.medium))
            Steps([
                "Open Files, then iCloud Drive › \(IncomingFolder.defaultName).",
                "Tap ••• and choose Scan Documents.",
                "Scan the pages and tap Save.",
            ])
            Text("Or make a shortcut once, for the Home Screen:")
                .font(.callout.weight(.medium))
                .padding(.top, 4)
            Steps([
                "In Shortcuts, tap + and add the action Scan Documents (or Take Photo).",
                "Add Save File. Turn off Ask Where to Save and choose iCloud Drive › \(IncomingFolder.defaultName).",
                "Name it “To Medical”, then Share › Add to Home Screen.",
            ])
            Text("To send photos and PDFs from other apps, turn on Show in Share Sheet in the shortcut's details, for Images and PDFs.")
                .font(.callout)
                .foregroundStyle(Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var nearbySection: some View {
        VStack(alignment: .leading, spacing: Metrics.headerSpacing) {
            Text("iPhone Near This Mac")
                .font(.headline)
            Text("File › Import from iPhone or iPad › Scan Documents or Take Photo. The page goes to Documents for \(store.person.shownName). Needs the same Apple Account on both, with Wi-Fi and Bluetooth on.")
                .font(.callout)
                .foregroundStyle(Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Numbered steps, a short list read once.
private struct Steps: View {
    let steps: [LocalizedStringResource]

    init(_ steps: [LocalizedStringResource]) { self.steps = steps }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(index + 1).")
                        .monospacedDigit()
                        .foregroundStyle(Palette.secondaryText)
                    Text(step)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.callout)
            }
        }
    }
}
