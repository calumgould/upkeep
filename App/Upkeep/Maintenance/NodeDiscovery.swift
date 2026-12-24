import Foundation

struct NodeDiscovery {
    let home: URL
    var root = URL(filePath: "/", directoryHint: .isDirectory)

    static func supported(_ version: String) -> Bool {
        version.wholeMatch(of: /v26\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)/) != nil
    }

    func find(version: (URL) async throws -> String) async throws -> URL {
        for candidate in candidates() where FileManager.default.isExecutableFile(atPath: candidate.path) {
            try Task.checkCancellation()
            let node = candidate.resolvingSymlinksInPath()

            if let result = try? await version(node), Self.supported(result) { return node }
        }

        throw ServiceError.node
    }

    private func candidates() -> [URL] {
        var paths: [URL] = []

        for prefix in ["opt/homebrew", "usr/local"] {
            for path in ["bin/node", "opt/node/bin/node", "opt/node@26/bin/node"] {
                paths.append(root.appending(path: "\(prefix)/\(path)"))
            }
        }

        paths.append(root.appending(path: "usr/bin/node"))
        let versions = home.appending(path: ".nvm/versions/node")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: versions.path)) ?? []
        let releases = names.filter(Self.supported).sorted {
            $0.compare($1, options: .numeric) == .orderedDescending
        }

        return paths + releases.map { versions.appending(path: "\($0)/bin/node") }
    }
}
