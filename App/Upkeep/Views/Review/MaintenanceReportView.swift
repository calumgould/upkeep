import Accessibility
import SwiftUI

struct MaintenanceReportView: View {
    let model: Dashboard
    let report: ReportSummary
    @Binding var path: [Page]
    @State private var details: ReportDetails?
    @State private var showingChanges = false
    @State private var copyStatus: String?
    @State private var error: String?

    var body: some View {
        PanelHeader(path: $path) {
            if let details, let diff = details.diff {
                IconButton(
                    title: showingChanges ? "View Report" : "View Changes",
                    symbol: showingChanges ? "doc.text" : "plusminus"
                ) {
                    showingChanges.toggle()
                    copyStatus = nil
                }

                Menu("Copy", systemImage: "doc.on.doc") {
                    Button("Copy Report") { copy(details.markdown, name: "Report") }
                    Button("Copy Diff") { copy(diff, name: "Diff") }
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .panelIcon("Copy")
            } else {
                IconButton(title: "Copy Report", symbol: "doc.on.doc") {
                    if let details { copy(details.markdown, name: "Report") }
                }
                .disabled(details == nil)
            }
        }

        VStack(alignment: .leading, spacing: Dimens.Spacing.related) {
            HStack {
                Text(report.outcome.title).font(Typography.heading)
                Spacer()
                Text(report.timestamp.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
            }
            Text(verbatim: "\(report.owner)/\(report.repo) · main").font(Typography.repository)
            Text(verbatim: report.summary).lineLimit(4).help(report.summary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)

        if let details {
            let changes = showingChanges ? details.diff : nil
            ReportTextView(text: changes ?? details.markdown, monospaced: changes != nil)
                .id(showingChanges)

            if let copyStatus {
                Text(copyStatus).font(Typography.detail)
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

    private func copy(_ text: String, name: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let copied = pasteboard.setString(text, forType: .string)

        let message = copied ? "\(name) copied." : "Couldn’t copy the \(name.lowercased()). Try again."
        copyStatus = message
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
    let monospaced: Bool

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()

        if let view = scroll.documentView as? NSTextView {
            view.isEditable = false
            view.isSelectable = true
            view.isRichText = false
            view.isAutomaticLinkDetectionEnabled = false
            view.textContainerInset = NSSize(width: Dimens.Spacing.textInset, height: Dimens.Spacing.small)
            view.font = monospaced ? Typography.diff : Typography.report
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
