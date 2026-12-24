import SwiftUI

struct ProjectList: View {
    let projects: [Project]
    let status: AutomationStatus
    @Binding var path: [Page]

    var body: some View {
        let list = RowList(items: projects) { project in
            let summary = status.latest(for: project)?.outcome.title ?? project.preset?.title ?? "Local folder"

            Button {
                path.append(.project(project))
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

struct ProjectIcon: View {
    let project: Project

    var body: some View {
        ZStack {
            if let logo = project.logo, let image = NSImage(data: logo) {
                Image(nsImage: image)
                    .renderingMode(Logo.isSilhouette(image) ? .template : .original)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.primary)
            } else {
                LinearGradient(colors: [.teal, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
                Text(project.name.prefix(1).uppercased())
                    .font(.system(size: 21, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: 34, height: 34)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityHidden(true)
    }
}
