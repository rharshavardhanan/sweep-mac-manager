import Foundation

/// One installed app, as Sweep needs it: who it is, where it came from, and what its signature says.
public struct AppInfo: Sendable, Identifiable, Equatable {
    public enum Source: Sendable, Equatable {
        case appStore
        case homebrew(cask: String)
        /// Updates itself from a Sparkle feed.
        case sparkle
        case other
    }

    public let path: String
    public let bundleID: String
    public let name: String
    public let version: String?
    public let build: String?
    /// Nil when the app isn't signed by a developer team (ad-hoc, or not signed).
    public let teamID: String?
    /// App group containers its signature allows it to use.
    public let groups: [String]
    public let source: Source
    public let feedURL: URL?
    public let isApple: Bool
    /// From Spotlight; nil when Spotlight has no date ("never opened", or not indexed).
    public let lastUsed: Date?

    public var id: String { path }
}
