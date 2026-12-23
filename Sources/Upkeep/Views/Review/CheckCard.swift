import SwiftUI

struct CheckCard: View {
    let title: String
    let snapshot: Report.Snapshot?
    let names: [String]
    let single: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(title)

            if let snapshot {
                let checks = snapshot.checks
                let invalid = checks.hasInvalidTestCounts && (!single || checks.tests != nil)
                Text(checks.testSummary(single: single))
                    .font(.headline)
                    .foregroundStyle(checks.failed.contains("test") || invalid ? Color.red : .primary)

                ForEach(names, id: \.self) { name in
                    let failed = checks.failed.contains(name)
                    let passed = checks.passed.contains(name)
                    let label = ReportText.checkName(name)

                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        if failed {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                        } else if passed {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        } else {
                            Image(systemName: "minus.circle").foregroundStyle(.secondary)
                        }

                        Text(label).help(name)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(label)
                    .accessibilityValue(failed ? "Failed" : passed ? "Passed" : "Not recorded")
                }

                if snapshot.warningCount > 0 {
                    let count = snapshot.warningCount
                    let warnings = (snapshot.warnings ?? []) + (checks.warnings ?? [])
                    let details = Set(warnings.compactMap(ReportText.warning)).sorted()

                    Label(count == 1 ? "1 warning" : "\(count) warnings", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)

                    if !details.isEmpty {
                        Text(details.joined(separator: "\n")).font(.caption)
                    }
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
