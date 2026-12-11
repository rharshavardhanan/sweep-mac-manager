import Foundation
import SweepCore
import UserNotifications

extension Notification.Name {
    /// Posted by the menu bar's Run Smart Care: the main window opens on Smart Care and starts a scan.
    static let sweepRunSmartCare = Notification.Name("SweepRunSmartCare")
}

/// What the menu-bar companion shows, sampled lightly: every 3 seconds while its window is open, every 60 seconds
/// otherwise (only to notice low disk space). Every reading comes from a counter the kernel already keeps; the Trash
/// is the one walk, and it runs at most once a minute.
@Observable @MainActor
final class MenuBarModel {
    private(set) var diskFree: Int64?
    private(set) var diskTotal: Int64?
    private(set) var memoryFree: Int?
    private(set) var pressure: SystemLoad.Pressure?
    /// The whole Mac's CPU use, 0–100.
    private(set) var cpu: Double?
    private(set) var trashBytes: Int64?
    /// Bytes per second.
    private(set) var download: Double?
    private(set) var upload: Double?
    private(set) var battery: BatteryHealth?

    private var isOpen = false
    private var loop: Task<Void, Never>?
    private var previous: (date: Date, ticks: SystemLoad.CPUTicks?, network: NetworkCounters.Totals?)?
    private var trashMeasured: Date?
    private static let lowDiskWarnedKey = "SweepLowDiskWarned"

    /// Starts the slow loop. Called once, when the menu-bar item is created.
    func start() {
        guard loop == nil else { return }
        restart()
    }

    /// The menu's window opened or closed: sample quickly while someone is looking, slowly otherwise.
    func setOpen(_ open: Bool) {
        guard open != isOpen else { return }
        isOpen = open
        restart()
    }

    private func restart() {
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.sample()
                let seconds = (self?.isOpen ?? false) ? 3 : 60
                try? await Task.sleep(for: .seconds(seconds))
            }
        }
    }

    func sample() async {
        let now = Date()
        let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey,
                                                                             .volumeTotalCapacityKey])
        diskFree = values?.volumeAvailableCapacityForImportantUsage
        diskTotal = values?.volumeTotalCapacity.map(Int64.init)
        memoryFree = SystemLoad.memoryFreePercent()
        pressure = SystemLoad.pressure()
        let ticks = SystemLoad.cpuTicks()
        let network = NetworkCounters.read()
        if let previous {
            if let old = previous.ticks, let ticks { cpu = SystemLoad.cpuPercent(from: old, to: ticks) }
            if let old = previous.network, let network {
                let rate = NetworkCounters.rate(from: old, to: network, seconds: now.timeIntervalSince(previous.date))
                (download, upload) = (rate.received, rate.sent)
            }
        }
        previous = (now, ticks, network)
        if trashMeasured.map({ now.timeIntervalSince($0) >= 60 }) ?? true {
            trashMeasured = now
            battery = BatteryHealth.current()
            let trash = URL(fileURLWithPath: NSHomeDirectory()).appending(path: ".Trash")
            trashBytes = (try? await FolderScanner(detail: .foldersOnly).scan(trash, progress: nil))?.allocatedBytes
        }
        warnIfLowOnSpace()
    }

    /// Once a day at most, and only with notifications on in Settings.
    private func warnIfLowOnSpace() {
        guard let diskFree, diskFree < SweepSettings.lowDiskBytes, SweepSettings.notifications else { return }
        let last = UserDefaults.standard.object(forKey: Self.lowDiskWarnedKey) as? Date
        guard last.map({ Date().timeIntervalSince($0) > 86_400 }) ?? true else { return }
        UserDefaults.standard.set(Date(), forKey: Self.lowDiskWarnedKey)
        Notifier.post(title: "Your Mac is low on space",
                      body: "\(diskFree.bytesText) free. Open Sweep to see what's taking the room.")
    }
}

/// Sends Sweep's local notifications (nothing leaves the Mac), only while Notifications is on in Settings.
enum Notifier {
    static func post(title: String, body: String) {
        guard SweepSettings.notifications else { return }
        Task {
            let center = UNUserNotificationCenter.current()
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }
}
