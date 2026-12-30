import Sparkle
import SwiftUI

@MainActor
enum Updates {
    static let controller: SPUStandardUpdaterController? = {
        guard let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
            Data(base64Encoded: key)?.count == 32
        else { return nil }

        return SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    }()
}

struct UpdateSettings: View {
    let model: Dashboard
    @State private var canCheck = false
    @State private var automatic = false

    var body: some View {
        if let updater = Updates.controller?.updater {
            VStack(alignment: .leading, spacing: Dimens.Spacing.medium) {
                Button("Check for Updates…") { updater.checkForUpdates() }
                    .disabled(!canCheck || !model.canStart || !model.runningProjects.isEmpty)
                    .onReceive(updater.publisher(for: \.canCheckForUpdates)) { canCheck = $0 }

                Toggle("Check for updates automatically", isOn: $automatic)
                    .toggleStyle(.switch)
                    .onAppear { automatic = updater.automaticallyChecksForUpdates }
                    .onChange(of: automatic) { updater.automaticallyChecksForUpdates = automatic }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Dimens.Spacing.cardInset)
            .card()
        }
    }
}
