import Foundation

/// Appends raw vendor interface reports to a text file, so unknown messages can be studied later.
/// Only vendor interface reports may be passed in.
public struct ReportLog {
    public static let defaultMaxBytes = 1_000_000

    public let file: URL
    /// The previous log. It is replaced at every rotation.
    public var oldFile: URL { file.appendingPathExtension("old") }

    private let maxBytes: Int
    private let formatter = DateFormatter()

    public init(folder: URL, maxBytes: Int = Self.defaultMaxBytes, timeZone: TimeZone = .current) {
        file = folder.appendingPathComponent("reports.log")
        self.maxBytes = maxBytes
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    }

    public func append(source: String, bytes: [UInt8], at now: Date) throws {
        let hex = bytes.map { String(format: "%02x", $0) }.joined(separator: " ")
        let line = Data("\(formatter.string(from: now))  \(source)  \(hex)\n".utf8)

        let files = FileManager.default
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let size = try? files.attributesOfItem(atPath: file.path)[.size] as? Int
        if let size, size > 0, size + line.count > maxBytes {
            if files.fileExists(atPath: oldFile.path) { try files.removeItem(at: oldFile) }
            try files.moveItem(at: file, to: oldFile)
        }
        if !files.fileExists(atPath: file.path) {
            try Data().write(to: file)
        }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: line)
    }
}
