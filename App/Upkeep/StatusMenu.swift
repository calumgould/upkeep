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
    private(set) var path: [Page] = []
    private var confirmingDiscard = false

    private let popover = NSPopover()
    @ObservationIgnored private var windowObserver: NotificationCenter.ObservationToken?
    @ObservationIgnored private lazy var item = NSStatusBar.system.statusItem(
        withLength: NSStatusItem.variableLength
    )

    func applicationDidFinishLaunching(_ notification: Notification) {
        let button = item.button
        button?.target = self
        button?.action = #selector(click)
        button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

        let navigation = Binding(get: { self.path }, set: navigate)
        let panel = Panel(model: model, path: navigation, close: closePanel)
        let host = NSHostingController(rootView: panel)
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.animates = false

        // A transient popover can consume the click that should open the status menu.
        popover.behavior = .applicationDefined
        windowObserver = NotificationCenter.default.addObserver(for: NSWindow.DidResignKeyMessage.self) {
            [weak self] message in
            guard let self, message.window === popover.contentViewController?.view.window,
                message.window.attachedSheet == nil, !confirmingDiscard
            else { return }

            closePanel()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        canPerform(.quit) && canLeavePrompt() ? .terminateNow : .terminateCancel
    }

    func navigate(_ next: [Page]) {
        guard next != path, !model.previewing, canLeavePrompt() else { return }

        path = next
        model.hasPromptEdits = false
    }

    private func canLeavePrompt() -> Bool {
        guard model.hasPromptEdits else { return true }

        guard !confirmingDiscard else { return false }

        confirmingDiscard = true
        defer { confirmingDiscard = false }

        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Discard your prompt changes?"
        alert.addButton(withTitle: "Keep Editing")
        alert.addButton(withTitle: "Discard Changes").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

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

        guard model.canSwitch, !model.choosingLocation, !confirmingDiscard else { return false }

        return command == .quit || model.profile != nil
    }

    @objc private func selectCommand(_ sender: NSMenuItem) {
        if let command = sender.representedObject as? Command { perform(command) }
    }

    func perform(_ command: Command) {
        guard canPerform(command) else { return }

        switch command {
        case .history, .settings:
            navigate([command == .history ? .history : .settings])
            showPanel()
        case .refresh:
            Task { await model.refresh() }
        case .quit:
            NSApp.terminate(nil)
        }
    }
}
