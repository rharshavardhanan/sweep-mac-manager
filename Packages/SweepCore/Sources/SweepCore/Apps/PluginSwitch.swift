import Foundation
import os

/// Runs `pluginkit` with the arguments PluginSwitch built. Injected, so tests never change the Mac's plug-ins and
/// the app uses the dry run unless Settings allows real changes.
public protocol PluginRunner: Sendable {
    var isDryRun: Bool { get }
    func run(_ arguments: [String]) async -> Int32
}

/// Logs the command it would run, and changes nothing.
public actor DryRunPluginRunner: PluginRunner {
    public nonisolated let isDryRun = true
    public private(set) var commands: [[String]] = []
    private let log = Logger(subsystem: "io.github.rharshavardhanan.Sweep", category: "plugins")

    public init() {}

    public func run(_ arguments: [String]) async -> Int32 {
        let command = [PluginSwitch.executable] + arguments
        commands.append(command)
        log.info("Dry run, would run: \(command.joined(separator: " "), privacy: .public)")
        return 0
    }
}

/// Runs pluginkit for real. Sweep uses it only in a Release build with Dry run turned off in Settings.
public struct LivePluginRunner: PluginRunner {
    public let isDryRun = false
    public init() {}
    public func run(_ arguments: [String]) async -> Int32 {
        (try? ExternalCommand.run(PluginSwitch.executable, arguments)) == nil ? 1 : 0
    }
}

/// Turns a Quick Look or Spotlight extension on or off with `pluginkit -e use|ignore -i <id>`, and back again.
/// Each change is written to its own journal (`History/plugins.jsonl`) as pending before it runs, then marked
/// done, failed or dry run, so History can put the previous choice back.
public actor PluginSwitch {
    public static let executable = "/usr/bin/pluginkit"

    public enum Refusal: Sendable, Equatable {
        case notToggleable, unchanged, badIdentifier, unknownEntry, alreadyRestored, journal
    }

    public enum Result: Sendable, Equatable {
        case changed(UUID)
        case dryRun(UUID, command: [String])
        case failed(UUID, status: Int32)
        case refused(Refusal)
    }

    struct Entry: Codable, Equatable {
        enum Status: String, Codable { case pending, done, failed, dryRun, restored }
        let id: UUID
        let date: Date
        let extensionID: String
        let path: String
        let from: ExtensionInfo.Election
        let to: ExtensionInfo.Election
        var status: Status
    }

    private let journalURL: URL
    private let runner: PluginRunner

    public init(journalURL: URL, runner: PluginRunner) {
        self.journalURL = journalURL
        self.runner = runner
    }

    public func set(_ ext: ExtensionInfo, enabled: Bool) async -> Result {
        guard ext.canToggle, let from = ext.election else { return .refused(.notToggleable) }
        guard Self.isPlainIdentifier(ext.bundleID) else { return .refused(.badIdentifier) }
        let to: ExtensionInfo.Election = enabled ? .use : .ignore
        guard ext.enabled != enabled else { return .refused(.unchanged) }
        let entry = Entry(id: UUID(), date: Date(), extensionID: ext.bundleID, path: ext.path, from: from, to: to, status: .pending)
        return await apply(entry, election: to, finished: nil)
    }

    /// Puts back the choice the entry replaced (`default` hands it back to macOS).
    public func restore(entryID: UUID) async -> Result {
        guard let entry = entries().last(where: { $0.id == entryID }) else { return .refused(.unknownEntry) }
        guard entry.status != .restored else { return .refused(.alreadyRestored) }
        guard entry.status == .done || entry.status == .dryRun else { return .refused(.unchanged) }
        return await apply(entry, election: entry.from, finished: .restored)
    }

    /// Journals, runs, journals the outcome. `finished` overrides the success status (Restore marks `restored`).
    private func apply(_ entry: Entry, election: ExtensionInfo.Election, finished: Entry.Status?) async -> Result {
        var entry = entry
        if finished == nil { guard write(entry) else { return .refused(.journal) } }
        let arguments = ["-e", election.rawValue, "-i", entry.extensionID]
        let status = await runner.run(arguments)
        entry.status = status != 0 ? .failed : finished ?? (runner.isDryRun ? .dryRun : .done)
        _ = write(entry)
        if status != 0 { return .failed(entry.id, status: status) }
        return runner.isDryRun ? .dryRun(entry.id, command: [Self.executable] + arguments) : .changed(entry.id)
    }

    /// Reverse-DNS characters only, never starting with "-", so an ID can't turn into a pluginkit option.
    static func isPlainIdentifier(_ id: String) -> Bool {
        !id.isEmpty && !id.hasPrefix("-") && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0)) }
    }

    /// Every line of the journal, oldest first; later lines for the same ID are newer states.
    func entries() -> [Entry] {
        guard let text = try? String(contentsOf: journalURL, encoding: .utf8) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return text.split(separator: "\n").compactMap { try? decoder.decode(Entry.self, from: Data($0.utf8)) }
    }

    private func write(_ entry: Entry) -> Bool {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        guard var line = try? encoder.encode(entry) else { return false }
        line.append(0x0A)
        let files = FileManager.default
        try? files.createDirectory(at: journalURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !files.fileExists(atPath: journalURL.path) { return files.createFile(atPath: journalURL.path, contents: line) }
        guard let handle = try? FileHandle(forWritingTo: journalURL) else { return false }
        defer { try? handle.close() }
        return (try? handle.seekToEnd()).flatMap { _ in try? handle.write(contentsOf: line) } != nil
    }
}
