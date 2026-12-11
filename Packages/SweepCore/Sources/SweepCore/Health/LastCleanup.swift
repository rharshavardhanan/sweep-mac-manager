import Foundation

/// The most recent cleanup run, read from the removal journal.
public struct LastCleanup: Sendable, Equatable {
    public let date: Date
    public let items: Int
    public let bytes: Int64

    /// Removals finished within this long before the newest one count as the same run.
    static let runLength: TimeInterval = 10 * 60

    /// Nil if Sweep has never removed anything. Never creates the history folder.
    public static func read(historyDirectory: URL) -> LastCleanup? {
        guard let latest = try? Journal.existing(directory: historyDirectory)?.latest() else { return nil }
        let done = latest.values.filter { $0.status == .done }
        guard let newest = done.map(\.timestamp).max() else { return nil }
        let run = done.filter { $0.timestamp >= newest.addingTimeInterval(-runLength) }
        return LastCleanup(date: newest, items: run.count, bytes: run.map(\.bytes).reduce(0, +))
    }
}
