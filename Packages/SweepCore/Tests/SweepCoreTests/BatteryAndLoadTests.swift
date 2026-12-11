import Foundation
import Testing
@testable import SweepCore

@Suite("Battery and load")
struct BatteryAndLoadTests {
    /// The keys this Mac's battery reports (measured 2026-12-10): `MaxCapacity` is already a percentage.
    @Test func appleSiliconBatteryIsAPercentage() {
        let battery = BatteryHealth.parse(["CycleCount": 85, "MaxCapacity": 100, "DesignCycleCount9C": 1000,
                                           "BatteryData": ["DesignCapacity": 6249]])
        #expect(battery == BatteryHealth(cycleCount: 85, maximumCapacityPercent: 100, designCycleCount: 1000))
    }

    /// Intel Macs report milliamp-hours, so the percentage is worked out from the design capacity.
    @Test func intelBatteryIsComputedFromDesignCapacity() {
        let battery = BatteryHealth.parse(["CycleCount": 412, "MaxCapacity": 4500, "DesignCapacity": 5000])
        #expect(battery == BatteryHealth(cycleCount: 412, maximumCapacityPercent: 90, designCycleCount: nil))
    }

    @Test func noCycleCountMeansNoBattery() {
        #expect(BatteryHealth.parse([:]) == nil)
        // Milliamp-hours with nothing to compare them to can't become a percentage.
        #expect(BatteryHealth.parse(["CycleCount": 3, "MaxCapacity": 4500]) == nil)
    }

    @Test func psFirstProcessIsTheTop() {
        let ps = " %CPU COMM\n 48.7 WindowServer\n 25.9 Code Helper (Renderer)\n"
        #expect(TopProcess.parse(ps) == TopProcess(name: "WindowServer", cpuPercent: 48.7))
    }

    @Test func psNamesWithSpacesSurvive() {
        #expect(TopProcess.parse(" %CPU COMM\n 53.6 Code Helper (Renderer)\n")?.name == "Code Helper (Renderer)")
        // `ps` itself can top its own list for a moment; it is never the answer.
        #expect(TopProcess.parse(" %CPU COMM\n 90.0 ps\n 12.5 Safari\n")?.name == "Safari")
        #expect(TopProcess.parse(" %CPU COMM\n") == nil)
    }

    @Test func readsThisMacsLoad() throws {
        let free = try #require(SystemLoad.memoryFreePercent())
        #expect((0...100).contains(free))
        #expect(SystemLoad.pressure() != nil)
        #expect(TopProcess.current()?.name.isEmpty == false)
        if let battery = BatteryHealth.current() {   // this Mac has one; a desktop Mac wouldn't
            #expect(battery.cycleCount >= 0)
            #expect((1...100).contains(battery.maximumCapacityPercent))
        }
    }
}

@Suite struct CPUTicksTests {
    @Test func ticksGrowAndGiveAPercentage() throws {
        let first = try #require(SystemLoad.cpuTicks())
        #expect(first.busy <= first.total)
        var x = 0.0
        let start = Date()
        while Date().timeIntervalSince(start) < 0.1 { x += Double.random(in: 0...1) }
        #expect(x > 0)
        let second = try #require(SystemLoad.cpuTicks())
        #expect(second.total >= first.total)
        if let percent = SystemLoad.cpuPercent(from: first, to: second) { #expect(percent >= 0 && percent <= 100) }
        #expect(SystemLoad.cpuPercent(from: .init(busy: 10, total: 100), to: .init(busy: 30, total: 200)) == 20)
        #expect(SystemLoad.cpuPercent(from: first, to: first) == nil)
    }
}

