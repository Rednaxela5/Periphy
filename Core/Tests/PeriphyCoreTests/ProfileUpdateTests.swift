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
            ProfileIndex.Entry(file: $0, schema: schemas[$0] ?? 1, sha256: hashes[$0] ?? ProfileIndex.hash(files[$0]!))
        }
        await server.set(files.merging(["index.json": try ProfileIndex(entries: entries).data()]) { $1 })
    }

    // MARK: Index

    private func index(_ text: String) throws -> [String] { try ProfileIndex(data: Data(text.utf8)).entries.map(\.file) }
    private let anyHash = String(repeating: "a", count: 64)

    func testIndex() throws {
        XCTAssertEqual(try index("{\"schema\":1,\"extra\":2,\"profiles\":[{\"file\":\"a-1.json\",\"schema\":1,\"sha256\":\"\(anyHash)\",\"new\":true}]}"),
                       ["a-1.json"])
        XCTAssertEqual(try index("{\"schema\":1,\"profiles\":[]}"), [])
        XCTAssertEqual(try ProfileIndex(data: Data("{\"schema\":1,\"profiles\":[{\"file\":\"a.json\",\"schema\":1,\"sha256\":\"\(anyHash.uppercased())\"}]}".utf8))
            .entries.first?.sha256, anyHash)
        for (text, problem) in [("", ProfileIndex.Problem.unreadable), ("<html>404</html>", .unreadable), ("[]", .unreadable),
                                ("{\"schema\":1}", .unreadable), ("{\"profiles\":[]}", .unreadable), ("{\"schema\":2,\"profiles\":[]}", .newerVersion),
                                ("{\"schema\":1,\"profiles\":[{\"file\":\"a.json\"}]}", .unreadable)] {
            XCTAssertThrowsError(try index(text), text) { XCTAssertEqual($0 as? ProfileIndex.Problem, problem) }
        }
    }

    func testUnsafeAndDamagedEntriesAreLeftOut() throws {
        let bad = ["../a.json", "/etc/a.json", "a/b.json", "..json", ".json", "a.txt", "A.json", "a b.json", "a.json.json", "index.json",
                   "a%2f.json", String(repeating: "a", count: 200) + ".json"]
        let list = (["good.json"] + bad + ["good.json"]).map { "{\"file\":\"\($0)\",\"schema\":1,\"sha256\":\"\(anyHash)\"}" }
            + ["{\"file\":\"b.json\",\"schema\":1,\"sha256\":\"abc\"}", "{\"file\":\"c.json\",\"schema\":\"1\",\"sha256\":\"\(anyHash)\"}",
               "{\"file\":\"d.json\",\"schema\":0,\"sha256\":\"\(anyHash)\"}", "3", "null"]
        XCTAssertEqual(try index("{\"schema\":1,\"profiles\":[\(list.joined(separator: ","))]}"), ["good.json"])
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
        XCTAssertEqual(requests, ["index.json", "b.json"])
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
