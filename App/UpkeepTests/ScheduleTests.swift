import Foundation
import Testing

private let repository = PullRequestTarget(owner: "example", repo: "app", ownerID: 1, repositoryID: 2)
private let project = Project(id: "example", name: "App", preset: .node, repository: "app")

@Test func localSchedulesHandleShortMonthsAndClockChanges() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
    func date(_ value: String) throws -> Date { try Date(value, strategy: .iso8601) }

    let monthly = Schedule(frequency: .monthly, day: 31)
    let january = try date("2028-01-31T14:00:00Z")
    let february = try date("2028-02-29T14:00:00Z")
    let march = try date("2028-03-31T13:00:00Z")
    #expect(monthly.next(after: january, calendar: calendar) == february)
    #expect(monthly.next(after: february, calendar: calendar) == march)

    let daily = Schedule(frequency: .daily, hour: 2, minute: 30)
    let spring = try date("2026-03-08T05:00:00Z")
    let afterJump = try date("2026-03-08T07:00:00Z")
    #expect(daily.next(after: spring, calendar: calendar) == afterJump)

    let weekly = Schedule(frequency: .weekly, hour: 1, minute: 30, weekday: 1)
    let first = try date("2026-11-01T05:30:00Z")
    let followingWeek = try date("2026-11-08T06:30:00Z")
    #expect(weekly.next(after: first, calendar: calendar) == followingWeek)
    #expect(Schedule().next(after: first) == nil)
}

@Test func missedIntervalsCollapseIntoOneRunAndRetriesSurviveRestart() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let now = Date.now
    var entry = ScheduledRun(
        schedule: Schedule(frequency: .daily),
        target: repository,
        lastAttempt: now.addingTimeInterval(-864000)
    )
    #expect(try #require(entry.next) < now)
    entry.claim(at: now)
    #expect(try #require(entry.next) > now)
    let firstRetry = entry.retry(after: now)
    #expect(firstRetry)

    var store = ScheduleStore(root: root)
    try store.save(entry, for: project.id, useDefault: false)
    var retry = try #require(ScheduleStore(root: root).entries[project.id])
    let first = now.addingTimeInterval(900)
    #expect(retry.next == first)
    retry.claim(at: first)
    let secondRetry = retry.retry(after: first)
    #expect(secondRetry)
    let second = first.addingTimeInterval(900)
    #expect(retry.next == second)
    retry.claim(at: second)
    let thirdRetry = retry.retry(after: second)
    #expect(!thirdRetry)
    #expect(try #require(retry.next) > second)
}

@MainActor @Test func appDefaultRespectsCustomSchedulesAndManualOptOutAcrossRestarts() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let model = Dashboard(root: root)
    let other = Project(id: "web", name: "Web", preset: .react, repository: "web")
    let web = PullRequestTarget(owner: "example", repo: "web", ownerID: 1, repositoryID: 3)
    try model.save(project)
    try model.save(other)
    #expect(model.schedules.defaultSchedule.frequency == .manual)
    let monthly = Schedule(frequency: .monthly, day: 31)
    let weekly = Schedule(frequency: .weekly)
    try model.saveSchedule(weekly, for: other, repository: web)
    try model.saveDefaultSchedule(monthly, targets: [project.id: repository])
    #expect(model.schedules.entries[project.id]?.schedule == monthly)
    let custom = model.schedules.entries[other.id]
    #expect(custom?.schedule == weekly)

    try model.saveSchedule(Schedule(), for: project, repository: nil)
    let reopened = Dashboard(root: root)
    #expect(reopened.defaultScheduleProjects.isEmpty)
    try reopened.saveDefaultSchedule(weekly, targets: [:])
    #expect(reopened.schedules.entries[project.id] == nil)
    try reopened.saveSchedule(nil, for: project, repository: repository)
    #expect(reopened.schedules.entries[project.id]?.schedule == weekly)
    try reopened.saveDefaultSchedule(Schedule(), targets: [:])
    #expect(reopened.schedules.entries[project.id] == nil)
    #expect(reopened.schedules.entries[other.id] == custom)
}

@MainActor @Test func newProjectsInheritTheDefaultAfterRepositoryVerification() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let client = MaintenanceClient { bytes, _ in
        let request = try JSONDecoder().decode([String: String].self, from: bytes)
        if request["action"] == "githubOwner" { return (Data(#"{"owner":"example"}"#.utf8), 0) }
        guard request["action"] == "pullRequestTarget", request["repo"] == repository.repo else {
            throw ServiceError.response
        }
        return (try JSONEncoder().encode(repository), 0)
    }
    let model = Dashboard(root: root, service: client)
    let daily = Schedule(frequency: .daily, hour: 10)
    try model.saveDefaultSchedule(daily, targets: [:])
    model.draft = project
    try await model.saveEditedProject(project)
    let saved = Dashboard(root: root).schedules
    #expect(saved.usesDefault(project.id))
    #expect(saved.entries[project.id]?.target == repository)
    #expect(saved.entries[project.id]?.schedule == daily)
}

@MainActor @Test func changingDefaultRunModeKeepsSchedulesAndRequiresSeparateApproval() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let model = Dashboard(root: root)
    try model.save(project)
    try model.saveSchedule(Schedule(frequency: .weekly), for: project, repository: repository)
    let original = model.schedules.entries
    try model.approve(.pullRequest, for: repository)
    try model.saveDefaultRunMode(.mergePullRequest)

    let reopened = Dashboard(root: root)
    #expect(reopened.schedules.entries == original && !reopened.schedules.usesDefault(project.id))
    #expect(reopened.runMode(for: project) == .mergePullRequest)
    #expect(reopened.needsApproval(.mergePullRequest, for: project))
    #expect(!reopened.needsApproval(.pullRequest, for: project))
}

@MainActor @Test func schedulesStayOnThisMacAndRequireApprovalForPublishing() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let model = Dashboard(root: root)
    var automatic = project
    automatic.runMode = .mergePullRequest
    try model.save(automatic)
    let schedule = Schedule(frequency: .weekly)
    #expect(throws: ServiceError.self) {
        try model.saveDefaultSchedule(schedule, targets: [automatic.id: repository])
    }
    #expect(model.schedules.defaultSchedule.frequency == .manual)
    #expect(throws: ServiceError.self) { try model.saveSchedule(schedule, for: automatic, repository: repository) }
    try model.approve(.pullRequest, for: repository)
    #expect(throws: ServiceError.self) { try model.saveSchedule(schedule, for: automatic, repository: repository) }
    try model.approve(.mergePullRequest, for: repository)
    let before = try Data(contentsOf: model.profileFolder.appending(path: "Upkeep.json"))
    try model.saveSchedule(schedule, for: automatic, repository: repository)
    #expect(try Data(contentsOf: model.profileFolder.appending(path: "Upkeep.json")) == before)
    let reopened = Dashboard(root: root)
    #expect(reopened.schedules.entries[project.id]?.schedule == schedule)
    automatic.repository = "other"
    try reopened.save(automatic)
    #expect(Dashboard(root: root).schedules.entries.isEmpty)
}
