import Foundation
import Synchronization

struct LocalStop: Decodable, Identifiable, Equatable {
    struct Plan: Decodable, Equatable {
        let profile: String
        let owner: String
        let repo: String
        let project: String
    }

    enum Request { case none, present, saved }
    private enum CodingKeys: CodingKey { case grant, plan }

    let grant: String
    let plan: Plan
    fileprivate(set) var request = Request.none

    var id: String { grant }
    var target: String { "\(plan.owner)/\(plan.repo)" }
    fileprivate var marker: String { "revoked-\(grant)" }

    func matches(_ schedule: AutomationGrant) -> Bool {
        grant == schedule.grant && plan.project == schedule.project && plan.owner == schedule.owner
            && plan.repo == schedule.repo
    }
}

struct LocalRevocation: Sendable {
    private struct Record: Decodable {
        struct State: Decodable { let grants: [LocalStop] }
        let state: State
    }

    let directory: URL

    private func openDirectory() throws -> FileHandle {
        let folder = try LocalFile.directory(directory)
        var info = stat()

        guard fstat(folder.fileDescriptor, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o077 == 0 else {
            throw ProjectError.folder
        }

        return folder
    }

    @concurrent func options(in profile: Profile) async throws -> [LocalStop] {
        try options(in: profile, folder: openDirectory())
    }

    private func options(in profile: Profile, folder: FileHandle) throws -> [LocalStop] {
        let data = try LocalFile.readPrivate("state.json", in: folder, limit: 32 * 1024 * 1024)
        let decoder = JSONDecoder()
        let keys = Mutex((seen: Set<[String]>(), duplicate: false))

        // Reject ambiguous targets without decoding unrelated values, including the full account pin.
        decoder.keyDecodingStrategy = .custom { path in
            keys.withLock {
                if !$0.seen.insert(path.map(\.stringValue)).inserted { $0.duplicate = true }
            }

            return path[path.count - 1]
        }

        let grants = try decoder.decode(Record.self, from: data).state.grants

        guard !keys.withLock({ $0.duplicate }) else { throw ServiceError.response }

        var ids = Set<String>()
        var projects = Set<String>()
        var options: [LocalStop] = []

        for var item in grants {
            guard validToken(item.grant), ids.insert(item.grant).inserted else { throw ServiceError.response }

            guard item.plan.profile.utf8.elementsEqual(profile.folder.path.utf8) else { continue }

            guard validOwner(item.plan.owner), Project.validRepository(item.plan.repo),
                Project.validID(item.plan.project), projects.insert(item.plan.project).inserted
            else { throw ServiceError.response }

            var info = stat()

            if fstatat(folder.fileDescriptor, item.marker, &info, AT_SYMLINK_NOFOLLOW) == 0 {
                item.request = .present
            } else if errno != ENOENT {
                throw ServiceError.response
            }

            options.append(item)
        }

        return options
    }

    @concurrent func request(_ item: LocalStop, in profile: Profile) async throws -> LocalStop {
        let folder = try openDirectory()

        guard item.request == .none, try options(in: profile, folder: folder).contains(item) else {
            throw ServiceError.changed
        }

        let flags = O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC
        let descriptor = openat(folder.fileDescriptor, item.marker, flags, 0o600)

        guard descriptor >= 0 else { throw ProjectError.save }

        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try file.write(contentsOf: Data("revoked\n".utf8))
        try file.synchronize()
        try file.close()

        guard fsync(folder.fileDescriptor) == 0 else { throw ProjectError.save }

        var saved = item
        saved.request = .saved
        return saved
    }
}
