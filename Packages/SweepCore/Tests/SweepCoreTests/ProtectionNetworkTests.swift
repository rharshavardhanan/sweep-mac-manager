import Foundation
import Testing
@testable import SweepCore

@Suite struct ProtectionNetworkTests {
    @Test func newFeaturesAreRefusedWhileOff() async {
        let gate = NetworkGate { _ in false }
        let hash = String(repeating: "a", count: 64)
        await #expect(throws: NetworkGate.Refusal.featureOff) {
            _ = try await VirusTotal.lookup(sha256: hash, key: "k", gate: gate)
        }
        await #expect(throws: NetworkGate.Refusal.featureOff) { _ = try await gate.pendingSystemUpdates() }
    }

    @Test func virusTotalAsksForTheHashAndNothingElse() throws {
        let hash = "275A021BBFB6489E54D471899F7DB9D1663FC695EC2FE2A2C4538AABF651FD0F"
        let url = try #require(VirusTotal.url(sha256: hash))
        #expect(url.absoluteString == "https://www.virustotal.com/api/v3/files/" + hash.lowercased())
        #expect(url.query == nil)
        #expect(VirusTotal.url(sha256: "../../etc/passwd") == nil)
        #expect(VirusTotal.url(sha256: hash + "0") == nil)
    }

    @Test func readsVirusTotalAnswers() throws {
        let answer = Data(#"{"data":{"attributes":{"last_analysis_stats":{"malicious":60,"suspicious":1,"undetected":9,"harmless":0}}}}"#.utf8)
        #expect(try VirusTotal.parse(answer) == .known(malicious: 60, suspicious: 1, engines: 70))
        #expect(throws: VirusTotal.Problem.unreadableAnswer) { try VirusTotal.parse(Data("{}".utf8)) }
    }

    @Test func readsSoftwareUpdateListings() {
        let text = """
            Software Update Tool

            Finding available software
            Software Update found the following new or updated software:
            * Label: macOS Tahoe 27.3-27D5
            \tTitle: macOS Tahoe 27.3, Version: 27.3, Size: 1234567KiB, Recommended: YES, Action: restart,
            """
        #expect(SoftwareUpdate.titles(text) == ["macOS Tahoe 27.3 27.3"])
        #expect(SoftwareUpdate.titles("No new software available.\n").isEmpty)
    }

    @Test func keychainRoundTrip() throws {
        let secret = KeychainSecret(service: "io.github.rharshavardhanan.Sweep.test-\(UUID().uuidString)")
        #expect(secret.read() == nil)
        try secret.save("first")
        #expect(secret.read() == "first")
        try secret.save("second")
        #expect(secret.read() == "second")
        try secret.save("")
        #expect(secret.read() == nil)
    }
}
