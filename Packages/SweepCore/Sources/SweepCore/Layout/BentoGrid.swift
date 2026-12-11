import CoreGraphics

/// How many grid columns and rows a tile covers.
public struct BentoSpan: Sendable, Equatable {
    public let columns: Int
    public let rows: Int

    public init(columns: Int, rows: Int) {
        self.columns = columns
        self.rows = rows
    }
}

/// The Overview's grid: tiles of different spans packed into equal columns.
public enum BentoGrid {
    /// 4 columns once each small tile gets at least about 200 pt, otherwise 2.
    static func columns(forWidth width: CGFloat) -> Int { width >= 860 ? 4 : 2 }

    /// One frame per span, in the same order. Each tile goes into the first free place that fits it,
    /// scanning rows top to bottom and left to right, so tiles never overlap.
    public static func frames(_ spans: [BentoSpan], width: CGFloat, rowHeight: CGFloat, gutter: CGFloat) -> [CGRect] {
        let count = columns(forWidth: width)
        let cell = (width - gutter * CGFloat(count - 1)) / CGFloat(count)
        var taken = Set<Int>()   // row × count + column of every covered cell

        return spans.map { span in
            let wide = min(max(span.columns, 1), count), tall = max(span.rows, 1)
            func fits(_ row: Int, _ column: Int) -> Bool {
                (row..<row + tall).allSatisfy { r in (column..<column + wide).allSatisfy { !taken.contains(r * count + $0) } }
            }
            var row = 0, column = 0
            while !fits(row, column) {
                column += 1
                if column > count - wide { column = 0; row += 1 }
            }
            for r in row..<row + tall { for c in column..<column + wide { taken.insert(r * count + c) } }
            return CGRect(x: CGFloat(column) * (cell + gutter), y: CGFloat(row) * (rowHeight + gutter),
                          width: CGFloat(wide) * cell + CGFloat(wide - 1) * gutter,
                          height: CGFloat(tall) * rowHeight + CGFloat(tall - 1) * gutter)
        }
    }
}
