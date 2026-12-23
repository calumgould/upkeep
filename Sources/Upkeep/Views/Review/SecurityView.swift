import SwiftUI

struct SecurityView: View {
    let report: Report

    var body: some View {
        if let findings = report.unresolved {
            let high = findings.filter { ["critical", "high"].contains($0.severity) }.count
            SectionLabel("\(findings.count) unresolved · \(high) high or critical")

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
            Text("The report has no security results.")
        }
    }
}
