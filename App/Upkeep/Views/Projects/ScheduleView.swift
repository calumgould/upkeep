import SwiftUI

struct ScheduleView: View {
    let model: Dashboard
    let project: Project?
    @Binding var path: [Page]
    @State var schedule: Schedule
    @State var useDefault: Bool
    @State private var repositories: [Project.ID: PullRequestTarget] = [:]
    @State private var error: String?

    private var effective: Schedule { useDefault ? model.schedules.defaultSchedule : schedule }
    private var affected: [Project] { project.map { [$0] } ?? model.defaultScheduleProjects }
    private var needsVerification: Bool {
        effective.frequency != .manual && affected.contains { repositories[$0.id]?.repo != $0.repository }
    }

    private var time: Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: schedule.hour, minute: schedule.minute, second: 0, of: .now)
                ?? .now
        } set: { date in
            schedule.hour = Calendar.current.component(.hour, from: date)
            schedule.minute = Calendar.current.component(.minute, from: date)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Dimens.Spacing.medium) {
            if let project {
                Text(project.name).font(Typography.heading)
                Toggle("Use App Default", isOn: $useDefault).toggleStyle(.switch)
            } else {
                Text("Applies to new and existing projects without their own schedule.")
                Text("Projects using this default: \(affected.count)")
                    .font(Typography.detail).foregroundStyle(.secondary)
            }

            if useDefault {
                Text("App default: \(effective.frequency.rawValue.capitalized)")
                if let next = effective.next(after: .now) {
                    Text("Next run: \(next.formatted(date: .abbreviated, time: .shortened))")
                }
            } else {
                scheduleControls
            }

            if effective.frequency != .manual {
                if needsVerification && error == nil {
                    ActivityIndicator("Checking GitHub repositories").task(id: affected) {
                        await loadRepositories()
                    }
                } else if let project, let repository = repositories[project.id] {
                    Text(verbatim: "\(repository.owner)/\(repository.repo) · main").font(Typography.repository)
                } else if let owner = repositories.values.first?.owner {
                    Text(verbatim: "GitHub: \(owner)").font(Typography.repository)
                }

                if let project {
                    let mode = model.runMode(for: project)
                    Text("Run mode: \(mode.title)")
                    if mode.publishes {
                        Text(mode.publishingNotice).font(Typography.detail)
                    }
                } else {
                    Text("Default run mode: \(model.defaultRunMode.title)")
                    ForEach(affected.filter { $0.runMode != nil }) { item in
                        Text(verbatim: "\(item.name) · \(model.runMode(for: item).title)").font(Typography.detail)
                    }
                }
                Text("Missed runs catch up once when your Mac wakes or Upkeep opens.")
                    .font(Typography.detail).foregroundStyle(.secondary)
            }

            if let issue = model.schedules.issue ?? error {
                Text(issue).foregroundStyle(.red)
                if needsVerification && model.schedules.issue == nil {
                    Button("Try Again") { error = nil }
                }
            } else if affected.contains(where: { model.runningProjects.contains($0.id) }) {
                Text("Wait for active runs to finish before saving.").font(Typography.detail)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(Dimens.Spacing.cardInset)
        .card()
        .onChange(of: schedule.frequency) { error = nil }
        .onChange(of: useDefault) { error = nil }

        Button("Save Schedule") {
            do {
                if let project {
                    try model.saveSchedule(
                        useDefault ? nil : schedule,
                        for: project,
                        repository: repositories[project.id]
                    )
                } else {
                    try model.saveDefaultSchedule(schedule, targets: repositories)
                }
                path.removeLast()
            } catch {
                self.error = error.localizedDescription
            }
        }
        .buttonStyle(.glassProminent)
        .disabled(
            model.schedules.issue != nil || needsVerification
                || affected.contains { model.runningProjects.contains($0.id) }
        )
    }

    @ViewBuilder private var scheduleControls: some View {
        Picker("Schedule", selection: $schedule.frequency) {
            ForEach(Schedule.Frequency.allCases, id: \.self) { option in
                Text(option.rawValue.capitalized).tag(option)
            }
        }
        .pickerStyle(.segmented).labelsHidden()

        if schedule.frequency != .manual {
            HStack {
                if schedule.frequency == .weekly {
                    Picker("Day", selection: $schedule.weekday) {
                        ForEach(1...7, id: \.self) { day in
                            Text(Calendar.current.weekdaySymbols[day - 1]).tag(day)
                        }
                    }
                    .labelsHidden()
                } else if schedule.frequency == .monthly {
                    Picker("Day", selection: $schedule.day) {
                        ForEach(1...31, id: \.self) { day in Text("\(day)").tag(day) }
                    }
                }

                DatePicker("Time", selection: time, displayedComponents: .hourAndMinute)
            }

            if schedule.frequency == .monthly && schedule.day > 28 {
                Text("Shorter months use their last day.").font(Typography.detail)
            }
        }
    }

    private func loadRepositories() async {
        do {
            let owner = try await model.service.githubOwner()
            var targets: [Project.ID: PullRequestTarget] = [:]
            for item in affected {
                guard !Task.isCancelled, let repo = item.repository else { return }
                targets[item.id] = try await model.service.pullRequestTarget(owner: owner, repo: repo)
            }
            if !Task.isCancelled { repositories = targets }
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}
