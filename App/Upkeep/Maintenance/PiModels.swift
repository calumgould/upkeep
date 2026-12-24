import Foundation

struct PiModel: Codable, Hashable {
    let provider: String
    let model: String

    var name: String { "\(provider)/\(model)" }
}

enum ThinkingLevel: String, Codable, CaseIterable {
    case off, minimal, low, medium, high, xhigh, max
}

struct PiSelection: Equatable {
    let model: PiModel
    let thinking: ThinkingLevel
}

struct PiModelOption: Decodable {
    let provider: String
    let model: String
    let thinkingLevels: [ThinkingLevel]

    var identity: PiModel { PiModel(provider: provider, model: model) }

    func clamped(_ level: ThinkingLevel) -> ThinkingLevel {
        // Pi prefers the next higher level, then the highest remaining level.
        let higher = ThinkingLevel.allCases.drop { $0 != level }

        return higher.first(where: thinkingLevels.contains) ?? thinkingLevels.last ?? .off
    }
}

struct PiModels: Decodable {
    let models: [PiModelOption]
    let defaultModel: PiModel?
    let defaultThinkingLevel: ThinkingLevel

    func option(for preferences: Preferences) -> PiModelOption? {
        guard let selected = preferences.piModel ?? defaultModel else { return nil }

        return models.first { $0.identity == selected && !$0.thinkingLevels.isEmpty }
    }

    func selection(for preferences: Preferences) -> PiSelection? {
        guard let option = option(for: preferences) else { return nil }

        let level = option.clamped(preferences.piThinking ?? defaultThinkingLevel)

        return PiSelection(model: option.identity, thinking: level)
    }
}
