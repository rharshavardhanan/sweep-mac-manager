import Foundation

/// Time Machine's local snapshots on a disk, read with `tmutil listlocalsnapshots` (no root needed). macOS thins
/// them by itself when space runs low; deleting or thinning one goes through the helper.
public enum LocalSnapshots {
    public struct Snapshot: Sendable, Hashable, Identifiable {
        public let name: String
        /// The `YYYY-MM-DD-HHMMSS` stamp `tmutil deletelocalsnapshots` takes.
        public let date: String
        public var id: String { name }
    }

    public static func list(volume: String = "/") -> [Snapshot] {
        parse(ExternalCommand.output("/usr/bin/tmutil", ["listlocalsnapshots", volume]) ?? "")
    }

    /// One `com.apple.TimeMachine.<date>.local` line per snapshot; the heading and anything else is ignored.
    static func parse(_ text: String) -> [Snapshot] {
        text.split(separator: "\n").compactMap { line in
            guard let match = line.wholeMatch(of: /\s*(com\.apple\.TimeMachine\.(\d{4}-\d{2}-\d{2}-\d{6})(?:\.local)?)\s*/)
            else { return nil }
            return Snapshot(name: String(match.1), date: String(match.2))
        }
    }
}
