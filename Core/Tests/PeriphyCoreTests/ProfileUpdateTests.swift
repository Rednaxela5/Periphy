import XCTest
@testable import PeriphyCore

final class ProfileUpdateTests: XCTestCase {
    private var folder: URL!
    private var store: DownloadedProfileStore!

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("periphy-\(UUID().uuidString)")
        store = DownloadedProfileStore(folder: folder)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    /// The published folder: file names with their content.
    private actor Server {
        var files: [String: Data] = [:]
        private(set) var requests: [String] = []
        struct Offline: Error {}

        func set(_ files: [String: Data]) { self.files = files; requests = [] }
        func get(_ file: String) throws -> Data {
            requests.append(file)
            guard let data = files[file] else { throw Offline() }
            return data
        }
    }

    private let server = Server()

    private func update() async throws -> ProfileUpdater.Report {
        try await ProfileUpdater(store: store) { [server] file, _ in try await server.get(file) }.update()
    }

    /// The AJ179 profile under another ID and product ID.
    private func file(_ id: String, pid: String = "0x5C2F", brand: String = "AJAZZ") throws -> Data {
        Data(try aj179().text(pretty: true).replacingOccurrences(of: "\"ajazz-aj179-v2-max\"", with: "\"\(id)\"")
            .replacingOccurrences(of: "0x5C2F", with: pid)
            .replacingOccurrences(of: "0x5D2E", with: pid == "0x5C2F" ? "0x5D2E" : pid).replacingOccurrences(of: "\"AJAZZ\"", with: "\"\(brand)\"").utf8)
    }

    /// Publishes files with a right index. `schemas` and `hashes` replace the right values.
    private func publish(_ files: [String: Data], schemas: [String: Int] = [:], hashes: [String: String] = [:]) async throws {
        let entries = files.keys.sorted().map {
            ProfileIndex.Entry(file: "brand/" + $0, id: String($0.dropLast(5)), schema: schemas[$0] ?? 1,
                               sha256: hashes[$0] ?? ProfileIndex.hash(files[$0]!))
        }
        let paths = Dictionary(uniqueKeysWithValues: files.map { ("brand/" + $0, $1) })
        await server.set(paths.merging(["index.json": try ProfileIndex(entries: entries).data()]) { $1 })
    }

    // MARK: Index

    private func index(_ text: String) throws -> [String] { try ProfileIndex(data: Data(text.utf8)).entries.map(\.file) }
    private let anyHash = String(repeating: "a", count: 64)

    private func entry(_ file: String, _ id: String, schema: String = "1", sha: String? = nil) -> String {
        "{\"file\":\"\(file)\",\"id\":\"\(id)\",\"schema\":\(schema),\"sha256\":\"\(sha ?? anyHash)\"}"
    }

    private func list(_ entries: [String]) -> String { "{\"schema\":1,\"extra\":2,\"profiles\":[\(entries.joined(separator: ","))]}" }

    func testIndex() throws {
        XCTAssertEqual(try index(list([entry("x/a-1.json", "a-1")])), ["x/a-1.json"])
        XCTAssertEqual(try index(list([])), [])
        XCTAssertEqual(try ProfileIndex(data: Data(list([entry("x/a.json", "a", sha: anyHash.uppercased())]).utf8)).entries.first?.sha256, anyHash)
        for (text, problem) in [("", ProfileIndex.Problem.unreadable), ("<html>404</html>", .unreadable), ("[]", .unreadable),
                                ("{\"schema\":1}", .unreadable), ("{\"profiles\":[]}", .unreadable), ("{\"schema\":2,\"profiles\":[]}", .newerVersion),
                                (list(["{\"file\":\"x/a.json\"}"]), .unreadable)] {
            XCTAssertThrowsError(try index(text), text) { XCTAssertEqual($0 as? ProfileIndex.Problem, problem) }
        }
    }

    func testUnsafeAndDamagedEntriesAreLeftOut() throws {
        let paths = ["../a.json", "/etc/a.json", "x/y/a.json", "x//a.json", "a.json", "x/a.txt", "X/a.json", "x y/a.json", "x/b.json",
                     "x/../a.json", ".x/a.json", "x%2f/a.json", String(repeating: "x", count: 200) + "/a.json"]
        let bad = paths.map { entry($0, "a") } + [
            entry("x/index.json", "index"), entry("x/A.json", "A"), entry("x/...json", ".."), entry("x/b.json", "b", sha: "abc"),
            entry("x/c.json", "c", schema: "\"1\""), entry("x/d.json", "d", schema: "0"), "3", "null",
        ]
        // The same ID in another folder is left out as well.
        XCTAssertEqual(try index(list([entry("x/good.json", "good")] + bad + [entry("y/good.json", "good")])), ["x/good.json"])
    }

    /// The index in this repository, once GitHub has made it.
    func testThePublishedIndexFitsTheApp() throws {
        let file = Folders.profiles.appendingPathComponent(ProfileIndex.fileName)
        guard let data = try? Data(contentsOf: file) else { throw XCTSkip("not made yet") }
        for entry in try ProfileIndex(data: data).entries {
            let profile = try DownloadedProfileStore.check(Data(contentsOf: Folders.profiles.appendingPathComponent(entry.file)), entry)
            XCTAssertEqual(profile.id, entry.id)
        }
    }

    func testHash() {
        XCTAssertEqual(ProfileIndex.hash(Data("abc".utf8)), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    // MARK: Updating

    func testDownloadsOnlyWhatChanged() async throws {
        try await publish(["a.json": try file("a"), "b.json": try file("b", pid: "0x0002")])
        var report = try await update()
        XCTAssertEqual(report.added, ["a", "b"])
        XCTAssertEqual(store.load().map(\.id), ["a", "b"])

        try await publish(["a.json": try file("a"), "b.json": try file("b", pid: "0x0002", brand: "New")])
        report = try await update()
        XCTAssertEqual(report.updated, ["b"])
        XCTAssertEqual(report.added, [])
        var requests = await server.requests
        XCTAssertEqual(requests, ["index.json", "brand/b.json"])
        XCTAssertEqual(store.load().map(\.brand), ["AJAZZ", "New"])

        try await publish(["a.json": try file("a"), "b.json": try file("b", pid: "0x0002", brand: "New")])
        report = try await update()
        XCTAssertFalse(report.changesProfiles)
        requests = await server.requests
        XCTAssertEqual(requests, ["index.json"])
    }

    func testAWrongHashIsRefusedAndTheOldVersionStays() async throws {
        try await publish(["a.json": try file("a")])
        _ = try await update()
        let new = try file("a", brand: "New")
        try await publish(["a.json": new, "b.json": try file("b", pid: "0x0002")], hashes: ["a.json": anyHash, "b.json": anyHash])
        var report = try await update()
        XCTAssertEqual(report.failed, ["a", "b"])
        XCTAssertFalse(report.changesProfiles)
        XCTAssertEqual(store.load().map(\.brand), ["AJAZZ"])
        // The next try gets it.
        try await publish(["a.json": new])
        report = try await update()
        XCTAssertEqual(report.updated, ["a"])
    }

    func testARightHashDoesNotMakeABadProfileGood() async throws {
        let keyboard = Data(String(decoding: try file("k"), as: UTF8.self).replacingOccurrences(of: "\"usage\" : 0", with: "\"usage\" : 6").utf8)
        let sends = Data(String(decoding: try file("s"), as: UTF8.self).replacingOccurrences(of: "read-only", with: "sends-requests").utf8)
        let huge = try file("h") + Data(repeating: 32, count: ProfileUpdater.maxProfileBytes)
        try await publish(["k.json": keyboard, "s.json": sends, "h.json": huge, "other-name.json": try file("a"), "good.json": try file("good")])
        let report = try await update()
        XCTAssertEqual(report.failed, ["h", "k", "other-name", "s"])
        XCTAssertEqual(store.load().map(\.id), ["good"])
    }

    func testProfilesForANewerAppAreSkipped() async throws {
        try await publish(["a.json": try file("a")])
        _ = try await update()
        try await publish(["a.json": Data("{\"schema\": 2}".utf8), "b.json": Data("{\"schema\": 2}".utf8)], schemas: ["a.json": 2, "b.json": 2])
        let report = try await update()
        XCTAssertEqual(report.needNewerApp, ["a", "b"])
        XCTAssertFalse(report.changesProfiles)
        let requests = await server.requests
        XCTAssertEqual(requests, ["index.json"], "not even downloaded")
        XCTAssertEqual(store.load().map(\.id), ["a"], "the version that works stays")

        // The index may not tell the truth.
        try await publish(["c.json": Data("{\"schema\": 2}".utf8)])
        let lied = try await update()
        XCTAssertEqual(lied.failed, ["c"])
    }

    func testRemovedProfiles() async throws {
        try await publish(["a.json": try file("a"), "b.json": try file("b", pid: "0x0002")])
        _ = try await update()
        try await publish(["b.json": try file("b", pid: "0x0002")])
        let report = try await update()
        XCTAssertEqual(report.removed, ["a"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("a.json").path))
        XCTAssertEqual(store.load().map(\.id), ["b"])
    }

    func testOfflineChangesNothing() async throws {
        XCTAssertEqual(store.load(), [])
        try await publish(["a.json": try file("a")])
        _ = try await update()
        for files in [[:], ["index.json": Data("<html>".utf8)]] as [[String: Data]] {
            await server.set(files)
            do { _ = try await update(); XCTFail("no index") } catch {}
            XCTAssertEqual(store.load().map(\.id), ["a"])
        }
    }

    func testAFileChangedOnThisMacIsNotUsed() async throws {
        try await publish(["a.json": try file("a"), "b.json": try file("b", pid: "0x0002")])
        _ = try await update()
        try file("a", brand: "Changed").write(to: folder.appendingPathComponent("a.json"))
        XCTAssertEqual(store.load().map(\.id), ["b"])
        let report = try await update()
        XCTAssertEqual(report.added, ["a"], "it is fetched again")
        XCTAssertEqual(store.load().map(\.brand), ["AJAZZ", "AJAZZ"])
    }

    // MARK: Precedence

    private func profile(_ id: String, pid: String = "0x5C2F", brand: String) throws -> Profile {
        try ProfileLoader().load(data: file(id, pid: pid, brand: brand), fileName: id + ".json")
    }

    func testDownloadedProfilesReplaceBuiltInOnes() throws {
        let bundled = [try profile("a", brand: "Bundled"), try profile("z", pid: "0x0009", brand: "Bundled")]
        func active(_ downloaded: [Profile]) -> [String] {
            ProfileLibrary(bundled: bundled, downloaded: downloaded, user: []).active(choices: [:]).map { "\($0.id) \($0.brand)" }
        }
        XCTAssertEqual(active([]), ["a Bundled", "z Bundled"])
        XCTAssertEqual(active([try profile("a", brand: "Downloaded")]), ["a Downloaded", "z Bundled"])
        // The same receiver under a new ID.
        XCTAssertEqual(active([try profile("b", brand: "Downloaded")]), ["b Downloaded", "z Bundled"])
        XCTAssertEqual(active([try profile("c", pid: "0x0003", brand: "Downloaded")]), ["a Bundled", "c Downloaded", "z Bundled"])
    }

    func testTheUsersProfileComesFirstOnceChosen() throws {
        let library = ProfileLibrary(bundled: [try profile("a", brand: "Bundled")], downloaded: [try profile("a", brand: "Downloaded")],
                                     user: [try profile("mine", brand: "User"), try profile("only-mine", pid: "0x0004", brand: "User")])
        XCTAssertEqual(library.undecided(choices: [:]).map(\.id), ["mine"])
        XCTAssertEqual(library.active(choices: [:]).map(\.brand), ["Downloaded", "User"])
        XCTAssertEqual(library.active(choices: ["mine": .user]).map(\.id), ["mine", "only-mine"])
        XCTAssertEqual(library.active(choices: ["mine": .bundled]).map(\.brand), ["Downloaded", "User"])
    }

    // MARK: Schedule

    func testSchedule() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func isDue(success: Double?, attempt: Double?, version: String = "1") -> Bool {
            var schedule = UpdateSchedule()
            schedule.lastSuccess = success.map { now - $0 * 3600 }
            schedule.lastAttempt = attempt.map { now - $0 * 3600 }
            schedule.appVersion = "1"
            return schedule.isDue(at: now, appVersion: version)
        }
        XCTAssertTrue(UpdateSchedule().isDue(at: now, appVersion: "1"))
        XCTAssertFalse(isDue(success: 23, attempt: 23))
        XCTAssertTrue(isDue(success: 24, attempt: 24))
        XCTAssertFalse(isDue(success: 30, attempt: 0.5), "failed just now")
        XCTAssertTrue(isDue(success: 30, attempt: 1))
        XCTAssertTrue(isDue(success: 2, attempt: 2, version: "2"))
        XCTAssertTrue(isDue(success: -50, attempt: -50), "the clock was set back")
    }
}
