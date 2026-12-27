import Foundation

enum Preset: String, Codable, CaseIterable {
    case local, react, expo, node, monorepo

    static let previewable = allCases.filter { $0 != .local }

    var title: String {
        switch self {
        case .local: "Local only"
        case .react: "React app"
        case .expo: "React Native (Expo)"
        case .node: "Node.js / TypeScript"
        case .monorepo: "Monorepo"
        }
    }

    var prompt: String {
        let scope: String
        switch self {
        case .local: return ""
        case .react:
            scope = "Keep upgrades compatible with this React app and its framework."
        case .expo:
            scope = "Do not upgrade the Expo SDK. Keep React Native and native modules compatible with it."
        case .node:
            scope = "Respect the supported Node.js versions."
        case .monorepo:
            scope = """
                Check the root and every nested package. Include workspace checks and API tests.
                Do not upgrade the Expo SDK.
                """
        }

        return """
            \(scope)
            Check every direct dependency, including dev, peer and optional dependencies, against its registry.
            Compare with the latest stable release, including major versions outside the declared range.
            Use the project’s tools to update and test compatible stable versions. Respect runtime and peer constraints.
            Preserve patches, exclusions and release safeguards such as minimum release ages.
            Do not change app versions or build numbers. Do not publish or deploy.
            Run the full test suite, including integration tests. Fix regressions without weakening checks.
            PostgreSQL tools are available. Only run migrations on temporary test databases created in this container.
            Never use existing databases or live application services.
            Summarise changes and results. Explain skipped checks and failed lookups.
            List each deferred upgrade with current and latest versions and a reason. Group packages by shared constraint.
            """
    }

    @concurrent static func detect(in folder: URL) async -> Self {
        guard !folder.pathComponents.contains(where: { $0.lowercased() == ".git" }),
            (try? LocalFile.directory(folder)) != nil
        else { return .local }

        let root = Manifest.read(folder.appending(path: "package.json"))

        if root?.workspaces?.declared == true || hasMultiplePackages(in: folder, hasRoot: root != nil) {
            return .monorepo
        }

        guard let root else { return .local }

        let names = Set((root.dependencies ?? [:]).keys).union((root.devDependencies ?? [:]).keys)

        if names.contains("expo") || names.contains("react-native") {
            return names.isSuperset(of: ["react", "expo", "react-native"]) ? .expo : .local
        }

        if names.contains("react") { return .react }

        if !names.isDisjoint(with: ["typescript", "@types/node"])
            || root.engines?["node"]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        {
            return .node
        }

        return .local
    }

    private static func hasMultiplePackages(in folder: URL, hasRoot: Bool) -> Bool {
        guard
            let entries = FileManager.default.enumerator(
                at: folder,
                includingPropertiesForKeys: [],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            )
        else { return false }

        let ignored: Set<String> = [
            "node_modules", "vendor", "pods", "build", "dist", "out", "coverage", "target", "deriveddata",
            "generated",
        ]
        var found = hasRoot
        var remainingManifests = 32

        for case let file as URL in entries.prefix(10_000) {
            if Task.isCancelled { break }

            let name = file.lastPathComponent.lowercased()

            if ignored.contains(name) || entries.level >= 8 {
                entries.skipDescendants()
            }

            guard entries.level > 1, name == "package.json" else { continue }
            guard remainingManifests > 0 else { break }

            remainingManifests -= 1

            guard Manifest.hasPackageDetails(at: file) else { continue }

            if found { return true }

            found = true
        }

        return false
    }
}

private struct Manifest: Decodable {
    private static let byteLimit = 524_288

    let dependencies: [String: String]?
    let devDependencies: [String: String]?
    let engines: [String: String]?
    let workspaces: Workspaces?

    static func read(_ file: URL) -> Self? {
        guard let bytes = try? LocalFile.read(file, limit: byteLimit) else { return nil }

        return try? JSONDecoder().decode(Self.self, from: bytes)
    }

    static func hasPackageDetails(at file: URL) -> Bool {
        guard let bytes = try? LocalFile.read(file, limit: byteLimit),
            let fields = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any]
        else { return false }

        let strings = ["name", "main", "module", "types", "typings", "bin", "exports", "browser"]
        if strings.contains(where: { (fields[$0] as? String).map(validText) == true }) { return true }

        let maps = [
            "scripts", "dependencies", "devDependencies", "peerDependencies", "optionalDependencies",
            "bin", "exports", "browser",
        ]
        return maps.contains { (fields[$0] as? [String: Any])?.isEmpty == false }
            || (fields["exports"] as? [Any])?.isEmpty == false
    }

    struct Workspaces: Decodable {
        let declared: Bool

        init(from decoder: Decoder) throws {
            struct Groups: Decodable { let packages: [String] }
            let value = try decoder.singleValueContainer()
            let paths = (try? value.decode([String].self)) ?? (try? value.decode(Groups.self).packages) ?? []
            declared = paths.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
    }
}

struct MaintenancePrompts: Codable, Equatable {
    var react: String?
    var expo: String?
    var node: String?
    var monorepo: String?

    subscript(preset: Preset) -> String? {
        get {
            switch preset {
            case .react: react
            case .expo: expo
            case .node: node
            case .monorepo: monorepo
            case .local: nil
            }
        }
        set {
            switch preset {
            case .react: react = newValue
            case .expo: expo = newValue
            case .node: node = newValue
            case .monorepo: monorepo = newValue
            case .local: break
            }
        }
    }

    static func validPreview(_ text: String) -> Bool {
        valid(text, limit: 8192) && validText(text)
    }

    static func valid(_ text: String, limit: Int = 2000) -> Bool {
        text.utf8.count <= limit && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && text.unicodeScalars.allSatisfy {
                [9, 10, 13].contains($0.value) || ($0.value >= 32 && $0.value != 127)
            }
    }
}

struct ProjectTarget {
    let repo: String
    let preset: Preset
    let prompt: String

    init?(_ project: Project, preferences: Preferences) {
        guard preferences.projects.contains(project), let preset = project.preset, preset != .local,
            let repo = project.repository, Project.validRepository(repo)
        else { return nil }

        self.repo = repo
        self.preset = preset
        let base = preferences.prompts?[preset] ?? preset.prompt
        prompt = [base, project.notes].compactMap { $0 }.joined(separator: "\n\n")
    }
}
