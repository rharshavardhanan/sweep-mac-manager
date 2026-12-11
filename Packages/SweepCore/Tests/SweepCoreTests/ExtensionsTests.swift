import Foundation
import Testing
@testable import SweepCore

struct ExtensionsTests {
    /// `pluginkit -m -v` prints one line per extension: an election mark (+ use, - ignore, blank for none),
    /// then id(version), uuid, date and path, separated by tabs.
    static let listing = [
        "     net.blip.macos.preview-provider(1.2.8)\t79053155-7AA0\t2026-11-16 15:20:32 +0000\t/Applications/Blip.app/Contents/PlugIns/BlipPreviewProvider.appex",
        "-    com.example.fake.preview(1.0)\tAAAA\t2026-11-16 15:20:32 +0000\t/Applications/Fake.app/Contents/PlugIns/Fake Preview.appex",
        "+    com.example.other.preview(2.0)\tBBBB\t2026-11-16 15:20:32 +0000\t/Users/me/Applications/Other.app/Contents/PlugIns/OtherPreview.appex",
        "     com.apple.PDFKit.PDFImporter(1.0)\tCCCC\t2026-11-27 05:40:41 +0000\t/System/Library/Frameworks/PDFKit.framework/Versions/A/Plugins/PDFImporter.appex",
        " (4 plug-ins)",
    ].joined(separator: "\n")

    @Test func parsesPluginkitOutput() {
        let found = Extensions.parse(Self.listing, point: .quickLook)
        #expect(found.map(\.bundleID) == ["net.blip.macos.preview-provider", "com.example.fake.preview", "com.example.other.preview"],
                "Apple's own extensions are left out")
        let fake = found[1]
        #expect(fake.name == "Fake Preview")
        #expect(fake.version == "1.0")
        #expect(fake.owner == "/Applications/Fake.app")
        #expect(fake.path == "/Applications/Fake.app/Contents/PlugIns/Fake Preview.appex")
        #expect(fake.election == .ignore && fake.enabled == false)
        #expect(found[0].election == .default && found[0].enabled == true)
        #expect(found[2].election == .use && found[2].owner == "/Users/me/Applications/Other.app")
        #expect(Extensions.parse("  (no matches)", point: .safari).isEmpty)
    }

    @Test func onlyQuickLookAndSpotlightCanToggle() {
        let line = Self.listing.split(separator: "\n")[1]
        for point in ExtensionInfo.Point.allCases {
            let ext = Extensions.parse(String(line), point: point).first
            #expect(ext?.canToggle == [.quickLook, .spotlight].contains(point), "\(point)")
        }
    }

    /// Old-style plug-ins are files in Library folders; they're listed without a toggle and tick like any item.
    @Test func listsFilePlugins() throws {
        let fixture = try FixtureFactory.make()
        let files = FileManager.default
        for folder in ["Library/QuickLook/Old.qlgenerator", "Library/Spotlight/Old.mdimporter",
                       "Library/PreferencePanes/Fake.prefPane", "Library/Internet Plug-Ins/Fake.plugin",
                       "Library/Spotlight/ExtensionsCache"] {
            try files.createDirectory(atPath: fixture.path(folder), withIntermediateDirectories: true)
        }
        let found = Extensions.filePlugins(libraries: [fixture.path("Library"), fixture.path("missing")])
        #expect(Set(found.map(\.name)) == ["Old", "Fake"])
        #expect(found.count == 4)
        #expect(Set(found.map(\.point)) == [.quickLook, .spotlight, .prefPane, .internetPlugin])
        #expect(found.allSatisfy { $0.election == nil && !$0.canToggle })
    }
}
