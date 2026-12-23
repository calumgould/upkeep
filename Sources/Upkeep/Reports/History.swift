import Foundation

struct History {
    var runs: [Batch] = []
    var unavailable = false
    var latest: Batch? { runs.first }

    var availableProjects: [Project] {
        Maintenance.targets.filter { id in
            runs.contains { run in run.rows.contains { $0.id == id && $0.status != .missing } }
        }.map(Project.reportOnly)
    }

    var liveAlert: Batch? {
        guard latest?.live == false, let live = runs.first(where: \.live), live.needsAttention else {
            return nil
        }

        return live
    }

    @concurrent static func load(schedule: Schedule) async -> Self {
        read(at: Maintenance.reports, schedule: schedule)
    }

    static func read(at directory: URL, now: Date = .now, schedule: Schedule = .checking) -> Self {
        let manager = FileManager.default
        let activeQuarter = schedule == .active ? Schedule.dueQuarter(at: now) : nil

        guard directory.resolvingSymlinksInPath().path == directory.path else {
            return History(unavailable: true)
        }

        do {
            let folders = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            let runs = folders.compactMap { folder -> Batch? in
                let name = folder.lastPathComponent
                let live = name.wholeMatch(of: /[0-9]{4}-Q[1-4]/) != nil
                let trial = name.wholeMatch(of: /trial-[0-9]{13}/) != nil

                guard live || trial,
                    let attributes = try? manager.attributesOfItem(atPath: folder.path),
                    attributes[.type] as? FileAttributeType == .typeDirectory
                else { return nil }

                var date = attributes[.modificationDate] as? Date ?? .distantPast

                if trial, let millis = Double(name.dropFirst(6)) {
                    date = Date(timeIntervalSince1970: millis / 1000)
                }

                let rows = Maintenance.targets.map { id in
                    row(for: id, in: folder, live: live, active: name == activeQuarter, now: now)
                }

                return Batch(id: name, date: date, live: live, rows: rows)
            }

            return History(runs: runs.sorted { $0.date > $1.date })
        } catch CocoaError.fileReadNoSuchFile {
            return History()
        } catch {
            return History(unavailable: true)
        }
    }

    private static func row(for id: String, in folder: URL, live: Bool, active: Bool, now: Date) -> ResultRow {
        guard id.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]*/) != nil else {
            return ResultRow(id: id, status: .unreadable)
        }

        let manager = FileManager.default
        let file = folder.appending(path: id + ".json")
        let marker = folder.appending(path: id + ".claimed")
        let claimed = live && manager.fileExists(atPath: marker.path)

        let unreadable: Status = claimed ? .unknown : .unreadable

        do {
            let attributes = try manager.attributesOfItem(atPath: file.path)

            guard attributes[.type] as? FileAttributeType == .typeRegular else {
                return ResultRow(id: id, status: unreadable)
            }

            guard let size = attributes[.size] as? Int, size < 4_194_304,
                let data = try? Data(contentsOf: file),
                let report = try? JSONDecoder().decode(Report.self, from: data),
                !report.hasOversizedChecks, report.repo == id, report.live == live,
                !live || report.quarter == folder.lastPathComponent
            else {
                return ResultRow(id: id, status: unreadable, file: file)
            }

            var status = report.status
            let modified = attributes[.modificationDate] as? Date ?? .distantPast
            let age = now.timeIntervalSince(modified)

            if status == .running && age > 7200 {
                status = .stale
            }

            if active, claimed, status == .deployment, report.outcome == "pushed", report.deployment == nil,
                ["canasta-stats", "calumgould.com"].contains(report.repo), (0...600).contains(age)
            {
                status = .deploying
            }

            let knownWrite =
                [.pushed, .pullRequest, .deploying, .deployment].contains(status)
                || (status == .failed && report.pullRequestURL != nil && report.commitURL != nil)

            if claimed && !knownWrite && !(active && status == .running) {
                status = .unknown
            }

            return ResultRow(id: id, status: status, report: report, file: file)
        } catch CocoaError.fileReadNoSuchFile {
            return ResultRow(id: id, status: claimed ? .unknown : .missing)
        } catch {
            return ResultRow(id: id, status: unreadable)
        }
    }
}
