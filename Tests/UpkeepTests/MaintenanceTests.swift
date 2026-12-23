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
    let label = "org.example.maintenance"
    let node = Maintenance.node.path.replacing("&", with: "&amp;").replacing("<", with: "&lt;")
    let runner = Maintenance.runner.path.replacing("&", with: "&amp;").replacing("<", with: "&lt;")
    let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
          <key>Label</key><string>org.example.maintenance</string>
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

    #expect(Maintenance.matchesSchedule(Data(xml.utf8), label: label))
    #expect(!Maintenance.matchesSchedule(Data(xml.dropLast().utf8), label: label))
    #expect(!Maintenance.matchesSchedule(Data(xml.replacing("--scheduled", with: "--dry").utf8), label: label))
}

@Test func rejectsUnexpectedLoadedCommand() {
    let node = Maintenance.node.path
    let runner = Maintenance.runner.path

    let agent = URL(filePath: "/tmp/org.example.maintenance.plist")
    let printout = """
        path = \(agent.path)
        state = not running
        program = \(node)
        arguments = {
            \(node)
            \(runner)
            --scheduled
        }
        """

    #expect(Maintenance.loadedState(printout, agent: agent) == .loaded)
    #expect(Maintenance.loadedState(printout.replacing("not running", with: "running"), agent: agent) == .active)
    #expect(Maintenance.loadedState(printout.replacing(runner, with: "/tmp/runner.mts"), agent: agent) == .changed)
    #expect(Maintenance.loadedState("", agent: agent) == .changed)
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
    let root = try temporaryFolder()
    defer { try? manager.removeItem(at: root) }

    for name in [
        "runner", "core", "schedule", "maintain", "dependencies", "expo", "docker", "review", "codex", "github",
        "policy",
    ] {
        try Data(name.utf8).write(to: root.appending(path: name + ".mts"))
    }

    let policy = root.appending(path: "policy.json")
    let expected = "c7c2fdb215f1ddcabe00ed057f57a178c1b64d617526f2511080f06517e4d777"
    #expect(Maintenance.snapshotID(in: root) == nil)

    try Data("changed".utf8).write(to: policy)
    #expect(Maintenance.snapshotID(in: root) != expected)

    try Data("policy.json".utf8).write(to: policy)
    #expect(Maintenance.snapshotID(in: root) == expected)

    let script = root.appending(path: "github.mts")
    try Data("changed".utf8).write(to: script)
    #expect(Maintenance.snapshotID(in: root) != expected)

    try manager.removeItem(at: script)
    try manager.createSymbolicLink(at: script, withDestinationURL: root.appending(path: "core.mts"))
    #expect(Maintenance.snapshotID(in: root) == nil)
}
