import Foundation

/// Why a profile file (or the whole folder) could not be used.
public struct ProfileError: Error, Equatable, Sendable, CustomStringConvertible, LocalizedError {
    public let file: String
    /// Where in the file, such as `connections.receiver.match.vid`. Empty for the file as a whole.
    public let path: String
    public let reason: String

    public var description: String {
        path.isEmpty ? "\(file): \(reason)" : "\(file): \(path): \(reason)"
    }
    public var errorDescription: String? { description }
}

public struct ProfileLoader: Sendable {
    public struct Result: Equatable, Sendable {
        /// Usable profiles, in file name order.
        public let profiles: [Profile]
        /// One entry per rejected file. A bad file never blocks the others.
        public let errors: [ProfileError]
    }

    public init() {}

    /// Loads every `.json` file in a folder and the folders in it, such as `ajazz/ajazz-aj179-v2-max.json`.
    /// The index of the published profiles is no profile and is left out. Throws a `ProfileError` only if the folder cannot be read.
    public func load(folder: URL) throws -> Result {
        let files: [URL]
        do {
            func contents(_ folder: URL) throws -> [URL] {
                try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey],
                                                            options: .skipsHiddenFiles)
            }
            func isFolder(_ url: URL) throws -> Bool { try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true }
            let top = try contents(folder)
            files = try (top.filter { try !isFolder($0) } + top.filter(isFolder).flatMap(contents))
                .filter { $0.pathExtension == "json" && $0.lastPathComponent != ProfileIndex.fileName }
                .sorted { ($0.lastPathComponent, $0.path) < ($1.lastPathComponent, $1.path) }
        } catch {
            throw ProfileError(file: folder.lastPathComponent, path: "",
                               reason: "cannot read the folder: \(error.localizedDescription)")
        }
        var profiles: [Profile] = []
        var errors: [ProfileError] = []
        for file in files {
            do {
                let data: Data
                do {
                    data = try Data(contentsOf: file)
                } catch {
                    throw ProfileError(file: file.lastPathComponent, path: "",
                                       reason: "cannot read the file: \(error.localizedDescription)")
                }
                profiles.append(try load(data: data, fileName: file.lastPathComponent))
            } catch let error as ProfileError {
                errors.append(error)
            }
        }
        return Result(profiles: profiles, errors: errors)
    }

    /// Validates one profile. Throws a `ProfileError`.
    public func load(data: Data, fileName: String) throws -> Profile {
        func failure(_ path: [CodingKey], _ reason: String) -> ProfileError {
            ProfileError(file: fileName, path: Self.text(for: path), reason: reason)
        }
        let profile: Profile
        do {
            profile = try JSONDecoder().decode(Profile.self, from: data)
        } catch DecodingError.keyNotFound(let key, let context) {
            throw failure(context.codingPath + [key], "is missing")
        } catch DecodingError.typeMismatch(let type, let context) {
            throw failure(context.codingPath, "has the wrong type, expected \(type)")
        } catch DecodingError.valueNotFound(_, let context) {
            throw failure(context.codingPath, "must not be null")
        } catch DecodingError.dataCorrupted(let context) {
            throw failure(context.codingPath, context.debugDescription)
        } catch {
            throw failure([], error.localizedDescription)
        }
        guard fileName == profile.id + ".json" else {
            throw ProfileError(file: fileName, path: "id", reason: "must match the file name")
        }
        guard profile.access == .readOnly else {
            throw ProfileError(file: fileName, path: "access",
                               reason: "sends-requests is not supported in version 1")
        }
        return profile
    }

    private static func text(for path: [CodingKey]) -> String {
        path.reduce(into: "") { text, key in
            if let index = key.intValue {
                text += "[\(index)]"
            } else {
                text += (text.isEmpty ? "" : ".") + key.stringValue
            }
        }
    }
}
