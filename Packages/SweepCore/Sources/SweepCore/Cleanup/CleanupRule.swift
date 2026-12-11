import Foundation

/// One kind of junk Cleanup knows about, read from `cleanup-rules.json`.
///
/// A rule is a promise written down before any scan: exactly which places it
/// looks in, why what it finds is safe to remove, and how careful to be.
/// Cleanup only ever offers items a rule matched; there is no "looks like
/// junk" guessing anywhere.
public struct CleanupRule: Codable, Sendable, Identifiable, Hashable {
    public enum Safety: String, Codable, Sendable {
        /// Ticked for you.
        case safe
        /// Listed, never ticked: you decide.
        case review
        /// Listed, never ticked, with a warning.
        case careful
    }

    public let id: String
    public let title: String
    /// Shown in the inspector: why removing this is safe, or what to check first.
    public let why: String
    /// Each starts with `~/` (the home folder) or `$TMPDIR/` (the per-user temp
    /// folder). A final `/*` means "each item directly inside".
    public let paths: [String]
    public let safety: Safety
    /// When true, an item whose owner app is Apple's or unknown becomes `.review`.
    public let reviewUnlessKnownOwner: Bool
    public let regenerates: Bool
    /// Only items not modified for this many days.
    public let olderThanDays: Int?
    /// Only plain files, never folders (crash reports are files; macOS keeps its own folders beside them).
    public let filesOnly: Bool?
    /// `"fromName"` (the item's name says which app owns it) or a fixed bundle ID.
    public let owner: String?
    /// The tool's own command. A rule with a tool is measured and shown, never run by Sweep's Trash.
    public let tool: String?
    /// A rule that names what a search found (My Clutter, old project leftovers). It lists no places itself.
    public let search: Bool?
    /// Nil for Cleanup's own rules. `"privacy"` rules (browser history and cookies) are shown on the Protection page.
    public let category: String?

    public var isTool: Bool { tool != nil }
    public var isSearch: Bool { search == true }
}

/// The whole rules file.
public struct CleanupRules: Codable, Sendable {
    public let version: Int
    /// Plain folder names whose owner can't be read from the name (Google → Chrome).
    public let knownOwners: [String: String]
    public let rules: [CleanupRule]

    /// The rules of one category (nil: Cleanup's own).
    public func only(_ category: String?) -> CleanupRules {
        CleanupRules(version: version, knownOwners: knownOwners, rules: rules.filter { $0.category == category })
    }

    /// Reads the rules that ship inside Sweep.
    public static func load() throws -> CleanupRules {
        guard let url = Bundle.module.url(forResource: "cleanup-rules", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode(CleanupRules.self, from: Data(contentsOf: url))
    }
}
