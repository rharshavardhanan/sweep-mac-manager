import SweepCore
import SwiftUI

/// Lays out the Overview's tiles in the bento grid: 4 columns on a wide window, 2 on a narrow one.
/// Each tile says how many cells it covers with `.bentoSpan(columns:rows:)`.
struct BentoLayout: Layout {
    var rowHeight: CGFloat = 148
    var gutter: CGFloat = 14

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // Asked for an ideal size, answer as if the page were just wide enough for 4 columns.
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 860
        return CGSize(width: width, height: frames(subviews, width: width).map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(subviews, width: bounds.width)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        BentoGrid.frames(subviews.map { $0[BentoSpanKey.self] }, width: width, rowHeight: rowHeight, gutter: gutter)
    }
}

private struct BentoSpanKey: LayoutValueKey {
    static let defaultValue = BentoSpan(columns: 1, rows: 1)
}

extension View {
    /// How many columns and rows of the bento grid this tile covers.
    func bentoSpan(columns: Int, rows: Int = 1) -> some View {
        layoutValue(key: BentoSpanKey.self, value: BentoSpan(columns: columns, rows: rows))
    }
}
