import SwiftUI

/// One sidebar entry. Title, icon, accent and build phase live together, so a module is described in exactly one place.
enum SidebarItem: String, CaseIterable, Identifiable, Hashable {
    case overview, smartCare, cleanup, protection, performance, applications, myClutter, spaceLens
    case history, quarantine

    var id: Self { self }

    /// The upper sidebar section: the things Sweep does.
    static let modules: [SidebarItem] = [
        .overview, .smartCare, .cleanup, .protection, .performance, .applications, .myClutter, .spaceLens,
    ]
    /// The lower sidebar section, after the divider: the record of what Sweep did.
    static let records: [SidebarItem] = [.history, .quarantine]

    var title: String {
        switch self {
        case .overview: "Overview"
        case .smartCare: "Smart Care"
        case .cleanup: "Cleanup"
        case .protection: "Protection"
        case .performance: "Performance"
        case .applications: "Applications"
        case .myClutter: "My Clutter"
        case .spaceLens: "Space Lens"
        case .history: "History"
        case .quarantine: "Quarantine"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .smartCare: "sparkles"
        case .cleanup: "bubbles.and.sparkles"
        case .protection: "checkmark.shield"
        case .performance: "gauge.with.dots.needle.67percent"
        case .applications: "square.stack.3d.up"
        case .myClutter: "doc.on.doc"
        case .spaceLens: "square.split.2x2"
        case .history: "clock.arrow.circlepath"
        case .quarantine: "archivebox"
        }
    }

    /// One accent per module (spec 4.1). Overview and Smart Care use the system tint. The records use gray.
    var accent: Color {
        switch self {
        case .overview, .smartCare: .accentColor
        case .cleanup: .green
        case .protection: .blue
        case .performance: .orange
        case .applications: .purple
        case .myClutter: .teal
        case .spaceLens: .indigo
        case .history, .quarantine: .gray
        }
    }

    var summary: String {
        switch self {
        case .overview: "Your Mac's storage, junk, security and health at a glance."
        case .smartCare: "One scan that checks cleanup, protection, performance, apps and clutter."
        case .cleanup: "System, app and developer junk, removed only through reviewed rules."
        case .protection: "Malware check, background items and security settings."
        case .performance: "Login items, memory and CPU, and honest maintenance tasks."
        case .applications: "Uninstall apps completely, find leftovers and unused apps."
        case .myClutter: "Large and old files, duplicates, similar photos and Downloads."
        case .spaceLens: "A map of what's using your disk, including System Data."
        case .history: "Every action Sweep took, with Restore and Reveal in Finder."
        case .quarantine: "Suspicious items Sweep isolated, ready to restore or remove."
        }
    }

    var arrivesInPhase: Int {
        switch self {
        case .overview, .smartCare: 3
        case .cleanup, .history: 4
        case .protection, .quarantine: 7
        case .performance: 8
        case .applications: 6
        case .myClutter: 5
        case .spaceLens: 2
        }
    }
}
