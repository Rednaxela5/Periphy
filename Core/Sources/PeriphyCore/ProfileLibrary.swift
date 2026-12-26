import Foundation

/// Where a profile comes from.
public enum ProfileSource: String, Codable, Sendable {
    /// An official one: downloaded, or part of the app. The name is in saved settings.
    case bundled
    /// Learned, or put into the user's profile folder.
    case user
}

/// A user profile for a device that official profiles support too.
public struct ProfileConflict: Equatable, Sendable, Identifiable {
    /// The ID of the user profile.
    public let id: String
    public let name: String
    public let officialIDs: [String]
}

/// All profiles, and which of them are in use: the user's own if they chose so, then downloaded ones,
/// then those in the app.
public struct ProfileLibrary: Sendable {
    /// The downloaded profiles, and the built-in ones for devices without a downloaded one.
    public let official: [Profile]
    /// Without those for the same device as an earlier one, because only one can be used.
    public let user: [Profile]
    public let conflicts: [ProfileConflict]

    public init(bundled: [Profile], downloaded: [Profile] = [], user: [Profile]) {
        let official = (downloaded + bundled.filter { old in !downloaded.contains { $0.isForSameDevice(as: old) } })
            .sorted { $0.id < $1.id }
        var kept: [Profile] = []
        for profile in user where !kept.contains(where: { $0.isForSameDevice(as: profile) }) { kept.append(profile) }
        self.official = official
        self.user = kept
        conflicts = kept.compactMap { mine in
            let rivals = official.filter { $0.isForSameDevice(as: mine) }
            return rivals.isEmpty ? nil : .init(id: mine.id, name: mine.name, officialIDs: rivals.map(\.id))
        }
    }

    /// Without an answer the official profile is used.
    public func active(choices: [String: ProfileSource]) -> [Profile] {
        let lost = conflicts.filter { choices[$0.id] != .user }.map(\.id)
        let replaced = conflicts.filter { choices[$0.id] == .user }.flatMap(\.officialIDs)
        return official.filter { !replaced.contains($0.id) } + user.filter { !lost.contains($0.id) }
    }

    public func undecided(choices: [String: ProfileSource]) -> [ProfileConflict] {
        conflicts.filter { choices[$0.id] == nil }
    }
}

extension Profile {
    /// Whether both have the same ID, or would claim the same receiver or the same device on a cable.
    public func isForSameDevice(as other: Profile) -> Bool {
        func overlap(_ a: HIDMatch?, _ b: HIDMatch?) -> Bool {
            guard let a, let b, a.vendorID == b.vendorID, a.productID == b.productID else { return false }
            func fits<Value: Equatable>(_ a: Value?, _ b: Value?) -> Bool { a == nil || b == nil || a == b }
            return fits(a.product?.lowercased(), b.product?.lowercased())
                && fits(a.manufacturer?.lowercased(), b.manufacturer?.lowercased())
                && fits(a.usagePage, b.usagePage) && fits(a.usage, b.usage)
        }
        return id == other.id || overlap(connections.receiver?.match, other.connections.receiver?.match)
            || overlap(connections.usb?.match, other.connections.usb?.match)
    }
}

/// The folder with the user's profiles.
public struct UserProfileStore: Sendable {
    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    public func file(for id: String) -> URL { folder.appendingPathComponent(id + ".json") }

    /// No folder means no profiles.
    public func load() throws -> ProfileLoader.Result {
        guard FileManager.default.fileExists(atPath: folder.path) else { return .init(profiles: [], errors: []) }
        return try ProfileLoader().load(folder: folder)
    }

    public func save(_ data: Data, id: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: file(for: id), options: .atomic)
    }
}
