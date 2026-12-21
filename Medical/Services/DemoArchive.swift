import Foundation

/// Fills a brand-new library with the made-up history of a family of two
/// (SPEC F15): John Appleseed and his daughter Lily.
///
/// Runs once, only when the archive is genuinely empty, so nothing is ever
/// added on top of real records. To look at it again, open an empty folder with
/// `MEDICAL_LIBRARY` and `-didSeedSampleArchive NO` (CLAUDE.md).
///
/// Everything here is invented, and the phone numbers come from the range set
/// aside for fiction: sample data goes out with the application to anyone who
/// builds it, so it must belong to nobody. Dates are counted back from today,
/// so "what's due" stays due however old the application is.
enum DemoArchive {

    private static let seededKey = "didSeedSampleArchive"

    static func seedIfNeeded(into store: ArchiveStore) async {
        guard store.loadState == .ready,
              store.archive.isEmpty,
              !UserDefaults.standard.bool(forKey: Self.seededKey)
        else { return }

        UserDefaults.standard.set(true, forKey: Self.seededKey)
        await fill(store)
    }

    /// Writes the papers into the library the way an import would — real PDFs,
    /// hashed — and then the records that cite them.
    static func fill(_ store: ArchiveStore, now: Date = .now) async {
        let family = DemoFamily(now: now)
        var archive = family.archive
        for paper in family.papers {
            guard var document = await write(paper, to: store) else { continue }
            document.personIDs = [paper.personID]
            document.isArchived = paper.isSetAside
            document.importedAt = paper.date.map { min($0.date, now) } ?? now
            archive.documents.append(document)
            for (recordID, pages) in paper.citedBy {
                guard let index = archive.events.firstIndex(where: { $0.id == recordID }) else { continue }
                archive.events[index].attachments.append(DocumentReference(documentID: document.id, pages: pages))
            }
        }
        store.update { $0 = archive }
        await store.saveNow()
    }

    private static func write(_ paper: DemoFamily.Paper, to store: ArchiveStore) async -> StoredDocument? {
        let temporary = FileManager.default.temporaryDirectory
            .appending(path: "\(FileArchivePersistence.slug(from: paper.title))-\(UUID().uuidString.prefix(8)).pdf")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let blocks = paper.blocks, title = paper.title
        do {
            try await Task.detached(priority: .userInitiated) {
                _ = try PDFReport.render(blocks, title: title, footer: { page, total in "\(page) / \(total)" }, to: temporary)
            }.value
            let year = (paper.date?.date ?? .now).formatted(.dateTime.year().locale(Locale(identifier: "en_US_POSIX")))
            return try await store.storeOriginal(from: temporary, year: Int(year) ?? 2026, title: title)
        } catch {
            return nil
        }
    }
}

/// The family itself: what the records say and what the papers look like.
private struct DemoFamily {

    /// One PDF of the demo library.
    struct Paper {
        var title: String
        var personID: UUID
        /// When it was issued; `nil` for one that has just arrived.
        var date: DateValue?
        var blocks: [ReportBlock]
        var citedBy: [(record: UUID, pages: PageSelection)] = []
        var isSetAside = false
    }

    private(set) var archive = Archive()
    private(set) var papers: [Paper] = []

    private let now: Date
    private let john: Person
    private let lily: Person

    private let carter = Doctor(name: "Dr. Helen Carter", specialty: .generalPractice)
    private let silva = Doctor(name: "Dr. Marta Silva", specialty: .cardiology)
    private let hale = Doctor(name: "Dr. Owen Hale", specialty: .orthopedics)
    private let reed = Doctor(name: "Dr. Alan Reed", specialty: .dermatology)
    private let brandt = Doctor(name: "Dr. Jonas Brandt", specialty: .pulmonology)
    private let moreau = Doctor(name: "Dr. Claire Moreau", specialty: .pediatrics)

    private let hospital = Facility(name: "Northgate Medical Center", kind: .hospital, city: "Northgate", country: "United States")
    private let lab = Facility(name: "Harbor Point Laboratory", kind: .laboratory, city: "Northgate", country: "United States")
    private let childrens = Facility(name: "Maple Street Pediatrics", kind: .clinic, city: "Northgate", country: "United States")
    private let dental = Facility(name: "Elm Street Dental", kind: .dentalOffice, city: "Northgate", country: "United States")
    private let praxis = Facility(name: "Praxis am Lindenhof", kind: .clinic, city: "Lindenhof", country: "Germany")

    /// Who reads documents in this story.
    private let assistant = RecordSource.assistant("Claude")

    init(now: Date) {
        self.now = now
        john = Self.johnAppleseed(now)
        lily = Self.lilyAppleseed(now)
        archive.people = [john, lily]
        archive.doctors = [carter, silva, hale, reed, brandt, moreau]
        archive.facilities = [hospital, lab, childrens, dental, praxis]
        addJohnsChildhood()
        addJohnsHistory()
        addJohnsBloodTests()
        addJohnsOpenMatters()
        addLily()
        addPaperwork()
        addGermanTranslations()
    }

    // MARK: - People

    private static func johnAppleseed(_ now: Date) -> Person {
        Person(
            fullName: "John Appleseed",
            dateOfBirth: day(now, monthsAgo: 35 * 12 + 8, 18).date,
            sex: .male,
            bloodType: .aPositive,
            heightCM: 182,
            weightKG: 78.5,
            languages: ["English", "German"],
            emergencyContacts: [EmergencyContact(name: "Mary Appleseed", relationship: "Mother", phone: "+1 555 0147")],
            allergies: [
                Allergy(substance: "Penicillin", severity: .severe, reaction: "Urticaria, swelling"),
                Allergy(substance: "Birch pollen", severity: .mild, reaction: "Seasonal rhinitis"),
            ],
            chronicConditions: [ChronicCondition(name: "Mild persistent asthma", since: day(now, monthsAgo: 205, 1, .year))],
            alerts: [MedicalAlert(text: "Severe penicillin allergy", level: .critical)],
            summary: "Grew up in Germany and moved to the United States at twenty-two, so the early documents are in German. Asthma is well controlled on an inhaler. One operation, on the left knee."
        )
    }

    private static func lilyAppleseed(_ now: Date) -> Person {
        Person(
            fullName: "Lily Appleseed",
            dateOfBirth: day(now, monthsAgo: 74, 12).date,
            sex: .female,
            bloodType: .oPositive,
            heightCM: 117,
            weightKG: 21,
            languages: ["English"],
            emergencyContacts: [EmergencyContact(name: "John Appleseed", relationship: "Father", phone: "+1 555 0162")],
            allergies: [Allergy(substance: "Peanuts", severity: .moderate, reaction: "Hives")],
            summary: "Healthy child. Iron deficiency at four, treated and followed up."
        )
    }

    // MARK: - John

    private mutating func addJohnsChildhood() {
        // The case page ranges exist for: one long card that several records
        // draw different pages from, never cut up.
        var card: [(UUID, PageSelection)] = []
        func pages(_ text: String) -> PageSelection { PageSelection.parse(text) ?? .wholeDocument }

        card.append((add(john, day(375, 1, .month), .vaccination, .pediatrics, "Measles, Mumps and Rubella",
            "Second dose, recorded on the childhood card.", at: praxis) {
                $0.originalLanguage = "de"
                $0.vaccinations = [Vaccination(name: "MMR", dose: "2 of 2")]
            }, pages("15-17")))
        card.append((add(john, day(327, 1, .month), .screening, .generalPractice, "School medical examination",
            "Growth, eyesight and hearing normal for age.", at: praxis) { $0.originalLanguage = "de" }, pages("42-43")))
        card.append((add(john, day(321, 1, .month), .consultation, .pediatrics, "Chickenpox",
            "Uncomplicated, managed at home.", at: praxis) {
                $0.originalLanguage = "de"
                $0.diagnoses = [Diagnosis(name: "Chickenpox", code: "B01.9", status: .resolved)]
            }, pages("58")))

        var blocks: [ReportBlock] = []
        for page in 1...90 {
            if page > 1 { blocks.append(.pageBreak) }
            blocks += [.title("Gesundheitsheft"), .caption("Praxis am Lindenhof · Seite \(page)"), .body("Muster. Diese Seite steht für ein Blatt eines eingescannten Gesundheitshefts.")]
        }
        papers.append(Paper(title: "Childhood medical card", personID: john.id, date: day(321, 1, .month), blocks: blocks, citedBy: card))
    }

    private mutating func addJohnsHistory() {
        let spirometry = add(john, day(205, 12), .diagnostics, .pulmonology, "Spirometry and asthma diagnosis",
            "Reduced FEV1 with a significant response to a bronchodilator. Mild persistent asthma; inhaled therapy started.",
            by: brandt, at: praxis) {
                $0.status = .significant
                $0.isPinned = true
                $0.originalLanguage = "de"
                $0.transcript = "Spirometrie: FEV1 vermindert, nach Bronchodilatation deutliche Besserung (+19 %). Diagnose: leichtes persistierendes Asthma bronchiale. Therapie: Budesonid/Formoterol 160/4,5 µg, zweimal täglich."
                $0.diagnoses = [Diagnosis(name: "Mild persistent asthma", code: "J45.3", status: .chronic)]
                $0.tables = [ResultTable(title: "Spirometry", columns: ["Measure", "Before", "After", "Predicted"], rows: [
                    ResultRow(cells: ["FEV1", "2.94 L", "3.51 L", "4.05 L"], isAbnormal: true),
                    ResultRow(cells: ["FVC", "4.42 L", "4.55 L", "4.80 L"]),
                    ResultRow(cells: ["FEV1/FVC", "66 %", "77 %", "> 75 %"], isAbnormal: true),
                ])]
            }
        paper("Spirometry report", for: spirometry, heading: "Lungenfunktionsprüfung")

        let intake = add(john, day(153, 20), .consultation, .generalPractice, "New patient visit",
            "First visit after moving. Asthma treatment continued unchanged. Penicillin allergy documented.",
            by: carter, at: hospital) {
                $0.diagnoses = [Diagnosis(name: "Penicillin allergy", code: "Z88.0", status: .chronic)]
            }
        paper("New patient summary", for: intake)

        let knee = CareOrder(kind: .examination, name: "Left knee MRI")
        let injury = add(john, day(128, 22), .consultation, .orthopedics, "Orthopedic consultation, left knee",
            "Pain and locking after a fall while skiing. A meniscus tear is suspected.", by: hale, at: hospital) {
                $0.orders = [knee]
            }
        paper("Orthopedic consultation", for: injury)
        let mri = add(john, day(127, 8), .imaging, .orthopedics, "Left knee MRI",
            "Tear of the posterior horn of the medial meniscus. Small joint effusion. Ligaments intact.",
            by: hale, at: hospital) {
                $0.answers = [knee.id]
                $0.diagnoses = [Diagnosis(name: "Medial meniscus tear, left knee", code: "S83.2", status: .resolved)]
            }
        paper("Left knee MRI report", for: mri)
        let home = day(126, 4)
        let surgery = add(john, day(126, 3), .surgery, .orthopedics, "Left knee arthroscopy",
            "Partial removal of the torn medial meniscus under spinal anesthesia. No complications. Discharged the next day.",
            by: hale, at: hospital) {
                $0.endDate = home
                $0.status = .significant
                $0.isPinned = true
                $0.medications = [Medication(name: "Ibuprofen", dosage: "400 mg", frequency: "As needed for 2 weeks")]
                $0.notes = [Self.note("Penicillin was avoided. No reaction to anything given.", at: home)]
            }
        paper("Discharge summary", for: surgery)

        add(john, day(118, 9), .vaccination, .generalPractice, "Tetanus and Diphtheria", "Routine booster.", by: carter, at: hospital) {
            $0.vaccinations = [Vaccination(name: "Td", dose: "Booster", batchNumber: "K-1147", booster: BoosterSchedule(afterMonths: 120))]
        }
        add(john, day(68, 11), .vaccination, .generalPractice, "COVID-19", "First dose. No reaction.", at: hospital) {
            $0.vaccinations = [Vaccination(name: "COVID-19 mRNA", dose: "1 of 2", batchNumber: "EX-4821", site: "Left arm")]
        }
        let covid = add(john, day(67, 1), .vaccination, .generalPractice, "COVID-19", "Second dose. Sore arm for two days.", at: hospital) {
            $0.vaccinations = [Vaccination(name: "COVID-19 mRNA", dose: "2 of 2", batchNumber: "EX-9480", site: "Left arm")]
        }
        paper("Vaccination certificate", for: covid)

        let emergency = add(john, day(59, 19), .emergency, .pulmonology, "Asthma attack",
            "Wheezing and shortness of breath after a cold. Nebulized salbutamol and oral prednisolone; better within four hours and sent home.",
            at: hospital) {
                $0.status = .significant
                $0.diagnoses = [Diagnosis(name: "Asthma attack", code: "J45.901", status: .resolved)]
                $0.medications = [Medication(name: "Prednisolone", dosage: "40 mg", frequency: "Once daily for 5 days")]
            }
        paper("Emergency department letter", for: emergency)

        let holter = CareOrder(kind: .examination, name: "24-hour Holter monitoring")
        let heart = add(john, day(34, 6), .consultation, .cardiology, "Cardiology consultation",
            "Occasional palpitations. Examination and ECG are normal. Holter monitoring arranged as a precaution.",
            by: silva, at: hospital) { $0.orders = [holter] }
        paper("Cardiology letter", for: heart)
        let monitoring = add(john, day(33, 14), .diagnostics, .cardiology, "24-hour Holter monitoring",
            "Normal rhythm throughout, with rare extra beats. No further tests needed.", by: silva, at: hospital) {
                $0.answers = [holter.id]
            }
        paper("Holter report", for: monitoring)

        let moles = add(john, day(22, 16), .diagnostics, .dermatology, "Mole mapping",
            "Twelve moles photographed for comparison. None look suspicious.", by: reed, at: hospital) {
                $0.orders = [CareOrder(kind: .examination, name: "Mole mapping", everyMonths: 24)]
            }
        paper("Mole mapping report", for: moles)

        add(john, day(20, 5), .vaccination, .generalPractice, "Tick-borne Encephalitis", "Third dose before a hiking trip.", by: carter, at: hospital) {
            $0.vaccinations = [Vaccination(name: "TBE", dose: "3 of 3", batchNumber: "T-2207", booster: BoosterSchedule(afterMonths: 60))]
        }
        add(john, day(13, 14), .vaccination, .generalPractice, "Influenza", "Yearly vaccination.", by: carter, at: hospital) {
            $0.vaccinations = [Vaccination(name: "Influenza, quadrivalent", dose: "Yearly", batchNumber: "U-7712", booster: BoosterSchedule(afterMonths: 12))]
        }
    }

    /// Five panels over thirteen years: cholesterol creeping up, vitamin D low
    /// and treated, the rest steady.
    private mutating func addJohnsBloodTests() {
        let first = addPanel(john, day(160, 3), "Blood tests", "All values within range.", at: praxis, german: true, values: [
            "Hemoglobin": "152", "Leukocytes": "5.8", "Platelets": "231", "Creatinine": "81", "ALT": "22",
            "Glucose, fasting": "4.8", "Total cholesterol": "4.3", "LDL cholesterol": "2.4",
        ])
        edit(first) {
            $0.originalLanguage = "de"
            $0.transcript = "Laborbefund. Alle Werte im Normbereich."
        }
        addPanel(john, day(100, 28), "Blood tests", "All values within range.", values: [
            "Hemoglobin": "149", "Leukocytes": "6.4", "Platelets": "248", "Creatinine": "84", "ALT": "25",
            "Glucose, fasting": "4.9", "Total cholesterol": "4.6", "LDL cholesterol": "2.7", "TSH": "1.9",
        ])
        let vitamin = addPanel(john, day(43, 22), "Blood tests and vitamin D", "Vitamin D is low; a supplement was started. Everything else is within range.", values: [
            "Hemoglobin": "150", "Leukocytes": "6.1", "Platelets": "244", "Creatinine": "88", "ALT": "26",
            "Glucose, fasting": "5.1", "Total cholesterol": "5.0", "LDL cholesterol": "2.9", "Vitamin D (25-OH)": "42",
        ])
        edit(vitamin) {
            $0.medications = [Medication(name: "Cholecalciferol", dosage: "2000 IU", frequency: "Once daily", isOngoing: true)]
        }
        addPanel(john, day(19, 11), "Blood tests", "LDL cholesterol is slightly above the range. Vitamin D is back to normal.", values: [
            "Hemoglobin": "151", "Leukocytes": "6.0", "Platelets": "239", "Creatinine": "86", "ALT": "31",
            "Glucose, fasting": "5.3", "Total cholesterol": "5.4", "LDL cholesterol": "3.4", "Vitamin D (25-OH)": "88", "TSH": "2.1",
        ])
    }

    /// What is not finished: orders, drafts, suggestions, unread papers.
    private mutating func addJohnsOpenMatters() {
        let lipids = CareOrder(kind: .test, name: "Lipid panel", due: day(1, 4, .month), timing: "in 6 months")
        let visited = day(7, 4)
        let checkUp = add(john, visited, .screening, .generalPractice, "Annual check-up",
            "Blood pressure 124/78. Asthma well controlled. LDL cholesterol to be repeated after six months of diet.",
            by: carter, at: hospital) {
                $0.status = .followUp
                $0.orders = [
                    lipids,
                    CareOrder(kind: .referral, name: "Ophthalmologist", timing: "when convenient"),
                    CareOrder(kind: .visit, name: "Annual check-up", everyMonths: 12),
                ]
                $0.notes = [Self.note("Ask about the new inhaler next time.", at: visited)]
            }
        paper("Annual check-up", for: checkUp)

        add(john, day(4, 18), .prescription, .pulmonology, "Inhaler prescription", "Repeat prescription for twelve months.", by: carter, at: hospital) {
            $0.medications = [
                Medication(name: "Budesonide/Formoterol", dosage: "160/4.5 µg", frequency: "Twice daily", isOngoing: true),
                Medication(name: "Salbutamol", dosage: "100 µg", frequency: "As needed", isOngoing: true),
            ]
        }

        // Checked, but nobody has written down what was ordered in it.
        let lungs = add(john, day(3, 9), .consultation, .pulmonology, "Pulmonology review",
            "Asthma controlled. Keep the same inhaler. Repeat spirometry within two months, and bring the peak flow diary.",
            at: hospital)
        paper("Pulmonology letter", for: lungs)
        archive.proposals = [OrderProposal(recordID: lungs, source: assistant, createdAt: now, orders: [
            CareOrder(kind: .examination, name: "Spirometry", due: day(1, 9, .month), timing: "within two months"),
        ])]

        // Read by an assistant, waiting to be checked.
        let newest = addPanel(john, day(0, 2), "Blood tests", "LDL cholesterol is above the range. Vitamin D is within range.", values: [
            "Hemoglobin": "148", "Leukocytes": "6.3", "Platelets": "241", "Creatinine": "87", "ALT": "29",
            "Glucose, fasting": "5.4", "Total cholesterol": "5.6", "LDL cholesterol": "3.7", "Vitamin D (25-OH)": "94",
        ])
        edit(newest) { [assistant, now] in
            $0.state = .draft
            $0.source = assistant
            $0.answers = [lipids.id]
            $0.createdAt = now
        }
        let teeth = add(john, day(1, 12), .dental, .dentistry, "Dental check-up",
            "Professional cleaning. One small cavity filled in tooth 26. Next check-up in six months.", at: dental) { [assistant, now] in
                $0.state = .draft
                $0.source = assistant
                $0.createdAt = now.addingTimeInterval(-600)
                $0.diagnoses = [Diagnosis(name: "Dental caries, tooth 26", code: "K02.1", status: .resolved)]
                $0.orders = [CareOrder(kind: .visit, name: "Dental check-up", everyMonths: 6)]
            }
        paper("Dental visit summary", for: teeth)

        unread("Referral letter", for: john, lines: [
            "Referral to an ophthalmologist.", "Reason: routine examination, family history of glaucoma.", "Dr. Helen Carter, Northgate Medical Center",
        ])
        unread("Physiotherapy plan", for: john, lines: [
            "Ten sessions for the left knee.", "Exercises at home: twice a day, ten minutes.", "Review after the fifth session.",
        ])
    }

    // MARK: - Lily

    private mutating func addLily() {
        add(lily, day(74, 13), .screening, .pediatrics, "Newborn screening", "Hearing and metabolic screening normal.", at: hospital) {
            $0.isPinned = true
        }
        for (months, dose) in [(72, "1 of 5"), (70, "2 of 5"), (68, "3 of 5"), (57, "4 of 5")] {
            add(lily, day(months, 15), .vaccination, .pediatrics, "Diphtheria, Tetanus and Pertussis", "Routine childhood dose.", by: moreau, at: childrens) {
                $0.vaccinations = [Vaccination(name: "DTaP", dose: dose, batchNumber: "D-\(4000 + months)",
                                               booster: dose == "4 of 5" ? BoosterSchedule(afterMonths: 59) : nil)]
            }
        }
        for (months, dose) in [(61, "1 of 2"), (21, "2 of 2")] {
            add(lily, day(months, 20), .vaccination, .pediatrics, "Measles, Mumps and Rubella", "Routine childhood dose.", by: moreau, at: childrens) {
                $0.vaccinations = [Vaccination(name: "MMR", dose: dose, batchNumber: "M-\(6000 + months)")]
            }
        }

        let repeatTest = CareOrder(kind: .test, name: "Ferritin", due: day(23, 1, .month), timing: "in 3 months")
        let visit = add(lily, day(26, 10), .consultation, .pediatrics, "Pediatric consultation",
            "Tired and pale for a month. Blood tests show iron deficiency anemia. Iron syrup for three months, then repeat the tests.",
            by: moreau, at: childrens) {
                $0.status = .significant
                $0.diagnoses = [Diagnosis(name: "Iron deficiency anemia", code: "D50.9", status: .resolved)]
                $0.medications = [Medication(name: "Ferrous sulfate syrup", dosage: "3 mg/kg", frequency: "Once daily for 3 months")]
                $0.orders = [repeatTest]
            }
        paper("Pediatric consultation", for: visit)
        addPanel(lily, day(26, 8), "Blood tests", "Low hemoglobin and ferritin.", child: true, values: ["Hemoglobin": "102", "Ferritin": "6", "Leukocytes": "7.9"])
        let after = addPanel(lily, day(23, 12), "Blood tests", "Hemoglobin is back within range; ferritin is rising.", child: true, values: ["Hemoglobin": "116", "Ferritin": "18", "Leukocytes": "7.2"])
        edit(after) { $0.answers = [repeatTest.id] }
        addPanel(lily, day(14, 3), "Blood tests", "All values within range.", child: true, values: ["Hemoglobin": "122", "Ferritin": "34", "Leukocytes": "6.8"])
        addPanel(lily, day(2, 7), "Blood tests", "All values within range.", child: true, values: ["Hemoglobin": "125", "Ferritin": "41", "Leukocytes": "7.0"])

        let ear = add(lily, day(17, 25), .consultation, .otolaryngology, "Ear infection", "Middle ear infection on the right. Antibiotic drops for a week.", at: childrens) {
            $0.diagnoses = [Diagnosis(name: "Acute otitis media, right ear", code: "H66.9", status: .resolved)]
        }
        paper("Ear infection visit", for: ear)
        let again = day(-1, 16, .month)
        let eyes = add(lily, day(5, 16), .vision, .ophthalmology, "Eye examination", "Mild farsightedness, usual for her age. No glasses needed.", at: hospital) {
            $0.orders = [CareOrder(kind: .examination, name: "Eye examination", due: again, timing: "in 6 months")]
        }
        paper("Eye examination", for: eyes)
        let checkUp = add(lily, day(2, 9), .screening, .pediatrics, "Check-up before school", "Growth and development normal. Healthy to start school.", by: moreau, at: childrens) {
            $0.orders = [CareOrder(kind: .referral, name: "Dentist", timing: "before school starts")]
        }
        paper("School health form", for: checkUp)

        let cough = add(lily, day(0, 5), .consultation, .pediatrics, "Pediatric consultation", "Cough and runny nose for five days, no fever. Viral infection. Fluids and rest.", by: moreau, at: childrens) { [assistant, now] in
            $0.state = .draft
            $0.source = assistant
            $0.createdAt = now.addingTimeInterval(-300)
            $0.diagnoses = [Diagnosis(name: "Acute upper respiratory infection", code: "J06.9", status: .active)]
        }
        paper("Visit summary", for: cough)
        unread("Allergy test", for: lily, lines: [
            "Skin prick test.", "Peanut: 6 mm, positive. Egg, milk, wheat: negative.", "Maple Street Pediatrics",
        ])
    }

    // MARK: - Paperwork and translations

    private mutating func addPaperwork() {
        papers.append(Paper(title: "Insurance letter", personID: john.id, date: day(30, 2),
                            blocks: page("Insurance letter", ["Your plan renews automatically.", "Nothing for you to do."]), isSetAside: true))
        papers.append(Paper(title: "Pharmacy receipt", personID: john.id, date: day(4, 18),
                            blocks: page("Receipt", ["Budesonide/Formoterol, 2 inhalers."]), isSetAside: true))
    }

    /// A report for a doctor in Germany: most of it checked, two texts an
    /// assistant suggested still waiting.
    private mutating func addGermanTranslations() {
        let suggested: Set = ["Mole mapping", "Severe penicillin allergy"]
        for person in [john] {
            for item in archive.focused(on: person.id).reportTexts(Self.fullReport) {
                guard let german = Self.german[item.original] else { continue }
                if suggested.contains(item.original) {
                    archive.reportTranslations.append(ReportTranslation(
                        language: "de", original: item.original, recordID: item.recordID, text: german,
                        source: assistant, isChecked: false, updatedAt: now
                    ))
                } else {
                    archive.setReportTranslation(german, for: item, in: "de", now: now)
                }
            }
        }
        // Writing a translation touches its record; here nothing was edited.
        for index in archive.events.indices { archive.events[index].updatedAt = archive.events[index].createdAt }
    }

    static var fullReport: DoctorReportRequest {
        var request = DoctorReportRequest(language: "de")
        request.sections = Set(DoctorReportRequest.Section.allCases)
        return request
    }

    /// What John's papers say, in German, for the report's other language.
    private static let german: [String: String] = [
        "Measure": "Messgröße",
        "Before": "Vorher",
        "After": "Nachher",
        "Predicted": "Sollwert",
        "Uncomplicated, managed at home.": "Unkompliziert, zu Hause behandelt.",
        "School medical examination": "Schulärztliche Untersuchung",
        "Growth, eyesight and hearing normal for age.": "Wachstum, Sehen und Hören altersgerecht.",
        "Second dose, recorded on the childhood card.": "Zweite Dosis, im Kinderimpfpass eingetragen.",
        "Severe penicillin allergy": "Schwere Penicillinallergie",
        "Penicillin": "Penicillin",
        "Urticaria, swelling": "Urtikaria, Schwellung",
        "Birch pollen": "Birkenpollen",
        "Seasonal rhinitis": "Saisonale Rhinitis",
        "Mild persistent asthma": "Leichtes persistierendes Asthma",
        "Penicillin allergy": "Penicillinallergie",
        "Twice daily": "Zweimal täglich",
        "As needed": "Bei Bedarf",
        "Once daily": "Einmal täglich",
        "Influenza": "Influenza",
        "Measles, Mumps and Rubella": "Masern, Mumps und Röteln",
        "Tetanus and Diphtheria": "Tetanus und Diphtherie",
        "Tick-borne Encephalitis": "Frühsommer-Meningoenzephalitis (FSME)",
        "Left knee arthroscopy": "Arthroskopie des linken Knies",
        "LDL cholesterol": "LDL-Cholesterin",
        "Total cholesterol": "Gesamtcholesterin",
        "Asthma attack": "Asthmaanfall",
        "Medial meniscus tear, left knee": "Innenmeniskusriss, linkes Knie",
        "Chickenpox": "Windpocken",
        "Lipid panel": "Lipidprofil",
        "Mole mapping": "Muttermalkartierung",
        "when convenient": "bei Gelegenheit",
        "Ophthalmologist": "Augenarzt",
        "Annual check-up": "Jährliche Vorsorgeuntersuchung",
        "Chemistry": "Klinische Chemie",
        "Creatinine": "Kreatinin",
        "Glucose, fasting": "Glukose, nüchtern",
        "Complete blood count": "Blutbild",
        "Hemoglobin": "Hämoglobin",
        "Leukocytes": "Leukozyten",
        "Platelets": "Thrombozyten",
        "Vitamins and hormones": "Vitamine und Hormone",
        "Vitamin D (25-OH)": "Vitamin D (25-OH)",
        "Pulmonology review": "Pneumologische Kontrolle",
        "Asthma controlled. Keep the same inhaler. Repeat spirometry within two months, and bring the peak flow diary.": "Asthma kontrolliert. Denselben Inhalator beibehalten. Spirometrie innerhalb von zwei Monaten wiederholen und das Peak-Flow-Tagebuch mitbringen.",
        "Inhaler prescription": "Rezept für den Inhalator",
        "Repeat prescription for twelve months.": "Folgerezept für zwölf Monate.",
        "Blood pressure 124/78. Asthma well controlled. LDL cholesterol to be repeated after six months of diet.": "Blutdruck 124/78. Asthma gut kontrolliert. LDL-Cholesterin nach sechs Monaten Diät wiederholen.",
        "Ask about the new inhaler next time.": "Beim nächsten Mal nach dem neuen Inhalator fragen.",
        "Yearly vaccination.": "Jährliche Impfung.",
        "Blood tests": "Blutuntersuchung",
        "LDL cholesterol is slightly above the range. Vitamin D is back to normal.": "LDL-Cholesterin liegt leicht über dem Referenzbereich. Vitamin D ist wieder normal.",
        "Third dose before a hiking trip.": "Dritte Dosis vor einer Wanderreise.",
        "Twelve moles photographed for comparison. None look suspicious.": "Zwölf Muttermale zum Vergleich fotografiert. Keines ist auffällig.",
        "24-hour Holter monitoring": "24-Stunden-Langzeit-EKG",
        "Normal rhythm throughout, with rare extra beats. No further tests needed.": "Durchgehend normaler Rhythmus mit seltenen Extrasystolen. Keine weiteren Untersuchungen nötig.",
        "Cardiology consultation": "Kardiologische Konsultation",
        "Occasional palpitations. Examination and ECG are normal. Holter monitoring arranged as a precaution.": "Gelegentliches Herzklopfen. Untersuchung und EKG unauffällig. Langzeit-EKG vorsorglich vereinbart.",
        "Blood tests and vitamin D": "Blutuntersuchung und Vitamin D",
        "Vitamin D is low; a supplement was started. Everything else is within range.": "Vitamin D ist niedrig; ein Präparat wurde begonnen. Alles andere liegt im Referenzbereich.",
        "Once daily for 5 days": "Einmal täglich für 5 Tage",
        "Wheezing and shortness of breath after a cold. Nebulized salbutamol and oral prednisolone; better within four hours and sent home.": "Giemen und Atemnot nach einer Erkältung. Salbutamol vernebelt und Prednisolon oral; Besserung innerhalb von vier Stunden und Entlassung nach Hause.",
        "Second dose. Sore arm for two days.": "Zweite Dosis. Zwei Tage lang Schmerzen im Arm.",
        "First dose. No reaction.": "Erste Dosis. Keine Reaktion.",
        "All values within range.": "Alle Werte im Referenzbereich.",
        "Routine booster.": "Routinemäßige Auffrischimpfung.",
        "As needed for 2 weeks": "Bei Bedarf für 2 Wochen",
        "Partial removal of the torn medial meniscus under spinal anesthesia. No complications. Discharged the next day.": "Teilentfernung des gerissenen Innenmeniskus in Spinalanästhesie. Keine Komplikationen. Entlassung am nächsten Tag.",
        "Penicillin was avoided. No reaction to anything given.": "Penicillin wurde vermieden. Keine Reaktion auf die verabreichten Mittel.",
        "Left knee MRI": "MRT des linken Knies",
        "Tear of the posterior horn of the medial meniscus. Small joint effusion. Ligaments intact.": "Riss des Innenmeniskushinterhorns. Kleiner Gelenkerguss. Bänder intakt.",
        "Orthopedic consultation, left knee": "Orthopädische Konsultation, linkes Knie",
        "Pain and locking after a fall while skiing. A meniscus tear is suspected.": "Schmerzen und Blockierung nach einem Sturz beim Skifahren. Verdacht auf Meniskusriss.",
        "New patient visit": "Erstvorstellung",
        "First visit after moving. Asthma treatment continued unchanged. Penicillin allergy documented.": "Erster Besuch nach dem Umzug. Asthmabehandlung unverändert fortgesetzt. Penicillinallergie dokumentiert.",
        "Spirometry and asthma diagnosis": "Spirometrie und Asthmadiagnose",
        "Reduced FEV1 with a significant response to a bronchodilator. Mild persistent asthma; inhaled therapy started.": "Vermindertes FEV1 mit deutlichem Ansprechen auf einen Bronchodilatator. Leichtes persistierendes Asthma; inhalative Therapie begonnen.",
        "Spirometry": "Spirometrie",
    ]

    // MARK: - Making records

    @discardableResult
    private mutating func add(
        _ person: Person, _ date: DateValue, _ category: EventCategory, _ specialty: Specialty?, _ title: String, _ summary: String,
        by doctor: Doctor? = nil, at facility: Facility? = nil, _ change: (inout MedicalEvent) -> Void = { _ in }
    ) -> UUID {
        var record = MedicalEvent(
            personID: person.id, date: date, category: category, specialty: specialty, title: title, summary: summary,
            doctorID: doctor?.id, facilityID: facility?.id, createdAt: date.date, updatedAt: date.date
        )
        change(&record)
        archive.events.append(record)
        return record.id
    }

    private mutating func edit(_ id: UUID, _ change: (inout MedicalEvent) -> Void) {
        guard let index = archive.events.firstIndex(where: { $0.id == id }) else { return }
        change(&archive.events[index])
    }

    private struct Test {
        var name: String, german: String, unit: String, range: ClosedRange<Double>, childRange: ClosedRange<Double>?, loinc: String?, panel: String
        func printed(_ range: ClosedRange<Double>) -> String {
            func text(_ value: Double) -> String { value == value.rounded() ? String(Int(value)) : String(value) }
            return range.lowerBound == 0 ? "< \(text(range.upperBound))" : "\(text(range.lowerBound))–\(text(range.upperBound))"
        }
    }

    private static let tests = [
        Test(name: "Hemoglobin", german: "Hämoglobin", unit: "g/L", range: 135...175, childRange: 110...140, loinc: "718-7", panel: "Complete blood count"),
        Test(name: "Leukocytes", german: "Leukozyten", unit: "10⁹/L", range: 4...10, childRange: 5...14.5, loinc: "6690-2", panel: "Complete blood count"),
        Test(name: "Platelets", german: "Thrombozyten", unit: "10⁹/L", range: 150...400, childRange: nil, loinc: "777-3", panel: "Complete blood count"),
        Test(name: "Creatinine", german: "Kreatinin", unit: "µmol/L", range: 62...106, childRange: nil, loinc: "14682-9", panel: "Chemistry"),
        Test(name: "ALT", german: "ALT (GPT)", unit: "U/L", range: 0...41, childRange: nil, loinc: "1742-6", panel: "Chemistry"),
        Test(name: "Glucose, fasting", german: "Glukose, nüchtern", unit: "mmol/L", range: 3.9...5.5, childRange: nil, loinc: nil, panel: "Chemistry"),
        Test(name: "Ferritin", german: "Ferritin", unit: "µg/L", range: 30...300, childRange: 12...140, loinc: nil, panel: "Chemistry"),
        Test(name: "Total cholesterol", german: "Cholesterin gesamt", unit: "mmol/L", range: 0...5.2, childRange: nil, loinc: "14647-2", panel: "Lipid panel"),
        Test(name: "LDL cholesterol", german: "LDL-Cholesterin", unit: "mmol/L", range: 0...3, childRange: nil, loinc: nil, panel: "Lipid panel"),
        Test(name: "Vitamin D (25-OH)", german: "Vitamin D (25-OH)", unit: "nmol/L", range: 75...200, childRange: nil, loinc: nil, panel: "Vitamins and hormones"),
        Test(name: "TSH", german: "TSH", unit: "mIU/L", range: 0.4...4, childRange: nil, loinc: "3016-3", panel: "Vitamins and hormones"),
    ]

    /// A record of one laboratory form, and the form.
    @discardableResult
    private mutating func addPanel(
        _ person: Person, _ date: DateValue, _ title: String, _ summary: String, at facility: Facility? = nil,
        german: Bool = false, child: Bool = false, values: [String: String]
    ) -> UUID {
        let results = Self.tests.compactMap { test -> LabObservation? in
            guard let value = values[test.name], let number = Double(value) else { return nil }
            let range = child ? test.childRange ?? test.range : test.range
            return LabObservation(
                name: test.name, originalName: german && test.german != test.name ? test.german : nil, value: value, unit: test.unit,
                referenceRange: test.printed(range), isAbnormal: !range.contains(number), loinc: test.loinc, panel: test.panel
            )
        }
        let place = facility ?? lab
        let id = add(person, date, .laboratory, nil, title, summary, at: place) {
            $0.observations = results
            if results.contains(where: \.isAbnormal) { $0.status = .followUp }
        }
        let columns = german ? ["Untersuchung", "Ergebnis", "Einheit", "Referenz"] : ["Test", "Result", "Unit", "Reference"]
        papers.append(Paper(title: title, personID: person.id, date: date, blocks: [
            .title(german ? "Laborbefund" : "Laboratory report"),
            .caption("\(place.name) · \(person.fullName) · \(DateValue.calendarString(from: date.date))"),
            .table(ResultTable(title: "", columns: columns, rows: results.map {
                ResultRow(cells: [$0.originalName ?? $0.name, $0.value, $0.unit ?? "", $0.referenceRange ?? ""], isAbnormal: $0.isAbnormal)
            })),
            .caption(german ? "Muster. Keine echten Daten." : "Sample document. Not real data."),
        ], citedBy: [(id, .wholeDocument)]))
        return id
    }

    // MARK: - Making papers

    /// The paper a record was written from.
    private mutating func paper(_ title: String, for recordID: UUID, heading: String? = nil) {
        guard let record = archive.event(id: recordID) else { return }
        let place = archive.facility(for: record)?.name ?? ""
        let person = archive.person(id: archive.ownerID(of: record))?.fullName ?? ""
        var blocks: [ReportBlock] = [.title(heading ?? record.title), .caption("\(place) · \(person) · \(DateValue.calendarString(from: record.date.date))"), .body(record.transcript ?? record.summary)]
        blocks += record.tables.map(ReportBlock.table)
        if let doctor = archive.doctor(for: record) { blocks.append(.body(doctor.name)) }
        blocks.append(.caption(record.originalLanguage == "de" ? "Muster. Keine echten Daten." : "Sample document. Not real data."))
        papers.append(Paper(title: title, personID: archive.ownerID(of: record), date: record.date, blocks: blocks, citedBy: [(recordID, .wholeDocument)]))
    }

    /// A paper that has just arrived and has no record yet.
    private mutating func unread(_ title: String, for person: Person, lines: [String]) {
        papers.append(Paper(title: title, personID: person.id, date: nil, blocks: page(title, lines)))
    }

    private func page(_ title: String, _ lines: [String]) -> [ReportBlock] {
        [.title(title)] + lines.map(ReportBlock.body) + [.caption("Sample document. Not real data.")]
    }

    private static func note(_ text: String, at date: DateValue) -> Note {
        Note(body: text, createdAt: date.date.addingTimeInterval(64_800), updatedAt: date.date.addingTimeInterval(64_800))
    }

    // MARK: - Dates

    private func day(_ monthsAgo: Int, _ day: Int, _ precision: DateValue.Precision = .day) -> DateValue {
        Self.day(now, monthsAgo: monthsAgo, day, precision)
    }

    /// This day of the month so many months ago — never later than today,
    /// unless the month itself is in the future.
    private static func day(_ now: Date, monthsAgo: Int, _ day: Int, _ precision: DateValue.Precision = .day) -> DateValue {
        let calendar = Calendar.current
        let month = calendar.dateInterval(of: .month, for: now)?.start ?? now
        let start = calendar.date(byAdding: .month, value: -monthsAgo, to: month) ?? now
        let date = calendar.date(byAdding: .day, value: day - 1, to: start) ?? start
        return DateValue(monthsAgo >= 0 ? min(date, now) : date, precision: precision)
    }
}
