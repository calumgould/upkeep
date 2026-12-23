import Foundation
import Testing
@testable import Upkeep

@Test func quarterBoundariesUseLocalTime() throws {
    let formatter = ISO8601DateFormatter()
    let zone = try #require(TimeZone(identifier: "Europe/London"))

    for (now, next, quarter) in [
        ("2027-01-01T17:59:59Z", "2027-01-01T18:00:00Z", "2026-Q4"),
        ("2027-01-01T18:00:00Z", "2027-04-01T17:00:00Z", "2027-Q1"),
        ("2027-09-02T10:00:00Z", "2027-10-01T17:00:00Z", "2027-Q3"),
        ("2027-10-01T17:00:00Z", "2028-01-01T18:00:00Z", "2027-Q4"),
    ] {
        let date = try #require(formatter.date(from: now))
        let nextRun = try #require(Schedule.next(after: date, timeZone: zone))

        #expect(formatter.string(from: nextRun) == next)
        #expect(Schedule.dueQuarter(at: date, timeZone: zone) == quarter)
    }
}

@Test func requiresExactRunnerXML() {
    let node = Maintenance.node.path.replacing("&", with: "&amp;").replacing("<", with: "&lt;")
    let runner = Maintenance.runner.path.replacing("&", with: "&amp;").replacing("<", with: "&lt;")
    let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
          <key>Label</key><string>com.calumgould.personal-app-maintenance</string>
          <key>ProgramArguments</key><array><string>\(node)</string><string>\(runner)</string>\
        <string>--scheduled</string></array>
          <key>RunAtLoad</key><true/>
          <key>StartCalendarInterval</key><array><dict>
            <key>Month</key><integer>1</integer><key>Day</key><integer>1</integer>
            <key>Hour</key><integer>18</integer><key>Minute</key><integer>0</integer>
          </dict>
        <dict>
            <key>Month</key><integer>4</integer><key>Day</key><integer>1</integer>
            <key>Hour</key><integer>18</integer><key>Minute</key><integer>0</integer>
          </dict>
        <dict>
            <key>Month</key><integer>7</integer><key>Day</key><integer>1</integer>
            <key>Hour</key><integer>18</integer><key>Minute</key><integer>0</integer>
          </dict>
        <dict>
            <key>Month</key><integer>10</integer><key>Day</key><integer>1</integer>
            <key>Hour</key><integer>18</integer><key>Minute</key><integer>0</integer>
          </dict></array>
        </dict></plist>\n
        """

    #expect(Maintenance.matchesSchedule(Data(xml.utf8)))
    #expect(!Maintenance.matchesSchedule(Data(xml.dropLast().utf8)))
    #expect(!Maintenance.matchesSchedule(Data(xml.replacing("--scheduled", with: "--dry").utf8)))
}

@Test func rejectsUnexpectedLoadedCommand() {
    let node = Maintenance.node.path
    let runner = Maintenance.runner.path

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

@Test func dryRunOnlyAcceptsItsOwnTrialDirectory() {
    let started = Date(timeIntervalSince1970: 1_800_000_000)
    let finished = started.addingTimeInterval(60)
    let id = "trial-1800000000001"
    let path = Maintenance.reports.path + "/" + id

    #expect(Maintenance.trialID(from: path, started: started, finished: finished) == id)

    for line in [id, path + "/..", path + "\n", path + "0", "/tmp/" + id] {
        #expect(Maintenance.trialID(from: line, started: started, finished: finished) == nil)
    }

    #expect(Maintenance.trialID(from: path, started: finished, finished: finished) == nil)
    #expect(Maintenance.trialID(from: path, started: started, finished: started) == nil)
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
