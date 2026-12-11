import Foundation

/// How busy the Mac is right now: free memory, memory pressure, and the busiest process.
public enum SystemLoad {
    public enum Pressure: Sendable {
        case normal, warning, critical
    }

    /// The share of memory macOS counts as free, the same figure `memory_pressure` prints.
    public static func memoryFreePercent() -> Int? {
        integer("kern.memorystatus_level")
    }

    public static func pressure() -> Pressure? {
        switch integer("kern.memorystatus_vm_pressure_level") {
        case 1: .normal
        case 2: .warning
        case 4: .critical
        default: nil
        }
    }

    /// CPU time since boot across every core and every process, in scheduler ticks: busy (user, system and nice)
    /// and total (busy plus idle). Two readings give the whole Mac's CPU use, with `cpuPercent`.
    public static func cpuTicks() -> CPUTicks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return nil }
        let (user, system, idle, nice) = (UInt64(info.cpu_ticks.0), UInt64(info.cpu_ticks.1),
                                          UInt64(info.cpu_ticks.2), UInt64(info.cpu_ticks.3))
        return CPUTicks(busy: user + system + nice, total: user + system + idle + nice)
    }

    public struct CPUTicks: Sendable, Equatable {
        public let busy: UInt64
        public let total: UInt64
    }

    /// The share of all CPU time that was busy between two readings, 0–100, or nil if no time passed.
    public static func cpuPercent(from old: CPUTicks, to new: CPUTicks) -> Double? {
        guard new.total > old.total, new.busy >= old.busy else { return nil }
        return Double(new.busy - old.busy) / Double(new.total - old.total) * 100
    }

    /// One send right to the host port for the life of the process, rather than a new one per reading.
    private static let host = mach_host_self()

    private static func integer(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
    }
}

/// The process using the most CPU, across every user on the Mac.
public struct TopProcess: Sendable, Equatable {
    public let name: String
    public let cpuPercent: Double

    /// `/bin/ps` is setuid root, so it sees processes Sweep itself isn't allowed to inspect.
    public static func current() -> TopProcess? {
        ExternalCommand.output("/bin/ps", ["-Aceo", "pcpu,comm", "-r"]).flatMap(parse)
    }

    /// The first process after the header, skipping `ps` itself. Names may contain spaces.
    static func parse(_ ps: String) -> TopProcess? {
        for line in ps.split(separator: "\n").dropFirst() {
            let fields = line.drop { $0 == " " }
            guard let gap = fields.firstIndex(of: " "), let cpu = Double(fields[..<gap]) else { continue }
            let name = fields[gap...].trimmingCharacters(in: .whitespaces)
            if !name.isEmpty, name != "ps" { return TopProcess(name: name, cpuPercent: cpu) }
        }
        return nil
    }
}
