import SwiftUI

struct DashboardView: View {
    let model: Dashboard
    @Binding var path: [Page]

    var body: some View {
        PanelHeader(path: $path) {
            ProjectButton(model: model)
            RefreshReportsButton(model: model)
            IconButton(title: "History", symbol: "clock") { path.append(.history) }
            IconButton(title: "Settings", symbol: "gearshape") { path.append(.settings) }
                .disabled(!model.canStart)
        }

        if let issue = model.schedules.issue ?? model.statusIssue {
            Label(issue, systemImage: "exclamationmark.triangle")
                .font(Typography.detail).fixedSize(horizontal: false, vertical: true)
        } else if let report = model.latestReviewRun, !report.hasProposedChanges {
            MaintenanceRow(report: report) { path.append(.maintenance(report)) }
        }

        let recent = model.recentReports
        if !recent.isEmpty {
            ReportSection(title: "Recent reports", model: model, reports: recent, path: $path)
        }

        let reviews = model.changesToReview
        if !reviews.isEmpty {
            ReportSection(title: "Changes to review", model: model, reports: reviews, path: $path)
        }

        if model.projects.isEmpty {
            Text("No projects yet").foregroundStyle(.secondary).panelStatus()
        } else {
            VStack(alignment: .leading, spacing: Dimens.Spacing.small) {
                SectionLabel("Projects").padding(.leading, Dimens.Spacing.compact)
                ProjectList(model: model, path: $path, pending: Set(reviews.map(\.project)))
            }
        }
    }
}

struct ReportSection: View {
    let title: String
    let model: Dashboard
    let reports: [ReportSummary]
    @Binding var path: [Page]

    var body: some View {
        let rows = VStack(spacing: Dimens.Spacing.compact) {
            ForEach(reports) { report in
                row(report)
            }
        }

        VStack(alignment: .leading, spacing: Dimens.Spacing.small) {
            SectionLabel(title).padding(.leading, Dimens.Spacing.compact)

            if reports.count <= 3 {
                rows
            } else {
                ScrollView { rows }.frame(height: Dimens.Layout.reviewMaxHeight)
            }
        }
    }

    private func row(_ report: ReportSummary) -> some View {
        let shape = RoundedRectangle(cornerRadius: Dimens.Radius.row)
        let review = report.isReviewRun
        let tint = review ? Color.accentColor : Color.secondary
        let dismiss = review ? "Dismiss Review" : "Dismiss Report"
        let date = report.timestamp.formatted(date: .abbreviated, time: .shortened)

        return HStack(spacing: Dimens.Spacing.compact) {
            Button {
                path.append(.maintenance(report))
            } label: {
                HStack(spacing: Dimens.Spacing.row) {
                    if review {
                        Image(systemName: "plusminus.circle.fill")
                            .font(Typography.heading).foregroundStyle(tint).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: Dimens.Spacing.tight) {
                            Text(verbatim: report.repo)
                                .font(Typography.repository).lineLimit(1).truncationMode(.middle)
                            if let delivery = report.delivery {
                                Text(delivery.title).font(Typography.detail).foregroundStyle(.red)
                            } else if report.effectiveRunMode == .pullRequest && report.validationStatus == .passed
                            {
                                Text("Confirm pull request").font(Typography.detail).foregroundStyle(.secondary)
                            } else {
                                ValidationLabel(report: report)
                            }
                        }
                        Spacer(minLength: 0)
                        Text(date).font(Typography.detail).foregroundStyle(.secondary).fixedSize()
                    } else {
                        recentResult(report)
                    }

                    Image(systemName: "chevron.right").font(Typography.disclosure).foregroundStyle(tint)
                }
                .padding(Dimens.Spacing.row)
            }
            .buttonStyle(HoverStyle())
            .help("Open report for \(report.owner)/\(report.repo) · \(date)")

            Button(dismiss, systemImage: "xmark") {
                if review {
                    model.setReviewDismissed(true, for: report)
                } else {
                    model.dismissReport(report)
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .frame(width: Dimens.Control.minimumHeight, height: Dimens.Control.minimumHeight)
            .padding(.trailing, Dimens.Spacing.compact)
            .help(review ? "Dismiss Review. Restore it from History." : "Hide report. Keep it in History.")
            .accessibilityLabel("\(dismiss) for \(report.repo)")
            .disabled(!model.canStart)
        }
        .background(tint.opacity(0.1), in: shape)
        .overlay(shape.strokeBorder(tint.opacity(0.3)))
    }

    @ViewBuilder private func recentResult(_ report: ReportSummary) -> some View {
        let failed = report.outcome == .blocked || report.validationStatus == .failed
        let passed = report.validationStatus == .passed
        let symbol = failed ? "exclamationmark.circle.fill" : passed ? "checkmark.circle.fill" : "doc.text"

        Image(systemName: symbol)
            .font(Typography.heading)
            .foregroundStyle(failed ? Color.red : passed ? Color.green : Color.secondary)
            .accessibilityHidden(true)
        Text(verbatim: report.repo).font(Typography.repository).lineLimit(1).truncationMode(.middle)
        Spacer(minLength: 0)

        if report.hasProposedChanges {
            ValidationLabel(report: report).fixedSize()
        } else {
            Text(report.title).font(Typography.detail).foregroundStyle(failed ? Color.red : Color.secondary)
                .fixedSize()
        }
    }
}
