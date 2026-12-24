import SwiftUI

struct RepositoryBrowser: View {
    struct Results: Identifiable {
        let owner: String
        let names: [String]
        var id: String { owner }
    }

    let results: Results
    let choose: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var selection: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Dimens.Spacing.medium) {
            HStack {
                Text("GitHub repositories").font(Typography.heading)
                Spacer()
                Text(verbatim: results.owner).foregroundStyle(.secondary).lineLimit(1)
            }

            if results.names.isEmpty {
                Text("No active repositories with main as the default branch. Forks aren’t included.")
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                TextField("Search repositories", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: search) {
                        if let selection, !matches(selection) { self.selection = nil }
                    }

                let filtered = results.names.filter(matches)
                List(filtered, id: \.self, selection: $selection) { name in
                    Button {
                        select(name)
                    } label: {
                        Text(verbatim: name)
                            .lineLimit(1).truncationMode(.middle)
                            .frame(
                                maxWidth: .infinity,
                                minHeight: Dimens.Control.minimumHeight,
                                alignment: .leading
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(name)
                }
                .frame(
                    height: CGFloat(min(results.names.count, 7)) * Dimens.Layout.repositoryRowHeight
                        + Dimens.Spacing.large
                )
                .overlay {
                    if filtered.isEmpty { Text("No matches").foregroundStyle(.secondary) }
                }
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)

                if !results.names.isEmpty {
                    Button("Choose") {
                        if let selection, matches(selection) { select(selection) }
                    }
                    .disabled(selection == nil)
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(Dimens.Spacing.extraLarge)
        .frame(width: Dimens.Layout.browserWidth)
        .presentationSizing(.fitted)
    }

    private func select(_ name: String) {
        choose(name)
        dismiss()
    }

    private func matches(_ name: String) -> Bool {
        search.isEmpty || name.localizedCaseInsensitiveContains(search)
    }
}
