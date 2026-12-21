import SwiftUI

// The model speaks English: its words go into the doctor's report, the file
// for an AI chat and the server's answers, which do not follow the language of
// the Mac (DECISIONS п. 22). This file says the same things on screen, in the
// person's language.

extension String {
    /// A fixed word of the model ("Cardiology", "Draft") in the interface's
    /// language. `context` tells apart words English does not: a laboratory is
    /// a place and, as a category, a kind of record.
    func localized(_ context: String? = nil) -> String {
        if let context {
            let key = "\(self) [\(context)]"
            let found = Bundle.main.localizedString(forKey: key, value: nil, table: nil)
            if found != key { return found }
        }
        return Bundle.main.localizedString(forKey: self, value: self, table: nil)
    }
}

extension EventCategory { var localizedTitle: String { title.localized("category") } }
extension DoctorReportRequest.Section {
    /// The report has its own words in several languages; the rest is English.
    var localizedTitle: String {
        Bundle.main.preferredLocalizations.first.flatMap { ReportLabels.text(rawValue, $0) } ?? title
    }
}
extension Person { var shownName: String { fullName.nilIfEmpty ?? displayName.localized() } }

extension Note {
    var shownTitle: String { displayTitle == Self.untitled ? Self.untitled.localized() : displayTitle }
}

extension RecordSource {
    var localizedTitle: String {
        switch kind {
        case .human: String(localized: "Entered by hand")
        case .assistant: name.map { String(localized: "Read by \($0)") } ?? String(localized: "Read by an assistant")
        }
    }
}

// MARK: - Numbers of things

extension StoredDocument {
    /// `12 pages`, or nothing when the count is unknown.
    var pageCountText: String? {
        guard let pageCount, pageCount > 0 else { return nil }
        return String(localized: "\(pageCount) pages")
    }
}

extension PageSelection {
    /// `Page 1`, `Pages 2–3`, `All pages`.
    var localizedText: String {
        if isWholeDocument { return String(localized: "All pages") }
        return isSinglePage ? String(localized: "Page \(displayText)") : String(localized: "Pages \(displayText)")
    }
}

extension DocumentRecord {
    /// `In 2 records`, or the plain status when there are none.
    var usageText: String {
        switch status {
        case .used where !events.isEmpty && events.allSatisfy(\.isDraft): String(localized: "In \(usageCount) drafts")
        case .used: String(localized: "In \(usageCount) records")
        case .archived, .notProcessed: status.title.localized()
        }
    }
}

extension Citation {
    /// `Vaccination (pages 20–21)`, or just the title for a whole document.
    var localizedText: String {
        pages.isWholeDocument ? eventTitle : "\(eventTitle) (\(pages.localizedText.lowercased()))"
    }
}

extension Person {
    var heightText: String? { heightCM.map { String(localized: "\(Int($0.rounded())) cm") } }
    var weightText: String? {
        weightKG.map { String(localized: "\($0.formatted(.number.precision(.fractionLength(0...1)))) kg") }
    }
}

// MARK: - Time

/// `6 months`, `10 years`.
enum IntervalText {
    static func span(months: Int) -> String {
        months % 12 == 0 ? String(localized: "\(months / 12) years") : String(localized: "\(months) months")
    }

    /// `Every year`, `Every 6 months`.
    static func every(months: Int) -> String {
        switch months {
        case 1: String(localized: "Every month")
        case 12: String(localized: "Every year")
        case _ where months % 12 == 0: String(localized: "Every \(months / 12) years")
        default: String(localized: "Every \(months) months")
        }
    }
}

extension CareOrder {
    var repeatText: String? {
        guard let everyMonths, everyMonths > 0 else { return nil }
        return IntervalText.every(months: everyMonths)
    }
}

extension BoosterSchedule {
    var localizedText: String? {
        if let onDate { return String(localized: "On \(onDate.formatted)") }
        guard let afterMonths, afterMonths > 0 else { return nil }
        return IntervalText.every(months: afterMonths)
    }
}

extension DueTiming {
    var localizedText: String {
        switch self {
        case .today: String(localized: "Due today")
        case .thisMonth: String(localized: "Due this month")
        case .thisYear: String(localized: "Due this year")
        case .ahead(.days(let count)): String(localized: "Due in \(count) days")
        case .ahead(.weeks(let count)): String(localized: "Due in \(count) weeks")
        case .ahead(.months(let count)): String(localized: "Due in \(count) months")
        case .ahead(.years(let count)): String(localized: "Due in \(count) years")
        case .overdue(.days(let count)): String(localized: "Overdue by \(count) days")
        case .overdue(.weeks(let count)): String(localized: "Overdue by \(count) weeks")
        case .overdue(.months(let count)): String(localized: "Overdue by \(count) months")
        case .overdue(.years(let count)): String(localized: "Overdue by \(count) years")
        }
    }
}

/// Names of languages, in the interface's own.
enum LanguageName {
    static func of(_ code: String) -> String {
        (Locale.current.localizedString(forLanguageCode: code) ?? code.uppercased()).capitalizedFirst
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
