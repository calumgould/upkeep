import Foundation

struct Profile {
    let folder: URL
    let preferences: Preferences
    private let contents: Data

    var reports: URL {
        if let path = preferences.reportsPath { return URL(filePath: path, directoryHint: .isDirectory) }

        return folder.appending(path: "reports", directoryHint: .isDirectory)
    }

    static func create(at folder: URL) throws -> Self {
        guard folder.isFileURL, Project.validPath(folder.path),
            let parent = try? LocalFile.directory(folder.deletingLastPathComponent()),
            mkdirat(parent.fileDescriptor, folder.lastPathComponent, 0o700) == 0,
            Project.directory(at: folder.path) != nil,
            let directory = try? LocalFile.directory(folder),
            mkdirat(directory.fileDescriptor, "reports", 0o700) == 0
        else { throw ProjectError.create }

        return try write(Preferences(), in: folder, replacing: nil)
    }

    static func open(_ folder: URL) throws -> Self {
        guard folder.isFileURL, Project.directory(at: folder.path) != nil else { throw ProjectError.folder }

        do {
            let data = try LocalFile.read(folder.appending(path: "Upkeep.json"), limit: 8_388_608, trusted: true)
            let preferences = try JSONDecoder().decode(Preferences.self, from: data)
            try preferences.validate()
            return Profile(folder: folder, preferences: preferences, contents: data)
        } catch {
            throw ProjectError.invalid
        }
    }

    func saving(_ preferences: Preferences) throws -> Self {
        try Self.write(preferences, in: folder, replacing: contents)
    }

    private static func write(_ preferences: Preferences, in folder: URL, replacing data: Data?) throws -> Self {
        try preferences.validate()

        do {
            let contents = try JSONEncoder().encode(preferences)

            guard contents.count <= 8_388_608 else { throw ProjectError.save }

            try LocalFile.write(contents, to: folder.appending(path: "Upkeep.json"), replacing: data)
            return Profile(folder: folder, preferences: preferences, contents: contents)
        } catch {
            throw ProjectError.save
        }
    }
}

// Opening a profile approves its external locations, not later edits to those locations.
struct ProfileSelection: Codable, Equatable {
    let format: String
    let folder: String
    let reports: String?
    let editor: Editor?

    init(_ profile: Profile) {
        format = "Upkeep-selection-1"
        folder = profile.folder.path
        reports = profile.preferences.reportsPath
        editor = profile.preferences.editor
    }

    func open() throws -> Profile {
        guard Project.validPath(folder) else { throw ProjectError.invalid }

        let profile = try Profile.open(URL(filePath: folder, directoryHint: .isDirectory))

        guard self == ProfileSelection(profile) else { throw ProjectError.invalid }

        return profile
    }
}

struct ProfileStore {
    let root: URL
    private var selection: Data?
    private var file: URL { root.appending(path: "active-profile.json") }

    init(root: URL) { self.root = root }

    mutating func restore() throws -> Profile {
        if (try? LocalFile.directory(root)) == nil {
            guard let parent = try? LocalFile.directory(root.deletingLastPathComponent()),
                mkdirat(parent.fileDescriptor, root.lastPathComponent, 0o700) == 0
            else { throw ProjectError.create }
        }

        do {
            let data = try LocalFile.read(file, limit: 16_384, trusted: true)
            selection = data
            let selected = try JSONDecoder().decode(ProfileSelection.self, from: data)

            guard selected.format == "Upkeep-selection-1" else { throw ProjectError.invalid }

            return try selected.open()
        } catch POSIXError.ENOENT where selection == nil {
            let profile = try Profile.create(at: root.appending(path: "Default"))
            try remember(profile)
            return profile
        }
    }

    mutating func remember(_ profile: Profile) throws {
        let data = try JSONEncoder().encode(ProfileSelection(profile))

        do {
            try LocalFile.write(data, to: file, replacing: selection)
            selection = data
        } catch {
            throw ProjectError.save
        }
    }
}
