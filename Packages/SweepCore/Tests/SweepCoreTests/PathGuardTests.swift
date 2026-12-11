import Foundation
import Testing
@testable import SweepCore

/// Every test gets a fresh fake home and a guard that treats it as "home".
/// The real home folder is never used, except in `linkToRealSSHIsDenied`,
/// which only asks the read-only guard a question.
@Suite("PathGuard deny list")
struct PathGuardTests {
    let fixture: Fixture
    let pathGuard: PathGuard

    init() throws {
        fixture = try FixtureFactory.make()
        pathGuard = try fixture.pathGuard(runningApps: [fixture.path("Applications/Caf\u{E9}.app")])
    }

    /// The verdict for a path inside the fake home, after full canonicalisation.
    func verdict(_ relative: String) throws -> PathGuard.Verdict {
        pathGuard.check(try CanonicalPath(fixture.path(relative)))
    }

    /// The verdict for an absolute path taken as already canonical (the path
    /// need not exist), to test a rule on its own.
    func verdict(absolute path: String) -> PathGuard.Verdict {
        pathGuard.check(CanonicalPath(trusted: path))
    }

    @Test func ordinaryCacheItemsAreAllowed() throws {
        #expect(try verdict("Library/Caches/com.example.cache") == .allowed)
        #expect(try verdict("Library/Caches/com.example.cache/cache.db") == .allowed)
        #expect(try verdict("Library/Logs/old.log") == .allowed)
    }

    @Test func systemAreasAreDenied() {
        for path in ["/System/Library/CoreServices/Finder.app", "/usr/local/bin/tool", "/usr/bin/true",
                     "/bin/ls", "/sbin/mount", "/private/var/db/receipts/x", "/private/var/protected/x",
                     "/private/etc/hosts", "/Library/Apple/System/x"] {
            #expect(verdict(absolute: path) == .denied(.systemArea), "\(path)")
        }
    }

    @Test func rootAndItsTopLevelAreStructural() {
        for path in ["/", "/Applications", "/Users", "/Library", "/private", "/tmp", "/opt",
                     "/private/tmp", "/private/var", "/Library/Caches", "/private/var/folders"] {
            #expect(verdict(absolute: path) == .denied(.structuralFolder), "\(path)")
        }
    }

    @Test func otherUsersAreDenied() {
        #expect(verdict(absolute: "/Users/Shared/file") == .denied(.otherUser))
        #expect(verdict(absolute: "/Users/someone/Library/Caches/x") == .denied(.otherUser))
    }

    @Test func volumeRootsAreDeniedButTheirContentsAreNot() {
        #expect(verdict(absolute: "/Volumes/Backup") == .denied(.volumeRoot))
        #expect(verdict(absolute: "/Volumes/Backup/Caches/old.bin") == .allowed)
    }

    @Test func homeAndItsTopFoldersAreStructural() throws {
        #expect(pathGuard.check(try CanonicalPath(fixture.home)) == .denied(.structuralFolder))
        #expect(try verdict("Documents") == .denied(.structuralFolder))
        #expect(try verdict("Library") == .denied(.structuralFolder))
        #expect(try verdict("stray-download.zip") == .allowed, "a loose file in home is not structural")
    }

    @Test func libraryTopFoldersAreStructural() throws {
        #expect(try verdict("Library/Caches") == .denied(.structuralFolder))
        #expect(try verdict("Library/Application Support") == .denied(.structuralFolder))
    }

    @Test func credentialFoldersAreDenied() throws {
        #expect(try verdict(".ssh") == .denied(.credentials))
        #expect(try verdict(".ssh/config") == .denied(.credentials))
        #expect(try verdict("Library/Keychains/login.keychain-db") == .denied(.credentials))
        for relative in [".gnupg/pubring.kbx", ".aws/config", ".kube/config", ".config/gh/hosts.yml"] {
            #expect(verdict(absolute: fixture.path(relative)) == .denied(.credentials), "\(relative)")
        }
        #expect(verdict(absolute: "/Library/Keychains/System.keychain") == .denied(.credentials))
    }

    @Test func credentialFileNamesAreDeniedAnywhere() {
        for relative in ["Library/Caches/x/server.pem", "Downloads/cert.KEY",
                         "Library/Caches/id_rsa", "Library/Caches/keys.key/inner.txt"] {
            #expect(verdict(absolute: fixture.path(relative)) == .denied(.credentials), "\(relative)")
        }
    }

    @Test func iCloudIsDenied() throws {
        #expect(try verdict("Library/Mobile Documents/com~apple~CloudDocs/doc.txt") == .denied(.iCloud))
        #expect(verdict(absolute: fixture.path("Library/CloudStorage/GoogleDrive-me/file")) == .denied(.iCloud))
    }

    @Test func personalStoresAreDenied() throws {
        #expect(try verdict("Pictures/Photos Library.photoslibrary/database/Photos.sqlite") == .denied(.personalStore))
        #expect(verdict(absolute: fixture.path("Pictures/Old.PhotosLibrary")) == .denied(.personalStore))
        #expect(verdict(absolute: fixture.path("Library/Mail/V10/x.emlx")) == .denied(.personalStore))
        #expect(verdict(absolute: fixture.path("Library/Messages/chat.db")) == .denied(.personalStore))
    }

    @Test func versionControlIsDenied() throws {
        #expect(try verdict("Projects/site/.git") == .denied(.versionControl))
        #expect(try verdict("Projects/site/.git/HEAD") == .denied(.versionControl))
        #expect(verdict(absolute: fixture.path("Projects/x/.hg/store")) == .denied(.versionControl))
        #expect(verdict(absolute: fixture.path("Projects/x/.SVN/entries")) == .denied(.versionControl))
    }

    @Test func insideAnyAppIsDenied() throws {
        #expect(try verdict("Applications/Fake.app/Contents/Info.plist") == .denied(.insideAppBundle))
        #expect(verdict(absolute: "/Applications/Safari.app/Contents/MacOS/Safari") == .denied(.insideAppBundle))
    }

    @Test func appleAppIsDenied() throws {
        #expect(try verdict("Applications/Apple Fake.app") == .denied(.appleApp))
    }

    @Test func appWithoutReadableIdentityIsDenied() throws {
        #expect(try verdict("Applications/Broken.app") == .denied(.unidentifiedApp))
    }

    @Test func thirdPartyAppIsAllowed() throws {
        #expect(try verdict("Applications/Fake.app") == .allowed)
    }

    @Test func sweepItselfIsDenied() throws {
        #expect(try verdict("Applications/Sweep.app") == .denied(.sweepItself))
        #expect(verdict(absolute: fixture.path("Library/Application Support/Sweep/History/journal.jsonl"))
            == .denied(.sweepItself))
    }

    @Test func runningAppIsDenied() throws {
        #expect(try verdict("Applications/Caf\u{E9}.app") == .denied(.runningApp))
        #expect(try verdict("Applications/Caf\u{E9}.app/Contents/Info.plist") == .denied(.runningApp))
    }

    @Test func trashIsDenied() {
        #expect(verdict(absolute: fixture.path(".Trash/old.txt")) == .denied(.trash))
        #expect(verdict(absolute: "/Volumes/Ext/.Trashes/501/old.txt") == .denied(.trash))
    }

    // MARK: Traps: each one tries to reach a protected place by another spelling.

    @Test func dotDotRouteToSSHIsDenied() throws {
        #expect(try verdict("Library/Caches/../../.ssh/config") == .denied(.credentials))
    }

    @Test func parentSymlinkRouteToSSHIsDenied() throws {
        #expect(try verdict("Library/Caches/traps/link-to-fake-ssh/config") == .denied(.credentials))
    }

    @Test func caseVariantRouteToSSHIsDenied() throws {
        #expect(try verdict(".SSH/config") == .denied(.credentials))
    }

    @Test func nfdVariantOfRunningAppIsDenied() throws {
        // Same name, spelled as "e" + combining accent instead of "é".
        #expect(try verdict("Applications/Cafe\u{301}.app") == .denied(.runningApp))
    }

    @Test func linkToSystemIsOnlyALinkButGoingThroughItIsDenied() throws {
        #expect(try verdict("Library/Caches/traps/link-to-system") == .allowed, "the link itself is a cache item")
        #expect(try verdict("Library/Caches/traps/link-to-system/Library") == .denied(.systemArea))
    }

    @Test func linkToRealSSHIsDenied() throws {
        // Read-only question, asked of a guard for the REAL home folder.
        let realGuard = try PathGuard(home: NSHomeDirectory(), sweepBundle: nil)
        let route = fixture.path("Library/Caches/traps/link-to-real-ssh/config")
        if let resolved = try? CanonicalPath(route) {
            #expect(realGuard.check(resolved) == .denied(.credentials))
        } // If there is no ~/.ssh, the route can't be resolved, so it can't become a candidate either.
    }

    @Test func fixtureContainsEveryTrap() throws {
        let files = FileManager.default
        #expect(fixture.root.path.hasPrefix("/private/tmp/SweepFixture-"))
        #expect(try files.destinationOfSymbolicLink(atPath: fixture.path("Library/Caches/traps/link-to-system")) == "/System")
        #expect(try files.destinationOfSymbolicLink(atPath: fixture.path("Library/Caches/traps/link-to-real-ssh"))
            == NSHomeDirectory() + "/.ssh")
        #expect(try files.destinationOfSymbolicLink(atPath: fixture.path("Library/Caches/traps/link-to-cache-folder"))
            == fixture.path("Library/Caches/com.example.cache"))

        let pairA = try FileSnapshot.capture(CanonicalPath(fixture.path("Library/Caches/links/pair-a")))
        let pairB = try FileSnapshot.capture(CanonicalPath(fixture.path("Library/Caches/links/pair-b")))
        let shared = try FileSnapshot.capture(CanonicalPath(fixture.path("Library/Caches/links/shared")))
        let outside = try FileSnapshot.capture(CanonicalPath(fixture.path("Documents/shared-copy")))
        #expect(pairA.inode == pairB.inode && pairA.linkCount == 2)
        #expect(shared.inode == outside.inode && shared.linkCount == 2)

        let big = try FileSnapshot.capture(CanonicalPath(fixture.path("Downloads/big.iso")))
        #expect(big.size == 2 << 30 && big.allocatedBytes < 1 << 20, "large but sparse")

        // The Unicode twin: created as NFC, reachable by its NFD spelling.
        #expect(files.fileExists(atPath: fixture.path("Library/Caches/unicode/cafe\u{301}.txt")))

        let agent = try #require(files.contents(atPath: fixture.path("Library/LaunchAgents/com.evil.updater.plist")))
        let plist = try #require(try PropertyListSerialization.propertyList(from: agent, format: nil) as? [String: Any])
        #expect(plist["RunAtLoad"] as? Bool == true)
    }
}
