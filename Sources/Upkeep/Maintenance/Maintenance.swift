import CryptoKit
import Foundation

struct RunnerInfo: Decodable {
    struct Target: Decodable {
        let id: String
        let minimumFiles: Int
        let preset: Preset
        var deployment: String?
    }

    let owner: String
    let label: String
    let targets: [Target]
    var agent: URL { Maintenance.home.appending(path: "Library/LaunchAgents/\(label).plist") }
}

struct Maintenance {
    let info: RunnerInfo
    private let folder: URL

    private init(info: RunnerInfo, folder: URL) {
        self.info = info
        self.folder = folder
    }

    static func scheduledInfo(in folder: URL) -> RunnerInfo? {
        guard folder.path == personal.path, let data = safeData(folder.appending(path: "integration.json")) else {
            return nil
        }

        return approvedInfo(data)
    }

    static func verified(in folder: URL, reports directory: URL) -> Self? {
        guard directory.path == reports.path, let info = scheduledInfo(in: folder),
            Project.directory(at: directory.path) != nil
        else { return nil }

        return Maintenance(info: info, folder: folder)
    }

    static func approvedInfo(_ data: Data) -> RunnerInfo? {
        guard digest(data) == "4ae6a6cb6ad232c7d2232864f4fd8e86f0110e431e1da2fad4340f4c95c20594" else {
            return nil
        }

        return try? JSONDecoder().decode(RunnerInfo.self, from: data)
    }

    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let personal = home.appending(path: "Library/Application Support/Upkeep/Personal")
    static let root = home.appending(path: "Library/Application Support/Personal App Maintenance")
    static let reports = root.appending(path: "reports")
    static let node = home.appending(path: ".nvm/versions/node/v24.21.0/bin/node")
    static let snapshot = "0628654bbb5ec256c4eb33928c643d69d7f68c2a4afe6211198e01107d10f88f"
    static let runner = root.appending(path: "snapshots/\(snapshot)/runner.mts")
    static let dryArguments = [runner.path, "--dry"]

    @concurrent func schedule() async -> Schedule {
        await Self.schedule(for: info)
    }

    private static func schedule(for info: RunnerInfo) async -> Schedule {
        struct Activation: Decodable {
            let snapshot: String
            let activated: Int64
        }

        guard FileManager.default.fileExists(atPath: info.agent.path) else { return .missing }

        guard let plist = safeData(info.agent), matchesSchedule(plist, label: info.label),
            let state = safeData(root.appending(path: "enabled.json")),
            let activation = try? JSONDecoder().decode(Activation.self, from: state),
            activation.snapshot == snapshot, activation.activated > 0,
            activation.activated <= Int64(Date.now.timeIntervalSince1970 * 1000),
            FileManager.default.isExecutableFile(atPath: node.path),
            node.resolvingSymlinksInPath().path == node.path,
            snapshotID(in: runner.deletingLastPathComponent()) == snapshot
        else { return .changed }

        let process = process(URL(filePath: "/bin/launchctl"), ["print", "gui/\(getuid())/\(info.label)"])
        let pipe = Pipe()
        process.standardOutput = pipe

        async let output = readOutput(pipe.fileHandleForReading)

        do {
            guard try await run(process, timeout: 5) == 0 else { return .unloaded }

            return loadedState(String(decoding: await output, as: UTF8.self), agent: info.agent)
        } catch {
            try? pipe.fileHandleForWriting.close()
            return .unloaded
        }
    }

    static func matchesSchedule(_ data: Data, label: String) -> Bool {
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

    static func loadedState(_ output: String, agent: URL) -> Schedule {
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
            "expo", "docker", "review", "codex", "github", "policy",
        ]
        var entries: [[String]] = []

        for name in names {
            guard let bytes = safeData(directory.appending(path: name + ".mts")) else { return nil }

            entries.append([name, digest(bytes)])
        }

        guard let policy = safeData(directory.appending(path: "policy.json"), limit: 65_536) else { return nil }

        entries.append(["policy.json", digest(policy)])

        guard let data = try? JSONEncoder().encode(entries) else { return nil }

        return digest(data)
    }

    private static func safeData(_ file: URL, limit: Int = 1_048_576) -> Data? {
        try? LocalFile.read(file, limit: limit, trusted: true)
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

    private static func readOutput(_ file: FileHandle, limit: Int = 1_048_576) async -> Data {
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
                continuation.resume(returning: child.terminationReason == .exit ? child.terminationStatus : -1)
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

    private func ready(_ profile: Profile) async -> Bool {
        guard profile.folder.path == folder.path, Self.verified(in: folder, reports: profile.reports) != nil,
            await schedule() == .loaded, let binary = Self.safeData(Self.node, limit: 150_000_000),
            Self.digest(binary) == "e4b5a3af0e05c75de2eae013904145f40fe7fc2a6e6f17510128bf45cca4e79b",
            let current = try? Profile.open(folder), current.preferences == profile.preferences,
            Self.verified(in: folder, reports: current.reports) != nil
        else { return false }

        return true
    }

    @concurrent func runProject(_ request: ProjectRequest, in profile: Profile) async throws -> String {
        guard await ready(profile),
            let project = profile.preferences.projects.first(where: { $0.repository == request.repo }),
            ProjectRequest(project, preferences: profile.preferences) == request
        else { throw ProjectCheckError.unavailable }

        return try await Self.check(request, in: profile) { process in try await Self.run(process) }
    }

    static func check(
        _ request: ProjectRequest,
        in profile: Profile,
        launch: @Sendable (Process) async throws -> Int32
    ) async throws -> String {
        let process = process(node, [runner.path, "--dry-project"])
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        let bytes = try request.input()
        let writer = input.fileHandleForWriting

        guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { throw ProjectCheckError.unavailable }

        async let response = readOutput(output.fileHandleForReading, limit: 4_194_303)
        async let send: Void = writeInput(bytes, to: writer)
        let status: Int32

        do {
            status = try await launch(process)
        } catch {
            try? input.fileHandleForReading.close()
            try? output.fileHandleForWriting.close()
            throw ProjectCheckError.unavailable
        }

        try? input.fileHandleForReading.close()
        try? output.fileHandleForWriting.close()

        do {
            try await send
        } catch {
            throw ProjectCheckError.response
        }

        let report = try await ProjectReport.validate(
            response,
            repo: request.repo,
            preset: request.preset,
            exit: status
        )
        return try profile.saveProjectReport(report)
    }

    @concurrent private static func writeInput(_ data: Data, to file: FileHandle) async throws {
        defer { try? file.close() }
        try file.write(contentsOf: data)
    }

    @concurrent func runDryCheck(in profile: Profile) async -> DryRunResult {
        guard await ready(profile) else { return .notStarted }

        return await Self.runDryCheck()
    }

    private static func runDryCheck() async -> DryRunResult {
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
