import Foundation
import UniformTypeIdentifiers

/// The color group a Space Lens tile belongs to.
public enum FileCategory: String, Sendable, CaseIterable {
    case apps, developer, media, documents, caches, other

    private static let developerFolders: Set<String> = [
        "node_modules", ".npm", ".pnpm-store", ".yarn", ".gradle", ".m2", "deriveddata", "coresimulator",
        ".venv", "venv", ".cargo", ".rustup", "__pycache__", ".tox", "pods", ".cocoapods", ".bun",
    ]
    private static let cacheFolders: Set<String> = ["caches", ".cache"]

    /// A folder whose name alone says what it is, or nil for a plain folder.
    public static func forFolder(named name: String) -> FileCategory? {
        let lowered = name.lowercased()
        if cacheFolders.contains(lowered) { return .caches }
        if developerFolders.contains(lowered) { return .developer }
        return nil
    }

    /// An app, Photos library, Xcode project or document package.
    public static func forPackage(named name: String) -> FileCategory {
        switch (name as NSString).pathExtension.lowercased() {
        case "app": .apps
        case "photoslibrary", "photolibrary": .media
        case "xcodeproj", "xcworkspace", "playground": .developer
        default: forFile(named: name)
        }
    }

    /// A file, judged by the type macOS gives its extension.
    public static func forFile(named name: String) -> FileCategory {
        let pathExtension = (name as NSString).pathExtension
        guard !pathExtension.isEmpty, let type = UTType(filenameExtension: pathExtension) else { return .other }
        if type.conforms(to: .sourceCode) { return .developer }
        if type.conforms(to: .image) || type.conforms(to: .audiovisualContent) { return .media }
        if [.pdf, .text, .presentation, .spreadsheet, .compositeContent].contains(where: type.conforms) { return .documents }
        return .other
    }

    /// The category that holds the most bytes among `tiles`.
    static func dominant(in tiles: [ScanNode]) -> FileCategory {
        var bytes: [FileCategory: Int64] = [:]
        for tile in tiles { bytes[tile.category, default: 0] += tile.allocatedBytes }
        return allCases.max { (bytes[$0] ?? 0) < (bytes[$1] ?? 0) } ?? .other
    }
}
