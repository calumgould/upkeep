import AppKit

enum MenuMark: String {
    case idle = "MenuIdle"
    case issue = "MenuIssue"
    case running = "MenuRunning"

    var image: NSImage? { NSImage(named: rawValue) }
}
