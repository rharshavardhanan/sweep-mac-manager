import Darwin

/// Bytes in and out across the Mac's network interfaces, from the kernel's own counters (`getifaddrs`), for the
/// menu bar's up/down speeds. Reads counters only: no packet is sent and nothing touches the network.
public enum NetworkCounters {
    /// The kernel keeps 32-bit byte counters that wrap at 4 GB, so totals are kept modulo 2³² too and only the
    /// difference between two readings means anything.
    public struct Totals: Sendable, Equatable {
        public let received: UInt32
        public let sent: UInt32
        public init(received: UInt32, sent: UInt32) { self.received = received; self.sent = sent }
    }

    /// Totals since boot across every interface except loopback, or nil if the kernel wouldn't say.
    public static func read() -> Totals? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var received: UInt32 = 0, sent: UInt32 = 0
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let item = entry.pointee
            guard let address = item.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK),
                  counts(interface: String(cString: item.ifa_name)),
                  let data = item.ifa_data?.assumingMemoryBound(to: if_data.self).pointee else { continue }
            received &+= data.ifi_ibytes
            sent &+= data.ifi_obytes
        }
        return Totals(received: received, sent: sent)
    }

    /// Bytes per second between two readings, correct across a wrap as long as under 4 GB passed in between.
    public static func rate(from old: Totals, to new: Totals, seconds: Double) -> (received: Double, sent: Double) {
        guard seconds > 0 else { return (0, 0) }
        return (Double(new.received &- old.received) / seconds, Double(new.sent &- old.sent) / seconds)
    }

    /// Loopback traffic never leaves the Mac, so it isn't counted.
    static func counts(interface name: String) -> Bool { !name.hasPrefix("lo") }
}
