import Foundation
import Testing
@testable import SweepCore

/// Near-copies of a picture group together; a different picture doesn't; the best copy is suggested.
@Suite("Similar images")
struct SimilarImagesTests {
    @Test func nearCopiesClusterAndUnrelatedStaysOut() async throws {
        let fixture = try FixtureFactory.make()
        let groups = await SimilarImages.groups(in: [fixture.path("Pictures")], home: fixture.home, pathGuard: try fixture.pathGuard())
        #expect(groups.count == 1)
        let group = try #require(groups.first)
        #expect(Set(group.files.map(\.name)) == ["original.jpg", "reencoded.png", "brighter.jpg"], "unrelated.jpg stays out")
        #expect(group.files.allSatisfy { $0.candidate.ruleID == "similar-image" && $0.pixels == 640 * 480 })

        // Same resolution, so the sharpest wins; the washed-out brighter copy never does.
        let keeper = try #require(group.files.first { $0.id == group.keeperID })
        #expect(keeper.sharpness == group.files.map(\.sharpness).max())
        #expect(keeper.name != "brighter.jpg")
    }

    @Test func keeperIsHighestResolutionThenSharpestThenLargest() {
        func print(_ id: String, _ pixels: Int, _ sharpness: Double, _ bytes: Int64) -> ImagePrint {
            ImagePrint(id: id, pixels: pixels, sharpness: sharpness, bytes: bytes)
        }
        #expect(SimilarImages.keeper(of: [print("a", 100, 9, 9), print("b", 200, 1, 1), print("c", 200, 3, 1)]).id == "c")
        #expect(SimilarImages.keeper(of: [print("a", 200, 3, 1), print("b", 200, 3, 5)]).id == "b")
    }

    @Test func clusteringIsSingleLink() {
        // a~b and b~c are close, a~c isn't: still one group (single link). d is close to nobody: no group.
        let close: Set<String> = ["ab", "bc"]
        let groups = SimilarImages.cluster(["a", "b", "c", "d"]) { close.contains($0 + $1) || close.contains($1 + $0) }
        #expect(groups.map { Set($0) } == [["a", "b", "c"]])
    }

    @Test func thresholdSitsBetweenNearCopiesAndDifferentPictures() {
        // Calibrated 2026-12-10: fixture near-copies ≤ 0.034; closest different real photos ≈ 0.111.
        #expect(SimilarImages.threshold > 0.034 && SimilarImages.threshold < 0.111)
    }
}
