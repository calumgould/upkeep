import Foundation

enum Schedule: String {
    case checking = "Checking"
    case loaded = "Ready"
    case active = "Running"
    case missing = "Not installed"
    case unloaded = "Not loaded"
    case changed = "Check setup"

    var message: String? {
        switch self {
        case .checking, .loaded: nil
        case .active: "Quarterly maintenance is running."
        case .missing: "The quarterly schedule isn’t installed."
        case .unloaded: "Upkeep couldn’t check whether macOS loaded the schedule."
        case .changed: "The schedule or runner didn’t pass the setup checks."
        }
    }

    var isLoaded: Bool { self == .loaded || self == .active }

    static func dueQuarter(at date: Date, timeZone: TimeZone = .current) -> String? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone

        guard let next = next(after: date, timeZone: timeZone),
            let due = calendar.date(byAdding: .month, value: -3, to: next)
        else { return nil }

        let quarter = (calendar.component(.month, from: due) - 1) / 3 + 1
        return "\(calendar.component(.year, from: due))-Q\(quarter)"
    }

    static func next(after date: Date, timeZone: TimeZone = .current) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let month = calendar.component(.month, from: date)
        let year = calendar.component(.year, from: date)
        let start = DateComponents(year: year, month: ((month - 1) / 3) * 3 + 1, day: 1, hour: 18)

        guard let boundary = calendar.date(from: start) else { return nil }

        return date < boundary ? boundary : calendar.date(byAdding: .month, value: 3, to: boundary)
    }
}
