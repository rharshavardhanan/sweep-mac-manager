/// Works out which app a cache or log folder belongs to, from its name alone.
///
/// Apps usually name their folders after their bundle ID (`com.brave.Browser`).
/// A few use a plain name instead, and only those listed in the rules file's
/// `knownOwners` are recognised. Anything else has no known owner, and Cleanup
/// never ticks it for you.
public enum CacheOwner {
    /// The owner's bundle ID, or nil if the name doesn't say.
    public static func owner(ofFolderNamed name: String, knownOwners: [String: String]) -> String? {
        if let known = knownOwners[name] { return known }
        return looksLikeBundleID(name) ? name : nil
    }

    /// True if `owner` or the app it belongs to is running. A running
    /// `com.microsoft.VSCode` also owns `com.microsoft.VSCode.ShipIt`, its updater.
    public static func isRunning(_ owner: String, among running: Set<String>) -> Bool {
        running.contains { owner == $0 || owner.hasPrefix($0 + ".") }
    }

    /// Apple's own apps and background services.
    public static func isApple(_ owner: String) -> Bool {
        owner.lowercased().hasPrefix("com.apple.")
    }

    /// Three or more dot-separated parts of letters, digits and hyphens.
    private static func looksLikeBundleID(_ name: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count >= 3 && parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }
}
