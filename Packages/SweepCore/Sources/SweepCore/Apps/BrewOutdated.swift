import Foundation

/// What Homebrew says is outdated among its casks, asked without the network: Homebrew compares the installed
/// versions with the cask list it downloaded at its last `brew update`, and is told not to update or report.
public enum BrewOutdated {
    public struct Outdated: Sendable, Equatable {
        public let token: String
        /// Versions as people read them: Homebrew's ",build" suffix is dropped.
        public let installed: String
        public let current: String

        public init(token: String, installed: String, current: String) {
            self.token = token
            self.installed = installed
            self.current = current
        }

        /// What to paste into Terminal; Sweep never runs it.
        public var upgradeCommand: String { "brew upgrade --cask \(token)" }
    }

    /// Homebrew's switches that keep `brew outdated` off the network and quiet.
    static let offline = ["HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_ANALYTICS": "1", "HOMEBREW_NO_ENV_HINTS": "1"]

    public static func executable() -> String? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Nil when Homebrew isn't installed or didn't answer.
    @concurrent public static func run() async -> [Outdated]? {
        guard let brew = executable(),
              let data = try? ExternalCommand.run(brew, ["outdated", "--cask", "--greedy", "--json=v2"], environment: offline)
        else { return nil }
        return casks(json: data)
    }

    static func casks(json: Data) -> [Outdated]? {
        struct Report: Decodable {
            struct Cask: Decodable {
                let name: String
                let installed_versions: [String]
                let current_version: String
            }
            let casks: [Cask]
        }
        guard let report = try? JSONDecoder().decode(Report.self, from: json) else { return nil }
        return report.casks.map {
            Outdated(token: $0.name, installed: shown($0.installed_versions.last ?? "?"), current: shown($0.current_version))
        }
    }

    /// App bundle names installed by a cask, with the cask's name, read from the links in Homebrew's Caskroom
    /// (`Caskroom/<cask>/<version>/<Name>.app`). Nothing is run and no link is followed.
    public static func installedApps(caskroom: String = "/opt/homebrew/Caskroom") -> [String: String] {
        var apps: [String: String] = [:]
        for cask in visible(caskroom) {
            for version in visible(caskroom + "/" + cask) {
                for entry in visible(caskroom + "/" + cask + "/" + version) where entry.hasSuffix(".app") {
                    apps[entry] = cask
                }
            }
        }
        return apps
    }

    private static func visible(_ folder: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { !$0.hasPrefix(".") }
    }

    private static func shown(_ version: String) -> String {
        String(version.split(separator: ",", maxSplits: 1).first ?? Substring(version))
    }
}
