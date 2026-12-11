import Foundation
import Testing
@testable import SweepCore

@Suite("Categories")
struct CategoryTests {
    @Test func packagesTakeTheirKind() {
        #expect(FileCategory.forPackage(named: "Fake.app") == .apps)
        #expect(FileCategory.forPackage(named: "Photos Library.photoslibrary") == .media)
        #expect(FileCategory.forPackage(named: "Sweep.xcodeproj") == .developer)
    }

    @Test func developerFoldersAndSourceCodeAreDeveloper() {
        for name in ["node_modules", ".venv", "venv", "DerivedData", "CoreSimulator", ".gradle", ".npm", ".cargo"] {
            #expect(FileCategory.forFolder(named: name) == .developer, "\(name)")
        }
        #expect(FileCategory.forFile(named: "main.swift") == .developer)
    }

    @Test func cachesAreCaches() {
        #expect(FileCategory.forFolder(named: "Caches") == .caches)
        #expect(FileCategory.forFolder(named: ".cache") == .caches)
    }

    @Test func mediaAndDocumentsComeFromTheFileType() {
        for name in ["photo.JPG", "song.mp3", "clip.mov", "scan.heic"] { #expect(FileCategory.forFile(named: name) == .media, "\(name)") }
        for name in ["report.pdf", "notes.txt", "budget.numbers", "letter.docx"] {
            #expect(FileCategory.forFile(named: name) == .documents, "\(name)")
        }
    }

    @Test func unknownIsOther() {
        #expect(FileCategory.forFile(named: "blob.bin") == .other)
        #expect(FileCategory.forFile(named: "no-extension") == .other)
        #expect(FileCategory.forFolder(named: "Projects") == nil, "a plain folder takes its contents' category")
    }

    @Test func scannerAppliesCategories() async throws {
        let fixture = try FixtureFactory.make()
        let home = try await FolderScanner().scan(URL(fileURLWithPath: fixture.home), progress: nil)
        func node(_ path: String) -> ScanNode? {
            path.split(separator: "/").reduce(Optional(home)) { node, name in node?.children.first { $0.name == name } }
        }
        #expect(node("Library/Caches/com.example.cache/cache.db")?.category == .caches, "inside Caches")
        #expect(node("Applications/Fake.app")?.category == .apps)
        #expect(node("Documents/report.txt")?.category == .documents)
        #expect(node("Documents")?.category == .documents, "a plain folder takes its largest content's category")
    }
}
