import Darwin
import Foundation
import Testing
@testable import SweepCore

/// Phase 6's done-when: uninstalling the test app moves exactly the expected files, leaves every trap where it
/// was, and History's Restore brings all of it back byte for byte. The fixture lives on its own disk image, so
/// its Trash is the image's and the real Trash is never used; the image is detached at the end.
@Suite(.serialized) struct UninstallTests {
    private struct Setup {
        let fixture: Fixture
        let journal: Journal
        let app: AppInfo
        let leftovers: [AppLeftover]
        let bundle: CleanupItem
    }

    private func setUp() async throws -> Setup {
        let fixture = try FixtureFactory.make(onDiskImage: true)
        let apps = AppCatalog.apps(in: [fixture.path("Applications")])
        let app = try #require(apps.first { $0.bundleID == "com.example.fake" })
        let rules = try CleanupRules.load()
        let leftovers = await AppLeftovers.find(for: app, installed: apps, home: fixture.home,
                                                systemLibrary: fixture.path("System Library"), rules: rules,
                                                pathGuard: try fixture.pathGuard())
        let bundle = try await AppLeftovers.bundleItem(for: app, rules: rules, pathGuard: try fixture.pathGuard())
        return Setup(fixture: fixture, journal: try Journal(directory: fixture.journalDirectory), app: app,
                     leftovers: leftovers, bundle: bundle)
    }

    private func engine(_ setup: Setup, runningApps: [String] = []) throws -> RemovalEngine {
        RemovalEngine(scope: .fixture(root: setup.fixture.root), mode: .moveToTrash,
                      pathGuard: try setup.fixture.pathGuard(runningApps: runningApps), journal: setup.journal)
    }

    private func detach(_ fixture: Fixture) { _ = try? ExternalCommand.run("/usr/bin/hdiutil", ["detach", fixture.root.path]) }

    /// Every regular file under `path` (or `path` itself), with its SHA-256.
    private func hashes(under path: String) -> [String: String] {
        var result: [String: String] = [:]
        var info = stat()
        guard lstat(path, &info) == 0 else { return result }
        if info.st_mode & S_IFMT == S_IFDIR {
            for child in (try? FileManager.default.subpathsOfDirectory(atPath: path)) ?? [] {
                var inner = stat()
                if lstat(path + "/" + child, &inner) == 0, inner.st_mode & S_IFMT == S_IFREG {
                    result[path + "/" + child] = FileHasher.sha256(of: path + "/" + child)
                }
            }
        } else {
            result[path] = FileHasher.sha256(of: path)
        }
        return result
    }

    private func inode(_ path: String) -> UInt64? {
        var info = stat()
        return lstat(path, &info) == 0 ? UInt64(info.st_ino) : nil
    }

    @Test func uninstallMovesExactlyTheExpectedFilesAndRestores() async throws {
        let setup = try await setUp()
        let fixture = setup.fixture
        defer { detach(fixture) }
        let items = [setup.bundle] + setup.leftovers.filter(\.ticked).map(\.item)
        let expected = Set(FixtureFactory.fakeAppLeftovers.map(fixture.path))
        #expect(Set(items.map(\.path)) == expected)

        // Everything under the home before: what moved must be exactly the expected items, and nothing else changed.
        let before = hashes(under: fixture.home)
        let trapInodes = FixtureFactory.fakeAppTraps.map { ($0, inode(fixture.path($0))) }

        let outcomes = await (try engine(setup)).remove(items.map(\.candidate))
        var entries: [UUID] = []
        for item in items {
            guard case .movedToTrash(let entry, let trashPath?) = outcomes[item.id] else {
                Issue.record("\(item.name) wasn't moved: \(String(describing: outcomes[item.id]))")
                continue
            }
            entries.append(entry)
            #expect(trashPath.hasPrefix(fixture.root.path + "/.Trashes/"), "only the image's own Trash")
        }
        let after = hashes(under: fixture.home)
        let vanished = Set(before.keys).subtracting(after.keys)
        #expect(vanished.allSatisfy { path in expected.contains { path == $0 || path.hasPrefix($0 + "/") } },
                "only files inside the expected items left")
        #expect(after.allSatisfy { before[$0.key] == $0.value }, "nothing that stayed was changed")
        for path in expected { #expect(inode(path) == nil, "\(path) is still there") }
        for (path, was) in trapInodes { #expect(inode(fixture.path(path)) == was, "trap \(path) moved") }

        let restorer = try engine(setup)
        for entry in entries { try await restorer.restore(entryID: entry) }
        #expect(hashes(under: fixture.home) == before, "Restore brought back every file, byte for byte")
    }

    @Test func resetKeepsTheApp() async throws {
        let setup = try await setUp()
        defer { detach(setup.fixture) }
        let items = setup.leftovers.filter(\.ticked).map(\.item)
        let outcomes = await (try engine(setup)).remove(items.map(\.candidate))
        #expect(outcomes.values.allSatisfy { if case .movedToTrash = $0 { true } else { false } })
        #expect(FileManager.default.fileExists(atPath: setup.app.path))
        let restorer = try engine(setup)
        for case .movedToTrash(let entry, _) in outcomes.values { try await restorer.restore(entryID: entry) }
        #expect(items.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
    }

    /// The app was quit when Sweep looked, but is open when the run starts: the engine refuses its bundle.
    @Test func runningAppIsRefused() async throws {
        let setup = try await setUp()
        defer { detach(setup.fixture) }
        let outcome = await (try engine(setup, runningApps: [setup.app.path])).remove([setup.bundle.candidate])
        #expect(outcome[setup.bundle.id] == .skipped(.denied(.runningApp)))
        #expect(FileManager.default.fileExists(atPath: setup.app.path))
        // Open when Sweep looks: the app isn't offered at all, and the page is told why.
        await #expect(throws: CandidateError.denied(.runningApp)) {
            try await AppLeftovers.bundleItem(for: setup.app, rules: try CleanupRules.load(),
                                              pathGuard: try setup.fixture.pathGuard(runningApps: [setup.app.path]))
        }
    }
}
