import Darwin
import Foundation
import Testing
@testable import SweepCore

@Suite struct ProcessMonitorTests {
    @Test func seesThisProcessAndItsCPUTimeGrows() throws {
        let me = getpid()
        let first = try #require(ProcessMonitor.sample().first { $0.pid == me })
        #expect(first.memory > 0)
        #expect(first.path != nil)
        // Burn a little CPU so the second sample must be later.
        var x: UInt64 = 0
        let start = Date()
        while Date().timeIntervalSince(start) < 0.2 { x &+= UInt64.random(in: 0...9) }
        #expect(x > 0)
        let second = try #require(ProcessMonitor.sample().first { $0.pid == me })
        #expect(second.cpuTime > first.cpuTime)
        // Divide by the time that really passed: on a busy machine the loop may get far less than 0.2 s of CPU.
        let elapsed = Date().timeIntervalSince(start)
        let percent = try #require(ProcessMonitor.cpuPercent(from: [first], to: [second], seconds: elapsed)[me])
        #expect(percent > 0 && percent < 100 * Double(ProcessInfo.processInfo.activeProcessorCount) + 1)
    }

    @Test func leavesOutWhatItCannotRead() {
        // launchd (pid 1) belongs to root: no numbers are made up for it.
        #expect(!ProcessMonitor.sample().contains { $0.pid == 1 })
    }

    @Test func uptimeIsPositive() throws {
        let uptime = try #require(ProcessMonitor.uptime())
        #expect(uptime > 0 && uptime < 400 * 86_400)
    }
}
