import Foundation

/// The fixed words of the doctor's report — headings, categories, statuses —
/// in the languages the app carries itself (SPEC F8, F10).
///
/// A doctor's language that is not here still works: its labels are then texts
/// to translate like any other (`ReportWriter.label`). Words of the records
/// themselves are never looked up here.
nonisolated enum ReportLabels {

    /// The languages every label exists in.
    static let languages = ["en", "ru", "de", "ka"]

    static func text(_ key: String, _ language: String) -> String? {
        guard let column = languages.firstIndex(of: language) else { return nil }
        return table[key]?[column]
    }

    static func english(_ key: String) -> String { table[key]?[0] ?? key }

    static var keys: [String] { table.keys.sorted() }

    /// key | English | Russian | German | Georgian
    private static let table: [String: [String]] = {
        var table: [String: [String]] = [:]
        for line in source.split(separator: "\n") {
            let cells = line.split(separator: "|", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard cells.count == languages.count + 1 else { continue }
            table[cells[0]] = Array(cells.dropFirst())
        }
        return table
    }()

    private static let source = """
    title | Patient summary | Сводка о пациенте | Patientenübersicht | პაციენტის მოკლე ანამნეზი
    born | Date of birth | Дата рождения | Geburtsdatum | დაბადების თარიღი
    sex | Sex | Пол | Geschlecht | სქესი
    blood | Blood type | Группа крови | Blutgruppe | სისხლის ჯგუფი
    height | Height | Рост | Größe | სიმაღლე
    weight | Weight | Вес | Gewicht | წონა
    prepared | Prepared | Составлено | Erstellt am | შედგენილია
    period | Period of results and records | Период анализов и записей | Zeitraum der Befunde und Einträge | ანალიზებისა და ჩანაწერების პერიოდი
    allTime | All | Всё время | Gesamter Zeitraum | სრული პერიოდი
    since | since %@ | с %@ | ab %@ | %@-დან
    page | page | стр. | Seite | გვ.
    notCertified | Translation not certified | Перевод не заверен | Übersetzung nicht beglaubigt | თარგმანი არ არის დამოწმებული
    compiledBy | Compiled by the patient from their own medical documents | Составлено пациентом по его медицинским документам | Vom Patienten aus eigenen medizinischen Unterlagen zusammengestellt | შედგენილია პაციენტის მიერ საკუთარი სამედიცინო დოკუმენტების მიხედვით
    none | No information recorded | Сведений не записано | Keine Angaben vorhanden | ინფორმაცია არ არის ჩაწერილი
    alerts | Alerts | Важно знать | Warnhinweise | მნიშვნელოვანი გაფრთხილებები
    allergies | Allergies and intolerances | Аллергии и непереносимость | Allergien und Unverträglichkeiten | ალერგიები და აუტანლობა
    problems | Current problems | Текущие проблемы | Aktuelle Diagnosen und Probleme | მიმდინარე დიაგნოზები
    medications | Current medications | Текущие лекарства | Aktuelle Medikation | მიმდინარე მედიკამენტები
    vaccinations | Vaccinations | Прививки | Impfungen | აცრები
    procedures | Operations and hospital stays | Операции и госпитализации | Operationen und Krankenhausaufenthalte | ოპერაციები და ჰოსპიტალიზაცია
    results | Latest results outside the range | Последние результаты вне нормы | Letzte Befunde außerhalb des Referenzbereichs | ბოლო შედეგები ნორმის ფარგლებს გარეთ
    pastProblems | Past and earlier recorded diagnoses | Прошлые и ранее записанные диагнозы | Frühere Diagnosen | წარსული და ადრე ჩაწერილი დიაგნოზები
    plan | Ordered and not yet done | Назначено и ещё не сделано | Angeordnet, noch nicht erfolgt | დანიშნულია, ჯერ არ შესრულებულა
    labHistory | Test results over time | Результаты анализов по времени | Befunde im Zeitverlauf | ანალიზების შედეგები დროში
    visits | Records in detail | Записи подробно | Einträge im Detail | ჩანაწერები დეტალურად
    notes | Patient's notes | Заметки пациента | Notizen des Patienten | პაციენტის შენიშვნები
    originals | Original documents | Оригиналы документов | Originaldokumente | დოკუმენტების ორიგინალები
    about | About this report | Об этом отчёте | Über diesen Bericht | ამ ანგარიშის შესახებ
    aboutSource | The patient compiled this report in the Medical app from their own documents. It is not an official medical document; the original documents are the evidence. | Отчёт составил пациент в приложении Medical по своим документам. Это не официальный медицинский документ; подтверждением служат оригиналы. | Der Patient hat diesen Bericht in der App Medical aus eigenen Unterlagen erstellt. Er ist kein amtliches medizinisches Dokument; maßgeblich sind die Originaldokumente. | ანგარიში შეადგინა პაციენტმა აპლიკაცია Medical-ში საკუთარი დოკუმენტების მიხედვით. ეს არ არის ოფიციალური სამედიცინო დოკუმენტი; მტკიცებულებაა ორიგინალი დოკუმენტები.
    aboutTranslation | The translation is not certified. It was made with the help of AI or by the patient. If in doubt, rely on the original document. | Перевод не заверен. Он сделан с помощью нейросети или самим пациентом. При сомнении опирайтесь на оригинал документа. | Die Übersetzung ist nicht beglaubigt. Sie wurde mit Hilfe von KI oder vom Patienten erstellt. Im Zweifel gilt das Originaldokument. | თარგმანი არ არის დამოწმებული. იგი შესრულებულია ხელოვნური ინტელექტის დახმარებით ან პაციენტის მიერ. ეჭვის შემთხვევაში იხელმძღვანელეთ ორიგინალი დოკუმენტით.
    aboutEmpty | "No information recorded" does not mean that there is nothing: ask the patient. | «Сведений не записано» не значит, что их нет: спросите пациента. | „Keine Angaben vorhanden“ bedeutet nicht, dass nichts vorliegt: bitte den Patienten fragen. | „ინფორმაცია არ არის ჩაწერილი“ არ ნიშნავს, რომ არაფერია: ჰკითხეთ პაციენტს.
    aboutResults | Values and ranges are as printed by each laboratory. * marks a value outside that laboratory's range. | Значения и нормы — как на бланке каждой лаборатории. * — значение вне нормы этой лаборатории. | Werte und Referenzbereiche wie vom jeweiligen Labor angegeben. * kennzeichnet Werte außerhalb des Referenzbereichs dieses Labors. | მნიშვნელობები და ნორმები მოცემულია ისე, როგორც თითოეული ლაბორატორიის ბლანკზეა. * აღნიშნავს ამ ლაბორატორიის ნორმის ფარგლებს გარეთ მყოფ მნიშვნელობას.
    aboutEnglishOnly | Texts without a checked translation are given in English. | Тексты без проверенного перевода даны по-английски. | Texte ohne geprüfte Übersetzung stehen auf Englisch. | ტექსტები შემოწმებული თარგმანის გარეშე მოცემულია ინგლისურად.
    aboutLeftOut | Sections the patient left out | Пациент не включил разделы | Vom Patienten ausgelassene Abschnitte | პაციენტმა არ ჩართო განყოფილებები
    substance | Substance | Вещество | Substanz | ნივთიერება
    severity | Severity | Тяжесть | Schweregrad | სიმძიმე
    reaction | Reaction | Реакция | Reaktion | რეაქცია
    diagnosis | Diagnosis | Диагноз | Diagnose | დიაგნოზი
    diagnoses | Diagnoses | Диагнозы | Diagnosen | დიაგნოზები
    code | ICD-10 | МКБ-10 | ICD-10 | ICD-10
    status | Status | Статус | Status | სტატუსი
    date | Date | Дата | Datum | თარიღი
    medication | Medication | Лекарство | Medikament | მედიკამენტი
    prescribed | Medications | Лекарства | Medikamente | მედიკამენტები
    dose | Dose | Доза | Dosis | დოზა
    frequency | Frequency | Как принимать | Einnahme | მიღების წესი
    startDate | Since | С какой даты | Seit | დაწყების თარიღი
    vaccination | Vaccination | Прививка | Impfung | აცრა
    vaccine | Vaccine | Вакцина | Impfstoff | ვაქცინა
    doses | Doses given | Даты доз | Verabreichte Dosen | ჩატარებული დოზები
    procedure | Operation or stay | Операция или госпитализация | Operation oder Aufenthalt | ოპერაცია ან ჰოსპიტალიზაცია
    place | Clinic | Клиника | Einrichtung | კლინიკა
    doctor | Doctor | Врач | Arzt | ექიმი
    test | Test | Анализ | Untersuchung | ანალიზი
    result | Result | Результат | Ergebnis | შედეგი
    range | Reference range | Норма | Referenzbereich | ნორმა
    earlier | Earlier results | Прошлые результаты | Frühere Werte | წინა შედეგები
    otherTests | Other tests | Другие анализы | Weitere Untersuchungen | სხვა ანალიზები
    order | Ordered | Назначено | Angeordnet | დანიშნულება
    due | Due | Срок | Fällig | ვადა
    orderedOn | Ordered on | Когда назначено | Angeordnet am | დანიშვნის თარიღი
    kind | Type | Вид | Art | ტიპი
    everyMonths | every %@ mo. | каждые %@ мес. | alle %@ Mon. | ყოველ %@ თვეში
    document | Document | Документ | Dokument | დოკუმენტი
    sex.female | Female | Женский | Weiblich | მდედრობითი
    sex.male | Male | Мужской | Männlich | მამრობითი
    sex.other | Other | Другой | Divers | სხვა
    severity.mild | Mild | Лёгкая | Leicht | მსუბუქი
    severity.moderate | Moderate | Средняя | Mäßig | საშუალო
    severity.severe | Severe | Тяжёлая | Schwer | მძიმე
    severity.lifeThreatening | Life-threatening | Угрожает жизни | Lebensbedrohlich | სიცოცხლისთვის საშიში
    diagnosis.active | Active | Активный | Aktiv | აქტიური
    diagnosis.resolved | Resolved | В прошлом | Abgeklungen | განკურნებული
    diagnosis.chronic | Chronic | Хронический | Chronisch | ქრონიკული
    diagnosis.ruledOut | Ruled out | Исключён | Ausgeschlossen | გამოირიცხა
    order.test | Lab test | Анализ | Laboruntersuchung | ლაბორატორიული ანალიზი
    order.examination | Examination | Обследование | Untersuchung | გამოკვლევა
    order.referral | Referral | Направление к врачу | Überweisung | მიმართვა ექიმთან
    order.visit | Return visit | Повторный приём | Wiedervorstellung | განმეორებითი ვიზიტი
    category.consultation | Consultation | Консультация | Konsultation | კონსულტაცია
    category.laboratory | Laboratory | Лаборатория | Labor | ლაბორატორია
    category.diagnostics | Diagnostics | Диагностика | Funktionsdiagnostik | დიაგნოსტიკა
    category.imaging | Imaging | Лучевая диагностика | Bildgebung | რადიოლოგიური გამოკვლევა
    category.surgery | Surgery | Операция | Operation | ოპერაცია
    category.hospitalization | Hospitalization | Госпитализация | Krankenhausaufenthalt | ჰოსპიტალიზაცია
    category.vaccination | Vaccination | Прививка | Impfung | აცრა
    category.dental | Dental | Стоматология | Zahnmedizin | სტომატოლოგია
    category.vision | Vision | Зрение | Augenuntersuchung | მხედველობა
    category.prescription | Prescription | Рецепт | Rezept | რეცეპტი
    category.emergency | Emergency | Неотложная помощь | Notfall | გადაუდებელი დახმარება
    category.screening | Screening | Профосмотр | Vorsorgeuntersuchung | პროფილაქტიკური შემოწმება
    category.certificate | Certificate | Справка | Bescheinigung | ცნობა
    category.other | Other | Другое | Sonstiges | სხვა
    specialty.generalPractice | General practice | Общая практика | Allgemeinmedizin | ზოგადი პრაქტიკა
    specialty.cardiology | Cardiology | Кардиология | Kardiologie | კარდიოლოგია
    specialty.dermatology | Dermatology | Дерматология | Dermatologie | დერმატოლოგია
    specialty.neurology | Neurology | Неврология | Neurologie | ნევროლოგია
    specialty.ophthalmology | Ophthalmology | Офтальмология | Augenheilkunde | ოფთალმოლოგია
    specialty.orthopedics | Orthopedics | Ортопедия | Orthopädie | ორთოპედია
    specialty.dentistry | Dentistry | Стоматология | Zahnheilkunde | სტომატოლოგია
    specialty.gastroenterology | Gastroenterology | Гастроэнтерология | Gastroenterologie | გასტროენტეროლოგია
    specialty.endocrinology | Endocrinology | Эндокринология | Endokrinologie | ენდოკრინოლოგია
    specialty.pulmonology | Pulmonology | Пульмонология | Pneumologie | პულმონოლოგია
    specialty.urology | Urology | Урология | Urologie | უროლოგია
    specialty.gynecology | Gynecology | Гинекология | Gynäkologie | გინეკოლოგია
    specialty.psychiatry | Psychiatry | Психиатрия | Psychiatrie | ფსიქიატრია
    specialty.pediatrics | Pediatrics | Педиатрия | Pädiatrie | პედიატრია
    specialty.oncology | Oncology | Онкология | Onkologie | ონკოლოგია
    specialty.otolaryngology | Ear, nose and throat | Оториноларингология | Hals-Nasen-Ohren-Heilkunde | ოტორინოლარინგოლოგია
    specialty.allergology | Allergology | Аллергология | Allergologie | ალერგოლოგია
    specialty.immunology | Immunology | Иммунология | Immunologie | იმუნოლოგია
    specialty.rheumatology | Rheumatology | Ревматология | Rheumatologie | რევმატოლოგია
    specialty.surgery | Surgery | Хирургия | Chirurgie | ქირურგია
    specialty.other | Other | Другое | Sonstiges | სხვა
    """
}
