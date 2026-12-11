import Testing
@testable import SweepCore

@Suite("Cleanup rules file")
struct CleanupRulesTests {
    let rules: CleanupRules

    init() throws { rules = try CleanupRules.load() }

    @Test func loadsVersionTwo() {
        #expect(rules.version == 2)
        #expect(rules.rules.filter { !$0.isTool && !$0.isSearch && $0.category == nil }.count == 15)
        #expect(rules.rules.filter(\.isTool).count == 9)
        #expect(rules.rules.filter(\.isSearch).count == 12)
    }

    @Test func idsAreUnique() {
        #expect(Set(rules.rules.map(\.id)).count == rules.rules.count)
    }

    /// Every path starts at the home or temp folder, and the only wildcard is a final "/*".
    @Test func pathsAreRootedAndOnlyEndInAStar() {
        for rule in rules.rules where !rule.isSearch {
            #expect(!rule.paths.isEmpty, "\(rule.id) has no paths")
            for path in rule.paths {
                #expect(path.hasPrefix("~/") || path.hasPrefix("$TMPDIR/"), "\(rule.id): \(path)")
                let body = path.hasSuffix("/*") ? String(path.dropLast(2)) : path
                #expect(!body.contains("*"), "\(rule.id): a wildcard before the end in \(path)")
                #expect(!body.split(separator: "/").contains(".."), "\(rule.id): '..' in \(path)")
            }
        }
    }

    @Test func toolRulesHaveACommandAndTrashRulesDont() {
        for rule in rules.rules where rule.isTool {
            #expect(rule.tool?.isEmpty == false, "\(rule.id)")
            #expect(rule.paths.allSatisfy { !$0.hasSuffix("/*") }, "\(rule.id) measures folders, it doesn't list items")
        }
        // Cleanup's own trash rules list folders; only privacy rules may name a single file.
        #expect(rules.rules.filter { !$0.isTool && !$0.isSearch && $0.category == nil }
            .allSatisfy { $0.paths.allSatisfy { $0.hasSuffix("/*") } })
    }

    @Test func everyTrashRuleSaysWhy() {
        for rule in rules.rules where !rule.isTool {
            #expect(rule.why.count > 20, "\(rule.id) needs a real explanation")
            #expect(!rule.title.isEmpty)
        }
    }

    @Test func onlyUserCachesReviewsUnknownOwners() {
        #expect(rules.rules.filter(\.reviewUnlessKnownOwner).map(\.id) == ["user-caches"])
        #expect(rules.knownOwners["Google"] == "com.google.Chrome")
    }

    /// Search rules name what a My Clutter or leftovers scan found; they list no places themselves and are never ticked.
    @Test func searchRulesListNoPlacesAndAreNeverTicked() {
        let search = rules.rules.filter(\.isSearch)
        #expect(Set(search.map(\.id)) == ["large-old", "download", "duplicate", "similar-image", "old-node-modules",
                                           "old-pycache", "old-virtualenv", "clone-replace", "app-bundle", "app-leftover",
                                           "app-maybe-leftover", "orphan-leftover"])
        for rule in search {
            #expect(rule.paths.isEmpty && rule.tool == nil && rule.safety == .review, "\(rule.id)")
        }
    }
}
