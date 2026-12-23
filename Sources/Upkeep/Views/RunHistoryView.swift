import SwiftUI

struct RunHistoryView: View {
    let history: History
    let directory: URL?
    let select: (Batch) -> Void

    var body: some View {
        if history.runs.isEmpty {
            ContentUnavailableView(
                history.unavailable ? "Reports unavailable" : "No reports yet",
                systemImage: "clock.arrow.circlepath"
            )
            .frame(height: 180)
        } else {
            ScrollView {
                RowList(items: history.runs) { batch in
                    Button {
                        select(batch)
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 5) {
                                RunLabel(batch: batch)
                                Text(batch.title)
                                    .font(.callout).foregroundStyle(.secondary)
                                    .lineLimit(1).truncationMode(.middle)
                            }

                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }
                        .padding(10)
                    }
                    .buttonStyle(HoverStyle())
                }
            }
            .frame(height: min(390, CGFloat(history.runs.count * 66 + 10)))

            HStack {
                if let directory, history.runs.contains(where: { !$0.single }) {
                    reveal(directory, title: "Batch reports")
                }

                if let run = history.runs.first(where: \.single), let file = run.rows.first?.file {
                    reveal(file.deletingLastPathComponent().deletingLastPathComponent(), title: "Project reports")
                }
            }
        }
    }

    private func reveal(_ directory: URL, title: String) -> some View {
        Button {
            if Project.directory(at: directory.path) != nil {
                NSWorkspace.shared.activateFileViewerSelecting([directory])
            }
        } label: {
            Label(title, systemImage: "folder")
        }
    }
}

struct RunLabel: View {
    let batch: Batch
    @Environment(\.colorScheme) private var scheme

    private var tint: Color {
        if batch.live { return scheme == .dark ? .mint : Color(red: 0, green: 0.42, blue: 0.33) }

        return scheme == .dark ? Color(red: 0.7, green: 0.71, blue: 1) : .indigo
    }

    var body: some View {
        HStack(spacing: 7) {
            Text(batch.date.formatted(date: .abbreviated, time: .shortened))
                .font(.system(size: 12, weight: .medium))

            Spacer(minLength: 0)

            Text(batch.mode.uppercased())
                .font(.system(size: 10, weight: .bold))
                .tracking(0.4)
                .foregroundStyle(tint)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(tint.opacity(0.12), in: Capsule())
        }
    }
}
