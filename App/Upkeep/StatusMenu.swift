import SwiftUI

@Observable @MainActor
final class StatusMenu: NSObject, NSApplicationDelegate {
    enum Command: Character, CaseIterable {
        case history = "y"
        case refresh = "r"
        case settings = ","
        case quit = "q"

        var title: String {
            switch self {
            case .history: "History"
            case .refresh: "Refresh Reports"
            case .settings: "Settings…"
            case .quit: "Quit Upkeep"
            }
        }
    }

    let model = Dashboard(service: .bundled)
    var path: [Page] = []
    private let popover = NSPopover()
    @ObservationIgnored private lazy var item = NSStatusBar.system.statusItem(
        withLength: NSStatusItem.variableLength
    )

    func applicationDidFinishLaunching(_ notification: Notification) {
        let button = item.button
        button?.target = self
        button?.action = #selector(click)
        button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

        @Bindable var menu = self
        let panel = Panel(model: model, path: $menu.path, close: closePanel)
        let host = NSHostingController(rootView: panel)
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.animates = false

        // A transient popover can consume the click that should open the status menu.
        popover.behavior = .applicationDefined
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowDidResignKey),
            name: NSWindow.didResignKeyNotification,
            object: nil
        )

        model.startMonitoring()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func updateStatus() {
        item.button?.image = model.mark.image
        item.button?.toolTip = "Upkeep · \(model.status)"
        item.button?.setAccessibilityLabel("Upkeep: \(model.status)")
    }

    @objc private func click(_ button: NSStatusBarButton) {
        let event = NSApp.currentEvent

        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            closePanel()
            let origin = NSPoint(x: 0, y: button.bounds.maxY)
            contextMenu().popUp(positioning: nil, at: origin, in: button)
        } else if popover.isShown {
            closePanel()
        } else {
            showPanel()
        }
    }

    private func showPanel() {
        guard let button = item.button else { return }

        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .maxY)
        popover.contentViewController?.view.window?.makeKey()

        if model.canStart { Task { await model.refresh() } }
    }

    @objc private func windowDidResignKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === popover.contentViewController?.view.window,
            window.attachedSheet == nil
        else { return }

        closePanel()
    }

    func closePanel() {
        popover.performClose(nil)
    }

    private func contextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        for command in Command.allCases {
            if command == .quit { menu.addItem(.separator()) }

            let entry = menu.addItem(
                withTitle: command.title,
                action: #selector(selectCommand),
                keyEquivalent: String(command.rawValue)
            )
            entry.target = self
            entry.representedObject = command
            entry.isEnabled = canPerform(command)
        }

        return menu
    }

    private func canPerform(_ command: Command) -> Bool {
        if command == .refresh { return model.canStart && !model.refreshing }

        guard model.canSwitch, !model.choosingLocation else { return false }

        switch path.last {
        case .prompts, .setup, .check, .schedule: return false
        default: return command == .quit || model.profile != nil
        }
    }

    @objc private func selectCommand(_ sender: NSMenuItem) {
        if let command = sender.representedObject as? Command { perform(command) }
    }

    func perform(_ command: Command) {
        guard canPerform(command) else { return }

        switch command {
        case .history, .settings:
            path = [command == .history ? .history : .settings]
            showPanel()
        case .refresh:
            Task { await model.refresh() }
        case .quit:
            NSApp.terminate(nil)
        }
    }
}
