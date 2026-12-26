import CryptoKit
import Foundation

/// `profiles/index.json`: the published profiles with their hashes.
public struct ProfileIndex: Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        /// The path in the published folder, such as "ajazz/ajazz-aj179-v2-max.json".
        public let file: String
        public let id: String
        /// The format version of that profile.
        public let schema: Int
        /// The SHA-256 of the file, as 64 lowercase hex digits.
        public let sha256: String

        public init(file: String, id: String, schema: Int, sha256: String) {
            self.file = file
            self.id = id
            self.schema = schema
            self.sha256 = sha256
        }

        var isUsable: Bool {
            // One folder and one file, both plain words, so an entry can never point anywhere else.
            let parts = file.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            return parts.count == 2 && Profile.isValidID(parts[0]) && Profile.isValidID(id) && parts[1] == id + ".json"
                && file.utf8.count <= 150 && id != "index" && schema >= 1
                && sha256.utf8.count == 64 && sha256.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
    }

    public enum Problem: Error, Equatable, LocalizedError {
        case unreadable
        case newerVersion

        public var errorDescription: String? {
            switch self {
            case .unreadable: return "The list of profiles is damaged."
            case .newerVersion: return "The list of profiles needs a newer version of Periphy."
            }
        }
    }

    public static let fileName = "index.json"
    static let supportedVersion = 1

    public let entries: [Entry]

    public init(entries: [Entry]) {
        self.entries = entries
    }

    /// Damaged entries are left out, so they do not block the others. Throws a `Problem` if nothing is usable.
    public init(data: Data) throws {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let version = json["schema"] as? Int, version >= 1 else { throw Problem.unreadable }
        guard version == Self.supportedVersion else { throw Problem.newerVersion }
        guard let list = json["profiles"] as? [Any] else { throw Problem.unreadable }
        var seen: Set<String> = []
        entries = list.compactMap { item in
            guard let item = item as? [String: Any], let file = item["file"] as? String, let id = item["id"] as? String,
                  let schema = item["schema"] as? Int,
                  let sha256 = item["sha256"] as? String else { return nil }
            let entry = Entry(file: file, id: id, schema: schema, sha256: sha256.lowercased())
            return entry.isUsable && seen.insert(id).inserted ? entry : nil
        }
        // An empty list is a valid way to withdraw everything. A list full of nonsense is not.
        if entries.isEmpty, !list.isEmpty { throw Problem.unreadable }
    }

    func data() throws -> Data {
        let list = entries.map { ["file": $0.file, "id": $0.id, "schema": $0.schema, "sha256": $0.sha256] as [String: Any] }
        return try JSONSerialization.data(withJSONObject: ["schema": Self.supportedVersion, "profiles": list],
                                          options: [.prettyPrinted, .sortedKeys])
    }

    public static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { byte in String(formatHex(Int(byte), digits: 2).dropFirst(2)).lowercased() }.joined()
    }
}

/// The downloaded profiles on this Mac: a copy of the index entries in use, and one file per ID.
public struct DownloadedProfileStore: Sendable {
    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    /// Only files that still have the hash they were downloaded with, and still load.
    public func load() -> [Profile] { contents().map(\.profile) }

    func contents() -> [(entry: ProfileIndex.Entry, profile: Profile)] {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(ProfileIndex.fileName)),
              let index = try? ProfileIndex(data: data) else { return [] }
        return index.entries.compactMap { entry in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(entry.id + ".json")),
                  let profile = try? Self.check(data, entry) else { return nil }
            return (entry, profile)
        }
    }

    enum Rejection: Error { case size, hash }

    /// The profile in a file, if it is exactly what the index promises.
    static func check(_ data: Data, _ entry: ProfileIndex.Entry) throws -> Profile {
        guard data.count <= ProfileUpdater.maxProfileBytes else { throw Rejection.size }
        guard ProfileIndex.hash(data) == entry.sha256 else { throw Rejection.hash }
        return try ProfileLoader().load(data: data, fileName: entry.id + ".json")
    }

    /// `files` are the new ones, by ID. The index is written last. If the app stops halfway, a new file only fails its hash and is fetched again.
    func replace(with entries: [ProfileIndex.Entry], new files: [String: Data]) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        for (id, data) in files { try data.write(to: folder.appendingPathComponent(id + ".json"), options: .atomic) }
        try ProfileIndex(entries: entries).data().write(to: folder.appendingPathComponent(ProfileIndex.fileName), options: .atomic)
        let kept = Set(entries.map { $0.id + ".json" } + [ProfileIndex.fileName])
        for file in try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        where file.pathExtension == "json" && !kept.contains(file.lastPathComponent) {
            try manager.removeItem(at: file)
        }
    }
}

/// Brings the downloaded profiles in line with the published ones.
public struct ProfileUpdater: Sendable {
    /// What changed, by profile ID.
    public struct Report: Equatable, Sendable {
        public var added: [String] = []
        public var updated: [String] = []
        public var removed: [String] = []
        /// Made for a newer version of the app.
        public var needNewerApp: [String] = []
        /// Not reachable, or not what the index promised. Tried again next time.
        public var failed: [String] = []

        public var changesProfiles: Bool { !(added + updated + removed).isEmpty }

        public init() {}
    }

    public static let maxIndexBytes = 1_000_000
    public static let maxProfileBytes = 64_000

    private let store: DownloadedProfileStore
    private let fetch: @Sendable (_ file: String, _ maxBytes: Int) async throws -> Data

    /// `fetch` gets one file from the published `profiles` folder.
    public init(store: DownloadedProfileStore, fetch: @escaping @Sendable (String, Int) async throws -> Data) {
        self.store = store
        self.fetch = fetch
    }

    /// Throws only if there is no usable index. Then nothing changes.
    /// If one profile fails, its last good version stays in use.
    public func update() async throws -> Report {
        let index = try ProfileIndex(data: try await fetch(ProfileIndex.fileName, Self.maxIndexBytes))
        let old = Dictionary(uniqueKeysWithValues: store.contents().map { ($0.entry.id, $0.entry) })
        var report = Report()
        var kept: [ProfileIndex.Entry] = []
        var files: [String: Data] = [:]
        for entry in index.entries {
            let id = entry.id
            if old[id]?.sha256 == entry.sha256 {
                kept.append(entry)
            } else if entry.schema > Profile.supportedSchema {
                report.needNewerApp.append(id)
                if let last = old[id] { kept.append(last) }
            } else {
                do {
                    let data = try await fetch(entry.file, Self.maxProfileBytes)
                    _ = try DownloadedProfileStore.check(data, entry)
                    files[id] = data
                    kept.append(entry)
                    if old[id] == nil { report.added.append(id) } else { report.updated.append(id) }
                } catch {
                    try Task.checkCancellation()
                    report.failed.append(id)
                    if let last = old[id] { kept.append(last) }
                }
            }
        }
        report.removed = old.keys.filter { id in !kept.contains { $0.id == id } }.sorted()
        try store.replace(with: kept, new: files)
        return report
    }
}

/// When to look for new profiles without being asked.
public struct UpdateSchedule: Codable, Equatable, Sendable {
    public var lastSuccess: Date?
    public var lastAttempt: Date?
    /// The version of the app at the last success. A new one brings newer built-in profiles.
    public var appVersion: String?

    public init() {}

    static let day: TimeInterval = 24 * 3600
    static let retry: TimeInterval = 3600

    /// Once a day and after an app update, but at most once an hour. A date in the future means the
    /// clock was changed, so it does not count.
    public func isDue(at now: Date, appVersion: String) -> Bool {
        func age(_ date: Date?) -> TimeInterval {
            guard let date, date <= now else { return .infinity }
            return now.timeIntervalSince(date)
        }
        if age(lastAttempt) < Self.retry { return false }
        return age(lastSuccess) >= Self.day || self.appVersion != appVersion
    }
}
