import Foundation
import os

/// What the helper does with each call: checks the operation, then runs its fixed commands, or in a dry run says
/// exactly what it would run. Lives in SweepCore so it can be tested without installing anything.
public struct HelperService: Sendable {
    /// False in Debug builds: every call is a dry run, whatever the app asks.
    public let allowRealRuns: Bool
    private let log = Logger(subsystem: HelperIdentity.helperID, category: "operations")

    public init(allowRealRuns: Bool) { self.allowRealRuns = allowRealRuns }

    public func perform(_ operation: HelperOperation, live: Bool) -> (ok: Bool, message: String) {
        log.notice("\(operation.title, privacy: .public) requested (live: \(live, privacy: .public))")
        if case .trashSystemItem(let path) = operation { return trash(path, live: live) }
        let commands: [HelperOperation.Command]
        do { commands = try operation.commands() } catch { return (false, Self.text(for: error)) }
        let listing = commands.map(\.description).joined(separator: ", then ")
        // Listing background items only reads, so it always runs; everything else needs a real, live call.
        guard operation == .dumpBackgroundItems || (live && allowRealRuns) else {
            return (true, "Dry run: would run \(listing)")
        }
        var output = ""
        for command in commands {
            do {
                output += String(decoding: try ExternalCommand.run(command.executable, command.arguments), as: UTF8.self)
            } catch {
                log.error("\(command.executable, privacy: .public) failed")
                return (false, "\(command.executable) didn't finish: \(error)")
            }
        }
        log.notice("\(operation.title, privacy: .public) done")
        return (true, operation == .dumpBackgroundItems ? output : "Ran \(listing)")
    }

    /// Root-owned junk goes through `RemovalEngine` with the system allow-list, like everything that moves a file.
    private func trash(_ path: String, live: Bool) -> (ok: Bool, message: String) {
        do {
            let pathGuard = try PathGuard(home: NSHomeDirectory(), sweepBundle: nil)
            let candidate = try CleanupCandidate.make(path: path, ruleID: RemovalEngine.systemJunkRuleID, guard: pathGuard)
            let engine = try engine(pathGuard: pathGuard, live: live)
            let semaphore = DispatchSemaphore(value: 0)
            let box = OSAllocatedUnfairLock<RemovalEngine.Outcome?>(initialState: nil)
            Task {
                let outcome = await engine.trashSystemItems([candidate], allowList: SystemPathGuard())[candidate.id]
                box.withLock { $0 = outcome }
                semaphore.signal()
            }
            semaphore.wait()
            return switch box.withLock({ $0 }) {
            case .movedToTrash?: (true, "Moved \(path) to the Trash")
            case .wouldMoveToTrash?: (true, "Dry run: would move \(path) to the Trash")
            case .skipped(let reason)?: (false, "Left alone: \(reason)")
            default: (false, "Nothing happened to \(path)")
            }
        } catch {
            return (false, "Sweep won't touch \(path): \(error)")
        }
    }

    private func engine(pathGuard: PathGuard, live: Bool) throws -> RemovalEngine {
        #if !DEBUG
        if live && allowRealRuns {
            let journal = try Journal(directory: URL(fileURLWithPath: "/Library/Application Support/Sweep/Helper History"))
            return RemovalEngine(scope: .realDisk, mode: .moveToTrash, pathGuard: pathGuard, journal: journal)
        }
        #endif
        return .preview(pathGuard: pathGuard)
    }

    static func text(for error: any Error) -> String {
        switch error as? HelperOperation.Refusal {
        case .notAVolume(let volume)?: "\(volume) isn't a mounted disk."
        case .notASnapshotDate(let date)?: "\(date) isn't a snapshot date."
        case .notALabel(let label)?: "\(label) isn't a launch daemon label."
        case .appleDaemon(let label)?: "\(label) is part of macOS, so Sweep leaves it alone."
        case .noSuchDaemon(let label)?: "There's no launch daemon called \(label)."
        case nil: "\(error)"
        }
    }
}

/// The object the helper exports over XPC. Each method maps to exactly one `HelperOperation`.
public final class HelperEndpoint: NSObject, SweepHelperProtocol, Sendable {
    private let service: HelperService
    private let onCall: @Sendable () -> Void

    public init(service: HelperService, onCall: @escaping @Sendable () -> Void = {}) {
        self.service = service
        self.onCall = onCall
    }

    private func answer(_ operation: HelperOperation, live: Bool, _ reply: @Sendable (Bool, String) -> Void) {
        onCall()
        let (ok, message) = service.perform(operation, live: live)
        reply(ok, message)
    }

    public func version(reply: @escaping @Sendable (String) -> Void) {
        onCall()
        reply(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown")
    }
    public func flushDNS(live: Bool, reply: @escaping @Sendable (Bool, String) -> Void) { answer(.flushDNS, live: live, reply) }
    public func reindexSpotlight(volume: String, live: Bool, reply: @escaping @Sendable (Bool, String) -> Void) {
        answer(.reindexSpotlight(volume: volume), live: live, reply)
    }
    public func deleteLocalSnapshot(date: String, live: Bool, reply: @escaping @Sendable (Bool, String) -> Void) {
        answer(.deleteLocalSnapshot(date: date), live: live, reply)
    }
    public func thinLocalSnapshots(volume: String, live: Bool, reply: @escaping @Sendable (Bool, String) -> Void) {
        answer(.thinLocalSnapshots(volume: volume), live: live, reply)
    }
    public func dumpBackgroundItems(reply: @escaping @Sendable (Bool, String) -> Void) {
        answer(.dumpBackgroundItems, live: false, reply)
    }
    public func bootoutSystemDaemon(label: String, live: Bool, reply: @escaping @Sendable (Bool, String) -> Void) {
        answer(.bootoutSystemDaemon(label: label), live: live, reply)
    }
    public func trashSystemItem(path: String, live: Bool, reply: @escaping @Sendable (Bool, String) -> Void) {
        answer(.trashSystemItem(path: path), live: live, reply)
    }
}
