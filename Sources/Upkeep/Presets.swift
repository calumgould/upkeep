import Foundation

enum Preset: String, Codable, CaseIterable {
    case local, react, expo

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
            "Check React and browser compatibility, routing, forms and the production build. Flag changes that need a browser test."
        case .expo:
            "Check Expo SDK compatibility, native modules, navigation and local storage. Flag changes that need a device test or a new development build."
        }
    }

    var checks: String {
        switch self {
        case .local: "Open the folder and read linked reports without starting checks."
        case .react: "Dependency updates, npm audit and available type, lint, format, test and web build scripts."
        case .expo:
            "Dependency updates, npm audit, available type, lint, format and test scripts, plus Expo SDK 57 compatibility."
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

struct ReviewPrompts: Codable, Equatable {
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

    static func valid(_ text: String) -> Bool {
        text.utf8.count <= 2000 && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && text.unicodeScalars.allSatisfy {
                [9, 10, 13].contains($0.value) || ($0.value >= 32 && $0.value != 127)
            }
    }
}

struct ProjectRequest: Encodable, Equatable {
    let repo: String
    let preset: Preset
    let prompt: String?
    let notes: String?

    init?(_ project: Project, preferences: Preferences) {
        guard preferences.projects.contains(project), let preset = project.preset, preset != .local,
            let repo = project.repository, Project.validRepository(repo)
        else { return nil }

        self.repo = repo
        self.preset = preset
        prompt = preferences.prompts?[preset]
        notes = project.notes
    }

    func input() throws -> Data {
        guard [prompt, notes].compactMap({ $0 }).allSatisfy(ReviewPrompts.valid) else {
            throw ProjectError.guidance
        }

        let data = try JSONEncoder().encode(self)

        guard data.count <= 32_768 else { throw ProjectError.guidance }

        return data
    }
}
