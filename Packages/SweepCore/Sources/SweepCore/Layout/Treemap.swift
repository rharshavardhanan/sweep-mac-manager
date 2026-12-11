import CoreGraphics

/// Squarified treemap (Bruls, Huizing and van Wijk, 2000): turns sizes into
/// rectangles that fill `bounds`, each with area proportional to its size,
/// kept as close to square as possible so they are easy to compare by eye.
public enum Treemap {
    /// One rectangle per value, in the same order. Values ≤ 0 get `.null`.
    public static func layout(_ values: [Double], in bounds: CGRect) -> [CGRect] {
        var result = Array(repeating: CGRect.null, count: values.count)
        let order = values.indices.filter { values[$0] > 0 }.sorted { values[$0] > values[$1] }
        let total = order.reduce(0) { $0 + values[$1] }
        guard total > 0, bounds.width > 0, bounds.height > 0 else { return result }

        let scale = bounds.width * bounds.height / total
        let areas = order.map { values[$0] * scale }
        var free = bounds
        var row: [Int] = []          // positions in `areas` for the row being built
        var next = 0
        while next < areas.count {
            let side = min(free.width, free.height)
            if row.isEmpty || worst(row + [next], areas, side) <= worst(row, areas, side) {
                row.append(next)     // adding this tile keeps the row's shapes no worse
                next += 1
            } else {
                free = place(row, areas, in: free, order: order, into: &result)
                row = []
            }
        }
        if !row.isEmpty { _ = place(row, areas, in: free, order: order, into: &result) }
        return result
    }

    /// The most stretched tile's aspect ratio if `row` were laid along a side of length `side`.
    private static func worst(_ row: [Int], _ areas: [Double], _ side: Double) -> Double {
        let sum = row.reduce(0) { $0 + areas[$1] }
        let largest = row.map { areas[$0] }.max() ?? 0, smallest = row.map { areas[$0] }.min() ?? 0
        guard sum > 0, smallest > 0 else { return .infinity }
        return max(side * side * largest / (sum * sum), sum * sum / (side * side * smallest))
    }

    /// Lays `row` along the shorter side of `free` and returns the space left over.
    private static func place(_ row: [Int], _ areas: [Double], in free: CGRect, order: [Int],
                              into result: inout [CGRect]) -> CGRect {
        let sum = row.reduce(0) { $0 + areas[$1] }
        if free.width >= free.height {
            // A column on the left; tiles stacked top to bottom.
            let width = sum / free.height
            var y = free.minY
            for position in row {
                let height = areas[position] / width
                result[order[position]] = CGRect(x: free.minX, y: y, width: width, height: height)
                y += height
            }
            return CGRect(x: free.minX + width, y: free.minY, width: free.width - width, height: free.height)
        } else {
            // A row along the top; tiles side by side.
            let height = sum / free.width
            var x = free.minX
            for position in row {
                let width = areas[position] / height
                result[order[position]] = CGRect(x: x, y: free.minY, width: width, height: height)
                x += width
            }
            return CGRect(x: free.minX, y: free.minY + height, width: free.width, height: free.height - height)
        }
    }
}
