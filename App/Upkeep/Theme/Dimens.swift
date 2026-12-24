import CoreGraphics

enum Dimens {
    enum Spacing {
        static let tight: CGFloat = 2
        static let compact: CGFloat = 4
        static let textInset: CGFloat = 5
        static let related: CGFloat = 6
        static let small: CGFloat = 8
        static let row: CGFloat = 10
        static let medium: CGFloat = 12
        static let cardInset: CGFloat = 14
        static let large: CGFloat = 16
        static let extraLarge: CGFloat = 20
    }

    enum Radius {
        static let small: CGFloat = 8
        static let row: CGFloat = 11
        static let card: CGFloat = 15
    }

    enum Control {
        static let iconButton: CGFloat = 28
        static let appIcon: CGFloat = 38
        static let projectIcon: CGFloat = 34
        static let minimumHeight: CGFloat = 24
        static let promptHeight: CGFloat = 122
    }

    enum Layout {
        static let panelWidth: CGFloat = 396
        static let editorWidth: CGFloat = 456
        static let browserWidth: CGFloat = 412
        static let statusHeight: CGFloat = 48
        static let projectRowHeight: CGFloat = 56
        static let projectListHeight: CGFloat = 292
        static let repositoryRowHeight: CGFloat = 32
        static let modelListHeight: CGFloat = 214
        static let reviewMaxHeight: CGFloat = 168
        static let confirmationHeight: CGFloat = 420
        static let historyMaxHeight: CGFloat = 390
        static let reportMinHeight: CGFloat = 56
        static let reportMaxHeight: CGFloat = 310
    }
}
