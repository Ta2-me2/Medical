import SwiftUI

/// The standard macOS sidebar: whose history this is, then the places it can
/// be looked at from (SPEC §4).
struct Sidebar: View {
    @Environment(ArchiveStore.self) private var store
    @Environment(LibraryActions.self) private var library
    @Bindable var router: Router

    var body: some View {
        // Read once per draw: every badge below is the chosen person's.
        let shown = store.shown

        List(selection: $router.selection) {
            Section {
                PersonSwitcher(router: router)
                    .padding(.vertical, 2)
            }

            Section {
                ForEach(SidebarItem.mainItems) { item in
                    Label(item.title, systemImage: item.symbol)
                        .badge(badge(for: item, in: shown))
                        .tag(item)
                }
            }

            // Not a view of the archive, so apart from them, but in plain
            // sight: nobody looks for what they do not know is there.
            Section {
                Label(SidebarItem.assistants.title, systemImage: SidebarItem.assistants.symbol)
                    .tag(SidebarItem.assistants)
            }
        }
        .listStyle(.sidebar)
        .toolbar {
            // Beside the sidebar toggle, where the window's own controls live
            // rather than the archive's.
            ToolbarItem(id: "sidebar.appearance", placement: .navigation) {
                AppearanceMenu()
            }
        }
        .navigationSplitViewColumnWidth(
            min: Metrics.sidebarMin,
            ideal: Metrics.sidebarIdeal,
            max: Metrics.sidebarMax
        )
        .safeAreaInset(edge: .bottom, spacing: 0) {
            SaveIndicator(state: store.saveState, activity: library.activity)
        }
    }

    /// Backlogs only: what waits to be read, and what waits to be checked.
    private func badge(for item: SidebarItem, in archive: Archive) -> Int {
        switch item {
        case .documents: archive.inboxCount
        case .review: archive.draftCount + archive.proposalCount
        default: 0
        }
    }
}

/// Whose history the window shows (SPEC F1).
///
/// Always a menu, as the language switcher in Words is, so adding someone is in
/// plain sight even while the library holds one person: the chevrons say "there
/// is more here". Inside: the people, each with what waits for them, then
/// editing the one shown and adding someone. Removing a person is at the foot
/// of their profile sheet, where Words puts deleting a language.
struct PersonSwitcher: View {
    @Environment(ArchiveStore.self) private var store
    @Bindable var router: Router

    @State private var isHovering = false

    var body: some View {
        let people = store.archive.people
        let person = store.person

        Menu {
            if people.count > 1 {
                Picker("Person", selection: Binding(
                    get: { person.id },
                    set: { choose($0) }
                )) {
                    ForEach(people) { candidate in
                        Text(menuTitle(for: candidate)).tag(candidate.id)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()

                Divider()
            }

            Button("Edit \(person.shownName)…") { router.editingPersonID = person.id }
            Button("Add Person…") { router.isAddingPerson = true }
        } label: {
            HStack(spacing: 9) {
                PatientAvatar(patient: person, url: store.avatarURL(for: person))
                VStack(alignment: .leading, spacing: 1) {
                    Text(person.shownName)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    Text(people.count > 1 ? "\(people.count) people" : "Medical Archive")
                        .font(.caption)
                        .foregroundStyle(Palette.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down")
                    .imageScale(.small)
                    .foregroundStyle(Palette.secondaryText)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(.rect(cornerRadius: Metrics.smallRadius, style: .continuous))
            .background {
                RoundedRectangle(cornerRadius: Metrics.smallRadius, style: .continuous)
                    .fill(Palette.selection.opacity(isHovering ? 0.08 : 0))
            }
            // One element for VoiceOver: "Lily Appleseed, 2 people".
            .accessibilityElement(children: .combine)
        }
        // `.button`, not `.borderlessButton`: the borderless style draws only
        // the first element of a label (Words found this the hard way).
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .animation(.easeOut(duration: 0.15), value: isHovering)
        .onHover { isHovering = $0 }
        .help("Switch person, edit or add one")
    }

    /// `Anna: 2 waiting`: what waits for someone not on screen is the reason
    /// to switch to them.
    private func menuTitle(for candidate: Person) -> String {
        let backlog = store.archive.backlog(of: candidate.id)
        let waiting = backlog.drafts + backlog.unprocessed + store.archive.focused(on: candidate.id).proposalCount
        return waiting > 0 ? String(localized: "\(candidate.shownName): \(waiting) waiting") : candidate.shownName
    }

    private func choose(_ id: UUID) {
        guard id != store.person.id else { return }
        store.selectedPersonID = id
        router.reviewedDraftID = nil
        router.path.removeAll()
    }
}

/// A single quiet line telling the owner their archive is written to disk.
///
/// A local-first archive has no cloud spinner to reassure anyone, so it says so
/// itself — and stays silent once everything is saved.
struct SaveIndicator: View {
    let state: ArchiveStore.SaveState
    /// Something longer than a save: a backup, a restore, a check.
    var activity: String?

    var body: some View {
        Group {
            switch state {
            case .saved:
                if let activity { label(activity, symbol: "arrow.clockwise", tint: Palette.secondaryText) }
            case .pending, .saving:
                label(String(localized: "Saving…"), symbol: "arrow.clockwise", tint: Palette.secondaryText)
            case .failed(let message):
                label(message, symbol: "exclamationmark.triangle.fill", tint: Palette.critical)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: state)
    }

    private func label(_ text: String, symbol: String, tint: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .imageScale(.small)
            Text(text)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .font(.caption)
        .foregroundStyle(tint)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}
