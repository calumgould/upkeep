import Foundation

struct Project: Identifiable, Hashable {
    let id: String
    let name: String
    let path: String
    var icon: String? = nil

    static let all = [
        Project(id: "canasta-stats", name: "Canasta Stats", path: "apps/canasta-stats", icon: "Canasta.png"),
        Project(id: "calumgould.com", name: "Portfolio", path: "apps/calumgould.com", icon: "Portfolio.svg"),
        Project(id: "chessy", name: "Chessy", path: "apps/chessy", icon: "Chessy.png"),
        Project(id: "invoice-app", name: "Daybook", path: "invoice-app"),
    ]

    @concurrent func existingDirectory() async -> URL? {
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Documents/personal", directoryHint: .isDirectory)
            .appending(path: path, directoryHint: .isDirectory)
        var isDirectory: ObjCBool = false

        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory),
            isDirectory.boolValue
        else { return nil }

        return directory
    }
}
