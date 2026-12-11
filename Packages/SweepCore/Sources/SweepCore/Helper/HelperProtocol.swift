import Foundation

/// The helper's XPC interface: one method per `HelperOperation`, and nothing that takes a command.
/// Every reply is `(ok, message)`: on success, what was run (or, in a dry run, what would have been);
/// otherwise why not, in plain words.
/// `live` asks for the real thing. The helper honours it only in a Release build, and Sweep sends `true` only once
/// Dry run is off.
@objc public protocol SweepHelperProtocol {
    func version(reply: @escaping @Sendable (String) -> Void)
    func flushDNS(live: Bool, reply: @escaping @Sendable (Bool, String) -> Void)
    func reindexSpotlight(volume: String, live: Bool, reply: @escaping @Sendable (Bool, String) -> Void)
    func deleteLocalSnapshot(date: String, live: Bool, reply: @escaping @Sendable (Bool, String) -> Void)
    func thinLocalSnapshots(volume: String, live: Bool, reply: @escaping @Sendable (Bool, String) -> Void)
    /// Read-only, so it always runs.
    func dumpBackgroundItems(reply: @escaping @Sendable (Bool, String) -> Void)
    func bootoutSystemDaemon(label: String, live: Bool, reply: @escaping @Sendable (Bool, String) -> Void)
    func trashSystemItem(path: String, live: Bool, reply: @escaping @Sendable (Bool, String) -> Void)
}
