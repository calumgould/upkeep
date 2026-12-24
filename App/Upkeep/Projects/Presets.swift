import Foundation

enum Preset: String, Codable, CaseIterable {
    case local, react, expo

    static let previewable = allCases.filter { $0 != .local }

    var title: String {
        switch self {
        case .local: "Local only"
        case .react: "React app"
        case .expo: "React Native (Expo)"
        }
    }

    var prompt: String {
        switch self {
        case .local: ""
        case .react:
            """
            Use this React project’s own tools to update dependencies to compatible stable versions.
            Run the available checks. Fix regressions without weakening checks. Summarise the changes and results.
            """
        case .expo:
            """
            Use this project’s own tools to update dependencies to compatible stable versions. Do not upgrade the Expo SDK.
            Run the available checks. Fix regressions without weakening checks. Summarise the changes and results.
            """
        }
    }

    static func detect(in folder: URL) -> Self {
        struct Manifest: Decodable {
            let dependencies: [String: String]?
            let devDependencies: [String: String]?
        }

        guard !folder.pathComponents.contains(where: { $0.lowercased() == ".git" }),
            let bytes = try? LocalFile.read(folder.appending(path: "package.json"), limit: 524_288),
            let manifest = try? JSONDecoder().decode(Manifest.self, from: bytes)
        else { return .local }

        let names = Set((manifest.dependencies ?? [:]).keys).union((manifest.devDependencies ?? [:]).keys)

        guard names.contains("react") else { return .local }

        if names.contains("expo") || names.contains("react-native") {
            return names.isSuperset(of: ["expo", "react-native"]) ? .expo : .local
        }

        return .react
    }
}

struct MaintenancePrompts: Codable, Equatable {
    var react: String?
    var expo: String?

    subscript(preset: Preset) -> String? {
        get {
            switch preset {
            case .react: react
            case .expo: expo
            case .local: nil
            }
        }
        set {
            switch preset {
            case .react: react = newValue
            case .expo: expo = newValue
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
