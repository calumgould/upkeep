import SwiftUI

struct ProjectList: View {
    let projects: [Project]
    let batch: Batch?
    var historical = false
    @Binding var path: [Page]

    var body: some View {
        let rows = Dictionary(uniqueKeysWithValues: (batch?.rows ?? []).map { ($0.id, $0) })
        let ordered = projects.sorted {
            (rows[$0.reportID ?? ""]?.priority ?? 4) < (rows[$1.reportID ?? ""]?.priority ?? 4)
        }
        let list = RowList(items: ordered) { project in
            let row = project.reportID.flatMap { rows[$0] }
            let summary = row?.summary ?? project.reportID ?? "Local folder"

            Button {
                path.append(.project(project, historical ? batch?.id : nil))
            } label: {
                HStack(spacing: 10) {
                    ProjectIcon(project: project)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(project.name).font(.system(size: 14, weight: .semibold))
                        Text(summary)
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)

                    Spacer(minLength: 0)

                    if let row { StatusChip(status: row.status) }

                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 9)
                .frame(height: 56)
                .help("\(project.name) · \(summary)")
            }
            .buttonStyle(HoverStyle())
            .accessibilityElement(children: .combine)
        }

        if projects.count <= 5 {
            list
        } else {
            ScrollView { list }.frame(height: 292)
        }
    }
}

private struct ProjectIcon: View {
    let project: Project

    var body: some View {
        ZStack {
            if let icon = project.icon, let image = NSImage(named: icon) {
                Color.white
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                LinearGradient(colors: [.teal, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
                Text(project.name.prefix(1).uppercased())
                    .font(.system(size: 21, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: 34, height: 34)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.black.opacity(0.08)))
        .accessibilityHidden(true)
    }
}
