import Foundation
import Testing
@testable import SweepCore

@Suite struct NetworkCountersTests {
    @Test func readsTheKernelCounters() throws {
        let first = try #require(NetworkCounters.read())
        let second = try #require(NetworkCounters.read())
        let rate = NetworkCounters.rate(from: first, to: second, seconds: 1)
        #expect(rate.received < 1e10 && rate.sent < 1e10, "back-to-back reads differ by little")
    }

    @Test func rateIsBytesPerSecond() {
        let rate = NetworkCounters.rate(from: .init(received: 1_000, sent: 500), to: .init(received: 3_000, sent: 1_500), seconds: 2)
        #expect(rate.received == 1_000 && rate.sent == 500)
        // The kernel's 32-bit counters wrap at 4 GB; the speed across a wrap is still right.
        let wrapped = NetworkCounters.rate(from: .init(received: UInt32.max - 299, sent: 0), to: .init(received: 700, sent: 0), seconds: 1)
        #expect(wrapped.received == 1_000)
    }

    @Test func loopbackIsLeftOut() {
        #expect(!NetworkCounters.counts(interface: "lo0"))
        #expect(NetworkCounters.counts(interface: "en0"))
    }
}
