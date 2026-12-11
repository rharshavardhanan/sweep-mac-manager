import Foundation
import Testing
@testable import SweepCore

@Suite("Canonical paths")
struct CanonicalPathTests {
    @Test func dotDotIsResolved() throws {
        let root = try scratch()
        try makeFile(root + "/a/b/file")
        let path = try CanonicalPath(root + "/a/b/../b/./file")
        #expect(path.path == root + "/a/b/file")
    }

    @Test func parentSymlinkIsResolved() throws {
        let root = try scratch()
        try makeFile(root + "/real/file")
        try makeLink(root + "/alias", to: root + "/real")
        #expect(try CanonicalPath(root + "/alias/file").path == root + "/real/file")
    }

    @Test func finalSymlinkIsKeptAsLink() throws {
        let root = try scratch()
        try makeLink(root + "/trap", to: "/System")
        #expect(try CanonicalPath(root + "/trap").path == root + "/trap")
    }

    @Test func tmpResolvesToPrivateTmp() throws {
        #expect(try CanonicalPath("/tmp/anything").path == "/private/tmp/anything")
    }

    @Test func trailingSlashIsIgnored() throws {
        let root = try scratch()
        try makeLink(root + "/trap", to: "/System")
        // With a trailing slash the kernel would follow the link; the canonical
        // form drops the slash so the link itself is what gets described.
        #expect(try CanonicalPath(root + "/trap/").path == root + "/trap")
    }

    @Test func relativePathIsRejected() {
        #expect(throws: CanonicalPathError.notAbsolute("Library/Caches")) {
            try CanonicalPath("Library/Caches")
        }
    }

    @Test func missingParentIsUnresolvable() {
        #expect(throws: CanonicalPathError.unresolvable("/no-such-folder-sweep/a/b", errno: ENOENT)) {
            try CanonicalPath("/no-such-folder-sweep/a/b")
        }
    }

    @Test func nfcAndNfdShareAKey() {
        let composed = "/Users/me/caf\u{E9}"          // é as one character
        let decomposed = "/Users/me/cafe\u{301}"      // e + combining accent
        #expect(Array(composed.unicodeScalars) != Array(decomposed.unicodeScalars))
        #expect(CanonicalPath.comparisonKey(composed) == CanonicalPath.comparisonKey(decomposed))
    }

    @Test func caseVariantsShareAKey() {
        #expect(CanonicalPath.comparisonKey("/Users/Me/.SSH") == CanonicalPath.comparisonKey("/users/me/.ssh"))
        #expect(CanonicalPath(trusted: "/Users/Me/.SSH/id").isAtOrUnder(CanonicalPath(trusted: "/Users/me/.ssh")))
    }

    @Test func isAtOrUnderNeedsAFolderBoundary() {
        let ssh = CanonicalPath(trusted: "/Users/me/.ssh")
        #expect(CanonicalPath(trusted: "/Users/me/.ssh").isAtOrUnder(ssh))
        #expect(!CanonicalPath(trusted: "/Users/me/.sshx").isAtOrUnder(ssh))
        #expect(CanonicalPath(trusted: "/anything").isAtOrUnder(CanonicalPath(trusted: "/")))
    }

    @Test func snapshotRecordsFiveFacts() throws {
        let root = try scratch()
        try makeFile(root + "/note.txt", "hello")
        let snapshot = try FileSnapshot.capture(CanonicalPath(root + "/note.txt"))
        let attributes = try FileManager.default.attributesOfItem(atPath: root + "/note.txt")
        #expect(snapshot.path == root + "/note.txt")
        #expect(snapshot.size == 5)
        #expect(snapshot.inode == (attributes[.systemFileNumber] as? NSNumber)?.uint64Value)
        #expect(snapshot.device == (attributes[.systemNumber] as? NSNumber)?.int32Value)
        let modified = try #require(attributes[.modificationDate] as? Date)
        #expect(abs(Double(snapshot.modifiedSeconds) - modified.timeIntervalSince1970) < 1)
        #expect(snapshot.kind == .file)
        #expect(snapshot.linkCount == 1)
    }

    @Test func snapshotOfSymlinkDescribesTheLink() throws {
        let root = try scratch()
        try makeLink(root + "/trap", to: "/System")
        let link = try FileSnapshot.capture(CanonicalPath(root + "/trap"))
        let target = try FileSnapshot.capture(CanonicalPath("/System"))
        #expect(link.kind == .symlink)
        #expect(link.inode != target.inode)
    }

    @Test func sameFileDetectsEachChange() throws {
        let root = try scratch()
        try makeFile(root + "/note.txt", "hello")
        let base = try FileSnapshot.capture(CanonicalPath(root + "/note.txt"))
        #expect(base.sameFile(as: base))

        var moved = base; moved.path += "-elsewhere"
        var otherDevice = base; otherDevice.device += 1
        var replaced = base; replaced.inode += 1
        var grown = base; grown.size += 1
        var touched = base; touched.modifiedNanoseconds += 1
        var retyped = base; retyped.kind = .directory
        for changed in [moved, otherDevice, replaced, grown, touched, retyped] {
            #expect(!base.sameFile(as: changed))
        }
    }
}
