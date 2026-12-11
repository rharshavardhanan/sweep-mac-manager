import Foundation
import Testing
@testable import SweepCore

struct BrewOutdatedTests {
    @Test func parsesOutdatedJSON() {
        let json = """
        {"formulae": [{"name": "git", "installed_versions": ["2.40"], "current_version": "2.41"}],
         "casks": [
          {"name": "docker-desktop", "installed_versions": ["4.85.0,235549"], "current_version": "4.102.0,247973",
           "pinned": false, "pinned_version": null},
          {"name": "stats", "installed_versions": ["3.0.9", "3.0.10"], "current_version": "3.1.3",
           "pinned": false, "pinned_version": null}
         ]}
        """
        let outdated = BrewOutdated.casks(json: Data(json.utf8))
        #expect(outdated == [
            .init(token: "docker-desktop", installed: "4.85.0", current: "4.102.0"),
            .init(token: "stats", installed: "3.0.10", current: "3.1.3"),
        ])
    }

    @Test func emptyJSONMeansNone() {
        #expect(BrewOutdated.casks(json: Data(#"{"formulae": [], "casks": []}"#.utf8)) == [])
        #expect(BrewOutdated.casks(json: Data("Error: not json".utf8)) == nil)
    }

    /// Each cask's folder holds a link named after the app it installed; that name maps the app to its cask.
    @Test func readsCaskroom() throws {
        let fixture = try FixtureFactory.make()
        let room = fixture.root.path + "/Caskroom"
        let files = FileManager.default
        for (cask, version, app) in [("stats", "3.0.10", "Stats.app"), ("docker-desktop", "4.85.0,235549", "Docker.app"),
                                     ("temurin@21", "21.0.13,9", nil)] {
            try files.createDirectory(atPath: "\(room)/\(cask)/\(version)", withIntermediateDirectories: true)
            if let app { try files.createSymbolicLink(atPath: "\(room)/\(cask)/\(version)/\(app)", withDestinationPath: "/Applications/\(app)") }
        }
        try files.createDirectory(atPath: "\(room)/stats/.metadata", withIntermediateDirectories: true)
        #expect(BrewOutdated.installedApps(caskroom: room) == ["Stats.app": "stats", "Docker.app": "docker-desktop"])
        #expect(BrewOutdated.installedApps(caskroom: room + "/missing") == [:])
    }
}
