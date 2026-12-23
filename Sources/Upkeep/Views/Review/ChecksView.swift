import SwiftUI

struct ChecksView: View {
    let report: Report

    var body: some View {
        if let failure = report.failure {
            Label(failure, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
        }

        if let deployment = report.deployment { Text(deployment) }

        if report.pullRequestURL != nil || report.commitURL != nil {
            HStack {
                if let url = report.pullRequestURL { Link("View pull request ↗", destination: url) }

                if let url = report.commitURL { Link("View commit ↗", destination: url) }
            }
        }

        let names = [report.baseline, report.updated].compactMap { $0?.checks }
            .flatMap { $0.passed + $0.failed }
            .reduce(into: [String]()) { order, name in
                if !order.contains(name) { order.append(name) }
            }

        HStack(alignment: .top, spacing: 8) {
            CheckCard(title: "Baseline", snapshot: report.baseline, names: names, single: report.single)
            CheckCard(title: "Proposal", snapshot: report.updated, names: names, single: report.single)
        }

        if let reasons = report.reasons, !reasons.isEmpty {
            SectionLabel("Why this needs review")

            ForEach(reasons.indices, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "circle.fill").font(.system(size: 5)).foregroundStyle(.secondary)
                    Text(ReportText.reviewReason(reasons[index])).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
