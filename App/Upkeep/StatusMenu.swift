import SwiftUI
import UserNotifications

final class StatusPanel: NSPanel {
    private weak var anchor: NSView?
    private var anchorObserver: NotificationCenter.ObservationToken?
    private var contentHeight = Dimens.Layout.statusHeight

    override var canBecomeKey: Bool { true }

    init(content: Panel) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: Dimens.Layout.panelWidth, height: contentHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]

        // Measure the content independently of the window, even when the screen limits its height.
        let host = NSHostingView(
            rootView: ScrollView {
                content.onGeometryChange(for: CGFloat.self) {
                    ceil($0.size.height)
                } action: { [weak self] height in
                    self?.contentHeight = height
                    self?.reposition()
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .clipShape(RoundedRectangle(cornerRadius: Dimens.Radius.card))
        )
        host.sizingOptions = []
        contentView = host
        anchorObserver = NotificationCenter.default.addObserver(for: NSWindow.DidMoveMessage.self) {
            [weak self] message in
            guard let self, isVisible, message.window === anchor?.window else { return }

            reposition()
        }
    }

    private var anchorFrame: NSRect? {
        guard let anchor, let window = anchor.window else { return nil }

        return window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
    }

    var pressingStatusButton: Bool {
        NSEvent.pressedMouseButtons & 0b11 != 0 && anchorFrame?.contains(NSEvent.mouseLocation) == true
    }

    func show(below button: NSView) {
        anchor = button
        reposition()
        NSApp.activate()
        makeKeyAndOrderFront(nil)
    }

    func reposition() {
        guard let button = anchorFrame, let screen = anchor?.window?.screen else { return }

        let bounds = screen.visibleFrame.insetBy(dx: Dimens.Spacing.compact, dy: Dimens.Spacing.compact)
        let top = min(bounds.maxY, button.minY - Dimens.Spacing.compact)
        let width = Dimens.Layout.panelWidth
        let height = min(contentHeight, top - bounds.minY)
        let x = max(bounds.minX, min(round(button.midX - width / 2), bounds.maxX - width))
        let next = NSRect(x: x, y: top - height, width: width, height: height)

        guard height > 0, next != frame else { return }

        setFrame(next, display: true)
    }
}

@Observable @MainActor
final class StatusMenu: NSObject, NSApplicationDelegate, NSWindowDelegate {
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

    @ObservationIgnored private var panel: StatusPanel?
    @ObservationIgnored private var mouseMonitor: Any?
    @ObservationIgnored private var progressTimer: Timer?
    @ObservationIgnored private lazy var item = NSStatusBar.system.statusItem(
        withLength: NSStatusItem.variableLength
    )

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        model.notify = RunNotifications.send
        _ = Updates.controller

        let button = item.button
        button?.target = self
        button?.action = #selector(click)
        button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

        let navigation = Binding(get: { self.path }, set: navigate)
        panel = StatusPanel(content: Panel(model: model, path: navigation, close: closePanel))
        panel?.delegate = self

        if model.firstLaunch {
            path = [.settings, .checkSetup]
            showPanel()
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(checkSchedules),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        Timer.scheduledTimer(
            timeInterval: 60,
            target: self,
            selector: #selector(checkSchedules),
            userInfo: nil,
            repeats: true
        )
        model.checkSchedules()
    }

    @objc private func checkSchedules(_ sender: Any) {
        model.checkSchedules()
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        panel?.reposition()
    }

    func applicationDidResignActive(_ notification: Notification) {
        dismissIfOutside()
    }

    func windowDidResignKey(_ notification: Notification) {
        guard !model.choosingEditor else { return }

        dismissIfOutside()
    }

    private func dismissIfOutside() {
        // The status button handles its own mouse-up. Closing on mouse-down would reopen the panel.
        guard let panel, panel.isVisible, !panel.pressingStatusButton, panel.attachedSheet == nil,
            NSApp.modalWindow == nil, !confirmingDiscard
        else { return }

        closePanel()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        canPerform(.quit) && canLeavePrompt() ? .terminateNow : .terminateCancel
    }

    func navigate(_ next: [Page]) {
        guard !model.reviewing, next != path, canLeavePrompt() else { return }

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
        } else if panel?.isVisible == true {
            closePanel()
        } else {
            showPanel()
        }
    }

    private func showPanel() {
        guard let button = item.button, let panel else { return }

        panel.show(below: button)

        if mouseMonitor == nil {
            let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
            mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
                self?.dismissIfOutside()
            }
        }

        if progressTimer == nil {
            progressTimer = Timer.scheduledTimer(
                timeInterval: 5,
                target: self,
                selector: #selector(refreshPublishing),
                userInfo: nil,
                repeats: true
            )
        }

        if model.canStart { Task { await model.refresh() } }
    }

    @objc private func refreshPublishing(_ timer: Timer) {
        guard panel?.isVisible == true, model.canStart, !model.refreshing, model.needsPublishingRefresh else {
            return
        }

        Task { await model.refresh() }
    }

    func closePanel() {
        guard !model.reviewing else { return }

        progressTimer?.invalidate()
        progressTimer = nil

        if let mouseMonitor {
            NSEvent.removeMonitor(mouseMonitor)
            self.mouseMonitor = nil
        }

        panel?.orderOut(nil)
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

        guard !model.isBusy, !confirmingDiscard else { return false }

        if command == .quit { return model.runningProjects.isEmpty }

        return model.profile != nil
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
