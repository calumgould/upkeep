import SwiftUI

struct MaintenanceReportView: View {
    let model: Dashboard
    let report: ReportSummary
    @Binding var path: [Page]
    @State var details: ReportDetails?
    @State var showingChanges = false
    @State var confirming = false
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
            if confirming, model.canDecide(report), let hash = report.hash {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Push this change to main?").font(.headline)
                    Text(verbatim: "\(report.owner)/\(report.repo) · main")
                    Text(verbatim: "Change: \(hash)").font(.system(.callout, design: .monospaced))
                    Text("Upkeep will recheck this proposal before pushing. A push may deploy the app.")
                }
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(14)
                .card()

                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { confirming = false }
                    Button("Approve & Push") { decide(approval: details) }
                        .disabled(!model.canStart)
                }
            } else {
                let changes = showingChanges ? details.diff : nil
                ReportTextView(text: changes ?? details.markdown, monospaced: changes != nil)
                    .id(showingChanges)

                if report.outcome == .review && !model.canDecide(report) {
                    Text("This proposal isn’t available for approval. Refresh and check Automation.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }

                HStack {
                    skipButton

                    Spacer()

                    if details.diff != nil {
                        Button(showingChanges ? "View Report" : "View Changes") { showingChanges.toggle() }
                    }

                    if showingChanges && model.canDecide(report) {
                        Button("Approve & Push…") { confirming = true }.disabled(!model.canStart)
                    }
                }
            }
        } else if let error {
            Text(verbatim: error).fixedSize(horizontal: false, vertical: true)
            HStack {
                skipButton
                Spacer()
                Button("Try Again") { self.error = nil }
            }
        } else {
            ActivityIndicator("Loading report")
                .frame(minHeight: 56)
                .task { await load() }
        }
    }

    @ViewBuilder private var skipButton: some View {
        if model.canDecide(report, skipping: true) {
            Button("Skip") { decide() }
                .help("Dismiss this proposal without publishing changes")
                .disabled(!model.canStart)
        }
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

    private func decide(approval: ReportDetails? = nil) {
        guard model.canDecide(report, skipping: approval == nil), approval == nil || (confirming && showingChanges)
        else { return }

        Task {
            let result: Void? = await model.perform(
                approval == nil ? "Skipping the proposal…" : "Rechecking the proposal…",
                refreshAfter: true
            ) { profile in
                guard model.canDecide(report, skipping: approval == nil) else { throw ServiceError.changed }

                if let approval {
                    guard approval.report == report else { throw ServiceError.changed }

                    try await model.service.approve(profile, status: model.automation, details: approval)
                } else {
                    try await model.service.skip(profile, status: model.automation, report: report)
                }
            }

            confirming = false

            if result != nil { path = [.history] }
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
