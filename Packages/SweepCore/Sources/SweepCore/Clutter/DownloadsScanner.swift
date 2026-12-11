import Foundation

public enum DownloadAge: String, Sendable, CaseIterable {
    case thisWeek, thisMonth, oneToThreeMonths, threeToTwelveMonths, olderThanAYear
}

public struct DownloadItem: Sendable, Identifiable {
    public let item: CleanupItem
    public let age: DownloadAge
    public let kind: FileKind
    /// The installed app this installer seems to be for, matched by name only.
    public let looksInstalled: String?
    public var id: UUID { item.id }
}

/// Everything directly inside ~/Downloads, by age. Read-only, and nothing is ticked.
public enum DownloadsScanner {
    static let installerExtensions: Set<String> = ["dmg", "pkg", "zip"]

    public static func scan(home: String, installedApps: [String], now: Date, rules: CleanupRules,
                            pathGuard: PathGuard) async -> [DownloadItem] {
        guard let rule = rules.rules.first(where: { $0.id == "download" }) else { return [] }
        let folder = home + "/Downloads"
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return [] }
        // Each app's stem → its name as shown ("Docker.app" → "docker" → "Docker").
        let apps = Dictionary(installedApps.map { (installerStem($0), ($0 as NSString).deletingPathExtension) },
                              uniquingKeysWith: { first, _ in first })
        var items: [DownloadItem] = []
        for name in names.sorted() where !name.hasPrefix(".") {
            guard let candidate = try? CleanupCandidate.make(path: folder + "/" + name, ruleID: rule.id, guard: pathGuard)
            else { continue }
            let snapshot = candidate.snapshot
            var bytes = snapshot.allocatedBytes
            if snapshot.kind == .directory {
                bytes = (try? await FolderScanner(detail: .foldersOnly).scan(URL(fileURLWithPath: snapshot.path), progress: nil)
                    .allocatedBytes) ?? 0
            }
            let isInstaller = snapshot.kind == .file && installerExtensions.contains((name as NSString).pathExtension.lowercased())
            items.append(DownloadItem(item: .listed(candidate, rule: rule, bytes: bytes),
                                      age: age(modified: Date(timeIntervalSince1970: TimeInterval(snapshot.modifiedSeconds)), now: now),
                                      kind: .of(name), looksInstalled: isInstaller ? apps[installerStem(name)] : nil))
        }
        return items
    }

    static func age(modified: Date, now: Date) -> DownloadAge {
        switch now.timeIntervalSince(modified) / 86_400 {
        case ..<7: .thisWeek
        case ..<30: .thisMonth
        case ..<90: .oneToThreeMonths
        case ..<365: .threeToTwelveMonths
        default: .olderThanAYear
        }
    }

    /// The name with its extension, version numbers and punctuation gone, lowercased:
    /// "Docker-4.38.dmg" → "docker", "Docker.app" → "docker". No other fuzziness.
    static func installerStem(_ name: String) -> String {
        (name as NSString).deletingPathExtension
            .split { !$0.isLetter && !$0.isNumber }
            .filter { token in
                let digits = token.first == "v" || token.first == "V" ? token.dropFirst() : token[...]
                return digits.isEmpty || !digits.allSatisfy(\.isNumber)
            }
            .joined().lowercased()
    }
}
