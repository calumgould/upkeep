import SwiftUI

struct UpdatesView: View {
    let report: Report

    var body: some View {
        if let total = report.dependenciesChecked {
            Text(total == 1 ? "1 direct dependency checked" : "\(total) direct dependencies checked")
                .foregroundStyle(.secondary)
        }

        if let changes = report.changes {
            if changes.isEmpty {
                Text("No direct updates proposed.")
            } else {
                updateList("Proposed", changes)
            }
        } else {
            Text("No update results recorded.")
        }

        if let refresh = report.refresh, !refresh.isEmpty {
            SectionLabel("Indirect dependencies")
            Text("The runner selected these packages for an update within the allowed version ranges.")
            Text(refresh.joined(separator: ", "))
        }

        if let deferred = report.deferred, !deferred.isEmpty {
            updateList("Deferred", deferred)
        }
    }

    @ViewBuilder private func updateList(_ title: String, _ updates: [Report.Update]) -> some View {
        SectionLabel("\(title) · \(updates.count)")

        ForEach(updates.indices, id: \.self) { index in
            let item = updates[index]
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(item.name).fontWeight(.semibold)

                    if item.major { Chip(title: "Major", symbol: "arrow.up", tint: .orange) }
                }

                Text("\(item.current) → \(item.latest)").monospacedDigit()

                if let path = item.path, path != "package.json" {
                    Text(path).font(.caption).foregroundStyle(.secondary)
                }

                if let reason = item.reason {
                    Text(ReportText.deferral(reason)).font(.callout).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .card()
        }
    }
}
