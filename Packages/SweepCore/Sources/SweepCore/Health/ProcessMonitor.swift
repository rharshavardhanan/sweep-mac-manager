import Darwin
import Foundation

/// What's running, measured through libproc, the same source Activity Monitor uses. Only the user's own processes
/// can be read without root; the rest are left out, not guessed. Only reads.
public enum ProcessMonitor {
    public struct Process: Sendable, Hashable, Identifiable {
        public let pid: Int32
        public let name: String
        public let path: String?
        /// Memory as Activity Monitor's "Memory" column counts it (the physical footprint).
        public let memory: UInt64
        /// CPU time used since the process started, in nanoseconds.
        public let cpuTime: UInt64
        public let diskRead: UInt64
        public let diskWritten: UInt64
        public var id: Int32 { pid }
    }

    /// Every process this user may read, right now.
    public static func sample() -> [Process] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(count) + 32)
        let filled = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard filled > 0 else { return [] }
        let ticks = timebase
        return pids.prefix(Int(filled)).compactMap { pid in
            guard pid > 0 else { return nil }
            var usage = rusage_info_v4()
            let read = withUnsafeMutablePointer(to: &usage) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
            }
            guard read == 0 else { return nil }   // another user's process: EPERM
            let cpu = (usage.ri_user_time + usage.ri_system_time) * UInt64(ticks.numer) / UInt64(ticks.denom)
            return Process(pid: pid, name: name(of: pid), path: path(of: pid), memory: usage.ri_phys_footprint,
                           cpuTime: cpu, diskRead: usage.ri_diskio_bytesread, diskWritten: usage.ri_diskio_byteswritten)
        }
    }

    /// CPU use between two samples, by pid, where 100 is one full core.
    public static func cpuPercent(from earlier: [Process], to later: [Process], seconds: Double) -> [Int32: Double] {
        guard seconds > 0 else { return [:] }
        let before = Dictionary(earlier.map { ($0.pid, $0.cpuTime) }, uniquingKeysWith: { a, _ in a })
        var result: [Int32: Double] = [:]
        for process in later {
            guard let start = before[process.pid], process.cpuTime >= start else { continue }
            result[process.pid] = Double(process.cpuTime - start) / (seconds * 1_000_000_000) * 100
        }
        return result
    }

    /// Time since the Mac started.
    public static func uptime(now: Date = .now) -> TimeInterval? {
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0, boot.tv_sec > 0 else { return nil }
        return now.timeIntervalSince1970 - (Double(boot.tv_sec) + Double(boot.tv_usec) / 1_000_000)
    }

    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info.denom == 0 ? mach_timebase_info_data_t(numer: 1, denom: 1) : info
    }()

    /// The executable's file name, which is complete; `proc_name` stops at 32 characters ("Google Chrome Helper (Aperitif").
    private static func name(of pid: Int32) -> String {
        if let path = path(of: pid) { return (path as NSString).lastPathComponent }
        var buffer = [CChar](repeating: 0, count: 256)
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return "Process \(pid)" }
        return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private static func path(of pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}
