import Foundation
import Testing
@testable import SweepCore

/// The gate refuses before it builds any request. The hosts are `.invalid`, which never resolves, so if a request
/// were made the error would be a network error, not the gate's refusal.
struct NetworkGateTests {
    @Test func gateRefusesWhenOff() async {
        let gate = NetworkGate { _ in false }
        await #expect(throws: NetworkGate.Refusal.featureOff) {
            try await gate.get(URL(string: "https://example.invalid/appcast.xml")!, for: .sparkleFeeds)
        }
    }

    @Test func gateRefusesHTTP() async {
        let gate = NetworkGate { _ in true }
        await #expect(throws: NetworkGate.Refusal.notHTTPS) {
            try await gate.get(URL(string: "http://example.invalid/appcast.xml")!, for: .sparkleFeeds)
        }
    }

    @Test func gateRefusesOtherSchemes() async {
        let gate = NetworkGate { _ in true }
        await #expect(throws: NetworkGate.Refusal.notHTTPS) {
            try await gate.get(URL(fileURLWithPath: "/etc/hosts"), for: .sparkleFeeds)
        }
    }
}
