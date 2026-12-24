import SwiftUI

struct AutomationSetup: View {
    let model: Dashboard
    let project: Project
    let preview: Bool
    @Binding var path: [Page]
    @State var identity: ServiceIdentity?
    @State var verified: VerifiedTrial?
    @State private var accountError: String?
    @State private var guidanceExpanded = false
    @State private var policy = PublicationPolicy.reports

    var body: some View {
        if let verified {
            TrialConfirmation(verified: verified)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { path.removeLast() }
                Button("Enable Automation") {
                    Task {
                        let result: Void? = await model.perform("Enabling automation…", refreshAfter: true) {
                            profile in
                            try await model.service.enable(profile, trial: verified)
                        }

                        if result != nil || model.automation.grants.contains(where: { $0.project == project.id }) {
                            path = [.automation]
                        } else {
                            self.verified = nil
                            identity = nil
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canStart || model.statusIssue != nil)
            }
        } else if let target = model.target(for: project) {
            ViewThatFits(in: .vertical) {
                options(target).fixedSize(horizontal: false, vertical: true)
                ScrollView { options(target) }
            }
            .frame(maxHeight: 465)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { path.removeLast() }

                if accountError != nil {
                    Button("Try Again") { accountError = nil }
                } else {
                    if identity == nil {
                        ActivityIndicator("Checking sign-in").task { await checkIdentity() }
                    }

                    Button(preview ? "Start Preview" : "Run Trial") {
                        guard let identity else { return }
                        Task { await start(identity) }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(identity == nil || !model.canStart || (!preview && model.statusIssue != nil))
                }
            }
        }
    }

    private func options(_ target: ProjectTarget) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(project.name).font(.headline).lineLimit(1).help(project.name)
                Spacer()
                Text(target.preset.title).font(.callout).foregroundStyle(.secondary)
            }

            Divider()

            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                GridRow(alignment: .top) {
                    Text("Repository").foregroundStyle(.secondary)
                    Text(verbatim: "\(identity.map { $0.owner + "/" } ?? "")\(target.repo)")
                        .fontWeight(.medium).textSelection(.enabled)
                }

                GridRow {
                    Text("Branch").foregroundStyle(.secondary)
                    Text("main")
                }

                if !preview {
                    GridRow {
                        Text("Schedule").foregroundStyle(.secondary)
                        Text(model.automation.schedule.summary)
                    }

                    GridRow {
                        Text("Publishing").foregroundStyle(.secondary)
                        Picker("Publishing", selection: $policy) {
                            ForEach(PublicationPolicy.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                    }
                }
            }

            if !preview { Text(policy.explanation).font(.callout).foregroundStyle(.secondary) }

            Divider()

            DisclosureGroup("Review checklist", isExpanded: $guidanceExpanded) {
                GuidancePreview(preset: target.preset, prompts: model.preferences?.prompts, notes: project.notes)
                    .padding(.top, 6)
            }

            Text(
                preview
                    ? "A preview checks GitHub without publishing changes."
                    : "A trial checks GitHub without publishing or enabling automation."
            )
            .font(.callout).foregroundStyle(.secondary)

            if let accountError {
                Label(accountError, systemImage: "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .card()
    }

    private func checkIdentity() async {
        do {
            let result = try await model.service.identity()
            if !Task.isCancelled { identity = result }
        } catch {
            if !Task.isCancelled { accountError = (error as? ServiceError ?? .response).localizedDescription }
        }
    }

    private func start(_ identity: ServiceIdentity) async {
        if preview {
            let report = await model.perform("Previewing updates…", refreshAfter: true) { profile in
                try await model.service.preview(profile, project: project, identity: identity)
            }

            if let report { path = [.history, .maintenance(report)] }
        } else {
            verified = await model.perform("Running a trial…") { profile in
                try await model.service.trial(profile, project: project, identity: identity, policy: policy)
            }
        }
    }
}

private struct TrialConfirmation: View {
    let verified: VerifiedTrial

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Trial passed", systemImage: "checkmark.circle").font(.headline)
            Text(verbatim: "\(verified.identity.owner)/\(verified.project.repository ?? "") · main")
                .fontWeight(.medium)
            Divider()
            Text(verified.schedule.summary)
            Text(verified.policy.title).font(.headline)
            Text(verified.policy.explanation)
            Divider()
            let summary = Text(verbatim: verified.summary).frame(maxWidth: .infinity, alignment: .leading)
            ViewThatFits(in: .vertical) {
                summary.fixedSize(horizontal: false, vertical: true)
                ScrollView { summary }
            }
            .frame(maxHeight: 146)
            Text("The schedule starts at the next due time. It runs even when Upkeep is closed.")
                .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
        .padding(14)
        .card()
    }
}
