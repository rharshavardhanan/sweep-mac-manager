import Foundation
import Testing
@testable import SweepCore

/// Rebuildable folders in projects nobody has touched for 3 months, and never a shared virtualenv.
@Suite("Old project leftovers")
struct ProjectLeftoversTests {
    let fixture: Fixture
    init() throws { fixture = try FixtureFactory.make() }

    private func locate(oldAfterDays: Int = 90) -> [ProjectLeftovers.Leftover] {
        ProjectLeftovers.locate(roots: [fixture.path("Projects")], now: .now, oldAfterDays: oldAfterDays)
    }
    private func relative(_ found: [ProjectLeftovers.Leftover]) -> Set<String> {
        Set(found.map { String($0.path.dropFirst(fixture.home.count + 1)) + " " + $0.ruleID })
    }

    @Test func oldProjectLeftoversAreListed() {
        #expect(relative(locate()) == ["Projects/old-app/node_modules old-node-modules",
                                       "Projects/old-app/src/__pycache__ old-pycache",
                                       "Projects/old-app/.venv old-virtualenv"])
    }

    @Test func freshProjectIsIgnored() {
        #expect(!locate().contains { $0.path.contains("/new-app/") })
        #expect(locate(oldAfterDays: 200).isEmpty, "old-app is 120 days old")
    }

    @Test func standaloneVirtualenvIsNeverListed() throws {
        // Even if the folder holding it looked like a project: a search root is a container, never a project.
        try Data().write(to: URL(fileURLWithPath: fixture.path("Projects/requirements.txt")))
        let found = locate(oldAfterDays: 0)
        #expect(!found.contains { $0.path.lowercased().contains("/projects/venv") }, "\(found.map(\.path))")
    }

    @Test func nothingInsideAVirtualenvIsListed() {
        #expect(!locate().contains { $0.path.contains("/.venv/") || $0.path.contains("/venv/") })
    }

    @Test func nestedLeftoversAreListedOnce() {
        let found = locate()
        #expect(!found.contains { $0.path.contains("/node_modules/") }, "the __pycache__ inside node_modules goes with it")
        #expect(found.filter { $0.path.hasSuffix("/node_modules") }.count == 1)
    }

    @Test func neverTicked() async throws {
        let rules = try CleanupRules.load()
        let items = try await CleanupScanner(rules: rules, home: fixture.home, temporary: fixture.temporary,
                                             pathGuard: fixture.pathGuard(), runningApps: { [] }).findItems()
        let leftovers = items.filter { ["old-node-modules", "old-pycache", "old-virtualenv"].contains($0.rule.id) }
        #expect(Set(leftovers.map(\.name)) == ["node_modules", "__pycache__", ".venv"])
        #expect(leftovers.allSatisfy { !$0.isPreselected && $0.bytes > 0 })
        #expect(leftovers.map(\.rule.id) == ["old-node-modules", "old-pycache", "old-virtualenv"], "rules' order")
    }
}
