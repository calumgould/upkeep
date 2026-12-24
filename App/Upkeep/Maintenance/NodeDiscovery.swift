import Foundation
import MachO

struct NodeDiscovery {
    let home: URL
    var root = URL(filePath: "/", directoryHint: .isDirectory)

    static func supported(_ version: String) -> Bool {
        guard let match = version.wholeMatch(of: /v(24|26)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)/),
            let minor = Int(match.2), Int(match.3) != nil
        else { return false }

        return match.1 == "26" || minor >= 12
    }

    func find(version: (URL) async throws -> String) async throws -> URL {
        for candidate in candidates() {
            guard let before = executable(candidate), let result = try? await version(candidate),
                Self.supported(result), let after = executable(candidate), after.st_dev == before.st_dev,
                after.st_ino == before.st_ino, after.st_ctimespec.tv_sec == before.st_ctimespec.tv_sec,
                after.st_ctimespec.tv_nsec == before.st_ctimespec.tv_nsec
            else { continue }

            return candidate
        }

        throw ServiceError.node
    }

    private func candidates() -> [URL] {
        var paths: [URL] = []

        for prefix in ["opt/homebrew", "usr/local"] {
            let base = root.appending(path: prefix)
            let bin = base.appending(path: "bin/node")

            if safeDirectory(bin.deletingLastPathComponent(), homebrew: base) {
                if let node = cellarLink(bin, in: base) {
                    paths.append(node)
                } else {
                    paths.append(bin)
                }
            }

            guard safeDirectory(base.appending(path: "opt"), homebrew: base) else { continue }

            for formula in ["node", "node@26", "node@24"] {
                if let node = cellarLink(base.appending(path: "opt/\(formula)"), in: base, formula: formula) {
                    paths.append(node)
                }
            }
        }

        paths.append(root.appending(path: "usr/bin/node"))
        let versions = home.appending(path: ".nvm/versions/node")

        if safeDirectory(versions), let names = try? FileManager.default.contentsOfDirectory(atPath: versions.path)
        {
            let supported = names.filter(Self.supported).sorted {
                $0.compare($1, options: .numeric) == .orderedDescending
            }

            for name in supported {
                paths.append(versions.appending(path: "\(name)/bin/node"))
            }
        }

        return paths
    }

    private func cellarLink(_ link: URL, in base: URL, formula: String? = nil) -> URL? {
        var info = stat()

        guard lstat(link.path, &info) == 0, info.st_mode & S_IFMT == S_IFLNK,
            info.st_uid == 0 || info.st_uid == getuid(),
            let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)
        else { return nil }

        let path = URL(
            filePath: destination,
            directoryHint: .notDirectory,
            relativeTo: link.deletingLastPathComponent()
        ).absoluteURL
        let node = formula == nil ? path : path.appending(path: "bin/node")
        let cellar = base.appending(path: "Cellar").path + "/"

        guard node.path.hasPrefix(cellar),
            let match = node.path.dropFirst(cellar.count).wholeMatch(
                of: /(node(?:@24|@26)?)\/([0-9]+\.[0-9]+\.[0-9]+)(?:_[0-9]+)?\/bin\/node/
            ), formula == nil || formula == String(match.1), Self.supported("v" + match.2)
        else { return nil }

        return node
    }

    private func safeDirectory(_ folder: URL, homebrew: URL? = nil) -> Bool {
        guard folder.pathComponents.starts(with: root.pathComponents) else { return false }

        var current = root

        for name in folder.pathComponents.dropFirst(root.pathComponents.count) {
            current.append(path: name)
            var info = stat()

            guard lstat(current.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
                info.st_uid == 0 || info.st_uid == getuid(), info.st_mode & 0o002 == 0
            else { return false }

            if info.st_mode & 0o020 != 0 {
                guard let homebrew, current.pathComponents.starts(with: homebrew.pathComponents),
                    info.st_gid == 80
                else { return false }
            }
        }

        return (try? LocalFile.directory(folder)) != nil
    }

    private func executable(_ node: URL) -> stat? {
        let prefix = ["opt/homebrew", "usr/local"].map { root.appending(path: $0) }
            .first { node.pathComponents.starts(with: $0.pathComponents) }
        var info = stat()
        var magic: UInt32 = 0

        guard safeDirectory(node.deletingLastPathComponent(), homebrew: prefix),
            let file = try? LocalFile.openLocal(node), fstat(file.fileDescriptor, &info) == 0,
            info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, info.st_uid == 0 || info.st_uid == getuid(),
            info.st_mode & 0o6022 == 0, info.st_size <= 512 * 1024 * 1024, access(node.path, X_OK) == 0,
            read(file.fileDescriptor, &magic, 4) == 4, [MH_MAGIC_64, FAT_CIGAM, FAT_CIGAM_64].contains(magic),
            let resolved = realpath(node.path, nil)
        else { return nil }
        defer { free(resolved) }

        return String(cString: resolved).utf8.elementsEqual(node.path.utf8) ? info : nil
    }
}
