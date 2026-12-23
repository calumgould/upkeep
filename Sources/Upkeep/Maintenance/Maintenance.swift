import CryptoKit
import Foundation

enum Maintenance {
    // The runner owns this list. Display configuration cannot extend its permissions.
    static let targets = ["canasta-stats", "calumgould.com", "chessy", "invoice-app"]
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let root = home.appending(path: "Library/Application Support/Personal App Maintenance")
    static let reports = root.appending(path: "reports")
    static let node = home.appending(path: ".nvm/versions/node/v24.21.0/bin/node")
    static let label = "com.calumgould.personal-app-maintenance"
    static let agent = home.appending(path: "Library/LaunchAgents/\(label).plist")
    static let snapshot = "67ce1b599fa4183a22379294b36b464d221bddfd1e7762886c1756b35ca8a5a8"
    static let runner = root.appending(path: "snapshots/\(snapshot)/runner.mts")
    static let dryArguments = [runner.path, "--dry"]

    @concurrent static func schedule() async -> Schedule {
        struct Activation: Decodable {
            let snapshot: String
            let activated: Int64
        }

        guard FileManager.default.fileExists(atPath: agent.path) else { return .missing }

        guard let plist = safeData(agent), matchesSchedule(plist),
            let state = safeData(root.appending(path: "enabled.json")),
            let activation = try? JSONDecoder().decode(Activation.self, from: state),
            activation.snapshot == snapshot, activation.activated > 0,
            activation.activated <= Int64(Date.now.timeIntervalSince1970 * 1000),
            FileManager.default.isExecutableFile(atPath: node.path),
            node.resolvingSymlinksInPath().path == node.path,
            snapshotID(in: runner.deletingLastPathComponent()) == snapshot
        else { return .changed }

        let process = process(URL(filePath: "/bin/launchctl"), ["print", "gui/\(getuid())/\(label)"])
        let pipe = Pipe()
        process.standardOutput = pipe

        async let output = readOutput(pipe.fileHandleForReading)

        do {
            guard try await run(process, timeout: 5) == 0 else { return .unloaded }

            return loadedState(await output)
        } catch {
            try? pipe.fileHandleForWriting.close()
            return .unloaded
        }
    }

    static func matchesSchedule(_ data: Data) -> Bool {
        // The scheduled runner compares the complete XML, including whitespace.
        let intervals = [1, 4, 7, 10].map { month in
            """
            <dict>
                <key>Month</key><integer>\(month)</integer><key>Day</key><integer>1</integer>
                <key>Hour</key><integer>18</integer><key>Minute</key><integer>0</integer>
              </dict>
            """
        }.joined(separator: "\n")
        let arguments = [node.path, runner.path, "--scheduled"].map { value in
            let escaped = value.replacing("&", with: "&amp;").replacing("<", with: "&lt;")
            return "<string>\(escaped)</string>"
        }.joined()
        let expected = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0"><dict>
              <key>Label</key><string>\(label)</string>
              <key>ProgramArguments</key><array>\(arguments)</array>
              <key>RunAtLoad</key><true/>
              <key>StartCalendarInterval</key><array>\(intervals)</array>
            </dict></plist>\n
            """

        return data.elementsEqual(expected.utf8)
    }

    static func loadedState(_ output: String) -> Schedule {
        let lines = output.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }

        guard lines.contains("path = \(agent.path)"), lines.contains("program = \(node.path)"),
            let index = lines.firstIndex(of: "arguments = {"),
            lines.dropFirst(index + 1).starts(with: [node.path, runner.path, "--scheduled", "}"]),
            let state = lines.first(where: { $0.hasPrefix("state = ") })
        else { return .changed }

        return state == "state = not running" ? .loaded : .active
    }

    // Match the runner’s ordered [script name, SHA-256] manifest, including JSON encoding.
    static func snapshotID(in directory: URL) -> String? {
        let names = [
            "runner", "core", "schedule", "maintain", "dependencies",
            "expo", "docker", "review", "codex", "github",
        ]
        var entries: [[String]] = []

        for name in names {
            guard let bytes = safeData(directory.appending(path: name + ".mts")) else { return nil }

            entries.append([name, digest(bytes)])
        }

        guard let data = try? JSONEncoder().encode(entries) else { return nil }

        return digest(data)
    }

    private static func safeData(_ file: URL, limit: Int = 1_048_576) -> Data? {
        guard file.resolvingSymlinksInPath().path == file.path,
            let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
            attributes[.type] as? FileAttributeType == .typeRegular,
            attributes[.ownerAccountID] as? UInt32 == getuid(),
            let mode = attributes[.posixPermissions] as? Int, mode & 0o022 == 0,
            let bytes = attributes[.size] as? Int, bytes <= limit
        else { return nil }

        return try? Data(contentsOf: file, options: .mappedIfSafe)
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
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

    private static func readOutput(_ file: FileHandle) async -> String {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                var data = Data()
                let limit = 1_048_576

                do {
                    while let chunk = try file.read(upToCount: 8192), !chunk.isEmpty {
                        if data.count <= limit { data.append(chunk) }
                    }
                } catch {
                    try? file.close()
                    data.removeAll()
                }

                continuation.resume(returning: data.count <= limit ? String(decoding: data, as: UTF8.self) : "")
            }
        }
    }

    // The runner can keep writing after Upkeep quits. A pipe would lose its reader.
    private static func dryRunOutput() -> FileHandle? {
        guard let file = tmpfile() else { return nil }
        defer { fclose(file) }

        let descriptor = dup(fileno(file))

        guard descriptor >= 0 else { return nil }

        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    private static func firstLine(of output: FileHandle) -> String {
        var bytes = [UInt8](repeating: 0, count: 4097)
        let count = pread(output.fileDescriptor, &bytes, bytes.count, 0)

        guard count > 0, let end = bytes.prefix(count).firstIndex(of: 10) else { return "" }

        return String(decoding: bytes[..<end], as: UTF8.self)
    }

    private static func run(_ process: Process, timeout: TimeInterval? = nil) async throws -> Int32 {
        try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { child in
                continuation.resume(returning: child.terminationStatus)
            }

            do {
                try process.run()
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

    static func trialID(from line: String, started: Date, finished: Date) -> String? {
        let prefix = reports.path + "/"

        guard line.hasPrefix(prefix) else { return nil }

        let id = String(line.dropFirst(prefix.count))

        guard id.wholeMatch(of: /trial-[0-9]{13}/) != nil, let milliseconds = Int64(id.dropFirst(6)),
            milliseconds >= Int64(started.timeIntervalSince1970 * 1000),
            milliseconds <= Int64(finished.timeIntervalSince1970 * 1000)
        else { return nil }

        return id
    }

    @concurrent static func runDryCheck() async -> DryRunResult {
        guard let binary = safeData(node, limit: 150_000_000),
            digest(binary) == "e4b5a3af0e05c75de2eae013904145f40fe7fc2a6e6f17510128bf45cca4e79b",
            await schedule() == .loaded
        else {
            return .notStarted
        }

        guard let output = dryRunOutput() else { return .launchFailed }
        defer { try? output.close() }

        let process = process(node, dryArguments)
        process.standardOutput = output
        let started = Date.now

        do {
            let status = try await run(process)
            let finished = Date.now
            let id = trialID(from: firstLine(of: output), started: started, finished: finished)

            return .finished(success: status == 0, trialID: id)
        } catch {
            return .launchFailed
        }
    }
}
