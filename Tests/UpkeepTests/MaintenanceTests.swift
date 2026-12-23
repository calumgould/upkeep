import Foundation
import Testing
@testable import Upkeep

@Test func quarterBoundariesUseLocalTime() throws {
    let formatter = ISO8601DateFormatter()
    let zone = try #require(TimeZone(identifier: "Europe/London"))

    for (now, next) in [
        ("2027-01-01T17:59:59Z", "2027-01-01T18:00:00Z"),
        ("2027-01-01T18:00:00Z", "2027-04-01T17:00:00Z"),
        ("2027-09-02T10:00:00Z", "2027-10-01T17:00:00Z"),
        ("2027-10-01T17:00:00Z", "2028-01-01T18:00:00Z"),
    ] {
        let date = try #require(formatter.date(from: now))
        let nextRun = try #require(Schedule.next(after: date, timeZone: zone))

        #expect(formatter.string(from: nextRun) == next)
    }
}

@Test func rejectsUnexpectedScheduleAndLoadedCommand() throws {
    let node = Maintenance.node.path
    let runner = Maintenance.runner.path
    let command = [node, runner, "--scheduled"]
    var plist: [String: Any] = [
        "Label": Maintenance.label, "ProgramArguments": command, "RunAtLoad": true,
        "StartCalendarInterval": [1, 4, 7, 10].map { ["Day": 1, "Hour": 18, "Minute": 0, "Month": $0] },
    ]

    func encoded() throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    }

    #expect(try Maintenance.matchesSchedule(encoded()))
    plist["ProgramArguments"] = command + ["--extra"]
    #expect(try !Maintenance.matchesSchedule(encoded()))
    plist["ProgramArguments"] = command
    plist["EnvironmentVariables"] = ["NODE_OPTIONS": "unexpected"]
    #expect(try !Maintenance.matchesSchedule(encoded()))

    let printout = """
        path = \(Maintenance.agent.path)
        state = not running
        program = \(node)
        arguments = {
            \(node)
            \(runner)
            --scheduled
        }
        """

    #expect(Maintenance.loadedState(printout) == .loaded)
    #expect(Maintenance.loadedState(printout.replacing("not running", with: "running")) == .active)
    #expect(Maintenance.loadedState(printout.replacing(runner, with: "/tmp/runner.mts")) == .changed)
    #expect(Maintenance.loadedState("") == .changed)
    #expect(Maintenance.dryArguments == [runner, "--dry"])
}

@Test func snapshotDigestRejectsEditsAndLinks() throws {
    let manager = FileManager.default
    let root = manager.temporaryDirectory.resolvingSymlinksInPath().appending(path: UUID().uuidString)
    try manager.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? manager.removeItem(at: root) }

    for name in [
        "runner", "core", "schedule", "maintain", "dependencies", "expo", "docker", "review", "codex", "github",
    ] {
        try Data(name.utf8).write(to: root.appending(path: name + ".mts"))
    }

    let expected = "5f5026436732054847ec688bbb0eb50c2aa86948f3a970f5dd32358818cfdaa4"
    #expect(Maintenance.snapshotID(in: root) == expected)

    let script = root.appending(path: "github.mts")
    try Data("changed".utf8).write(to: script)
    #expect(Maintenance.snapshotID(in: root) != expected)

    try manager.removeItem(at: script)
    try manager.createSymbolicLink(at: script, withDestinationURL: root.appending(path: "core.mts"))
    #expect(Maintenance.snapshotID(in: root) == nil)
}
