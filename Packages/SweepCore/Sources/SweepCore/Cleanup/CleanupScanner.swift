import Darwin
import Foundation

/// One thing Cleanup found, with everything the list and the review sheet show.
public struct CleanupItem: Sendable, Identifiable {
    public let candidate: CleanupCandidate
    public let rule: CleanupRule
    /// Disk space it uses (for a folder, everything inside it).
    public let bytes: Int64
    /// The rule's safety, made `.review` when the rule asks for a known owner and there isn't one.
    public let safety: CleanupRule.Safety
    public let owner: String?
    public let ownerIsRunning: Bool
    /// Something inside that Sweep never touches (checked only for items it would tick), so the engine would refuse it.
    public let protectedInside: PathGuard.Reason?

    public var id: UUID { candidate.id }
    public var path: String { candidate.snapshot.path }
    public var name: String { (path as NSString).lastPathComponent }
    /// Ticked for you: safe, its app isn't open, and nothing inside is protected.
    public var isPreselected: Bool { safety == .safe && !ownerIsRunning && protectedInside == nil }
}

/// A tool rule's measured size. Sweep shows it; the tool itself cleans it (Phase 9).
public struct ToolFinding: Sendable {
    public let rule: CleanupRule
    public let bytes: Int64
}

public struct CleanupScanResult: Sendable {
    public let items: [CleanupItem]
    public let tools: [ToolFinding]

    public init(items: [CleanupItem], tools: [ToolFinding]) {
        self.items = items
        self.tools = tools
    }

    public var preselectedBytes: Int64 { items.filter(\.isPreselected).reduce(0) { $0 + $1.bytes } }
    /// Items you decide about: Apple's or unknown caches, big downloads, archives.
    public var reviewBytes: Int64 { items.filter { $0.safety != .safe }.reduce(0) { $0 + $1.bytes } }
}

/// Finds what each cleanup rule matches. It only reads: it lists folders,
/// reads each item's identity with `lstat` (never following a link), and
/// measures folders with `FolderScanner`. Every item passes the same door as
/// every scanner, `CleanupCandidate.make`, so PathGuard has the last word.
public struct CleanupScanner: Sendable {
    let rules: CleanupRules
    let home: String
    let temporary: String
    let pathGuard: PathGuard
    let runningApps: @Sendable () -> Set<String>
    let now: Date

    /// - Parameter category: which rules to scan; nil, the default, is Cleanup's own (privacy rules are left out).
    public init(rules: CleanupRules, home: String, temporary: String, pathGuard: PathGuard,
                runningApps: @escaping @Sendable () -> Set<String>, now: Date = .now, category: String? = nil) {
        self.rules = rules.only(category)
        self.home = home
        self.temporary = temporary
        self.pathGuard = pathGuard
        self.runningApps = runningApps
        self.now = now
    }

    /// Progress while measuring: how many items are done, out of how many, and the one being measured now.
    public typealias Progress = @Sendable (_ done: Int, _ total: Int, _ current: String) -> Void

    /// Scans every rule, tool rules included. Throws only `CancellationError`.
    public func scan(progress: Progress? = nil) async throws -> CleanupScanResult {
        CleanupScanResult(items: try await findItems(progress: progress), tools: try await measureTools())
    }

    /// The Trash rules' items, largest first within each rule. Listing is quick;
    /// measuring folders is the slow part (a browser cache can hold 100,000 files),
    /// so `progress` is called before each item is measured.
    public func findItems(progress: Progress? = nil) async throws -> [CleanupItem] {
        let running = runningApps()
        // Every rule's folder, so an item that is (or holds) another rule's folder is left to that rule.
        let folders = rules.rules.flatMap { rule in rule.paths.compactMap { folder(of: $0) }.map { (rule.id, $0) } }

        var found: [(path: CanonicalPath, name: String, rule: CleanupRule)] = []
        for rule in rules.rules where !rule.isTool {
            for pattern in rule.paths {
                // "…/*" lists a folder's items; anything else names one file (privacy rules), found inside its
                // resolved parent so a symlinked file is taken as the link itself, never its target.
                let listsFolder = pattern.hasSuffix("/*")
                guard let folder = folder(of: listsFolder ? pattern : (pattern as NSString).deletingLastPathComponent)
                else { continue }
                let names = listsFolder ? (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.sorted()
                                        : [(pattern as NSString).lastPathComponent].filter { isFile(folder.path + "/" + $0) }
                for name in names ?? [] {
                    let path = CanonicalPath(trusted: folder.path + "/" + name)
                    if folders.contains(where: { $0.0 != rule.id && $0.1.isAtOrUnder(path) }) { continue }
                    if let days = rule.olderThanDays, !isOlder(path.path, thanDays: days) { continue }
                    if rule.filesOnly == true, !isFile(path.path) { continue }
                    found.append((path, name, rule))
                }
            }
        }

        let byID = Dictionary(uniqueKeysWithValues: rules.rules.map { ($0.id, $0) })
        for leftover in ProjectLeftovers.locate(roots: projectRoots(), now: now) {
            guard let rule = byID[leftover.ruleID] else { continue }
            found.append((CanonicalPath(trusted: leftover.path), (leftover.path as NSString).lastPathComponent, rule))
        }

        var items: [CleanupItem] = []
        for (index, entry) in found.enumerated() {
            try Task.checkCancellation()
            progress?(index, found.count, entry.name)
            if let item = try await item(entry.path, name: entry.name, rule: entry.rule, running: running) {
                items.append(item)
            }
        }
        progress?(found.count, found.count, "")
        // Keep the rules' order; within a rule, largest first.
        let order = Dictionary(uniqueKeysWithValues: rules.rules.enumerated().map { ($1.id, $0) })
        return items.sorted { a, b in
            let (ra, rb) = (order[a.rule.id] ?? 0, order[b.rule.id] ?? 0)
            return ra != rb ? ra < rb : a.bytes > b.bytes
        }
    }

    /// The tool rules' sizes, for showing only. Can be slow (an 11 GB uv cache
    /// takes about 24 seconds), so the app runs it alongside `findItems`.
    public func measureTools() async throws -> [ToolFinding] {
        var tools: [ToolFinding] = []
        for rule in rules.rules where rule.isTool {
            var bytes: Int64 = 0, exists = false
            for pattern in rule.paths {
                guard let folder = folder(of: pattern), FileManager.default.fileExists(atPath: folder.path) else { continue }
                exists = true
                bytes += try await measure(folder.path) ?? 0
            }
            if exists { tools.append(ToolFinding(rule: rule, bytes: bytes)) }
        }
        return tools
    }

    /// One candidate, or nil if PathGuard refuses it, it vanished, or it takes no space.
    private func item(_ path: CanonicalPath, name: String, rule: CleanupRule,
                      running: Set<String>) async throws -> CleanupItem? {
        let owner: String? = switch rule.owner {
        case "fromName": CacheOwner.owner(ofFolderNamed: name, knownOwners: rules.knownOwners)
        case let fixed: fixed
        }
        guard let candidate = try? CleanupCandidate.make(path: path.path, ruleID: rule.id, ownerBundleID: owner,
                                                         guard: pathGuard) else { return nil }
        var safety = rule.safety
        if rule.reviewUnlessKnownOwner, safety == .safe, owner.map(CacheOwner.isApple) ?? true { safety = .review }

        var bytes = candidate.snapshot.allocatedBytes
        if candidate.snapshot.kind == .directory, let inside = try await measure(candidate.snapshot.path) {
            bytes = inside
        }
        guard bytes > 0 else { return nil }  // an empty folder frees nothing
        let ownerIsRunning = owner.map { CacheOwner.isRunning($0, among: running) } ?? false
        // Only for items about to be ticked: a tick should mean the engine will move it.
        // (Walking a 100,000-file cache whose app is open would cost seconds for nothing.)
        let protectedInside = safety == .safe && !ownerIsRunning && candidate.snapshot.kind == .directory
            ? pathGuard.firstDenial(inside: path) : nil
        return CleanupItem(candidate: candidate, rule: rule, bytes: bytes, safety: safety, owner: owner,
                           ownerIsRunning: ownerIsRunning, protectedInside: protectedInside)
    }

    /// Where projects live: ~/Projects (any case), Desktop, Documents and ~/Developer, each fully resolved,
    /// once, and never one inside another.
    private func projectRoots() -> [String] {
        let roots = ["Projects", "Desktop", "Documents", "Developer"].compactMap { try? CanonicalPath(home + "/" + $0).path }
        return roots.enumerated().filter { index, root in
            !roots.enumerated().contains { other, outer in
                other != index && (outer.lowercased() == root.lowercased() ? other < index : root.lowercased().hasPrefix(outer.lowercased() + "/"))
            }
        }.map(\.element)
    }

    /// A folder's total disk use, or nil if it can't be read. Cancellation still throws.
    private func measure(_ path: String) async throws -> Int64? {
        do {
            return try await FolderScanner(detail: .foldersOnly).scan(URL(fileURLWithPath: path), progress: nil)
                .allocatedBytes
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return nil
        }
    }

    /// The folder a pattern lists (`~/Library/Caches/*` → the Caches folder), fully resolved, or nil if absent.
    private func folder(of pattern: String) -> CanonicalPath? {
        var path = pattern.hasSuffix("/*") ? String(pattern.dropLast(2)) : pattern
        if path.hasPrefix("~/") {
            path = home + path.dropFirst(1)
        } else if path.hasPrefix("$TMPDIR/") {
            path = temporary + "/" + path.dropFirst("$TMPDIR/".count)
        } else if path == "$TMPDIR" {
            path = temporary
        }
        return try? CanonicalPath.resolvingAll(path)
    }

    private func isFile(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG
    }

    private func isOlder(_ path: String, thanDays days: Int) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        return now.timeIntervalSince1970 - Double(info.st_mtimespec.tv_sec) >= Double(days) * 86_400
    }
}
