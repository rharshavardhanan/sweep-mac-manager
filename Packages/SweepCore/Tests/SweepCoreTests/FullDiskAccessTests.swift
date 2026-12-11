import Foundation
import Testing
@testable import SweepCore

@Suite("Classifying probe results")
struct ClassifyTests {
    @Test func anyReadablePathMeansGranted() {
        #expect(FullDiskAccess.classify([.notPermitted, .readable, .missing]) == .granted)
    }

    @Test func refusedWithNothingReadableMeansNotGranted() {
        #expect(FullDiskAccess.classify([.notPermitted, .missing, .otherError(EACCES)]) == .notGranted)
    }

    @Test func nothingConclusiveMeansUnknown() {
        #expect(FullDiskAccess.classify([.missing, .otherError(EACCES)]) == .unknown)
    }

    @Test func noProbesMeansUnknown() {
        #expect(FullDiskAccess.classify([]) == .unknown)
    }
}

@Suite("Probing real paths")
struct ProbeTests {
    /// A fresh folder in the temp directory. Left in place: macOS clears temp files itself, and Sweep's tests never delete.
    private func scratchFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("SweepCoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func ordinaryFileIsReadable() throws {
        let file = try scratchFolder().appendingPathComponent("plain.txt")
        try Data("hi".utf8).write(to: file)
        #expect(FullDiskAccess.probe(file.path) == .readable)
    }

    @Test func ordinaryFolderIsReadable() throws {
        #expect(FullDiskAccess.probe(try scratchFolder().path) == .readable)
    }

    @Test func missingPathIsMissing() throws {
        let ghost = try scratchFolder().appendingPathComponent("does-not-exist")
        #expect(FullDiskAccess.probe(ghost.path) == .missing)
    }

    @Test func posixPermissionDenialIsNotMistakenForTCC() throws {
        let file = try scratchFolder().appendingPathComponent("locked.txt")
        try Data("secret".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        #expect(FullDiskAccess.probe(file.path) == .otherError(EACCES))
    }

    @Test func symlinkIsNeverFollowed() throws {
        let folder = try scratchFolder()
        let target = folder.appendingPathComponent("target.txt")
        try Data("x".utf8).write(to: target)
        let link = folder.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        #expect(FullDiskAccess.probe(link.path) == .otherError(ELOOP))
    }

    @Test func defaultProbePathsAreAbsoluteAndDistinct() {
        let paths = FullDiskAccess.defaultProbePaths
        #expect(!paths.isEmpty)
        #expect(paths.allSatisfy { $0.hasPrefix("/") })
        #expect(Set(paths).count == paths.count)
    }
}
