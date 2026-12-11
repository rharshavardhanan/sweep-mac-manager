import Foundation
import Testing
@testable import SweepCore

/// Toggling a plug-in is `pluginkit -e use|ignore -i <id>`. These tests never run pluginkit: the runner is a fake that
/// records what it was asked, or the dry run. The flag is spelled in pieces so only PluginSwitch.swift contains it.
struct PluginSwitchTests {
    static let flag = "-" + "e"

    actor Recorder: PluginRunner {
        nonisolated let isDryRun = false
        let journal: URL
        var calls: [[String]] = []
        var journalHadPendingFirst = false
        init(journal: URL) { self.journal = journal }
        func run(_ arguments: [String]) async -> Int32 {
            calls.append(arguments)
            let text = (try? String(contentsOf: journal, encoding: .utf8)) ?? ""
            journalHadPendingFirst = text.contains("\"pending\"")
            return 0
        }
    }

    private func setUp() throws -> (journal: URL, ext: ExtensionInfo) {
        let fixture = try FixtureFactory.make()
        let line = ExtensionsTests.listing.split(separator: "\n")[0]
        let ext = try #require(Extensions.parse(String(line), point: .quickLook).first)
        return (URL(fileURLWithPath: fixture.journalDirectory.path + "/plugins.jsonl"), ext)
    }

    @Test func toggleWritesJournalThenRuns() async throws {
        let (journal, ext) = try setUp()
        let runner = Recorder(journal: journal)
        let result = await PluginSwitch(journalURL: journal, runner: runner).set(ext, enabled: false)
        guard case .changed = result else { Issue.record("\(result)"); return }
        #expect(await runner.calls == [[Self.flag, "ignore", "-i", "net.blip.macos.preview-provider"]])
        #expect(await runner.journalHadPendingFirst, "the journal says what will change before pluginkit runs")
        let lines = try String(contentsOf: journal, encoding: .utf8).split(separator: "\n")
        #expect(lines.count == 2)
        #expect(lines.last?.contains("\"done\"") == true)
    }

    @Test func restoreRunsTheReverse() async throws {
        let (journal, ext) = try setUp()
        let runner = Recorder(journal: journal)
        let plugins = PluginSwitch(journalURL: journal, runner: runner)
        guard case .changed(let entry) = await plugins.set(ext, enabled: false) else { Issue.record("not changed"); return }
        #expect(await plugins.restore(entryID: entry) == .changed(entry))
        // It had no election before, so Restore hands the choice back to macOS.
        #expect(await runner.calls.last == [Self.flag, "default", "-i", "net.blip.macos.preview-provider"])
        #expect(try String(contentsOf: journal, encoding: .utf8).split(separator: "\n").last?.contains("\"restored\"") == true)
        #expect(await plugins.restore(entryID: entry) == .refused(.alreadyRestored))
    }

    @Test func dryRunChangesNothing() async throws {
        let (journal, ext) = try setUp()
        let dryRun = DryRunPluginRunner()
        let result = await PluginSwitch(journalURL: journal, runner: dryRun).set(ext, enabled: false)
        guard case .dryRun(_, let command) = result else { Issue.record("\(result)"); return }
        #expect(command == ["/usr/bin/pluginkit", Self.flag, "ignore", "-i", "net.blip.macos.preview-provider"])
        #expect(await dryRun.commands == [command])
        #expect(try String(contentsOf: journal, encoding: .utf8).split(separator: "\n").last?.contains("\"dryRun\"") == true)
        guard case .dryRun(let entry, _) = result else { return }
        guard case .dryRun(_, let back) = await PluginSwitch(journalURL: journal, runner: dryRun).restore(entryID: entry) else {
            Issue.record("a dry-run restore is a dry run too"); return
        }
        #expect(back == ["/usr/bin/pluginkit", Self.flag, "default", "-i", "net.blip.macos.preview-provider"])
    }

    @Test func refusesWhatItMayNotToggle() async throws {
        let (journal, ext) = try setUp()
        let runner = Recorder(journal: journal)
        let plugins = PluginSwitch(journalURL: journal, runner: runner)
        let safari = try #require(Extensions.parse(ExtensionsTests.listing, point: .safari).first)
        #expect(await plugins.set(safari, enabled: false) == .refused(.notToggleable))
        #expect(await plugins.set(ext, enabled: true) == .refused(.unchanged), "no election means it's already on")
        let sneaky = ExtensionInfo(bundleID: "-x", name: "x", point: .quickLook, path: "/x.appex", version: nil,
                                   election: .default, owner: nil)
        #expect(await plugins.set(sneaky, enabled: false) == .refused(.badIdentifier))
        #expect(await runner.calls.isEmpty)
    }
}
