import SwiftUI
import SweepCore

/// Words and colors Space Lens uses for the engine's types, kept in one place so the bar,
/// the list, both charts and the legend always agree.

extension FileCategory {
    var title: String {
        switch self {
        case .apps: "Apps"
        case .developer: "Developer"
        case .media: "Media"
        case .documents: "Documents"
        case .caches: "Caches"
        case .other: "Other"
        }
    }

    var color: Color {
        switch self {
        case .apps: .purple
        case .developer: .blue
        case .media: .pink
        case .documents: .teal
        case .caches: .orange
        case .other: .gray
        }
    }
}

extension DiskReport.SegmentKind {
    /// The bar's order, left to right, and the list's order: your things, then what macOS keeps, then free space.
    static let displayOrder: [Self] = [.home, .applicationsAndOther, .systemData, .unexplained, .macOS, .macOSSupport, .free]

    var title: String {
        switch self {
        case .home: "Home"
        case .applicationsAndOther: "Applications and other folders"
        case .systemData: "System Data"
        case .unexplained: "Unexplained"
        case .macOS: "macOS"
        case .macOSSupport: "macOS support volumes"
        case .free: "Free"
        }
    }

    var color: Color {
        switch self {
        case .home: .blue
        case .applicationsAndOther: .purple
        case .systemData: .orange
        // Unexplained space is System Data that Sweep couldn't name, so it shares that hue, paler.
        case .unexplained: .orange.opacity(0.4)
        case .macOS: Color(nsColor: .systemGray)
        case .macOSSupport: Color(nsColor: .systemGray).opacity(0.55)
        case .free: Color(nsColor: .quaternaryLabelColor)
        }
    }

    /// Whether clicking it opens a map.
    var opensMap: Bool { self == .home || self == .applicationsAndOther }
}

extension SystemDataPart.Later {
    /// What Sweep will do about the part, in the user's terms.
    var label: String {
        switch self {
        case .cleanupRule: "Cleanup will offer to clear it"
        case .helper: "Can be cleared later, with your administrator password"
        case .showOnly: "Shown only. Sweep never removes it"
        case .reviewOnly: "Review only, never cleared in bulk"
        }
    }

    var symbol: String {
        switch self {
        case .cleanupRule: "sparkles"
        case .helper: "lock.shield"
        case .showOnly: "eye"
        case .reviewOnly: "list.bullet.clipboard"
        }
    }
}

extension SystemDataPart.Location {
    var display: String {
        switch self {
        case .home(let path): "~/" + path
        case .data(let path): "/" + path
        case .userTemp: "/private/var/folders/…  (your account's)"
        }
    }
}

extension ScanNode {
    /// A folder Space Lens can open: something real with tiles inside.
    var canOpen: Bool { kind == .folder && !children.isEmpty }

    var displayName: String {
        if case .smallerFiles(let count) = kind { "\(count.formatted()) smaller files" } else { name }
    }

    var tint: Color {
        switch kind {
        case .smallerFiles, .symlink, .unreadable, .otherVolume, .cloudFolder: .gray
        case .folder, .file, .package: category.color
        }
    }

    /// The tooltip's last line.
    var detail: String {
        switch kind {
        case .folder: itemCount == 1 ? "1 item" : "\(itemCount.formatted()) items"
        case .file: category == .other ? "File" : "\(category.title) file"
        case .package: "\(category.title) package, shown whole"
        case .symlink: "Link. Sweep never follows links"
        case .smallerFiles: "Files too small to draw one by one"
        case .cloudFolder: "In iCloud, not on this Mac"
        case .unreadable: "Sweep isn't allowed to read this folder"
        case .otherVolume: "On another disk, not scanned"
        }
    }
}

extension Int64 {
    /// Decimal units, the way Finder shows sizes.
    var bytesText: String { formatted(.byteCount(style: .file)) }
}

enum Motion {
    /// Opening or leaving a folder: a short, strong ease-out, so the new level is there almost at once.
    static let drill = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.2)
}
