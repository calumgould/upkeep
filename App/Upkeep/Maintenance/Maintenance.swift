import Foundation
import Security

enum Maintenance {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    private static let serviceDirectory = Bundle.main.bundleURL.appending(path: "Contents/Resources/Maintenance")

    static func validScripts(in directory: URL) -> Bool {
        let names = ["codex.mjs", "index.mjs"]

        guard (try? LocalFile.directory(directory)) != nil,
            let files = try? FileManager.default.contentsOfDirectory(atPath: directory.path),
            Set(files) == Set(names)
        else { return false }

        return names.allSatisfy { LocalFile.isRegular(directory.appending(path: $0), bundled: true) }
    }

    @concurrent static func service(_ request: Data, cancellable: Bool) async throws -> (Data, Int32) {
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
        return try await callService(request, node: node) { process in
            guard cancellable else { return try await run(process) }

            return try await withTaskCancellationHandler {
                try Task.checkCancellation()
                return try await run(process, cancellable: true)
            } onCancel: {
                if process.isRunning { process.terminate() }
            }
        }
    }

    private static func process(_ executable: URL, _ arguments: [String]) -> Process {
        let child = Process()
        child.executableURL = executable
        child.arguments = arguments
        child.environment = ["HOME": home.path, "LANG": "en_US.UTF-8", "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        child.currentDirectoryURL = URL(filePath: "/")
        child.standardInput = FileHandle.nullDevice
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        return child
    }

    private static func version(_ node: URL) async throws -> String {
        let child = process(node, ["--version"])
        let output = Pipe()
        child.standardOutput = output
        async let response = readOutput(output.fileHandleForReading, limit: 64)

        do {
            guard try await run(child, timeout: 5) == 0, let text = String(data: await response, encoding: .utf8),
                text.last == "\n"
            else { throw ServiceError.node }

            return String(text.dropLast())
        } catch {
            try? output.fileHandleForWriting.close()
            throw ServiceError.node
        }
    }

    private static func readOutput(_ file: FileHandle, limit: Int) async -> Data {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                var data = Data()

                do {
                    while let chunk = try file.read(upToCount: 8192), !chunk.isEmpty {
                        if data.count <= limit { data.append(chunk) }
                    }
                } catch {
                    try? file.close()
                    data.removeAll()
                }

                continuation.resume(returning: data.count <= limit ? data : Data())
            }
        }
    }

    private static func run(_ process: Process, timeout: TimeInterval? = nil, cancellable: Bool = false)
        async throws -> Int32
    {
        try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { child in
                continuation.resume(returning: child.terminationReason == .exit ? child.terminationStatus : -1)
            }

            do {
                try process.run()

                if cancellable && Task.isCancelled && process.isRunning { process.terminate() }
            } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
                return
            }

            if let timeout {
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                    if process.isRunning { process.terminate() }
                }
            }
        }
    }

    static func callService(
        _ bytes: Data,
        node: URL,
        launch: @Sendable (Process) async throws -> Int32
    ) async throws -> (Data, Int32) {
        let script = serviceDirectory.appending(path: "index.mjs")
        let process = process(node, [script.path, "--app"])
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        let writer = input.fileHandleForWriting

        guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { throw ServiceError.response }

        async let response = readOutput(output.fileHandleForReading, limit: 8_388_608)
        async let send: Void = writeInput(bytes, to: writer)
        let status: Int32

        do {
            status = try await launch(process)
        } catch {
            try? input.fileHandleForReading.close()
            try? output.fileHandleForWriting.close()
            throw ServiceError.node
        }

        try? input.fileHandleForReading.close()
        try? output.fileHandleForWriting.close()

        do {
            try await send
        } catch {
            throw ServiceError.response
        }

        return (await response, status)
    }

    @concurrent private static func writeInput(_ data: Data, to file: FileHandle) async throws {
        defer { try? file.close() }
        try file.write(contentsOf: data)
    }
}
