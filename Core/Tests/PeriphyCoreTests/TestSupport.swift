import XCTest
@testable import PeriphyCore

enum Folders {
    private static let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    /// The real `profiles/` folder at the repository root.
    static let profiles = tests.appendingPathComponent("../../../profiles").standardizedFileURL
    static let invalid = tests.appendingPathComponent("Fixtures/invalid")
    static let formats = tests.appendingPathComponent("Fixtures/formats")
}

func loadAll(_ folder: URL, file: StaticString = #filePath, line: UInt = #line) throws -> [Profile] {
    let result = try ProfileLoader().load(folder: folder)
    XCTAssertEqual(result.errors, [], file: file, line: line)
    XCTAssertFalse(result.profiles.isEmpty, "no profiles in \(folder.path)", file: file, line: line)
    return result.profiles
}

func aj179() throws -> Profile {
    try XCTUnwrap(loadAll(Folders.profiles).first { $0.id == "ajazz-aj179-v2-max" })
}

func bytes(_ text: String) -> [UInt8] {
    text.split(separator: " ").map { UInt8($0, radix: 16)! }
}

/// Decodes a JSON object as one profile type, for small tests.
func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
    try JSONDecoder().decode(type, from: Data(json.utf8))
}

/// A mouse profile with the given connections, as the loader would return it.
func makeProfile(id: String, connections: String) throws -> Profile {
    let json = """
    {"schema": 1, "id": "\(id)", "name": "\(id)", "brand": "Test", "type": "mouse", "status": "untested",
     "access": "read-only", "connections": \(connections),
     "samples": [{"connection": "receiver", "bytes": "c0 32", "expect": {"battery": 50}}]}
    """
    return try ProfileLoader().load(data: Data(json.utf8), fileName: id + ".json")
}
