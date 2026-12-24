import SwiftUI

struct ReviewConfirmation: View {
    let model: Dashboard
    let details: ReportDetails
    let destination: ReviewDestination
    let didFinish: (Delivery) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var prepared: PreparedReview?
    @State private var submitting = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Dimens.Spacing.medium) {
            Text(destination.title).font(Typography.pageTitle)
            Text(verbatim: "\(details.report.owner)/\(details.report.repo) · main")
                .font(Typography.repository).textSelection(.enabled)

            ScrollView {
                VStack(alignment: .leading, spacing: Dimens.Spacing.medium) {
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle")
                    } else if let prepared {
                        summary(prepared.plan)
                    } else {
                        HStack {
                            ActivityIndicator("Validating changes").accessibilityHidden(true)
                            Text("Checking main and validating the saved patch…")
                        }
                        .panelStatus()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)

            HStack {
                Spacer()
                Button(error == nil ? "Cancel" : "Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(submitting)

                if submitting {
                    ActivityIndicator(destination.title)
                } else if let prepared, error == nil {
                    Button(destination.title) {
                        submitting = true
                        Task { await submit(prepared) }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(Dimens.Spacing.extraLarge)
        .frame(width: Dimens.Layout.editorWidth, height: Dimens.Layout.confirmationHeight)
        .presentationSizing(.fitted)
        .interactiveDismissDisabled(submitting)
        .task { await prepare() }
    }

    @ViewBuilder private func summary(_ plan: PreparedReview.Plan) -> some View {
        if let folder = plan.checkout {
            Text(verbatim: folder).textSelection(.enabled)
            Text("This leaves the changes unstaged on main. Nothing will be committed or pushed.")
        } else {
            Text(verbatim: plan.title).font(Typography.heading)
            Text(verbatim: "\(plan.branch) → main").textSelection(.enabled)
            Text("This creates a branch and opens a pull request ready for review. It won’t merge it.")
        }

        let checks = plan.validation.checks.map(\.name).joined(separator: ", ")
        Label(
            "Passed on \(plan.baseSHA.prefix(8)): locked install, \(checks)",
            systemImage: "checkmark.circle.fill"
        )
        .font(Typography.detail).fixedSize(horizontal: false, vertical: true)

        SectionLabel("Changed files (\(plan.changes.count))")
        ForEach(plan.changes, id: \.path) { file in
            HStack(alignment: .firstTextBaseline) {
                Text(file.kind == "A" ? "Add" : file.kind == "D" ? "Delete" : "Edit")
                    .fixedSize().foregroundStyle(.secondary)
                Text(verbatim: file.path).textSelection(.enabled)
            }
        }
    }

    private func prepare() async {
        guard let profile = model.profile else { error = ServiceError.changed.localizedDescription; return }

        do {
            prepared = try await model.service.prepareReview(details, in: profile, destination: destination)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func submit(_ prepared: PreparedReview) async {
        defer { submitting = false }

        do {
            guard let profile = model.profile, model.changesToReview.contains(details.report) else {
                throw ServiceError.changed
            }

            let result = try await model.service.confirmReview(prepared, details: details, in: profile)
            didFinish(result)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
