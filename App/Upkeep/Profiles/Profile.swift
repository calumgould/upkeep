import Foundation

struct Profile {
    let folder: URL
    let preferences: Preferences
    private let contents: Data

    var reports: URL { folder.appending(path: "reports", directoryHint: .isDirectory) }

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
        guard folder.isFileURL, Project.directory(at: folder.path) != nil,
            Project.directory(at: folder.appending(path: "reports").path) != nil
        else { throw ProjectError.folder }

        do {
            let data = try LocalFile.read(folder.appending(path: "Upkeep.json"), limit: 8_388_608)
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

struct ProfileStore {
    let root: URL
    var folder: URL { root.appending(path: "Profile", directoryHint: .isDirectory) }

    // A copied profile must not grant permission to launch an app.
    private var approvalFile: URL { root.appending(path: "approved-editor.json") }
    private var approval: Data?
    var approvedEditor: Editor? {
        guard let approval else { return nil }

        return try? JSONDecoder().decode(Editor.self, from: approval)
    }

    init(root: URL) { self.root = root }

    mutating func load() throws -> Profile {
        do {
            _ = try LocalFile.directory(root)
        } catch POSIXError.ENOENT {
            let parent = try LocalFile.directory(root.deletingLastPathComponent())

            guard mkdirat(parent.fileDescriptor, root.lastPathComponent, 0o700) == 0 else {
                throw ProjectError.create
            }
        }

        approval = try? LocalFile.read(approvalFile, limit: 16_384)

        do {
            _ = try LocalFile.directory(folder)
        } catch POSIXError.ENOENT {
            return try Profile.create(at: folder)
        }

        return try Profile.open(folder)
    }

    mutating func approve(_ editor: Editor?) throws {
        let data = try JSONEncoder().encode(editor)

        do {
            try LocalFile.write(data, to: approvalFile, replacing: approval)
            approval = data
        } catch {
            throw ProjectError.save
        }
    }
}
