import Foundation

struct Project: Identifiable, Hashable, Codable {
    var id = UUID().uuidString
    var name = ""
    var path: String?
    var reportID: String?
    var logo: Data?
    var preset: Preset?
    var repository: String?
    var notes: String?
    var otherReports: [String: String] = [:]

    static func reportOnly(_ id: String) -> Self {
        Project(id: id, name: id, reportID: id)
    }

    mutating func chooseFolder(_ folder: URL, adding: Bool) throws {
        guard folder.isFileURL, let directory = Self.directory(at: folder.path) else { throw ProjectError.folder }

        path = directory.path

        if adding && name.isEmpty { name = directory.lastPathComponent }

        if adding || preset == nil { preset = Preset.detect(in: directory) }
    }

    static func validPath(_ path: String) -> Bool {
        path.hasPrefix("/") && path.utf8.count < PATH_MAX && !path.contains("//")
            && path.rangeOfCharacter(from: .controlCharacters) == nil
            && !path.split(separator: "/").contains { $0 == ".." || $0 == "." } && !path.hasSuffix("/")
    }

    static func directory(at path: String) -> URL? {
        guard validPath(path) else { return nil }

        let url = URL(filePath: path, directoryHint: .isDirectory)

        guard (try? LocalFile.directory(url)) != nil,
            (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage == false
        else { return nil }

        return url
    }

    static func validRepository(_ name: String) -> Bool {
        name.utf8.allSatisfy { $0 < 128 } && validReport(name) && !name.lowercased().hasSuffix(".git")
    }

    static func validReport(_ id: String) -> Bool {
        id.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]{0,99}/) != nil && !id.contains("..")
            && !["personal", "credentials", "auth", "secrets", "enabled"].contains(id.lowercased())
    }
}

enum ProjectError: String, LocalizedError {
    case folder = "Choose a local folder, not a link, file or app."
    case name = "Enter a project name."
    case duplicateName = "Another project has this name. Choose a different name."
    case duplicateFolder = "This folder is already on the dashboard."
    case duplicateReport = "Another project uses this report. Choose a different report or None."
    case repository = "Enter a repository name without the owner, a URL or a .git suffix."
    case duplicateRepository = "Another project uses this repository."
    case guidance = "Use plain text up to 2,000 UTF-8 bytes per field."
    case invalid = "Upkeep can’t read the profile. Open a valid profile in Settings."
    case create = "Choose a new folder name on this Mac."
    case busy = "Finish the current action before you change profiles or reports."
    case save = "Upkeep couldn’t save your settings. Check folder access or reopen the profile."
    case logo = "Choose a PNG or JPEG up to 4 MB, or a simple SVG up to 512 KB. Use at most 4096 pixels per side."

    var errorDescription: String? { rawValue }
}

struct Preferences: Codable, Equatable {
    var format = "Upkeep-1"
    var projects: [Project] = []
    var editor: Editor?
    var reportsPath: String?
    var history: [String: Set<String>] = [:]
    var prompts: ReviewPrompts?

    var reportIDs: Set<String> {
        (history[reportsPath ?? "reports"] ?? []).union(projects.compactMap(\.reportID))
    }

    mutating func changeReports(to path: String?) {
        let oldKey = reportsPath ?? "reports"
        let newKey = path ?? "reports"

        for index in projects.indices {
            projects[index].otherReports[oldKey] = projects[index].reportID
            projects[index].reportID = projects[index].otherReports.removeValue(forKey: newKey)
        }

        reportsPath = path
    }

    func validate() throws {
        var ids = Set<String>()
        var names = Set<String>()
        var paths = Set<String>()
        var reports = Set<String>()
        var repositories = Set<String>()

        guard [prompts?.react, prompts?.expo].compactMap({ $0 }).allSatisfy(ReviewPrompts.valid) else {
            throw ProjectError.guidance
        }

        guard format == "Upkeep-1", reportsPath.map(Project.validPath) != false,
            history.values.allSatisfy({ $0.allSatisfy(Project.validReport) })
        else { throw ProjectError.invalid }

        if let editor {
            guard Project.validPath(editor.path), editor.path.lowercased().hasSuffix(".app"),
                !editor.bundleID.isEmpty, editor.bundleID.utf8.count <= 255
            else { throw ProjectError.invalid }
        }

        for project in projects {
            guard Project.validReport(project.id), ids.insert(project.id).inserted,
                project.path != nil || project.reportID != nil || !project.otherReports.isEmpty
                    || project.repository != nil,
                project.otherReports.values.allSatisfy(Project.validReport),
                project.logo.map(Logo.validPNG) != false
            else { throw ProjectError.invalid }

            if let repo = project.repository {
                guard Project.validRepository(repo) else { throw ProjectError.repository }

                guard repositories.insert(repo.lowercased()).inserted else {
                    throw ProjectError.duplicateRepository
                }
            }

            guard project.notes.map(ReviewPrompts.valid) != false else { throw ProjectError.guidance }

            let name = project.name.trimmingCharacters(in: .whitespacesAndNewlines)

            guard !name.isEmpty, name.rangeOfCharacter(from: .controlCharacters) == nil else {
                throw ProjectError.name
            }

            if let path = project.path {
                guard Project.validPath(path) else { throw ProjectError.folder }

                guard paths.insert(path.lowercased()).inserted else { throw ProjectError.duplicateFolder }
            }

            guard names.insert(name.lowercased()).inserted else { throw ProjectError.duplicateName }

            if let report = project.reportID {
                guard Project.validReport(report) else { throw ProjectError.invalid }

                guard reports.insert(report.lowercased()).inserted else { throw ProjectError.duplicateReport }
            }
        }
    }
}
