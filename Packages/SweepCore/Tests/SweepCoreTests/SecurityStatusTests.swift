import Foundation
import Testing
@testable import SweepCore

@Suite("Security status")
struct SecurityStatusTests {
    /// What the four tools print on this Mac (measured 2026-12-10).
    @Test func parsesEnabledOutputs() {
        let states = SecurityStatus.parse(sip: "System Integrity Protection status: enabled.\n",
                                          gatekeeper: "assessments enabled\n",
                                          fileVault: "FileVault is On.\n",
                                          firewall: "Firewall is enabled. (State = 1)\n")
        #expect(states == (.on, .on, .on, .on))
    }

    @Test func parsesDisabledOutputs() {
        let states = SecurityStatus.parse(sip: "System Integrity Protection status: disabled.\n",
                                          gatekeeper: "assessments disabled\n",
                                          fileVault: "FileVault is Off.\n",
                                          firewall: "Firewall is disabled. (State = 0)\n")
        #expect(states == (.off, .off, .off, .off))
        // "Block all incoming connections" is the firewall at its strictest: on.
        let blocking = SecurityStatus.parse(sip: nil, gatekeeper: nil, fileVault: nil,
                                            firewall: "Firewall is blocking all non-essential incoming connections. (State = 2)\n")
        #expect(blocking.3 == .on)
    }

    /// A state Sweep can't read must never be shown as on, or as off.
    @Test func unexpectedOutputIsUnknown() {
        let states = SecurityStatus.parse(sip: "System Integrity Protection status: unknown (Custom Configuration).\n",
                                          gatekeeper: "something new\n",
                                          fileVault: "Encryption in progress: Percent completed = 12\n",
                                          firewall: "Firewall state could not be read\n")
        #expect(states == (.unknown, .unknown, .unknown, .unknown))
    }

    @Test func missingOutputIsUnknown() {
        #expect(SecurityStatus.parse(sip: nil, gatekeeper: nil, fileVault: nil, firewall: nil) == (.unknown, .unknown, .unknown, .unknown))
    }

    @Test func readsThisMac() {
        let status = SecurityStatus.current()
        #expect(status.systemIntegrity != .unknown)
        #expect(status.gatekeeper != .unknown)
        #expect(status.fileVault != .unknown)
        #expect(status.firewall != .unknown)
        #expect(status.xprotectVersion?.isEmpty == false)
        #expect(status.xprotectVersion?.allSatisfy(\.isNumber) == true)
    }
}
