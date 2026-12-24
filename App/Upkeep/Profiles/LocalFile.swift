import Foundation

enum LocalFile {
    static func directory(_ url: URL) throws -> FileHandle {
        try openLocal(url, flags: O_DIRECTORY)
    }

    static func openLocal(_ url: URL, flags: Int32 = 0) throws -> FileHandle {
        guard url.isFileURL, url.host()?.isEmpty != false, Project.validPath(url.path) else {
            throw ProjectError.folder
        }

        return try localHandle(open(url.path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC | flags))
    }

    private static func localHandle(_ descriptor: Int32) throws -> FileHandle {
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var volume = statfs()

        guard fstatfs(descriptor, &volume) == 0, volume.f_flags & UInt32(MNT_LOCAL) != 0 else {
            throw ProjectError.folder
        }

        return file
    }

    static func isRegular(_ url: URL, bundled: Bool = false) -> Bool {
        guard let file = try? openLocal(url) else { return false }

        var info = stat()
        guard fstat(file.fileDescriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else {
            return false
        }

        return !bundled || ((info.st_uid == 0 || info.st_uid == getuid()) && info.st_mode & 0o022 == 0)
    }

    static func read(_ url: URL, limit: Int, trusted: Bool = false) throws -> Data {
        try read(openLocal(url), limit: limit, forbiddenPermissions: trusted ? 0o022 : nil)
    }

    static func readPrivate(_ name: String, in folder: FileHandle, limit: Int) throws -> Data {
        guard !name.contains("/"), !name.utf8.contains(0) else { throw ProjectError.invalid }

        let descriptor = openat(folder.fileDescriptor, name, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
        return try read(localHandle(descriptor), limit: limit, forbiddenPermissions: 0o077)
    }

    private static func read(_ file: FileHandle, limit: Int, forbiddenPermissions: mode_t?) throws -> Data {
        var info = stat()

        guard fstat(file.fileDescriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
            forbiddenPermissions.map({ info.st_uid == getuid() && info.st_mode & $0 == 0 }) != false,
            info.st_size <= limit, let data = try file.read(upToCount: limit + 1), data.count == info.st_size
        else { throw ProjectError.invalid }

        return data
    }

    static func write(_ data: Data, to url: URL, replacing previous: Data?) throws {
        let folder = try directory(url.deletingLastPathComponent())
        defer { try? folder.close() }
        let parent = folder.fileDescriptor
        let temp = UUID().uuidString
        let descriptor = openat(parent, temp, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)

        guard descriptor >= 0 else { throw ProjectError.save }

        defer {
            close(descriptor)
            unlinkat(parent, temp, 0)
        }

        try FileHandle(fileDescriptor: descriptor, closeOnDealloc: false).write(contentsOf: data)

        if let previous {
            guard try read(url, limit: previous.count, trusted: true) == previous else { throw ProjectError.save }
        }

        let flags = previous == nil ? UInt32(RENAME_EXCL) : 0

        guard renameatx_np(parent, temp, parent, url.lastPathComponent, flags) == 0 else {
            throw ProjectError.save
        }
    }
}
