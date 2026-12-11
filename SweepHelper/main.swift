import Foundation
import os
import SweepCore

// Sweep's privileged helper. launchd starts it on demand when Sweep connects to its Mach service; it accepts only
// connections from Sweep itself (checked by the system against Sweep's code signature), offers only the named
// operations in `SweepHelperProtocol`, makes no network calls, and exits after 30 seconds without a call.

let log = Logger(subsystem: HelperIdentity.helperID, category: "listener")
let lastCall = OSAllocatedUnfairLock(initialState: Date())

final class Listener: NSObject, NSXPCListenerDelegate, Sendable {
    #if DEBUG
    let service = HelperService(allowRealRuns: false)
    #else
    // A Release helper may make real changes, but only when Sweep asks with `live: true`, which it does only after
    // the user turns Dry run off in Settings. Every call is still one of the named operations, checked again here.
    let service = HelperService(allowRealRuns: true)
    #endif

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        log.info("connection from pid \(connection.processIdentifier, privacy: .public)")
        connection.exportedInterface = NSXPCInterface(with: SweepHelperProtocol.self)
        connection.exportedObject = HelperEndpoint(service: service) { lastCall.withLock { $0 = Date() } }
        connection.resume()
        lastCall.withLock { $0 = Date() }
        return true
    }
}

let delegate = Listener()
let listener = NSXPCListener(machServiceName: HelperIdentity.machService)
// The system refuses any caller whose signature isn't Sweep's, before the delegate is even asked.
listener.setConnectionCodeSigningRequirement(HelperIdentity.appRequirement)
listener.delegate = delegate
listener.resume()
log.info("listening")

let idle = DispatchSource.makeTimerSource(queue: .global())
idle.schedule(deadline: .now() + 5, repeating: 5)
idle.setEventHandler {
    if Date().timeIntervalSince(lastCall.withLock { $0 }) > 30 {
        log.info("idle for 30 seconds, exiting")
        exit(0)
    }
}
idle.resume()
dispatchMain()
