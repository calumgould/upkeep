import SwiftUI

struct ProjectList: View {
    let batch: Batch?
    @Binding var path: [Page]

    var body: some View {
        let rows = batch?.rows ?? Project.all.map { ResultRow(project: $0, status: .missing) }
        let list = RowList(items: rows) { row in
            Button {
                path.append(.project(row.project, batch?.id))
            } label: {
                HStack(spacing: 10) {
                    ProjectIcon(project: row.project)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.project.name).font(.system(size: 14, weight: .semibold))
                        Text(batch == nil ? "Open local project" : row.summary)
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)

                    Spacer(minLength: 0)

                    StatusChip(status: row.status)

                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 9)
                .frame(height: 56)
                .help("Review \(row.project.name)")
            }
            .buttonStyle(HoverStyle())
            .accessibilityElement(children: .combine)
        }

        if rows.count <= 5 {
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
                Text(String(project.name.prefix(1)))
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
