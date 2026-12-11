import Foundation

/// Every choice in Settings, each under one `UserDefaults` key with its default, so the pages, the menu bar and the
/// Settings window read the same value without passing it around. A launch argument (`-SweepDryRun YES`) overrides
/// any of them for one launch.
enum SweepSettings {
    static let dryRunKey = "SweepDryRun"
    static let permanentKey = "SweepPermanent"
    static let excludedKey = "SweepExcluded"
    static let menuBarKey = "SweepMenuBar"
    static let lowDiskKey = "SweepLowDiskGB"
    static let notificationsKey = "SweepNotifications"
    static let weeklyKey = "SweepWeeklyReminder"
    /// Set once the first-run welcome is finished or skipped; it never shows again after that.
    static let welcomeDoneKey = "SweepWelcomeDone"
    /// The welcome's current step, kept because granting Full Disk Access quits and reopens Sweep.
    static let welcomeStepKey = "SweepWelcomeStep"

    /// Called once at launch, before anything reads a setting. Dry run starts on (README, Safety model), except in a
    /// Debug fixture, which exists to be cleaned for real.
    static func registerDefaults() {
        #if DEBUG
        let fixture = UserDefaults.standard.object(forKey: "SweepFixtureHome") != nil
        #else
        let fixture = false
        #endif
        UserDefaults.standard.register(defaults: [
            dryRunKey: !fixture, permanentKey: false, excludedKey: [String](), menuBarKey: true,
            lowDiskKey: 10, notificationsKey: true, weeklyKey: false,
        ])
    }

    static var dryRun: Bool { UserDefaults.standard.bool(forKey: dryRunKey) }
    static var permanent: Bool { UserDefaults.standard.bool(forKey: permanentKey) }
    static var excluded: [String] { UserDefaults.standard.stringArray(forKey: excludedKey) ?? [] }
    static var notifications: Bool { UserDefaults.standard.bool(forKey: notificationsKey) }
    static var lowDiskBytes: Int64 { Int64(UserDefaults.standard.integer(forKey: lowDiskKey)) * 1_000_000_000 }

    /// True only when changes may reach this Mac's own files: a Release build with Dry run turned off.
    static var realRuns: Bool {
        #if DEBUG
        false
        #else
        !dryRun
        #endif
    }

    /// Ends every sentence that reports a dry run on the real Mac.
    static var previewNote: String {
        #if DEBUG
        "This Debug build only previews your Mac."
        #else
        "Dry run is on in Settings, so Sweep only previews your Mac."
        #endif
    }
}
