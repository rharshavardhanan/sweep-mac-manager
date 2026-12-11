import Foundation
import os
import Testing
@testable import SweepCore

/// The helper's behaviour without installing it: dry runs say exactly what would run, bad input is refused in
/// words, and over XPC a caller that isn't Sweep is turned away.
@Suite struct HelperServiceTests {
    let service = HelperService(allowRealRuns: false)

    @Test func everyChangeIsADryRunUntilAllowed() {
        let flush = service.perform(.flushDNS, live: true)
        #expect(flush.ok)
        #expect(flush.message == "Dry run: would run /usr/bin/dscacheutil -flushcache, then /usr/bin/killall -HUP mDNSResponder")
        #expect(service.perform(.thinLocalSnapshots(volume: "/"), live: true).message
                == "Dry run: would run /usr/bin/tmutil thinlocalsnapshots / 10000000000 4")
    }

    @Test func badInputIsRefusedInWords() {
        let bad = service.perform(.reindexSpotlight(volume: "/Volumes/../etc"), live: false)
        #expect(!bad.ok)
        #expect(bad.message == "/Volumes/../etc isn't a mounted disk.")
        #expect(service.perform(.bootoutSystemDaemon(label: "com.apple.mDNSResponder"), live: false).message
                == "com.apple.mDNSResponder is part of macOS, so Sweep leaves it alone.")
    }

    @Test func systemJunkOutsideTheListIsRefused() {
        // A real file, read-only here: the engine is the preview, and the path isn't on the system allow-list anyway.
        let result = service.perform(.trashSystemItem(path: "/System/Library/CoreServices/SystemVersion.plist"), live: true)
        #expect(!result.ok)
        #expect(result.message.hasPrefix("Sweep won't touch"))
    }

    @Test func xpcRefusesACallerThatIsNotSweep() async throws {
        let open = try await call(requirement: nil)
        #expect(open == "Dry run: would run /usr/bin/dscacheutil -flushcache, then /usr/bin/killall -HUP mDNSResponder",
                "without a requirement the wiring works")
        let guarded = try await call(requirement: HelperIdentity.appRequirement)
        #expect(guarded == nil, "this test process isn't signed as Sweep, so the helper must not answer")
    }

    /// Flushes DNS (as a dry run) through an in-process listener, or returns nil if the connection was refused.
    private func call(requirement: String?) async throws -> String? {
        let listener = NSXPCListener.anonymous()
        let delegate = Delegate(service: service)
        listener.delegate = delegate
        if let requirement { listener.setConnectionCodeSigningRequirement(requirement) }
        listener.resume()
        defer { listener.invalidate() }
        let connection = NSXPCConnection(listenerEndpoint: listener.endpoint)
        connection.remoteObjectInterface = NSXPCInterface(with: SweepHelperProtocol.self)
        connection.resume()
        defer { connection.invalidate() }
        return await withCheckedContinuation { continuation in
            let once = OnceBox(continuation)
            let proxy = connection.remoteObjectProxyWithErrorHandler { _ in once.resume(nil) } as? SweepHelperProtocol
            proxy?.flushDNS(live: true) { _, message in once.resume(message) }
            DispatchQueue.global().asyncAfter(deadline: .now() + 120) { once.resume(nil) }  // generous: the full parallel suite can starve XPC for ~50 s
        }
    }
}

private final class Delegate: NSObject, NSXPCListenerDelegate, Sendable {
    let service: HelperService
    init(service: HelperService) { self.service = service }
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: SweepHelperProtocol.self)
        connection.exportedObject = HelperEndpoint(service: service)
        connection.resume()
        return true
    }
}

/// Resumes a continuation once, whichever answer comes first.
private final class OnceBox: Sendable {
    private let state: OSAllocatedUnfairLock<CheckedContinuation<String?, Never>?>
    init(_ continuation: CheckedContinuation<String?, Never>) { state = .init(initialState: continuation) }
    func resume(_ value: String?) { state.withLock { $0?.resume(returning: value); $0 = nil } }
}
