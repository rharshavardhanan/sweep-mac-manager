import Foundation
import Testing

/// Reads Sweep's own source code (every .swift and .sh file in the repo) and
/// fails if a dangerous API shows up outside the one folder allowed to use it.
/// Comments count too: a mention is the first step to a call.
@Suite("Source-tree guards")
struct SourceGuardTests {
    /// The repo root: the nearest folder above this file that holds project.yml.
    static func repoRoot() throws -> URL {
        var folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while folder.path != "/" {
            if FileManager.default.fileExists(atPath: folder.appendingPathComponent("project.yml").path) { return folder }
            folder.deleteLastPathComponent()
        }
        throw CocoaError(.fileNoSuchFile)
    }

    /// Every .swift and .sh file, as (path relative to the repo, contents).
    /// Hidden folders (.git, .build) and generated ones are skipped.
    static func sourceFiles() throws -> [(path: String, text: String)] {
        let root = try repoRoot()
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
                                                          options: [.skipsHiddenFiles]) else { return [] }
        var files: [(String, String)] = []
        for case let url as URL in walker {
            if ["build", "Sweep.xcodeproj", "screenshots"].contains(url.lastPathComponent) {
                walker.skipDescendants()
                continue
            }
            guard ["swift", "sh"].contains(url.pathExtension) else { continue }
            let relative = String(url.standardizedFileURL.path.dropFirst(root.standardizedFileURL.path.count + 1))
            files.append((relative, try String(contentsOf: url, encoding: .utf8)))
        }
        return files
    }

    /// Paths of files outside `allowedFolder` whose text matches `pattern`.
    static func offenders(matching pattern: String, outside allowedFolder: String) throws -> [String] {
        let regex = try Regex(pattern)
        return try sourceFiles()
            .filter { !$0.path.hasPrefix(allowedFolder) && $0.text.contains(regex) }
            .map(\.path)
    }

    @Test func theScanSeesTheWholeTree() throws {
        let paths = try Self.sourceFiles().map(\.path)
        #expect(paths.contains("Packages/SweepCore/Sources/SweepCore/RemovalEngine/RemovalEngine.swift"))
        #expect(paths.contains("Sweep/SweepApp.swift"))
        #expect(paths.contains("scripts/shot.sh"))
    }

    @Test func deletionAPIsOnlyInRemovalEngine() throws {
        // Assembled from pieces so this file never matches itself.
        let names = ["remove" + "Item", "trash" + "Item", "un" + "link", "rm" + "dir"].joined(separator: "|")
        let pattern = #"\b("# + names + #")\b|\brm\s+-|FileManager\.default\.remo"# + "ve"
        let found = try Self.offenders(matching: pattern, outside: "Packages/SweepCore/Sources/SweepCore/RemovalEngine/")
        #expect(found.isEmpty, "Deletion APIs outside RemovalEngine/: \(found)")
    }

    @Test func networkOnlyInNetworkGate() throws {
        let found = try Self.offenders(matching: "URL" + "Session", outside: "Packages/SweepCore/Sources/SweepCore/NetworkGate/")
        #expect(found.isEmpty, "Network calls outside NetworkGate/: \(found)")
    }

    /// Sparkle makes its own requests (update checks the user turned on), so it is the one other network door, kept in one folder.
    @Test func sparkleOnlyInUpdates() throws {
        let found = try Self.offenders(matching: "import " + "Sparkle", outside: "Sweep/Updates/")
        #expect(found.isEmpty, "Sparkle used outside Sweep/Updates/: \(found)")
    }

    /// `pluginkit -e` changes which plug-ins macOS uses; only PluginSwitch may build it (journaled, a dry run while Dry run is on).
    @Test func pluginkitEnableOnlyInPluginSwitch() throws {
        let found = try Self.offenders(matching: "\"-" + "e\"", outside: "Packages/SweepCore/Sources/SweepCore/Apps/PluginSwitch.swift")
        #expect(found.isEmpty, "pluginkit's enable flag outside PluginSwitch: \(found)")
    }

    /// Unloading a launch agent and stripping permissions are part of quarantine, which only RemovalEngine does.
    @Test func quarantineActionsOnlyInRemovalEngine() throws {
        let engine = "Packages/SweepCore/Sources/SweepCore/RemovalEngine/"
        let unloads = try Self.offenders(matching: "\"boot" + "out\"", outside: engine)
        #expect(unloads.isEmpty, "launchctl bootout outside RemovalEngine/: \(unloads)")
        // Tests may lock their own fixture folders to prove refusals; shipping code may not touch permissions.
        let permissions = try Self.offenders(matching: "\\bch" + "mod\\(", outside: engine).filter { !$0.contains("/Tests/") }
        #expect(permissions.isEmpty, "chmod outside RemovalEngine/: \(permissions)")
    }
}
