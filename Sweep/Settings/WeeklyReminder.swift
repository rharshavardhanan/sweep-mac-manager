import Foundation

/// The weekly Smart Care reminder: `NSBackgroundActivityScheduler` wakes Sweep about once a week while it (or its
/// menu-bar item) is running, and posts a local notification. Off by default.
@MainActor
enum WeeklyReminder {
    private static var scheduler: NSBackgroundActivityScheduler?

    /// Starts or stops the schedule to match Settings.
    static func update() {
        let wanted = UserDefaults.standard.bool(forKey: SweepSettings.weeklyKey)
        if !wanted {
            scheduler?.invalidate()
            scheduler = nil
            return
        }
        guard scheduler == nil else { return }
        let scheduler = NSBackgroundActivityScheduler(identifier: "io.github.rharshavardhanan.Sweep.weeklyReminder")
        scheduler.repeats = true
        scheduler.interval = 7 * 24 * 3600
        scheduler.tolerance = 24 * 3600
        scheduler.qualityOfService = .utility
        scheduler.schedule { completion in
            Notifier.post(title: "Time for Smart Care", body: "A weekly check of your Mac's space, protection and speed.")
            completion(.finished)
        }
        self.scheduler = scheduler
    }
}
