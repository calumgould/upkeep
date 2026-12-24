import Foundation
import Security
import Subprocess
import System

enum Maintenance {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    private static let serviceDirectory = Bundle.main.bundleURL.appending(path: "Contents/Resources/Maintenance")

    static func validScripts(in directory: URL) -> Bool {
        guard (try? LocalFile.directory(directory)) != nil,
            let files = try? FileManager.default.contentsOfDirectory(atPath: directory.path),
            files.sorted() == ["index.mjs", "workspace.mjs"]
        else { return false }

        return files.allSatisfy { LocalFile.isRegular(directory.appending(path: $0), bundled: true) }
    }

    @concurrent static func service(_ request: Data, cancellable: Bool) async throws -> (Data, Int32) {
        if cancellable { return try await verifiedService(request) }

        // Keep the preview and its cleanup independent of cancellation in the calling view.
        return try await Task { try await verifiedService(request) }.value
    }

    private static func verifiedService(_ request: Data) async throws -> (Data, Int32) {
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate)

        guard validScripts(in: serviceDirectory),
            SecStaticCodeCreateWithPath(Bundle.main.bundleURL as CFURL, [], &code) == errSecSuccess,
            let code, SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess
        else { throw ServiceError.bundle }

        guard FileManager.default.homeDirectory(forUser: NSUserName())?.path == home.path else {
            throw ServiceError.node
        }

        let node = try await NodeDiscovery(home: home).find(version: version)
        return try await callService(request, node: node)
    }

    private static func configuration(_ node: URL, arguments: Arguments) -> Configuration {
        Configuration(
            executable: .path(FilePath(node.path)),
            arguments: arguments,
            environment: .custom([
                "HOME": home.path, "LANG": "en_US.UTF-8", "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            ]),
            workingDirectory: "/"
        )
    }

    private static func version(_ node: URL) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask {
                let result = try await Subprocess.run(
                    configuration(node, arguments: ["--version"]),
                    output: .data(limit: 64)
                )

                guard result.terminationStatus.isSuccess,
                    let text = String(data: result.standardOutput, encoding: .utf8), text.last == "\n"
                else { throw ServiceError.node }

                return String(text.dropLast())
            }
            group.addTask {
                try await Task.sleep(for: .seconds(5))
                throw ServiceError.node
            }
            defer { group.cancelAll() }

            guard let version = try await group.next() else { throw ServiceError.node }

            return version
        }
    }

    static func callService(_ bytes: Data, node: URL) async throws -> (Data, Int32) {
        try Task.checkCancellation()
        let script = serviceDirectory.appending(path: "index.mjs")
        let input = Pipe()
        let reader = input.fileHandleForReading
        let writer = input.fileHandleForWriting

        // A child that closes stdin early must not send SIGPIPE to the app.
        guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { throw ServiceError.response }

        do {
            let result = try await Subprocess.run(
                configuration(node, arguments: [script.path, "--app"]),
                input: .fileDescriptor(
                    FileDescriptor(rawValue: reader.fileDescriptor),
                    closeAfterSpawningProcess: false
                ),
                output: .data(limit: 8_388_608),
                error: .discarded
            ) { _ in
                try reader.close()
                defer { try? writer.close() }
                try writer.write(contentsOf: bytes)
            }

            guard case .exited(let status) = result.terminationStatus else { throw ServiceError.response }

            return (result.standardOutput, status)
        } catch let error as SubprocessError where error.code == .spawnFailed || error.code == .executableNotFound
        {
            throw ServiceError.node
        } catch {
            try Task.checkCancellation()
            throw ServiceError.response
        }
    }
}
