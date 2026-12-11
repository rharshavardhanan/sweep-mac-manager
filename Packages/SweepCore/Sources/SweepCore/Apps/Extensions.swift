import Foundation

/// One thing that plugs into macOS or Safari: an app extension (`.appex`, listed by `pluginkit`) or an old-style
/// plug-in file in a Library folder.
public struct ExtensionInfo: Sendable, Identifiable, Equatable {
    public enum Point: String, Sendable, CaseIterable {
        case safari, quickLook, spotlight, prefPane, internetPlugin
    }

    /// The user's choice as `pluginkit` records it; the raw values are its own words for `-e`.
    public enum Election: String, Sendable, Codable {
        case use, ignore, `default`
    }

    public let bundleID: String
    public let name: String
    public let point: Point
    public let path: String
    public let version: String?
    /// Nil for plug-in files, which have no switch.
    public let election: Election?
    /// The app it lives in, when it lives in one.
    public let owner: String?

    /// The same extension can be in two copies of an app, so the path is what tells them apart.
    public var id: String { path }
    public var enabled: Bool? { election.map { $0 != .ignore } }
    /// Only Quick Look and Spotlight app extensions get a switch; Safari keeps its own in Safari's settings.
    public var canToggle: Bool { election != nil && (point == .quickLook || point == .spotlight) }

    public init(bundleID: String, name: String, point: Point, path: String, version: String?, election: Election?, owner: String?) {
        self.bundleID = bundleID
        self.name = name
        self.point = point
        self.path = path
        self.version = version
        self.election = election
        self.owner = owner
    }
}

public enum Extensions {
    /// The `pluginkit` extension points for each kind; preference panes and internet plug-ins are files only.
    static let protocols: [ExtensionInfo.Point: [String]] = [
        .safari: ["com.apple.Safari.extension", "com.apple.Safari.web-extension", "com.apple.Safari.content-blocker"],
        .quickLook: ["com.apple.quicklook.preview", "com.apple.quicklook.thumbnail"],
        .spotlight: ["com.apple.spotlight.import"],
    ]

    /// Every third-party extension and plug-in, read-only: `pluginkit -m` only lists.
    @concurrent public static func list(home: String = NSHomeDirectory()) async -> [ExtensionInfo] {
        var found: [ExtensionInfo] = []
        for point in ExtensionInfo.Point.allCases {
            for name in protocols[point] ?? [] {
                guard let output = ExternalCommand.output("/usr/bin/pluginkit", ["-m", "-v", "-A", "-D", "-p", name]) else { continue }
                found += parse(output, point: point)
            }
        }
        return found + filePlugins(libraries: ["/Library", home + "/Library"])
    }

    /// Lines of `pluginkit -m -v`: an election mark in the first column, then id(version), uuid, date and path
    /// separated by tabs. Apple's own extensions are left out.
    static func parse(_ output: String, point: ExtensionInfo.Point) -> [ExtensionInfo] {
        output.split(separator: "\n").compactMap { line in
            let fields = line.dropFirst().trimmingCharacters(in: .whitespaces).components(separatedBy: "\t")
            guard fields.count >= 4, let open = fields[0].lastIndex(of: "("), fields[0].hasSuffix(")") else { return nil }
            let bundleID = String(fields[0][..<open]), path = fields[3]
            guard !bundleID.lowercased().hasPrefix("com.apple."), !path.hasPrefix("/System/") else { return nil }
            let election: ExtensionInfo.Election = switch line.first {
                case "+": .use
                case "-": .ignore
                default: .default
            }
            return ExtensionInfo(bundleID: bundleID, name: ((path as NSString).lastPathComponent as NSString).deletingPathExtension,
                                 point: point, path: path, version: String(fields[0][fields[0].index(after: open)...].dropLast()),
                                 election: election, owner: owner(of: path))
        }
    }

    /// Old-style plug-ins: bundles in the Library folders macOS loads them from.
    static func filePlugins(libraries: [String]) -> [ExtensionInfo] {
        let places: [(folder: String, extensions: Set<String>, point: ExtensionInfo.Point)] = [
            ("QuickLook", ["qlgenerator"], .quickLook), ("Spotlight", ["mdimporter"], .spotlight),
            ("PreferencePanes", ["prefPane"], .prefPane), ("Internet Plug-Ins", ["plugin", "webplugin"], .internetPlugin),
        ]
        return libraries.flatMap { library in
            places.flatMap { place -> [ExtensionInfo] in
                let folder = library + "/" + place.folder
                return ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted().compactMap { entry in
                    guard place.extensions.contains((entry as NSString).pathExtension) else { return nil }
                    let path = folder + "/" + entry
                    let info = NSDictionary(contentsOfFile: path + "/Contents/Info.plist")
                    return ExtensionInfo(bundleID: info?["CFBundleIdentifier"] as? String ?? entry,
                                         name: (entry as NSString).deletingPathExtension, point: place.point, path: path,
                                         version: info?["CFBundleShortVersionString"] as? String, election: nil, owner: nil)
                }
            }
        }
    }

    /// The app bundle a path is inside, if any.
    static func owner(of path: String) -> String? {
        path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" }
    }
}
