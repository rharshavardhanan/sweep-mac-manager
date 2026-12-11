import CoreGraphics
import Foundation
import Testing
@testable import SweepCore

@Suite("Treemap and sunburst layouts")
struct LayoutTests {
    let bounds = CGRect(x: 10, y: 20, width: 600, height: 400)

    /// 50 sizes spread like a real folder: a few big, many small (deterministic).
    var realisticSizes: [Double] {
        let sizes = (1...50).map { n -> Double in
            let big = 1_000_000 / Double(n * n)
            let jitter = Double(n % 7) * 100
            return big + jitter
        }
        return sizes.sorted(by: >)
    }

    @Test func treemapAreasAreProportional() {
        let values: [Double] = [500, 300, 120, 50, 20, 10]
        let rects = Treemap.layout(values, in: bounds)
        let total = values.reduce(0, +)
        for (value, rect) in zip(values, rects) {
            let share = rect.width * rect.height / (bounds.width * bounds.height)
            #expect(abs(share - value / total) <= 0.005 * value / total, "\(value)")
        }
    }

    @Test func treemapTilesStayInsideAndDoNotOverlap() {
        let rects = Treemap.layout(realisticSizes, in: bounds)
        for rect in rects { #expect(bounds.insetBy(dx: -0.001, dy: -0.001).contains(rect), "\(rect)") }
        for i in rects.indices {
            for j in rects.indices where j > i {
                let overlap = rects[i].intersection(rects[j])
                #expect(overlap.isNull || overlap.width * overlap.height < 0.001, "\(i) and \(j)")
            }
        }
    }

    @Test func treemapIgnoresZeroSizes() {
        let rects = Treemap.layout([10, 0, 5], in: bounds)
        #expect(rects[1].isNull)
        #expect(!rects[0].isNull && !rects[2].isNull)
        #expect(abs(rects[0].width * rects[0].height + rects[2].width * rects[2].height - 600 * 400) < 0.01)
    }

    @Test func treemapAspectRatiosAreReasonable() {
        let rects = Treemap.layout(realisticSizes, in: bounds)
        let worst = rects.map { max($0.width / $0.height, $0.height / $0.width) }.max() ?? .infinity
        #expect(worst <= 6, "worst aspect ratio \(worst)")
    }

    /// root (100) → a (50: a1 30, a2 20), b (30), c (20)
    var tree: ScanNode {
        let a = ScanNode(name: "a", kind: .folder, allocatedBytes: 50, children: [
            ScanNode(name: "a1", kind: .file, allocatedBytes: 30), ScanNode(name: "a2", kind: .file, allocatedBytes: 20),
        ])
        return ScanNode(name: "root", kind: .folder, allocatedBytes: 100, children: [
            a, ScanNode(name: "b", kind: .file, allocatedBytes: 30), ScanNode(name: "c", kind: .file, allocatedBytes: 20),
        ])
    }

    @Test func sunburstAnglesAreProportional() {
        let ring = Sunburst.layout(tree, depth: 1)
        #expect(ring.map(\.node.name) == ["a", "b", "c"])
        let spans = ring.map { $0.endAngle - $0.startAngle }
        for (span, share) in zip(spans, [0.5, 0.3, 0.2]) { #expect(abs(span - share * 2 * .pi) < 1e-9) }
        #expect(ring.allSatisfy { $0.depth == 1 })
    }

    @Test func sunburstChildrenStayInsideTheirParent() throws {
        let segments = Sunburst.layout(tree, depth: 2)
        let a = try #require(segments.first { $0.node.name == "a" })
        let inner = segments.filter { $0.depth == 2 }
        #expect(inner.map(\.node.name) == ["a1", "a2"])
        for segment in inner {
            #expect(segment.startAngle >= a.startAngle - 1e-9 && segment.endAngle <= a.endAngle + 1e-9)
        }
        #expect(Sunburst.layout(tree, depth: 1).allSatisfy { $0.depth == 1 }, "depth limit respected")
    }
}
