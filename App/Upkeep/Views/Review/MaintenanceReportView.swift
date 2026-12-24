import Accessibility
import SwiftUI

struct MaintenanceReportView: View {
    let model: Dashboard
    let report: ReportSummary
    @State private var details: ReportDetails?
    @State private var showingChanges = false
    @State private var copyStatus: String?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(report.outcome.title).font(.headline)
                Spacer()
                Text(report.timestamp.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
            }
            Text(verbatim: "\(report.owner)/\(report.repo) · main").fontWeight(.medium)
            Text(verbatim: report.summary).lineLimit(4).help(report.summary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)

        if let details {
            let changes = showingChanges ? details.diff : nil
            ReportTextView(text: changes ?? details.markdown, monospaced: changes != nil)
                .id(showingChanges)

            HStack {
                Button("Copy Report") { copy(details.markdown, name: "Report") }

                if let diff = details.diff {
                    Button("Copy Diff") { copy(diff, name: "Diff") }

                    Spacer()

                    Button(showingChanges ? "View Report" : "View Changes") {
                        showingChanges.toggle()
                        copyStatus = nil
                    }
                }
            }
            .controlSize(.small)

            if let copyStatus {
                Text(copyStatus).font(.callout)
            }
        } else if let error {
            Text(verbatim: error).fixedSize(horizontal: false, vertical: true)
            Button("Try Again") { self.error = nil }
        } else {
            ActivityIndicator("Loading report")
                .frame(minHeight: 56)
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
            view.textContainerInset = NSSize(width: 5, height: 8)
            view.font = monospaced ? .monospacedSystemFont(ofSize: 12, weight: .regular) : .systemFont(ofSize: 13)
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
            with: CGSize(width: max(1, width - 2 * padding), height: 310),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        let height = ceil(bounds.height) + 2 * view.textContainerInset.height
        return CGSize(width: width, height: min(310, max(56, height)))
    }

    func updateNSView(_ view: NSScrollView, context: Context) {}
}
