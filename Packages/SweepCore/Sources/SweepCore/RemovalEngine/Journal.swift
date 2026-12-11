import CryptoKit
import Darwin
import Foundation

/// One event in the life of one removal. Several events share an `id`:
/// pending → done (or failed), and later perhaps restored, interrupted or deleted.
public struct JournalEntry: Codable, Sendable, Equatable, Identifiable {
    public enum Status: String, Codable, Sendable { case pending, done, failed, restored, interrupted, deleted }

    public let id: UUID
    public let status: Status
    public let timestamp: Date
    /// The item's identity at the moment of acting, including its original path.
    public let snapshot: FileSnapshot
    /// Disk space the item used (for a folder, everything inside it).
    public let bytes: Int64
    public let ruleID: String
    public let trashPath: String?
    public let sha256: String?
    public let note: String?
    /// For a duplicate replaced with a clone: the kept copy it was cloned from. Lines written before
    /// Phase 5 have no such field and still read back (as nil).
    public var cloneOf: String? = nil
    /// For a quarantined file: its permissions before Sweep removed them all, so Restore can put them back.
    public var posixMode: UInt16? = nil

    /// The next event for the same action: same item, new status and time. The note carries over unless replaced,
    /// so a quarantined item keeps the label it was shown with ("Part of …") after Restore.
    func next(_ status: Status, trashPath: String? = nil, note: String? = nil) -> JournalEntry {
        JournalEntry(id: id, status: status, timestamp: Date(), snapshot: snapshot, bytes: bytes, ruleID: ruleID,
                     trashPath: trashPath ?? self.trashPath, sha256: sha256, note: note ?? self.note, cloneOf: cloneOf,
                     posixMode: posixMode)
    }
}

/// An append-only record of every removal, one JSON object per line, in
/// `<directory>/journal.jsonl`. Each line is forced to disk before the action
/// it describes starts, so a crash can never lose track of a file.
public struct Journal: Sendable {
    public let file: URL

    public init(directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        file = directory.appendingPathComponent("journal.jsonl")
    }

    /// The journal in `directory` if one has been written, else nil. Unlike
    /// `init(directory:)` it never creates the folder, so reading History
    /// leaves no trace on a Mac where Sweep has never removed anything.
    public static func existing(directory: URL) -> Journal? {
        let file = directory.appendingPathComponent("journal.jsonl")
        return FileManager.default.fileExists(atPath: file.path) ? Journal(file: file) : nil
    }

    private init(file: URL) { self.file = file }

    public func append(_ entry: JournalEntry) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var line = try encoder.encode(entry)
        line.append(0x0A)

        let descriptor = open(file.path, O_RDWR | O_APPEND | O_CREAT | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw Self.posixError() }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)

        // If a crash left half a line at the end, start on a fresh line so
        // this entry isn't glued onto the broken one.
        var info = stat(), lastByte: UInt8 = 0x0A
        if fstat(descriptor, &info) == 0, info.st_size > 0 { _ = pread(descriptor, &lastByte, 1, info.st_size - 1) }
        if lastByte != 0x0A { line.insert(0x0A, at: 0) }

        try handle.write(contentsOf: line)
        guard fcntl(descriptor, F_FULLFSYNC) == 0 else { throw Self.posixError() }
    }

    /// Every readable event in order, and how many lines couldn't be read
    /// (such as one torn by a crash).
    public func entries() throws -> (entries: [JournalEntry], unreadableLines: Int) {
        guard FileManager.default.fileExists(atPath: file.path) else { return ([], 0) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var entries: [JournalEntry] = [], unreadable = 0
        for line in try Data(contentsOf: file).split(separator: 0x0A) where !line.isEmpty {
            if let entry = try? decoder.decode(JournalEntry.self, from: Data(line)) {
                entries.append(entry)
            } else {
                unreadable += 1
            }
        }
        return (entries, unreadable)
    }

    /// The most recent event for each action.
    public func latest() throws -> [UUID: JournalEntry] {
        try entries().entries.reduce(into: [:]) { latest, entry in latest[entry.id] = entry }
    }

    /// SHA-256 of a regular file of at most `limit` bytes, else nil. Never
    /// follows a link, and never blocks on a named pipe.
    public static func sha256(ofFileAt path: String, limit: Int64 = 1 << 20) -> String? {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= limit else { return nil }
        let data: Data
        do { data = try handle.readToEnd() ?? Data() } catch { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func posixError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
