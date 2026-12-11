/// One named piece of macOS "System Data": where it lives, what it is in plain
/// words, and what Sweep will later be allowed to do about it.
public struct SystemDataPart: Sendable, Identifiable {
    public enum Later: Sendable {
        /// Cleaned by user-level cleanup rules (Phase 4).
        case cleanupRule
        /// Cleaned only through the privileged helper's named operations (Phase 8).
        case helper
        /// Shown and explained; Sweep never removes it.
        case showOnly
        /// Reviewed item by item, never cleaned in bulk (Phase 6, Reset app).
        case reviewOnly
    }

    public enum Location: Sendable, Equatable {
        /// A folder inside the home folder.
        case home(String)
        /// A folder on the Data volume, relative to its top (`/System/Volumes/Data`).
        case data(String)
        /// This account's own folder in `/private/var/folders`.
        case userTemp
    }

    public let id: String
    public let title: String
    public let explanation: String
    public let locations: [Location]
    public let later: Later

    public static let all: [SystemDataPart] = [
        SystemDataPart(id: "user-caches", title: "Your caches",
                       explanation: "Files apps keep so they work faster. Apps rebuild them when needed.",
                       locations: [.home("Library/Caches")], later: .cleanupRule),
        SystemDataPart(id: "user-logs", title: "Your logs and crash reports",
                       explanation: "Records apps write about what they did, and reports from when they crashed.",
                       locations: [.home("Library/Logs")], later: .cleanupRule),
        SystemDataPart(id: "app-data", title: "App data",
                       explanation: "Settings, libraries and downloads that apps keep for you. Removing them can lose your data, so Sweep only lets you review them.",
                       locations: [.home("Library/Application Support"), .home("Library/Containers"),
                                   .home("Library/Group Containers")], later: .reviewOnly),
        SystemDataPart(id: "developer-data", title: "Developer data",
                       explanation: "Xcode build files, simulators and device support files. Most of it can be rebuilt.",
                       locations: [.home("Library/Developer")], later: .cleanupRule),
        SystemDataPart(id: "temporary-files", title: "Temporary files",
                       explanation: "Your account's temporary and cache folder, which macOS keeps in /private/var/folders.",
                       locations: [.userTemp], later: .cleanupRule),
        SystemDataPart(id: "system-caches", title: "System caches",
                       explanation: "Caches shared by every account on this Mac, owned by the system.",
                       locations: [.data("Library/Caches")], later: .helper),
        SystemDataPart(id: "system-logs", title: "System logs",
                       explanation: "Logs written by macOS and its background services.",
                       locations: [.data("Library/Logs"), .data("private/var/log")], later: .helper),
        SystemDataPart(id: "swap", title: "Sleep image and swap",
                       explanation: "Memory macOS saved to disk: the sleep image for when the Mac sleeps. Swap files live on the separate VM volume, shown under macOS support. macOS manages both; removing them is unsafe.",
                       locations: [.data("private/var/vm")], later: .showOnly),
        SystemDataPart(id: "system-databases", title: "System databases",
                       explanation: "Records macOS keeps about the system, such as installed packages and privacy settings. Sweep can read only part of it.",
                       locations: [.data("private/var/db")], later: .showOnly),
    ]
}
