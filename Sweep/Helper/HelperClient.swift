import Foundation
import ServiceManagement
import SweepCore
import Synchronization

/// Sweep's side of the privileged helper: its install state, Install and Uninstall (each pressed by the user; macOS
/// then asks them to approve it in Login Items & Extensions), and calls over XPC to a helper whose signature
/// macOS has checked is Sweep's own helper.
@Observable @MainActor
final class HelperClient {
    private let service = SMAppService.daemon(plistName: HelperIdentity.plistName)
    private(set) var status: SMAppService.Status
    private(set) var problem: String?

    init() { status = service.status }

    func refresh() { status = service.status }

    var statusText: String {
        switch status {
        case .enabled: "Installed and allowed"
        case .requiresApproval: "Waiting for your approval in Login Items & Extensions"
        // macOS also says "not found" for a helper it has never registered.
        case .notRegistered, .notFound: "Not installed"
        @unknown default: "Unknown"
        }
    }

    /// Only ever called from the user's own button press.
    func install() {
        do { try service.register(); problem = nil } catch { problem = "Couldn't install the helper: \(error.localizedDescription)" }
        refresh()
        if status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    func uninstall() async {
        do { try await service.unregister(); problem = nil } catch { problem = "Couldn't uninstall the helper: \(error.localizedDescription)" }
        refresh()
    }

    /// Runs one named operation in the helper. Without an installed, allowed helper, says so instead.
    func call(_ body: @escaping (SweepHelperProtocol, @escaping @Sendable (Bool, String) -> Void) -> Void) async -> (ok: Bool, message: String) {
        refresh()
        guard status == .enabled else { return (false, "Sweep's helper isn't installed. Install it under Maintenance to run this.") }
        let connection = NSXPCConnection(machServiceName: HelperIdentity.machService, options: .privileged)
        // Sweep talks only to a helper signed as Sweep's helper by the same team.
        connection.setCodeSigningRequirement(HelperIdentity.helperRequirement)
        connection.remoteObjectInterface = NSXPCInterface(with: SweepHelperProtocol.self)
        connection.resume()
        defer { connection.invalidate() }
        return await withCheckedContinuation { continuation in
            let once = Once(continuation)
            guard let proxy = connection.remoteObjectProxyWithErrorHandler({ error in
                once.resume((false, "The helper didn't answer: \(error.localizedDescription)"))
            }) as? SweepHelperProtocol else {
                once.resume((false, "The helper's interface didn't match."))
                return
            }
            body(proxy) { ok, message in once.resume((ok, message)) }
        }
    }
}

/// Resumes a continuation exactly once, whichever of the reply or the error handler comes first.
private final class Once: Sendable {
    private let state: Mutex<CheckedContinuation<(ok: Bool, message: String), Never>?>
    init(_ continuation: CheckedContinuation<(ok: Bool, message: String), Never>) { state = Mutex(continuation) }
    func resume(_ value: (ok: Bool, message: String)) {
        state.withLock { $0?.resume(returning: value); $0 = nil }
    }
}
