import Foundation

enum RunMode: String, Codable, CaseIterable {
    case reportOnly, manualReview, pullRequest, mergePullRequest, pushToMain

    var title: String {
        switch self {
        case .reportOnly: "Report only"
        case .manualReview: "Manual review"
        case .pullRequest: "Open Pull Request"
        case .mergePullRequest: "Open and merge PR"
        case .pushToMain: "Push directly to main"
        }
    }

    var approvalFile: String? {
        switch self {
        case .reportOnly, .manualReview: nil
        case .pullRequest: "approved-pull-requests.json"
        case .mergePullRequest: "approved-merges.json"
        case .pushToMain: "approved-pushes.json"
        }
    }

    var publishes: Bool { approvalFile != nil }

    var publishingNotice: String {
        switch self {
        case .reportOnly, .manualReview: ""
        case .pullRequest: "Upkeep will open a PR for validated changes. It won’t merge it."
        case .mergePullRequest:
            "Upkeep will open a PR and squash merge it into main if GitHub checks and reviews pass within 15 minutes."
        case .pushToMain:
            "Upkeep will push validated changes to main without a PR or GitHub review. Protected branches are skipped."
        }
    }
}

struct Project: Identifiable, Hashable, Codable {
    var id = UUID().uuidString
    var name = ""
    var path: String?
    var logo: Data?
    var preset: Preset?
    var repository: String?
    var notes: String?
    var runMode: RunMode? = .reportOnly

    var defaultRunMode: RunMode {
        get { runMode ?? .manualReview }
        set { runMode = newValue }
    }

    var hasSource: Bool {
        if path != nil { return true }

        guard let preset, Preset.previewable.contains(preset), let repository else { return false }

        return !repository.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    mutating func chooseFolder(_ folder: URL, adding: Bool, presetChosen: Bool = false) throws -> URL? {
        guard folder.isFileURL, let directory = Self.directory(at: folder.path) else { throw ProjectError.folder }

        path = directory.path

        if adding && name.isEmpty { name = directory.lastPathComponent }

        return preset == nil || (adding && !presetChosen) ? folder : nil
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
        name.wholeMatch(of: /[A-Za-z0-9._-]{1,100}/) != nil && name != "." && name != ".."
            && !name.lowercased().hasSuffix(".git")
    }

    static func validID(_ id: String) -> Bool {
        id.utf8.allSatisfy { $0 < 128 } && id.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]{0,99}/) != nil
            && !id.contains("..")
            && !["personal", "credentials", "auth", "secrets", "enabled"].contains(id.lowercased())
    }
}

enum ProjectError: String, LocalizedError {
    case folder = "Choose a local folder, not a link, file or app."
    case name = "Enter a project name."
    case duplicateName = "Another project has this name. Choose a different name."
    case duplicateFolder = "This folder is already on the dashboard."
    case repository = "Enter a repository name without the owner, a URL or a .git suffix."
    case duplicateRepository = "Another project uses this repository."
    case source = "Choose a folder or enter a GitHub repository and select React, Expo, Node.js or Monorepo."
    case guidance = "Use plain text up to 2,000 UTF-8 bytes per field."
    case invalid = "Upkeep can’t read the profile. Check Upkeep.json."
    case create = "Upkeep couldn’t create the profile folder. Check folder access."
    case save = "Upkeep couldn’t save your settings. Check folder access or restart Upkeep."
    case logo = "Choose a PNG, JPEG or static SVG up to 4 MB. Use at most 4096 pixels per side."

    var errorDescription: String? { rawValue }
}

struct Preferences: Codable, Equatable {
    var format = "Upkeep-1"
    var projects: [Project] = []
    var editor: Editor?
    var prompts: MaintenancePrompts?
    var piModel: PiModel?
    var piThinking: ThinkingLevel?
    var dismissedReviewIDs: Set<String>?
    var dismissedReportIDs: [Project.ID: ReportSummary.ID]?

    func validate() throws {
        var ids = Set<String>()
        var names = Set<String>()
        var paths = Set<String>()
        var repositories = Set<String>()

        guard Preset.previewable.compactMap({ prompts?[$0] }).allSatisfy({ MaintenancePrompts.valid($0) }) else {
            throw ProjectError.guidance
        }

        guard format == "Upkeep-1", dismissedReviewIDs?.allSatisfy(ReportSummary.validID) != false,
            dismissedReportIDs?.keys.allSatisfy(Project.validID) != false,
            dismissedReportIDs?.values.allSatisfy(ReportSummary.validID) != false
        else {
            throw ProjectError.invalid
        }

        if let piModel {
            guard validText(piModel.provider), piModel.provider.utf8.count <= 100,
                validText(piModel.model), piModel.model.utf8.count <= 512
            else { throw ProjectError.invalid }
        }

        if let editor {
            guard Project.validPath(editor.path), editor.path.lowercased().hasSuffix(".app"),
                !editor.bundleID.isEmpty, editor.bundleID.utf8.count <= 255
            else { throw ProjectError.invalid }
        }

        for project in projects {
            guard Project.validID(project.id), ids.insert(project.id).inserted,
                project.path != nil || project.repository != nil,
                project.logo.map(Logo.validPNG) != false
            else { throw ProjectError.invalid }

            if let repo = project.repository {
                guard Project.validRepository(repo) else { throw ProjectError.repository }

                guard repositories.insert(repo.lowercased()).inserted else {
                    throw ProjectError.duplicateRepository
                }
            }

            if let notes = project.notes, !MaintenancePrompts.valid(notes) { throw ProjectError.guidance }

            let name = project.name.trimmingCharacters(in: .whitespacesAndNewlines)

            guard !name.isEmpty, name.rangeOfCharacter(from: .controlCharacters) == nil else {
                throw ProjectError.name
            }

            if let path = project.path {
                guard Project.validPath(path) else { throw ProjectError.folder }

                guard paths.insert(path.lowercased()).inserted else { throw ProjectError.duplicateFolder }
            }

            guard names.insert(name.lowercased()).inserted else { throw ProjectError.duplicateName }
        }
    }
}
