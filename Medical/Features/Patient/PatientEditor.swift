import SwiftUI

/// Editing the passport page.
///
/// Works on a copy and commits once, so a half-finished edit can always be
/// abandoned. For a page that other people may read in an emergency, a
/// cancellable edit matters more than a live-updating one.
struct PatientEditor: View {
    @Environment(\.dismiss) private var dismiss

    @State private var draft: Person
    @State private var languagesText: String
    @State private var heightText: String
    @State private var weightText: String
    @State private var hasDateOfBirth: Bool
    @State private var dateOfBirth: Date
    /// Typed into a list's field and not added yet. Kept here, not in the
    /// list, so Save takes it too: whoever typed "Penicillin" and pressed Save
    /// meant it.
    @State private var pending = Pending()

    private struct Pending: Equatable {
        var alert = "", allergy = "", condition = "", contact = ""
    }

    private let original: Person

    private let onSave: (Person) -> Void
    private let title: LocalizedStringResource
    private let saveTitle: LocalizedStringResource
    private let removal: Removal?

    @State private var isConfirmingRemoval = false

    /// Taking the person out of the library, offered at the foot of the sheet
    /// as Words offers deleting a language: where their profile is, not hidden
    /// in a menu. `message` says what happens to their records.
    struct Removal {
        let name: String
        let message: String
        let perform: () -> Void
    }

    /// Also adds someone new: a blank profile titled "New Person", saved with
    /// "Add Person".
    init(
        patient: Person,
        title: LocalizedStringResource = "Profile",
        saveTitle: LocalizedStringResource = "Save",
        removal: Removal? = nil,
        onSave: @escaping (Person) -> Void
    ) {
        self.title = title
        self.saveTitle = saveTitle
        self.removal = removal
        original = patient
        _draft = State(initialValue: patient)
        _languagesText = State(initialValue: patient.languages.joined(separator: ", "))
        _heightText = State(initialValue: patient.heightCM.map { String(Int($0.rounded())) } ?? "")
        _weightText = State(initialValue: patient.weightKG.map { String(format: "%g", $0) } ?? "")
        _hasDateOfBirth = State(initialValue: patient.dateOfBirth != nil)
        _dateOfBirth = State(initialValue: patient.dateOfBirth ?? Date(timeIntervalSince1970: 0))
        self.onSave = onSave
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.headline)
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 10)

            Form {
                Section {
                    TextField("Full Name", text: $draft.fullName)

                    Toggle("Date of Birth", isOn: $hasDateOfBirth)
                    if hasDateOfBirth {
                        DatePicker("Born", selection: $dateOfBirth, displayedComponents: .date)
                    }

                    // As on the person's documents: the report prints it.
                    Picker("Sex", selection: $draft.sex) {
                        Text("Not Set").tag(Person.Sex?.none)
                        Divider()
                        ForEach(Person.Sex.allCases) { sex in
                            Text(sex.title.localized("choice")).tag(Person.Sex?.some(sex))
                        }
                    }

                    TextField("Languages", text: $languagesText, prompt: Text("English, Spanish"))
                }

                Section("Vitals") {
                    Picker("Blood Type", selection: $draft.bloodType) {
                        Text("Unknown").tag(Person.BloodType?.none)
                        Divider()
                        ForEach(Person.BloodType.allCases) { type in
                            Text(type.title).tag(Person.BloodType?.some(type))
                        }
                    }
                    TextField("Height (cm)", text: $heightText)
                    TextField("Weight (kg)", text: $weightText)
                }

                Section("Medical Alerts") {
                    EditableList(
                        items: $draft.alerts,
                        pending: $pending.alert,
                        placeholder: "Pacemaker fitted 2019",
                        newItem: Self.alert,
                        label: \.text
                    )
                }

                Section("Known Allergies") {
                    EditableList(
                        items: $draft.allergies,
                        pending: $pending.allergy,
                        placeholder: "Penicillin",
                        newItem: Self.allergy,
                        label: \.substance
                    ) { allergy in
                        // A doctor reads both in the report, so neither is guessed.
                        HStack(spacing: 8) {
                            TextField("Reaction", text: Binding(
                                get: { allergy.wrappedValue.reaction ?? "" },
                                set: { allergy.wrappedValue.reaction = $0.isEmpty ? nil : $0 }
                            ), prompt: Text("Reaction, such as hives"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            Picker("Severity", selection: allergy.severity) {
                                ForEach(Allergy.Severity.allCases) { Text($0.title.localized()).tag($0) }
                            }
                            .labelsHidden()
                            .fixedSize()
                        }
                    }
                }

                Section("Chronic Conditions") {
                    EditableList(
                        items: $draft.chronicConditions,
                        pending: $pending.condition,
                        placeholder: "Asthma",
                        newItem: Self.condition,
                        label: \.name
                    )
                }

                Section("Emergency Contacts") {
                    EditableList(
                        items: $draft.emergencyContacts,
                        pending: $pending.contact,
                        placeholder: "Name, phone",
                        newItem: Self.contact,
                        label: \.name
                    )
                }

                Section("Medical Summary") {
                    TextEditor(text: $draft.summary)
                        .frame(height: 90)
                        .font(.body)
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack(spacing: 10) {
                if removal != nil {
                    Button("Remove Person…", role: .destructive) { isConfirmingRemoval = true }
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(saveTitle) { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
            .padding(16)
        }
        .frame(width: 520, height: 660)
        .holdsUnsavedInput(edited != original)
        .alert("Remove \(removal?.name ?? "")?", isPresented: $isConfirmingRemoval) {
            Button("Remove", role: .destructive) {
                removal?.perform()
                dismiss()
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text(removal?.message ?? "")
        }
    }

    private static func alert(_ text: String) -> MedicalAlert { MedicalAlert(text: text, level: .critical) }
    private static func allergy(_ text: String) -> Allergy { Allergy(substance: text) }
    private static func condition(_ text: String) -> ChronicCondition { ChronicCondition(name: text) }
    private static func contact(_ text: String) -> EmergencyContact { EmergencyContact(name: text) }

    /// The profile as Save would store it.
    private var edited: Person {
        var patient = draft
        if let text = pending.alert.nilIfEmpty { patient.alerts.append(Self.alert(text)) }
        if let text = pending.allergy.nilIfEmpty { patient.allergies.append(Self.allergy(text)) }
        if let text = pending.condition.nilIfEmpty { patient.chronicConditions.append(Self.condition(text)) }
        if let text = pending.contact.nilIfEmpty { patient.emergencyContacts.append(Self.contact(text)) }
        patient.dateOfBirth = hasDateOfBirth ? dateOfBirth : nil
        patient.languages = languagesText
            .split(separator: ",")
            .compactMap { $0.trimmingCharacters(in: .whitespaces).nilIfEmpty }
        patient.heightCM = Double(heightText.replacingOccurrences(of: ",", with: "."))
        patient.weightKG = Double(weightText.replacingOccurrences(of: ",", with: "."))
        return patient
    }

    private func save() {
        onSave(edited)
        dismiss()
    }
}

/// Add and remove rows of a simple list, without a screen of its own.
///
/// Enough for the short lists on this page. Anything that needs more structure
/// belongs to an event, not to the patient record.
struct EditableList<Item: Identifiable & Hashable, Detail: View>: View {
    @Binding var items: [Item]
    /// What is typed and not added yet.
    @Binding var pending: String
    let placeholder: LocalizedStringResource
    let newItem: (String) -> Item
    let label: KeyPath<Item, String>
    /// More about one row, under its name.
    @ViewBuilder var detail: (Binding<Item>) -> Detail

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach($items) { $item in
                let id = item.id
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(item[keyPath: label])
                        Spacer()
                        RowActionButton(help: "Remove") { items.removeAll { $0.id == id } }
                    }
                    detail($item)
                }
            }

            HStack(spacing: 6) {
                TextField("", text: $pending, prompt: Text(placeholder))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                Button("Add", action: add)
                    .disabled(pending.nilIfEmpty == nil)
            }
        }
    }

    private func add() {
        guard let text = pending.nilIfEmpty else { return }
        items.append(newItem(text))
        pending = ""
    }
}

extension EditableList where Detail == EmptyView {
    init(
        items: Binding<[Item]>, pending: Binding<String>, placeholder: LocalizedStringResource,
        newItem: @escaping (String) -> Item, label: KeyPath<Item, String>
    ) {
        self.init(items: items, pending: pending, placeholder: placeholder, newItem: newItem, label: label) { _ in EmptyView() }
    }
}
