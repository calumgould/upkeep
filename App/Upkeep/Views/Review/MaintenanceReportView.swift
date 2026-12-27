import Accessibility
import SwiftUI

struct MaintenanceReportView: View {
    let model: Dashboard
    let report: ReportSummary
    @Binding var path: [Page]
    @State private var details: ReportDetails?
    @State private var actionStatus: String?
    @State private var error: String?
    @State private var destination: ReviewDestination?
    @State private var delivery: Delivery?

    var body: some View {
        PanelHeader(path: $path) {
            IconButton(title: "Open in Editor", symbol: "arrow.up.right.square") {
                guard let details else { return }

                Task { actionStatus = await model.openInEditor(details) }
            }
            .disabled(details == nil || !model.canStart)

            Menu {
                if let details {
                    Button("Show in Finder", systemImage: "folder") {
                        guard let profile = model.profile,
                            let file = details.savedFile(.report, in: profile)
                        else {
                            actionStatus = "The saved file is unavailable."
                            return
                        }

                        actionStatus = nil
                        NSWorkspace.shared.activateFileViewerSelecting([file])
                    }

                    Divider()

                    Button("Copy Report") { copy(details.markdown, name: "Report") }
                    if let diff = details.diff {
                        Button("Copy Diff") { copy(diff, name: "Diff") }
                    }
                }
            } label: {
                Label("Actions", systemImage: "ellipsis")
                    .labelStyle(.iconOnly)
                    .frame(width: Dimens.Control.minimumHeight, height: Dimens.Control.minimumHeight)
                    .contentShape(Circle())
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .controlSize(.large)
            .glassEffect(.regular.interactive(), in: .circle)
            .frame(width: Dimens.Control.iconButton, height: Dimens.Control.iconButton)
            .help("Actions")
            .disabled(details == nil)
        }

        VStack(alignment: .leading, spacing: Dimens.Spacing.related) {
            HStack {
                let mode = report.outcome == .archived ? nil : report.runMode
                Text(mode?.title ?? report.outcome.title).font(Typography.heading)
                Spacer()
                Text(report.timestamp.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
            }
            Text(verbatim: "\(report.owner)/\(report.repo) · main").font(Typography.repository)
            if report.isReviewRun, report.runMode == nil {
                Text(report.effectiveRunMode.title).font(Typography.detail).foregroundStyle(.secondary)
            }
            Text(verbatim: report.displaySummary).lineLimit(4).help(report.displaySummary)
            if report.hasProposedChanges, details != nil { ValidationLabel(report: report) }

            if let result = report.delivery {
                if result.state == .pending && model.runningProjects.contains(report.project) {
                    Text(result.number == nil ? "Publishing…" : "Waiting for GitHub checks and reviews…")
                        .font(Typography.detail).foregroundStyle(.secondary)
                } else if let message = result.message {
                    Text(verbatim: message).font(Typography.detail).foregroundStyle(.red)
                }

                let repo = "https://github.com/\(report.owner)/\(report.repo)"
                if let number = result.number, let url = URL(string: "\(repo)/pull/\(number)") {
                    Link("View PR #\(number) on GitHub", destination: url)
                }

                if let sha = result.sha, let url = URL(string: "\(repo)/commit/\(sha)") {
                    Link("View commit \(sha.prefix(8))", destination: url)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)

        .sheet(item: $destination, onDismiss: finishReview) { destination in
            if let details {
                ReviewConfirmation(model: model, details: details, destination: destination) { delivery = $0 }
            }
        }

        if model.currentProposals.contains(report) {
            let dismissed = model.isDismissed(report)
            let eligible =
                !dismissed && report.delivery == nil && report.validationStatus == .passed
                && details?.patchSHA256 != nil
                && (report.effectiveRunMode == .manualReview || report.effectiveRunMode == .pullRequest)

            HStack {
                if eligible {
                    if report.effectiveRunMode == .pullRequest {
                        Button("Open Pull Request…") { startReview(.pullRequest) }
                            .buttonStyle(.glassProminent)
                            .disabled(!model.runningProjects.isEmpty)
                    } else {
                        Menu("Apply Changes…") {
                            Button("Apply Locally…") { startReview(.local) }
                                .disabled(!model.projects.contains { $0.id == report.project && $0.path != nil })
                            Button("Open Pull Request…") { startReview(.pullRequest) }
                        }
                        .fixedSize()
                        .disabled(!model.runningProjects.isEmpty)
                    }
                }

                Button(dismissed ? "Restore Review" : "Dismiss Review") {
                    model.setReviewDismissed(!dismissed, for: report)
                }
                .help(dismissed ? "Return this report to Changes to review" : "Keep this report in History")
            }
            .disabled(!model.canStart)

            if eligible && !model.runningProjects.isEmpty {
                Text("Wait for active runs to finish.").font(Typography.detail).foregroundStyle(.secondary)
            }
        }

        if let details {
            ReportTextView(text: details.markdown)

            if let actionStatus {
                Text(actionStatus).font(Typography.detail).fixedSize(horizontal: false, vertical: true)
            }
        } else if let error {
            Text(verbatim: error).fixedSize(horizontal: false, vertical: true)
            Button("Try Again") { self.error = nil }
        } else {
            ActivityIndicator("Loading report")
                .panelStatus()
                .task { await load() }
        }
    }

    private func startReview(_ selection: ReviewDestination) {
        guard model.canStart, model.runningProjects.isEmpty, model.changesToReview.contains(report) else { return }

        model.reviewing = true
        destination = selection
    }

    private func finishReview() {
        model.reviewing = false

        if let delivery, path.last == .maintenance(report) {
            var updated = report
            updated.delivery = delivery
            model.record(updated)
            path[path.count - 1] = .maintenance(updated)
        }

        Task { await model.refresh() }
    }

    private func copy(_ text: String, name: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let copied = pasteboard.setString(text, forType: .string)

        let message = copied ? "\(name) copied." : "Couldn’t copy the \(name.lowercased()). Try again."
        actionStatus = message
        AccessibilityNotification.Announcement(message).post()
    }

    private func load() async {
        guard let profile = model.profile, details == nil else { return }

        do {
            let result = try await model.service.details(profile, report: report)
            if !Task.isCancelled { details = result }
        } catch {
            if !Task.isCancelled { self.error = (error as? ServiceError ?? .response).localizedDescription }
        }
    }
}

private struct ReportTextView: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()

        if let view = scroll.documentView as? NSTextView {
            view.isEditable = false
            view.isSelectable = true
            view.isRichText = false
            view.isAutomaticLinkDetectionEnabled = false
            view.textContainerInset = NSSize(width: Dimens.Spacing.textInset, height: Dimens.Spacing.small)
            view.font = Typography.report
            view.string = text
        }

        return scroll
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0,
            let view = nsView.documentView as? NSTextView, let font = view.font
        else { return nil }

        let padding = view.textContainerInset.width + (view.textContainer?.lineFragmentPadding ?? 0)
        let bounds = (text as NSString).boundingRect(
            with: CGSize(width: max(1, width - 2 * padding), height: Dimens.Layout.reportMaxHeight),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        let height = ceil(bounds.height) + 2 * view.textContainerInset.height
        return CGSize(
            width: width,
            height: min(Dimens.Layout.reportMaxHeight, max(Dimens.Layout.reportMinHeight, height))
        )
    }

    func updateNSView(_ view: NSScrollView, context: Context) {}
}
