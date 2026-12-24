import Foundation

/// Keeps the saved battery state of each profile in its own JSON file.
public struct StateStore: Sendable {
    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    /// Nil if nothing was saved, or if the file is damaged.
    public func load(profileID: String) -> BatteryState.Saved? {
        guard let data = try? Data(contentsOf: file(profileID)),
              let saved = try? JSONDecoder().decode(BatteryState.Saved.self, from: data),
              saved.level.map((0...100).contains) ?? true
        else { return nil }
        return saved
    }

    public func save(_ saved: BatteryState.Saved, profileID: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(saved).write(to: file(profileID), options: .atomic)
    }

    /// Profile IDs are checked by the loader: lowercase words joined by hyphens.
    private func file(_ profileID: String) -> URL {
        folder.appendingPathComponent("state-\(profileID).json")
    }
}
