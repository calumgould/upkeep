import Foundation

struct Project: Identifiable, Hashable, Codable {
    var id = UUID().uuidString
    var name = ""
    var path: String?
    var reportID: String?
    var icon: String?

    static func reportOnly(_ id: String) -> Self {
        Project(id: id, name: id, reportID: id)
    }

    mutating func chooseFolder(_ folder: URL, adding: Bool) throws {
        let directory = folder.resolvingSymlinksInPath()

        guard folder.isFileURL, Self.directory(at: directory.path) != nil else { throw ProjectError.folder }

        path = directory.path

        if adding {
            name = directory.lastPathComponent
            reportID = Maintenance.targets.first { $0.caseInsensitiveCompare(name) == .orderedSame }
        }
    }

    static func validPath(_ path: String) -> Bool {
        path.hasPrefix("/") && !path.contains("\0") && !path.contains("//")
            && !path.split(separator: "/").contains { $0 == ".." || $0 == "." } && !path.hasSuffix("/")
    }

    static func directory(at path: String) -> URL? {
        guard validPath(path) else { return nil }

        let url = URL(filePath: path, directoryHint: .isDirectory)

        guard url.resolvingSymlinksInPath().path == path,
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .volumeIsLocalKey]),
            values.isDirectory == true, values.isPackage == false, values.volumeIsLocal == true
        else { return nil }

        return url
    }
}

enum ProjectError: String, LocalizedError {
    case folder = "Choose a local project folder, not a file or an app."
    case name = "Enter a project name."
    case duplicateName = "Another project has this name. Choose a different name."
    case duplicateFolder = "This folder is already on the dashboard."
    case duplicateReport = "Another project uses this report. Choose a different report or None."
    case invalid = "Upkeep can’t read projects.json. Check the file and reopen Upkeep."
    case discovery = "Upkeep needs to check for reports first. Refresh the dashboard and try again."
    case save = "Upkeep couldn’t save your settings. Check access to the Upkeep folder in Application Support."

    var errorDescription: String? { rawValue }
}

struct Preferences: Codable {
    static let file = URL.applicationSupportDirectory.appending(path: "Upkeep/projects.json")

    // A missing list shows available reports. An empty list is an explicit choice.
    var projects: [Project]?
    var editor: Editor?

    static func read(from file: URL) throws -> Self {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: file.path)

            guard attributes[.type] as? FileAttributeType == .typeRegular,
                let size = attributes[.size] as? Int, size <= 1_048_576
            else { throw ProjectError.invalid }

            let preferences = try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
            try preferences.validate()
            return preferences
        } catch CocoaError.fileReadNoSuchFile {
            return Preferences()
        }
    }

    func write(to file: URL) throws {
        try validate()

        do {
            let data = try JSONEncoder().encode(self)

            guard data.count <= 1_048_576 else { throw ProjectError.save }

            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(),
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try data.write(to: file, options: .atomic)
        } catch {
            throw ProjectError.save
        }
    }

    private func validate() throws {
        var ids = Set<String>()
        var names = Set<String>()
        var paths = Set<String>()
        var reports = Set<String>()

        if let editor {
            guard Project.validPath(editor.path), editor.path.lowercased().hasSuffix(".app"),
                !editor.bundleID.isEmpty
            else { throw ProjectError.invalid }
        }

        for project in projects ?? [] {
            guard !project.id.isEmpty, ids.insert(project.id).inserted,
                project.path != nil || project.reportID != nil,
                project.icon == nil || project.icon?.wholeMatch(of: /[A-Za-z0-9_-]+\.(png|svg)/) != nil
            else { throw ProjectError.invalid }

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
                guard Maintenance.targets.contains(report) else { throw ProjectError.invalid }

                guard reports.insert(report).inserted else { throw ProjectError.duplicateReport }
            }
        }
    }
}
