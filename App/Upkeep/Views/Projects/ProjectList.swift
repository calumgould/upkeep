import SwiftUI

struct ProjectList: View {
    let model: Dashboard
    @Binding var path: [Page]
    let pending: Set<Project.ID>

    var body: some View {
        let list = RowList(items: model.projects) { project in
            let latest = model.latest(for: project)
            let needsReview = pending.contains(project.id)
            let status =
                latest?.hasProposedChanges == true && !needsReview ? latest?.delivery?.title : latest?.title
            let running = model.runningProjects.contains(project.id)
            let summary: String =
                if running {
                    latest.flatMap { model.publishingStage(for: $0) } ?? "Running…"
                } else if model.runErrors[project.id] != nil {
                    "Run failed"
                } else {
                    status ?? project.preset?.title ?? "Local folder"
                }

            Button {
                path.append(.project(project))
            } label: {
                HStack(spacing: Dimens.Spacing.row) {
                    ProjectIcon(project: project)

                    VStack(alignment: .leading, spacing: Dimens.Spacing.compact) {
                        Text(project.name).font(Typography.projectName)
                        HStack(spacing: Dimens.Spacing.compact) {
                            if running {
                                ActivityIndicator("Running").accessibilityHidden(true)
                            } else if needsReview {
                                Image(systemName: "plusminus.circle.fill").foregroundStyle(.tint)
                                    .accessibilityHidden(true)
                            }
                            Text(summary).foregroundStyle(.secondary)
                        }
                        .font(Typography.projectSummary)
                    }
                    .lineLimit(1)

                    Spacer(minLength: 0)

                    Image(systemName: "chevron.right").font(Typography.disclosure).foregroundStyle(.tertiary)
                }
                .padding(.horizontal, Dimens.Spacing.row)
                .frame(height: Dimens.Layout.projectRowHeight)
                .help("\(project.name) · \(summary)")
            }
            .buttonStyle(HoverStyle())
            .accessibilityElement(children: .combine)
        }

        if model.projects.count <= 5 {
            list
        } else {
            ScrollView { list }.frame(height: Dimens.Layout.projectListHeight)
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
                    .font(Typography.projectInitial)
                    .foregroundStyle(.white)
            }
        }
        .frame(width: Dimens.Control.projectIcon, height: Dimens.Control.projectIcon)
        .clipShape(RoundedRectangle(cornerRadius: Dimens.Radius.small))
        .accessibilityHidden(true)
    }
}
