import Foundation

struct Project: Identifiable, Hashable, Codable {
    var id = UUID().uuidString
    var name = ""
    var path: String?
    var logo: Data?
    var preset: Preset?
    var repository: String?
    var notes: String?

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
        name.utf8.allSatisfy { $0 < 128 } && validID(name) && !name.lowercased().hasSuffix(".git")
    }

    static func validID(_ id: String) -> Bool {
        id.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]{0,99}/) != nil && !id.contains("..")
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
    case guidance = "Use plain text up to 2,000 UTF-8 bytes per field."
    case invalid = "Upkeep can’t read this profile. Choose a folder with a valid Upkeep.json file."
    case create = "Choose a new folder name on this Mac."
    case busy = "Finish the current action before you change profiles."
    case save = "Upkeep couldn’t save your settings. Check folder access or reopen the profile."
    case logo = "Choose a PNG or JPEG up to 4 MB, or a simple SVG up to 512 KB. Use at most 4096 pixels per side."

    var errorDescription: String? { rawValue }
}

struct Preferences: Codable, Equatable {
    var format = "Upkeep-1"
    var projects: [Project] = []
    var editor: Editor?
    var prompts: ReviewPrompts?

    func validate() throws {
        var ids = Set<String>()
        var names = Set<String>()
        var paths = Set<String>()
        var repositories = Set<String>()

        guard Preset.reviewable.compactMap({ prompts?[$0] }).allSatisfy(ReviewPrompts.valid) else {
            throw ProjectError.guidance
        }

        guard format == "Upkeep-1" else { throw ProjectError.invalid }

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
        }
    }
}
