import SwiftUI

struct AutomationView: View {
    let model: Dashboard
    @Binding var path: [Page]

    private var enabled: [AutomationGrant] {
        model.automation.grants.filter { grant in
            !model.localStops.contains { item in
                item.id == grant.id && (model.statusIssue != nil || item.request != .none)
            }
        }
    }

    private var available: [Project] {
        model.projects.filter { project in
            !model.automation.grants.contains { $0.project == project.id }
                && !model.localStops.contains { $0.plan.project == project.id }
        }
    }

    var body: some View {
        if let issue = model.statusIssue {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Automation status unavailable", systemImage: "exclamationmark.triangle").font(.headline)
                    Spacer()
                    Button("Try Again") { Task { await model.refresh() } }
                        .disabled(model.refreshing)
                }
                Text("Scheduled checks may still run.")
                Text(verbatim: issue).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        } else if !model.loadingStatus {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Label(model.automation.schedule.summary, systemImage: "calendar").font(.headline)
                    if let next = model.automation.next {
                        let date = Date(timeIntervalSince1970: Double(next) / 1000)
                        Text("Next: \(date.formatted(date: .abbreviated, time: .shortened))")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("All projects on this Mac").foregroundStyle(.secondary)
                    }
                }

                Spacer()
                Button("Change…") { path.append(.schedule) }
                    .accessibilityLabel("Change Schedule")
                    .disabled(!model.canStart || model.refreshing)
            }
        }

        if !model.localStops.isEmpty || !enabled.isEmpty || !available.isEmpty {
            ViewThatFits(in: .vertical) {
                projects.fixedSize(horizontal: false, vertical: true)
                ScrollView { projects }
            }
            .frame(maxHeight: 430)
        }
    }

    private var projects: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !model.localStops.isEmpty {
                SectionLabel("Local stop requests")
                RowList(items: model.localStops) { item in
                    LocalStopRow(model: model, item: item).id(item.target)
                }
            }

            if !enabled.isEmpty {
                SectionLabel(model.statusIssue == nil ? "Enabled" : "Last known settings")
                RowList(items: enabled) { grant in
                    EnabledProject(model: model, grant: grant)
                }
            }

            if !available.isEmpty {
                SectionLabel(model.statusIssue != nil || model.loadingStatus ? "Projects" : "Off")
                RowList(items: available) { project in
                    HStack(spacing: 10) {
                        ProjectIcon(project: project)
                        let eligible = model.target(for: project) != nil

                        VStack(alignment: .leading, spacing: 3) {
                            Text(project.name).font(.headline).lineLimit(1).help(project.name)
                            Text(
                                eligible
                                    ? "\(project.repository ?? "") · main"
                                    : "Choose a project type and repository."
                            )
                            .foregroundStyle(.secondary).font(.callout)
                        }

                        Spacer(minLength: 0)

                        if eligible {
                            Button("Set Up…") { path.append(.setup(project)) }
                                .disabled(
                                    !model.canStart || model.statusIssue != nil || model.loadingStatus
                                        || model.refreshing
                                )
                        } else {
                            ProjectButton(model: model, project: project)
                        }
                    }
                    .padding(10)
                }
            }
        }
    }
}

struct ScheduleEditor: View {
    let model: Dashboard
    @State var schedule: AutomationSchedule
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("All enabled projects on this Mac use this schedule.")
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Picker("Repeat", selection: $schedule.frequency) {
                    ForEach(Frequency.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                Spacer()
                DatePicker("Local time", selection: $schedule.time, displayedComponents: [.hourAndMinute])
            }

            Text(schedule.frequency.days).foregroundStyle(.secondary)
        }
        .padding(14)
        .card()

        HStack {
            Spacer()
            Button("Cancel", role: .cancel, action: dismiss)
            Button("Save Schedule") {
                Task {
                    let saved: Void? = await model.perform("Saving schedule…", refreshAfter: true) { _ in
                        try await model.service.setSchedule(schedule)
                    }

                    if saved != nil { dismiss() }
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(!model.canStart || model.statusIssue != nil || schedule == model.automation.schedule)
        }
    }
}

private struct LocalStopRow: View {
    let model: Dashboard
    let item: LocalStop
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: "\(item.target) · main").font(.headline).textSelection(.enabled)

            if item.request == .none {
                Button("Stop Locally…") { confirming = true }.disabled(!model.canStart)
            } else {
                Text(item.request == .saved ? "Stop request saved." : "A local stop request exists.")
                Text("A push already underway may finish.").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(10)
        .alert("Stop automation locally?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Stop Locally", role: .destructive) {
                Task { await model.stopLocally(item) }
            }
        } message: {
            Text(
                "Stop scheduled checks and cancel pending reviews for \(item.target). A push already underway may finish."
            )
        }
    }
}

private struct EnabledProject: View {
    let model: Dashboard
    let grant: AutomationGrant
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(grant.policy.title).font(.headline)
                Spacer()
                Button("Disable…") { confirming = true }.disabled(!model.canStart)
            }

            Text(verbatim: "\(grant.owner)/\(grant.repo) · main").textSelection(.enabled)

            if let problem = grant.problem {
                Label(problem, systemImage: "exclamationmark.triangle")
            } else if !model.projects.contains(where: {
                $0.id == grant.project && $0.repository == grant.repo && $0.preset == grant.preset
            }) {
                Text("The project changed. Disable automation for this project before setting it up again.")
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .padding(10)
        .alert("Disable automation?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Disable", role: .destructive) {
                Task { await model.disable(grant) }
            }
        } message: {
            Text(
                "Stop scheduled checks and cancel pending reviews for \(grant.owner)/\(grant.repo). Reports stay in History."
            )
        }
    }
}
