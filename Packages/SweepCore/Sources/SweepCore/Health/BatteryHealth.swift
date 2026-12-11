import Foundation
import IOKit

/// How worn the battery is: charge cycles used, and how much it holds compared with new.
public struct BatteryHealth: Sendable, Equatable {
    public let cycleCount: Int
    public let maximumCapacityPercent: Int
    /// The cycle count Apple designs the battery for, such as 1000.
    public let designCycleCount: Int?

    /// Reads the battery's own report from the I/O Registry. Nil on a Mac without a battery.
    public static func current() -> BatteryHealth? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dictionary = properties?.takeRetainedValue() as? [String: Any] else { return nil }
        return parse(dictionary)
    }

    /// Apple silicon reports `MaxCapacity` as a percentage; Intel Macs report milliamp-hours,
    /// which become a percentage of the design capacity.
    static func parse(_ properties: [String: Any]) -> BatteryHealth? {
        func number(_ value: Any?) -> Int? { (value as? NSNumber)?.intValue }
        guard let cycles = number(properties["CycleCount"]), let maximum = number(properties["MaxCapacity"]) else { return nil }
        let percent: Int
        if maximum <= 100 {
            percent = maximum
        } else if let design = number(properties["DesignCapacity"])
                    ?? number((properties["BatteryData"] as? [String: Any])?["DesignCapacity"]), design > 0 {
            percent = Int((Double(maximum) * 100 / Double(design)).rounded())
        } else {
            return nil
        }
        return BatteryHealth(cycleCount: cycles, maximumCapacityPercent: percent,
                             designCycleCount: number(properties["DesignCycleCount9C"]))
    }
}
