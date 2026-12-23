import SwiftUI

struct SecurityView: View {
    let report: Report

    var body: some View {
        if let findings = report.auditFindings {
            if report.updated != nil {
                SectionLabel("Proposal · npm audit")
            } else if report.baseline != nil {
                SectionLabel("Baseline · npm audit")
            } else {
                SectionLabel("npm audit · Stage unknown")
            }

            if findings.isEmpty {
                Text("The audit found no unresolved npm advisories.")
            } else {
                let high = findings.filter { ["critical", "high"].contains($0.severity) }.count
                Text("\(findings.count) unresolved · \(high) high or critical").foregroundStyle(.secondary)
            }

            ForEach(findings.indices, id: \.self) { index in
                let finding = findings[index]
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(finding.name).fontWeight(.semibold)
                        Spacer()
                        Text(finding.severity.capitalized).foregroundStyle(.secondary)
                    }

                    Text(verbatim: "\(finding.versions.joined(separator: ", ")) · Advisory \(finding.id)")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Divider()
            }
        } else {
            Text("The report doesn’t include npm audit results.")
        }
    }
}
