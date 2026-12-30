import Foundation

struct Schedule: Codable, Equatable {
    enum Frequency: String, Codable, CaseIterable {
        case manual, daily, weekly, monthly
    }

    var frequency: Frequency = .manual
    var hour = 9
    var minute = 0
    var weekday = 2
    var day = 1

    var valid: Bool {
        (0...23).contains(hour) && (0...59).contains(minute) && (1...7).contains(weekday) && (1...31).contains(day)
    }

    func next(after date: Date, calendar: Calendar = .current) -> Date? {
        guard valid, frequency != .manual else { return nil }

        if frequency == .monthly {
            guard let month = calendar.dateInterval(of: .month, for: date) else { return nil }

            for start in [month.start, month.end] {
                guard let days = calendar.range(of: .day, in: .month, for: start),
                    let selected = calendar.date(byAdding: .day, value: min(day, days.count) - 1, to: start),
                    let time = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: selected)
                else { return nil }

                if time > date { return time }
            }
            return nil
        }

        var components = DateComponents(hour: hour, minute: minute, second: 0)
        if frequency == .weekly { components.weekday = weekday }

        return calendar.nextDate(
            after: date,
            matching: components,
            matchingPolicy: .nextTime,
            repeatedTimePolicy: .first
        )
    }
}

struct ScheduledRun: Codable, Equatable {
    let schedule: Schedule
    let target: PullRequestTarget
    var lastAttempt: Date
    var retries = 0
    var retryAt: Date?

    var next: Date? { retryAt ?? schedule.next(after: lastAttempt) }

    mutating func claim(at now: Date) {
        if retryAt == nil { retries = 0 }
        lastAttempt = now
        retryAt = nil
    }

    mutating func retry(after now: Date) -> Bool {
        guard retries < 2 else { return false }

        retries += 1
        retryAt = now.addingTimeInterval(15 * 60)
        return true
    }
}

struct ScheduleStore {
    private struct Settings: Codable, Equatable {
        var defaultSchedule = Schedule()
        var overrides: Set<Project.ID> = []
        var entries: [Project.ID: ScheduledRun] = [:]
    }

    private let file: URL
    private var contents: Data?
    private var settings = Settings()
    private(set) var issue: String?
    var entries: [Project.ID: ScheduledRun] { settings.entries }
    var defaultSchedule: Schedule { settings.defaultSchedule }

    func usesDefault(_ id: Project.ID) -> Bool { !settings.overrides.contains(id) }

    init(root: URL) {
        file = root.appending(path: "schedules.json")
        do {
            let data = try LocalFile.read(file, limit: 1_048_576)
            let saved = try JSONDecoder().decode(Settings.self, from: data)
            guard saved.defaultSchedule.valid, saved.overrides.allSatisfy(Project.validID) else {
                throw ProjectError.invalid
            }

            for (id, entry) in saved.entries {
                guard Project.validID(id), entry.schedule.valid, entry.schedule.frequency != .manual,
                    (0...2).contains(entry.retries), validOwner(entry.target.owner),
                    Project.validRepository(entry.target.repo), entry.target.ownerID > 0,
                    entry.target.repositoryID > 0,
                    saved.overrides.contains(id) || entry.schedule == saved.defaultSchedule
                else { throw ProjectError.invalid }
            }
            settings = saved
            contents = data
        } catch POSIXError.ENOENT {
            return
        } catch {
            issue = "Schedules paused. Check schedules.json and restart Upkeep."
        }
    }

    mutating func setDefault(_ schedule: Schedule, targets: [Project.ID: PullRequestTarget]) throws {
        var next = settings
        next.defaultSchedule = schedule
        next.entries = entries.filter { !usesDefault($0.key) }

        if schedule.frequency != .manual {
            let now = Date.now
            for (id, target) in targets where usesDefault(id) {
                if let existing = entries[id], existing.schedule == schedule, existing.target == target {
                    next.entries[id] = existing
                } else {
                    next.entries[id] = ScheduledRun(schedule: schedule, target: target, lastAttempt: now)
                }
            }
        }

        try write(next)
    }

    mutating func save(_ entry: ScheduledRun?, for id: Project.ID, useDefault: Bool) throws {
        var next = settings
        next.entries[id] = entry
        if useDefault {
            next.overrides.remove(id)
        } else {
            next.overrides.insert(id)
        }

        try write(next)
    }

    private mutating func write(_ next: Settings) throws {
        guard next != settings else { return }
        if let issue { throw ServiceError.message(issue) }

        let data = try JSONEncoder().encode(next)

        do {
            guard data.count <= 1_048_576 else { throw ProjectError.save }
            try LocalFile.write(data, to: file, replacing: contents)
        } catch {
            let message = "Couldn’t save schedules. Check schedules.json and restart Upkeep."
            issue = message
            throw ServiceError.message(message)
        }

        settings = next
        contents = data
    }
}
