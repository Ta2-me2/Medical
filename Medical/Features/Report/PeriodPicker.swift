import SwiftUI

/// The period offered by everything that leaves the archive: the doctor's
/// report and the file for an AI chat.
enum PeriodChoice: Hashable {
    case all, years(Int), since

    static let choices: [PeriodChoice] = [.all, .years(1), .years(2), .years(5), .since]

    var title: LocalizedStringResource {
        switch self {
        case .all: "All Time"
        case .years(1): "Last Year"
        case .years(let count): "Last \(count) Years"
        case .since: "Since…"
        }
    }

    func period(since date: Date) -> DoctorReportRequest.Period {
        switch self {
        case .all: .all
        case .years(let count): .years(count)
        case .since: .since(date)
        }
    }
}

struct PeriodPicker: View {
    @Binding var choice: PeriodChoice
    @Binding var since: Date

    var body: some View {
        Picker("Period", selection: $choice) {
            ForEach(PeriodChoice.choices, id: \.self) { Text($0.title).tag($0) }
        }
        .labelsHidden()
        if choice == .since {
            DatePicker("Since", selection: $since, in: ...Date.now, displayedComponents: .date)
                .labelsHidden()
        }
    }
}
