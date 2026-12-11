import CoreGraphics
import Testing
@testable import SweepCore

@Suite("Bento grid")
struct BentoGridTests {
    /// The Overview's 12 tiles in order: Storage, Security, Memory & CPU, Reclaimable junk, Battery, Trash,
    /// Developer junk, Large & old, Background items, Last cleanup, Duplicates, Apps.
    let overview = [BentoSpan(columns: 2, rows: 2), .init(columns: 2, rows: 1), .init(columns: 2, rows: 1),
                    .init(columns: 2, rows: 1), .init(columns: 1, rows: 1), .init(columns: 1, rows: 1),
                    .init(columns: 2, rows: 1), .init(columns: 2, rows: 1), .init(columns: 1, rows: 1),
                    .init(columns: 1, rows: 1), .init(columns: 1, rows: 1), .init(columns: 1, rows: 1)]

    @Test func fourColumnsWhenWide() {
        #expect(BentoGrid.columns(forWidth: 860) == 4)
        #expect(BentoGrid.columns(forWidth: 1_400) == 4)
        let frames = BentoGrid.frames(overview, width: 1_200, rowHeight: 100, gutter: 10)
        // Cells are (1,200 - 3 × 10) / 4 = 292.5 wide.
        #expect(frames[0] == CGRect(x: 0, y: 0, width: 595, height: 210), "Storage: 2 × 2")
        #expect(frames[1] == CGRect(x: 605, y: 0, width: 595, height: 100), "Security beside it")
        #expect(frames[2] == CGRect(x: 605, y: 110, width: 595, height: 100))
        #expect(frames[4] == CGRect(x: 605, y: 220, width: 292.5, height: 100), "Battery after the wide junk tile")
    }

    @Test func twoColumnsWhenNarrow() {
        #expect(BentoGrid.columns(forWidth: 859) == 2)
        let frames = BentoGrid.frames(overview, width: 780, rowHeight: 100, gutter: 10)
        #expect(frames[0] == CGRect(x: 0, y: 0, width: 780, height: 210))
        #expect(frames[1] == CGRect(x: 0, y: 220, width: 780, height: 100))
        #expect(frames[5] == CGRect(x: 395, y: 550, width: 385, height: 100), "Trash beside Battery")
    }

    /// No two tiles overlap, and the tiles fill every row: 5 rows at 4 columns, 10 at 2.
    @Test(arguments: [(1_200.0, 5), (780.0, 10)])
    func tilesNeverOverlap(width: Double, rows: Int) {
        let frames = BentoGrid.frames(overview, width: width, rowHeight: 100, gutter: 10)
        for (i, a) in frames.enumerated() {
            for b in frames[(i + 1)...] { #expect(!a.intersects(b), "\(a) overlaps \(b)") }
            #expect(a.maxX <= width + 0.001)
        }
        #expect(frames.map(\.maxY).max() == CGFloat(rows) * 110 - 10)
    }

    @Test func spansWiderThanTheGridAreClamped() {
        let frames = BentoGrid.frames([.init(columns: 4, rows: 1), .init(columns: 0, rows: 0)],
                                      width: 500, rowHeight: 100, gutter: 10)
        #expect(frames == [CGRect(x: 0, y: 0, width: 500, height: 100), CGRect(x: 0, y: 110, width: 245, height: 100)])
    }
}
