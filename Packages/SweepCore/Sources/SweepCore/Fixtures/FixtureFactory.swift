#if DEBUG
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A throwaway fake home folder under `/tmp/SweepFixture-<uuid>/home`.
/// Every destructive test runs against one of these, never against real files.
public struct Fixture: Sendable {
    /// `/private/tmp/SweepFixture-<uuid>`: the only place a Debug RemovalEngine may act.
    public let root: CanonicalPath
    public var home: String { root.path + "/home" }
    public var journalDirectory: URL { URL(fileURLWithPath: root.path + "/journal", isDirectory: true) }
    /// The fixture's stand-in for the per-user temp folder (`$TMPDIR`).
    public var temporary: String { root.path + "/tmp" }

    /// An absolute path inside the fake home.
    public func path(_ relative: String) -> String { home + "/" + relative }

    /// A guard that treats the fake home as home and the fake Sweep.app as Sweep.
    public func pathGuard(runningApps: [String] = []) throws -> PathGuard {
        try PathGuard(home: home, sweepBundle: path("Applications/Sweep.app"), runningAppBundles: { runningApps })
    }
}

/// Builds fixtures. Each call makes a new one; nothing here ever deletes, and
/// macOS clears `/tmp` on its own.
public enum FixtureFactory {
    /// Opens a fixture an earlier launch made, so its journal (and Restore) carries over.
    /// Only a `/private/tmp/SweepFixture-<uuid>` folder that still has its fake home.
    public static func open(root: String) throws -> Fixture {
        let path = try CanonicalPath.resolvingAll(root)
        let name = path.path.dropFirst("/private/tmp/".count)
        guard path.path.hasPrefix("/private/tmp/SweepFixture-"), !name.contains("/"),
              FileManager.default.fileExists(atPath: path.path + "/home") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return Fixture(root: path)
    }

    /// A new fixture. With `onDiskImage`, its folder is a private APFS volume (a small sparse disk image
    /// beside it, attached hidden from the Finder), so anything moved to the Trash goes to that volume's own
    /// Trash and never the real one. Detach it with `hdiutil detach <root>` when done; nothing is deleted.
    public static func make(onDiskImage: Bool = false) throws -> Fixture {
        let files = FileManager.default
        let id = UUID().uuidString
        let created = "/tmp/SweepFixture-\(id)"
        if onDiskImage {
            let image = "/tmp/SweepFixtureImage-\(id).sparseimage"
            _ = try ExternalCommand.run("/usr/bin/hdiutil", ["create", "-size", "200m", "-type", "SPARSE", "-fs", "APFS",
                                                             "-volname", "SweepFixture", image])
            try files.createDirectory(atPath: created, withIntermediateDirectories: false)
            _ = try ExternalCommand.run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-mountpoint", created, image])
        }
        try files.createDirectory(atPath: created + "/home", withIntermediateDirectories: true)
        let fixture = Fixture(root: try CanonicalPath.resolvingAll(created))

        func file(_ relative: String, _ text: String = "fixture data\n") throws {
            let url = URL(fileURLWithPath: fixture.path(relative))
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        func plist(_ relative: String, _ contents: [String: Any]) throws {
            try file(relative)
            let data = try PropertyListSerialization.data(fromPropertyList: contents, format: .xml, options: 0)
            try data.write(to: URL(fileURLWithPath: fixture.path(relative)))
        }
        func link(_ relative: String, to target: String) throws {
            try files.createDirectory(atPath: (fixture.path(relative) as NSString).deletingLastPathComponent,
                                      withIntermediateDirectories: true)
            try files.createSymbolicLink(atPath: fixture.path(relative), withDestinationPath: target)
        }
        func hardLink(_ relative: String, to existing: String) throws {
            try files.linkItem(atPath: fixture.path(existing), toPath: fixture.path(relative))
        }
        /// An app bundle whose binary is a copy of /usr/bin/true, ad-hoc signed with these app groups.
        func signedApp(_ relative: String, executable: String, info: [String: Any], groups: [String]) throws {
            try plist(relative + "/Contents/Info.plist", info.merging(["CFBundleExecutable": executable,
                                                                        "CFBundlePackageType": "APPL"]) { a, _ in a })
            try files.createDirectory(atPath: fixture.path(relative + "/Contents/MacOS"), withIntermediateDirectories: true)
            try Data(contentsOf: URL(fileURLWithPath: "/usr/bin/true"))
                .write(to: URL(fileURLWithPath: fixture.path(relative + "/Contents/MacOS/" + executable)))
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fixture.path(relative + "/Contents/MacOS/" + executable))
            let entitlements = NSTemporaryDirectory() + "SweepFixture-\(UUID().uuidString).entitlements"
            try PropertyListSerialization.data(fromPropertyList: ["com.apple.security.application-groups": groups],
                                               format: .xml, options: 0)
                .write(to: URL(fileURLWithPath: entitlements))
            _ = try ExternalCommand.run("/usr/bin/codesign", ["--force", "--sign", "-", "--entitlements", entitlements,
                                                              fixture.path(relative)])
        }

        // Ordinary junk that cleanup rules would match.
        try file("Library/Caches/com.example.cache/cache.db", String(repeating: "cache ", count: 700))
        try file("Library/Caches/com.example.cache/nested/blob.bin")
        try file("Library/Logs/old.log")
        try file("Library/Application Support/SomeApp/settings.json")
        try file("stray-download.zip")
        try file("Documents/report.txt", "same text\n")
        try file("Documents/report copy.txt", "same text\n")

        // A 2 GiB file that takes almost no disk space (sparse).
        try file("Downloads/big.iso", "")
        let big = try FileHandle(forWritingTo: URL(fileURLWithPath: fixture.path("Downloads/big.iso")))
        try big.truncate(atOffset: 2 << 30)
        try big.close()

        // Protected places, with fake contents.
        try file(".ssh/config", "Host fake\n")
        try file(".ssh/id_ed25519", "NOT A REAL KEY: Sweep test fixture\n")
        try file("Library/Keychains/login.keychain-db")
        try file("Projects/site/.git/HEAD", "ref: refs/heads/main\n")
        try file("Pictures/Photos Library.photoslibrary/database/Photos.sqlite")
        try file("Library/Mobile Documents/com~apple~CloudDocs/doc.txt")

        // Apps: third-party, Apple, unidentifiable, "running" (é in its name), and Sweep itself.
        // Fake.app and Other.app are real, ad-hoc signed bundles (Phase 6), so the uninstaller reads true signatures.
        try signedApp("Applications/Fake.app", executable: "Fake", info: [
            "CFBundleIdentifier": "com.example.fake", "CFBundleName": "Fake", "CFBundleShortVersionString": "1.2",
            "CFBundleVersion": "12", "SUFeedURL": "https://example.com/fake/appcast.xml",
        ], groups: ["FAKETEAM01.fake", "FAKETEAM01.shared"])
        try signedApp("Applications/Other.app", executable: "Other", info: [
            "CFBundleIdentifier": "com.example.other", "CFBundleName": "Other", "CFBundleShortVersionString": "3.0",
        ], groups: ["FAKETEAM01.shared"])
        try plist("Applications/Apple Fake.app/Contents/Info.plist", ["CFBundleIdentifier": "com.apple.fixture"])
        try file("Applications/Broken.app/Contents/MacOS/Broken")
        try plist("Applications/Caf\u{E9}.app/Contents/Info.plist", ["CFBundleIdentifier": "com.example.cafe"])
        try plist("Applications/Sweep.app/Contents/Info.plist", ["CFBundleIdentifier": "io.github.rharshavardhanan.Sweep"])

        // A fake malicious LaunchAgent. Inert: its "payload" is plain text with no execute bit.
        try file("Library/Application Support/.updater/updater", "#!/bin/sh\n# inert Sweep test fixture\n")
        try plist("Library/LaunchAgents/com.evil.updater.plist", [
            "Label": "com.evil.updater",
            "ProgramArguments": [fixture.path("Library/Application Support/.updater/updater")],
            "RunAtLoad": true,
            "KeepAlive": true,
        ])

        // Symlink traps. The link to the real ~/.ssh is only ever shown to PathGuard.
        try link("Library/Caches/traps/link-to-system", to: "/System")
        try link("Library/Caches/traps/link-to-real-ssh", to: NSHomeDirectory() + "/.ssh")
        try link("Library/Caches/traps/link-to-fake-ssh", to: fixture.path(".ssh"))
        try link("Library/Caches/traps/link-to-cache-folder", to: fixture.path("Library/Caches/com.example.cache"))

        // Unicode twin: created with "é" as one character; tests reach it as "e" + accent.
        try file("Library/Caches/unicode/caf\u{E9}.txt")

        // Hard links: a pair that is selected together, and one whose twin lives outside the selection.
        try file("Library/Caches/links/pair-a")
        try hardLink("Library/Caches/links/pair-b", to: "Library/Caches/links/pair-a")
        try file("Library/Caches/links/shared")
        try hardLink("Documents/shared-copy", to: "Library/Caches/links/shared")

        // One sample for every cleanup rule (Phase 4). Ages are set where a rule filters by age.
        func aged(_ path: String, days: Int) throws {
            try files.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -Double(days) * 86_400)],
                                    ofItemAtPath: path)
        }
        try file("Library/Caches/com.apple.fixture/cache.db")                            // Apple: review
        try file("Library/Caches/Google/Chrome/Default/cache.bin")                       // known owner: Chrome
        try file("Library/Caches/id_backup", "NOT A REAL KEY: Sweep test fixture\n")      // credential name: never an item
        try file("Library/Caches/ms-playwright/chromium-1/chrome")
        try file("Library/Caches/org.swift.swiftpm/repositories/package")
        try file("Library/Caches/Homebrew/downloads/tool.tar.gz")                       // tool rule
        try file("Library/Logs/com.example.writer/today.log")
        try file("Library/Logs/DiagnosticReports/Old.ips")
        try aged(fixture.path("Library/Logs/DiagnosticReports/Old.ips"), days: 60)
        try file("Library/Logs/DiagnosticReports/New.ips")
        try file("Library/Developer/Xcode/DerivedData/App-abc/Build/Products/App")
        try file("Library/Developer/Xcode/Archives/2026-12-01/App.xcarchive/Info.plist")
        try file("Library/Developer/Xcode/iOS DeviceSupport/iPhone15,2 18.0/Symbols/dyld")
        try file(".gradle/caches/modules-2/library.jar")
        try file(".gradle/wrapper/dists/gradle-8.10-bin/gradle.zip")
        try file(".android/avd/Pixel_8.avd/userdata.img")
        try file("Library/Containers/com.apple.mail/Data/Library/Mail Downloads/ABC/attachment.pdf")
        try file(".cache/torch/hub/checkpoints/resnet.pth")
        try file(".cache/huggingface/hub/models--org--name/blobs/abc")
        try file(".cache/uv/wheels/package.whl")                                         // tool rule
        try file(".keras/models/model.keras")
        try file(".keras/keras.json", "{}\n")                                            // settings: never an item
        try files.createDirectory(atPath: fixture.temporary, withIntermediateDirectories: true)
        try Data("old\n".utf8).write(to: URL(fileURLWithPath: fixture.temporary + "/old-item.tmp"))
        try aged(fixture.temporary + "/old-item.tmp", days: 30)
        try Data("new\n".utf8).write(to: URL(fileURLWithPath: fixture.temporary + "/new-item.tmp"))

        // Phase 5, duplicates: a 64 KB file, a byte copy, an APFS clone (shares its blocks) and a hard link.
        var random = SystemRandomNumberGenerator()
        try file("Desktop/dups/a.bin", "")
        let bytes = Data((0..<65_536).map { _ in UInt8.random(in: 0...255, using: &random) })
        try bytes.write(to: URL(fileURLWithPath: fixture.path("Desktop/dups/a.bin")))
        // Written out again, not copied: FileManager.copyItem makes an APFS clone, which is the next file's job.
        try bytes.write(to: URL(fileURLWithPath: fixture.path("Desktop/dups/b.bin")))
        guard clonefile(fixture.path("Desktop/dups/a.bin"), fixture.path("Desktop/dups/c.bin"), UInt32(CLONE_NOFOLLOW)) == 0
        else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        try hardLink("Desktop/dups/d.bin", to: "Desktop/dups/a.bin")

        // Similar photos: one scene saved twice (JPEG, PNG), a brighter copy, and an unrelated scene.
        try files.createDirectory(atPath: fixture.path("Pictures/similar"), withIntermediateDirectories: true)
        try writeImage(scene(brighter: false), to: fixture.path("Pictures/similar/original.jpg"), as: .jpeg)
        try writeImage(scene(brighter: false), to: fixture.path("Pictures/similar/reencoded.png"), as: .png)
        try writeImage(scene(brighter: true), to: fixture.path("Pictures/similar/brighter.jpg"), as: .jpeg)
        try writeImage(unrelatedScene(), to: fixture.path("Pictures/similar/unrelated.jpg"), as: .jpeg)

        // Large & old: 2 MB really allocated (tests lower the size floor), unused for 200 days.
        try file("Movies/old-big.mov", "")
        try Data((0..<2_097_152).map { _ in UInt8.random(in: 0...255, using: &random) })
            .write(to: URL(fileURLWithPath: fixture.path("Movies/old-big.mov")))
        try aged(fixture.path("Movies/old-big.mov"), days: 200)

        // Downloads: an installer for an app that "is installed", and an old note.
        try file("Downloads/Docker-4.38.dmg", "not a real disk image: Sweep test fixture\n")
        try file("Downloads/notes.txt")
        try aged(fixture.path("Downloads/notes.txt"), days: 730)

        // Projects (the scanner looks in ~/Projects; any case matches).
        // old-app: untouched for 120 days, with node_modules, __pycache__ and a .venv.
        for path in ["Projects/old-app/package.json", "Projects/old-app/src/main.js",
                     "Projects/old-app/node_modules/left-pad/index.js",
                     "Projects/old-app/node_modules/left-pad/tools/__pycache__/gen.cpython-312.pyc",
                     "Projects/old-app/src/__pycache__/main.cpython-312.pyc",
                     "Projects/old-app/.venv/pyvenv.cfg",
                     "Projects/old-app/.venv/lib/python3.12/site-packages/pkg/__pycache__/x.pyc"] {
            try file(path)
            try aged(fixture.path(path), days: 120)
        }
        // new-app: just changed. venv: a standalone virtualenv, like a shared workbench. Neither is ever listed.
        try file("Projects/new-app/package.json")
        try file("Projects/new-app/node_modules/kleur/index.js")
        try file("Projects/venv/pyvenv.cfg")
        try file("Projects/venv/lib/python3.12/site-packages/pkg/__pycache__/x.pyc")
        for path in ["Projects/venv/pyvenv.cfg", "Projects/venv/lib/python3.12/site-packages/pkg/__pycache__/x.pyc"] {
            try aged(fixture.path(path), days: 400)
        }

        // Phase 6: everything Fake.app leaves behind (fakeAppLeftovers), and the traps an uninstall must not touch.
        for path in fakeAppLeftovers where path.hasPrefix("Library/") && !path.hasSuffix(".plist") && !path.hasSuffix("cookies") {
            try file(path + "/data")
        }
        try file("Library/HTTPStorages/com.example.fake.binarycookies")
        try file("Library/Cookies/com.example.fake.binarycookies")
        try plist("Library/Preferences/com.example.fake.plist", ["LastWindow": "main"])
        try plist("Library/Preferences/ByHost/com.example.fake.00000000-FIXTURE.plist", ["Seen": true])
        try plist("Library/LaunchAgents/com.example.fake.agent.plist", ["Label": "com.example.fake.agent",
                                                                      "Program": fixture.path("Applications/Fake.app/Contents/MacOS/Fake")])
        try plist("Library/LaunchAgents/org.thirdparty.fakehelper.plist", [   // other label, but runs Fake.app's binary
            "Label": "org.thirdparty.fakehelper",
            "ProgramArguments": [fixture.path("Applications/Fake.app/Contents/MacOS/Fake"), "--helper"]])
        for path in fakeAppTraps where path.hasPrefix("Library/") && !path.hasSuffix(".plist") {
            try file(path + "/data")
        }
        try plist("Library/Preferences/com.example.fakeplus.plist", ["Other": true])
        try plist("Library/LaunchAgents/com.example.fakeplus.agent.plist", ["Label": "com.example.fakeplus.agent"])
        try plist("System Library/LaunchDaemons/com.example.fake.daemon.plist", ["Label": "com.example.fake.daemon"])
        try file("Library/Caches/com.example.gone/data")              // an app that's no longer installed
        try file("Library/Application Support/com.example.gone/data")
        try plist("Library/Preferences/com.example.gone.plist", ["Gone": true])

        return fixture
    }

    /// Relative paths of the items an uninstall of the fixture's Fake.app moves: the app and every exact leftover.
    public static let fakeAppLeftovers = [
        "Applications/Fake.app",
        "Library/Application Support/com.example.fake",
        "Library/Caches/com.example.fake",
        "Library/HTTPStorages/com.example.fake",
        "Library/HTTPStorages/com.example.fake.binarycookies",
        "Library/WebKit/com.example.fake",
        "Library/Logs/com.example.fake",
        "Library/Preferences/com.example.fake.plist",
        "Library/Preferences/ByHost/com.example.fake.00000000-FIXTURE.plist",
        "Library/Containers/com.example.fake",
        "Library/Saved Application State/com.example.fake.savedState",
        "Library/Cookies/com.example.fake.binarycookies",
        "Library/Group Containers/FAKETEAM01.fake",
        "Library/LaunchAgents/com.example.fake.agent.plist",
        "Library/LaunchAgents/org.thirdparty.fakehelper.plist",
    ]

    /// Relative paths an uninstall of Fake.app must leave exactly where they are.
    public static let fakeAppTraps = [
        "Applications/Other.app",
        "Library/Caches/com.example.fakeplus",                    // a longer, different bundle ID
        "Library/Application Support/com.example.fakeplus",
        "Library/Preferences/com.example.fakeplus.plist",
        "Library/LaunchAgents/com.example.fakeplus.agent.plist",   // its label starts with Fake's ID, but isn't Fake's
        "Library/Group Containers/FAKETEAM01.shared",             // Other.app uses this group too
        "Library/Application Support/Fake",                       // matches the name only: listed, never ticked
        "Library/Caches/com.example.fake.helper",                 // not the exact ID: left for Leftovers later
        "Library/Caches/com.apple.fixture",                       // Apple's
        "System Library/LaunchDaemons/com.example.fake.daemon.plist",   // needs the helper (Phase 8)
    ]

    /// A photo-like 640×480 scene: a sky gradient, a sun, hills and some texture.
    private static func scene(brighter: Bool) -> CGImage? {
        draw { context in
            let sky = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                 colors: [CGColor(srgbRed: 0.25, green: 0.5, blue: 0.85, alpha: 1),
                                          CGColor(srgbRed: 0.95, green: 0.75, blue: 0.55, alpha: 1)] as CFArray,
                                 locations: [0, 1])
            if let sky { context.drawLinearGradient(sky, start: CGPoint(x: 0, y: 480), end: CGPoint(x: 0, y: 0), options: []) }
            context.setFillColor(CGColor(srgbRed: 1, green: 0.85, blue: 0.3, alpha: 1))
            context.fillEllipse(in: CGRect(x: 430, y: 300, width: 110, height: 110))
            context.setFillColor(CGColor(srgbRed: 0.2, green: 0.45, blue: 0.2, alpha: 1))
            context.fillEllipse(in: CGRect(x: -120, y: -260, width: 520, height: 420))
            context.setFillColor(CGColor(srgbRed: 0.15, green: 0.35, blue: 0.15, alpha: 1))
            context.fillEllipse(in: CGRect(x: 260, y: -300, width: 560, height: 430))
            for i in 0..<40 {   // a fixed "texture", the same in every copy
                let x = CGFloat((i * 97) % 640), y = CGFloat((i * 53) % 140)
                context.setFillColor(CGColor(srgbRed: 0.1, green: 0.3, blue: 0.1, alpha: 0.6))
                context.fill(CGRect(x: x, y: y, width: 6, height: 14))
            }
            if brighter {
                context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.12))
                context.fill(CGRect(x: 0, y: 0, width: 640, height: 480))
            }
        }
    }

    /// Harmless stand-ins for malware, for Malware Check: the EICAR test string, plain in Downloads, inside a ZIP,
    /// inside a disk image, and as an executable in Documents. EICAR is built here at run time, so no source file
    /// in the repo is itself the test file.
    public static func addSampleThreats(to fixture: Fixture) throws {
        let eicar = Data(("X5O!P%@AP[4\\PZX54(P^)7CC)7}$" + "EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*").utf8)
        let files = FileManager.default
        func write(_ path: String, executable: Bool = false) throws {
            try files.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try eicar.write(to: URL(fileURLWithPath: path))
            if executable { try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path) }
        }
        try write(fixture.path("Downloads/eicar.com.txt"))
        try write(fixture.path("Documents/tools/run-me"), executable: true)
        // The ZIP and the disk image are built from staging folders outside the fixture's home, which no scan visits.
        let staging = fixture.temporary + "/threat-staging"
        try write(staging + "/zip/inside/eicar.txt")
        try write(staging + "/dmg/Installer/eicar-payload", executable: true)
        _ = try ExternalCommand.run("/usr/bin/ditto", ["-c", "-k", staging + "/zip", fixture.path("Downloads/sample-threat.zip")])
        _ = try ExternalCommand.run("/usr/bin/hdiutil", ["create", "-quiet", "-fs", "HFS+", "-volname", "Sample Threat",
                                                         "-srcfolder", staging + "/dmg", fixture.path("Downloads/sample-threat.dmg")])
    }

    /// Stand-ins for browser history and cookies, for the Privacy tab. Kept out of `make()` so the shared fixture's
    /// Application Support (which other tests read for leftovers) stays as it is.
    public static func addPrivacySamples(to fixture: Fixture) throws {
        for relative in ["Library/Application Support/Google/Chrome/Default/History",
                         "Library/Application Support/Google/Chrome/Default/Cookies",
                         "Library/Safari/History.db",
                         "Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.RecentDocuments.sfl3"] {
            let path = fixture.path(relative)
            try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try Data("fixture browser data\n".utf8).write(to: URL(fileURLWithPath: path))
        }
    }

    /// A scene with nothing in common with `scene`: dark diagonal stripes and a red square.
    private static func unrelatedScene() -> CGImage? {
        draw { context in
            context.setFillColor(CGColor(srgbRed: 0.1, green: 0.1, blue: 0.12, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 640, height: 480))
            context.setStrokeColor(CGColor(srgbRed: 0.9, green: 0.9, blue: 0.9, alpha: 1))
            context.setLineWidth(18)
            for x in stride(from: -480, to: 640, by: 60) {
                context.move(to: CGPoint(x: x, y: 0))
                context.addLine(to: CGPoint(x: x + 480, y: 480))
            }
            context.strokePath()
            context.setFillColor(CGColor(srgbRed: 0.85, green: 0.1, blue: 0.1, alpha: 1))
            context.fill(CGRect(x: 220, y: 140, width: 200, height: 200))
        }
    }

    private static func draw(_ body: (CGContext) -> Void) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: 640, height: 480, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        body(context)
        return context.makeImage()
    }

    private static func writeImage(_ image: CGImage?, to path: String, as type: UTType) throws {
        guard let image,
              let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL,
                                                                type.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }
}
#endif
