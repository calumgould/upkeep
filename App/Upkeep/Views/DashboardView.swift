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

        if let issue = model.statusIssue {
            Label(issue, systemImage: "exclamationmark.triangle")
                .font(Typography.detail).fixedSize(horizontal: false, vertical: true)
        } else if let report = model.latestPreview, !report.hasProposedChanges {
            MaintenanceRow(report: report) { path.append(.maintenance(report)) }
        }

        let reviews = model.changesToReview
        if !reviews.isEmpty {
            ReviewQueue(model: model, reports: reviews, path: $path)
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

struct ReviewQueue: View {
    let model: Dashboard
    let reports: [ReportSummary]
    @Binding var path: [Page]

    var body: some View {
        let rows = VStack(spacing: Dimens.Spacing.compact) {
            ForEach(reports) { report in
                reviewRow(report)
            }
        }

        VStack(alignment: .leading, spacing: Dimens.Spacing.small) {
            SectionLabel("Changes to review").padding(.leading, Dimens.Spacing.compact)

            ViewThatFits(in: .vertical) {
                rows.fixedSize(horizontal: false, vertical: true)
                ScrollView { rows }
            }
            .frame(maxHeight: Dimens.Layout.reviewMaxHeight)
        }
    }

    private func reviewRow(_ report: ReportSummary) -> some View {
        let shape = RoundedRectangle(cornerRadius: Dimens.Radius.row)
        return HStack(spacing: Dimens.Spacing.compact) {
            Button {
                path.append(.maintenance(report))
            } label: {
                HStack(spacing: Dimens.Spacing.row) {
                    Image(systemName: "plusminus.circle.fill")
                        .font(Typography.heading).foregroundStyle(.tint).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Dimens.Spacing.tight) {
                        Text(verbatim: report.repo)
                            .font(Typography.repository).lineLimit(1).truncationMode(.middle)
                        ValidationLabel(report: report)
                    }
                    Spacer(minLength: 0)
                    Text(report.timestamp.formatted(date: .abbreviated, time: .shortened))
                        .font(Typography.detail).foregroundStyle(.secondary).fixedSize()
                    Image(systemName: "chevron.right").font(Typography.disclosure).foregroundStyle(.tint)
                }
                .padding(Dimens.Spacing.row)
            }
            .buttonStyle(HoverStyle())
            .help("Open report for \(report.owner)/\(report.repo)")

            Button("Dismiss Review", systemImage: "xmark") {
                model.setReviewDismissed(true, for: report)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .frame(width: Dimens.Control.minimumHeight, height: Dimens.Control.minimumHeight)
            .padding(.trailing, Dimens.Spacing.compact)
            .help("Dismiss Review for \(report.repo). Restore it from History.")
            .accessibilityLabel("Dismiss Review for \(report.repo)")
            .disabled(!model.canStart)
        }
        .background(.tint.opacity(0.1), in: shape)
        .overlay(shape.strokeBorder(.tint.opacity(0.3)))
    }
}
