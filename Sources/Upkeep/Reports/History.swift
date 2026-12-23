import Foundation

struct History {
    var runs: [Batch] = []
    var unavailable = false
    var latest: Batch? { runs.first }

    var liveAlert: Batch? {
        guard latest?.live == false, let live = runs.first(where: \.live), live.needsAttention else {
            return nil
        }

        return live
    }

    @concurrent static func load() async -> Self {
        read(at: Maintenance.reports)
    }

    static func read(at directory: URL, now: Date = .now) -> Self {
        let manager = FileManager.default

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

                let rows = Project.all.map { project in
                    row(for: project, in: folder, live: live, now: now)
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

    private static func row(for project: Project, in folder: URL, live: Bool, now: Date) -> ResultRow {
        guard project.id.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]*/) != nil else {
            return ResultRow(project: project, status: .invalid)
        }

        let manager = FileManager.default
        let file = folder.appending(path: project.id + ".json")
        let marker = folder.appending(path: project.id + ".claimed")
        let claimed = live && manager.fileExists(atPath: marker.path)

        let unreadable: Status = claimed ? .unknown : .invalid

        do {
            let attributes = try manager.attributesOfItem(atPath: file.path)

            guard attributes[.type] as? FileAttributeType == .typeRegular else {
                return ResultRow(project: project, status: unreadable)
            }

            guard let size = attributes[.size] as? Int, size < 4_194_304,
                let data = try? Data(contentsOf: file),
                let report = try? JSONDecoder().decode(Report.self, from: data),
                !report.hasOversizedChecks, report.repo == project.id, report.live == live,
                !live || report.quarter == folder.lastPathComponent
            else {
                return ResultRow(project: project, status: unreadable, file: file)
            }

            var status = report.status
            let modified = attributes[.modificationDate] as? Date ?? .distantPast

            if status == .running && now.timeIntervalSince(modified) > 7200 {
                status = .stale
            }

            if claimed && [.blocked, .stale, .waiting, .invalid].contains(status) {
                status = .unknown
            }

            return ResultRow(project: project, status: status, report: report, file: file)
        } catch CocoaError.fileReadNoSuchFile {
            return ResultRow(project: project, status: claimed ? .unknown : .missing)
        } catch {
            return ResultRow(project: project, status: unreadable)
        }
    }
}
