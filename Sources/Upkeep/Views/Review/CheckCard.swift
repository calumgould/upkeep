import SwiftUI

struct CheckCard: View {
    let title: String
    let snapshot: Report.Snapshot?
    let names: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(title)

            if let snapshot {
                let checks = snapshot.checks
                Text(checks.testSummary)
                    .font(.headline)
                    .foregroundStyle(
                        checks.failed.contains("test") || checks.hasInvalidTestCounts ? Color.red : .primary
                    )

                ForEach(names, id: \.self) { name in
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        if checks.failed.contains(name) {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.red)
                                .accessibilityLabel("Failed")
                        } else if checks.passed.contains(name) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .accessibilityLabel("Passed")
                        } else {
                            Image(systemName: "minus.circle")
                                .foregroundStyle(.secondary)
                                .accessibilityLabel("Not recorded")
                        }

                        Text(ReportText.checkName(name)).help(name)
                    }
                }

                if snapshot.warningCount > 0 {
                    let count = snapshot.warningCount
                    Label(count == 1 ? "1 warning" : "\(count) warnings", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Not recorded").foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .card()
    }
}
