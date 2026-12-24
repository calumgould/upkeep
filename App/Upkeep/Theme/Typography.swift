import SwiftUI

enum Typography {
    static let appTitle = Font.system(size: 20, weight: .bold, design: .rounded)
    static let pageTitle = Font.system(size: 17, weight: .semibold)
    static let sectionLabel = Font.system(size: 10, weight: .bold)
    static let sectionTracking: CGFloat = 0.7

    static let projectName = Font.system(size: 14, weight: .semibold)
    static let projectSummary = Font.system(size: 12)
    static let projectInitial = Font.system(size: 21, weight: .heavy, design: .rounded)
    static let disclosure = Font.caption.bold()

    static let heading = Font.headline
    static let body = Font.body
    static let detail = Font.callout
    static let counter = Font.caption.monospacedDigit()
    static let repository = Font.body.weight(.medium)

    @MainActor static let report = NSFont.systemFont(ofSize: 13)
    @MainActor static let diff = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
}
