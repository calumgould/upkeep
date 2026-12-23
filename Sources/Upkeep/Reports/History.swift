import Foundation

struct History {
    var runs: [Batch] = []
    var unavailable = false
    var latest: Batch? { runs.first }
    var latestBatch: Batch? { runs.first { !$0.single } }

    func latest(for project: Project) -> Batch? {
        runs.first { $0.row(for: project) != nil }
    }

    var batchAlert: Batch? {
        guard latest?.single == true, let batch = latestBatch, !batch.live, batch.needsAttention else {
            return nil
        }

        return batch
    }

    var availableIDs: Set<String> = []

    var liveAlert: Batch? {
        guard latest?.live == false, let live = runs.first(where: \.live), live.needsAttention else {
            return nil
        }

        return live
    }

    @concurrent static func load(_ profile: Profile, runner: RunnerInfo?, schedule: Schedule) async -> Self {
        var history = read(
            at: profile.reports,
            runner: runner,
            linked: profile.preferences.reportIDs,
            schedule: schedule
        )
        let directory = profile.localReports

        do {
            _ = try LocalFile.directory(directory)
            let folders = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil
            )
            history.runs += folders.compactMap(projectRun)
            history.runs.sort { $0.date > $1.date }
        } catch {
            history.unavailable = true
        }

        return history
    }

    private static func projectRun(in folder: URL) -> Batch? {
        let id = folder.lastPathComponent

        guard id.wholeMatch(of: /project-[0-9]{13}/) != nil, let millis = Double(id.dropFirst(8)),
            (try? LocalFile.directory(folder)) != nil,
            let files = try? FileManager.default.contentsOfDirectory(atPath: folder.path).filter({
                !$0.hasPrefix(".")
            }),
            files.count == 1, let name = files.first, name.hasSuffix(".json")
        else { return nil }

        let repo = String(name.dropLast(5))

        guard Project.validRepository(repo) else { return nil }

        let file = folder.appending(path: name)
        var row = ResultRow(id: repo, status: .unreadable)

        if let bytes = try? LocalFile.read(file, limit: 4_194_303, trusted: true),
            let result = try? ProjectReport.validate(bytes, repo: repo)
        {
            row = ResultRow(id: repo, status: result.status, report: result.report, file: file)
        }

        return Batch(id: id, date: Date(timeIntervalSince1970: millis / 1000), live: false, rows: [row])
    }

    static func read(
        at directory: URL,
        runner: RunnerInfo? = nil,
        linked: Set<String> = [],
        now: Date = .now,
        schedule: Schedule = .checking
    ) -> Self {
        let manager = FileManager.default
        let activeQuarter = schedule == .active ? Schedule.dueQuarter(at: now) : nil
        let expected = runner?.targets.map(\.id) ?? []
        let additional = linked.subtracting(expected).filter(Project.validReport).sorted()
        var available = Set(expected)

        do {
            _ = try LocalFile.directory(directory)
            let folders = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            let runs = try folders.compactMap { folder -> Batch? in
                let name = folder.lastPathComponent
                let live = name.wholeMatch(of: /[0-9]{4}-Q[1-4]/) != nil
                let trial = name.wholeMatch(of: /trial-[0-9]{13}/) != nil

                guard live || trial, (try? LocalFile.directory(folder)) != nil,
                    let attributes = try? manager.attributesOfItem(atPath: folder.path),
                    attributes[.type] as? FileAttributeType == .typeDirectory
                else { return nil }

                var date = attributes[.modificationDate] as? Date ?? .distantPast

                if trial, let millis = Double(name.dropFirst(6)) {
                    date = Date(timeIntervalSince1970: millis / 1000)
                }

                let files = try manager.contentsOfDirectory(atPath: folder.path)
                let ids = Set(
                    files.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }
                        .filter(Project.validReport)
                )
                available.formUnion(ids)
                let selected =
                    expected + additional.filter { ids.contains($0) || (live && files.contains($0 + ".claimed")) }

                guard !selected.isEmpty else { return nil }

                let rows = selected.map { id in
                    row(for: id, in: folder, runner: runner, live: live, active: name == activeQuarter, now: now)
                }

                return Batch(id: name, date: date, live: live, rows: rows)
            }

            return History(runs: runs.sorted { $0.date > $1.date }, availableIDs: available)
        } catch {
            return History(unavailable: true)
        }
    }

    private static func row(
        for id: String,
        in folder: URL,
        runner: RunnerInfo?,
        live: Bool,
        active: Bool,
        now: Date
    ) -> ResultRow {
        guard Project.validReport(id) else {
            return ResultRow(id: id, status: .unreadable)
        }

        let manager = FileManager.default
        let file = folder.appending(path: id + ".json")
        let marker = folder.appending(path: id + ".claimed")
        let claimed = live && (try? manager.attributesOfItem(atPath: marker.path)) != nil

        let unreadable: Status = claimed ? .unknown : .unreadable

        do {
            let attributes = try manager.attributesOfItem(atPath: file.path)

            guard attributes[.type] as? FileAttributeType == .typeRegular else {
                return ResultRow(id: id, status: unreadable)
            }

            guard let size = attributes[.size] as? Int, size < 4_194_304,
                let data = try? LocalFile.read(file, limit: 4_194_303),
                let report = try? Report.decode(data, runner: runner),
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
                report.target?.deployment != nil, (0...600).contains(age)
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
