import SwiftUI
import SweepCore

/// A folder as rings: the open folder in the middle, its contents in the first ring, their
/// contents in the next, and so on. An arc's length is its share of the space.
struct SunburstDrawing: ChartDrawing {
    static let rings = 4

    private let folder: ScanNode
    private let center: CGPoint
    private let hole: CGFloat
    private let ringWidth: CGFloat
    private let segments: [SunburstSegment]

    init(folder: ScanNode, size: CGSize) {
        self.folder = folder
        center = CGPoint(x: size.width / 2, y: size.height / 2)
        let radius = max(0, min(size.width, size.height) / 2 - 4)
        hole = radius * 0.26
        ringWidth = (radius - hole) / CGFloat(Self.rings)
        segments = Sunburst.layout(folder, depth: Self.rings, minimumAngle: 0.004)
    }

    func hit(_ point: CGPoint) -> ChartHit? {
        let dx = point.x - center.x, dy = point.y - center.y
        let distance = hypot(dx, dy)
        if distance < hole { return .center }
        let depth = Int((distance - hole) / ringWidth) + 1
        guard depth <= Self.rings else { return nil }
        var angle = Double(atan2(dx, -dy))      // clockwise from 12 o'clock, like the layout
        if angle < 0 { angle += 2 * .pi }
        guard let index = segments.firstIndex(where: { $0.depth == depth && $0.startAngle <= angle && angle < $0.endAngle })
        else { return nil }
        // The layout lists a parent just before its children, so each ancestor is
        // the nearest earlier segment one ring further in.
        var chain = [segments[index].node]
        var wanted = depth - 1
        for segment in segments[..<index].reversed() where wanted >= 1 && segment.depth == wanted {
            chain.insert(segment.node, at: 0)
            wanted -= 1
        }
        return .item(chain)
    }

    func draw(in context: inout GraphicsContext, hovered: ScanNode?, selected: ScanNode?) {
        let strength = [0.5, 0.4, 0.32, 0.26]     // outer rings paler, so the eye starts in the middle
        var arcs: [Path] = []
        for segment in segments {
            let inner = hole + ringWidth * CGFloat(segment.depth - 1)
            let path = arc(from: segment.startAngle, to: segment.endAngle, inner: inner, outer: inner + ringWidth)
            let base = strength[min(segment.depth, strength.count) - 1]
            context.fill(path, with: .color(segment.node.tint.opacity(segment.node === hovered ? base + 0.22 : base)))
            arcs.append(path)
        }
        // Cut thin gaps between arcs so neighbours of the same color stay distinct.
        var cutter = context
        cutter.blendMode = .destinationOut
        for path in arcs { cutter.stroke(path, with: .color(.black), lineWidth: 1.5) }
        if let selected, let index = segments.firstIndex(where: { $0.node === selected }) {
            context.stroke(arcs[index], with: .color(.primary), lineWidth: 2)
        }

        let disc = Path(ellipseIn: CGRect(x: center.x - hole, y: center.y - hole, width: hole * 2, height: hole * 2))
        context.fill(disc, with: .color(Color(nsColor: .quaternaryLabelColor).opacity(0.5)))
        let shown = hovered ?? folder
        let name = fitted(shown.displayName, font: .headline, width: hole * 1.7, in: context)
        context.draw(name, at: CGPoint(x: center.x, y: center.y - 9))
        context.draw(Text(shown.allocatedBytes.bytesText).font(.callout).monospacedDigit().foregroundStyle(.secondary),
                     at: CGPoint(x: center.x, y: center.y + 11))
    }

    /// An arc of a ring, as a polygon fine enough to look round.
    private func arc(from start: Double, to end: Double, inner: CGFloat, outer: CGFloat) -> Path {
        let steps = max(2, Int((end - start) / 0.02) + 1)
        func point(_ radius: CGFloat, _ step: Int) -> CGPoint {
            let angle = start + (end - start) * Double(step) / Double(steps)
            return CGPoint(x: center.x + radius * CGFloat(sin(angle)), y: center.y - radius * CGFloat(cos(angle)))
        }
        var path = Path()
        path.move(to: point(outer, 0))
        for step in 1...steps { path.addLine(to: point(outer, step)) }
        for step in stride(from: steps, through: 0, by: -1) { path.addLine(to: point(inner, step)) }
        path.closeSubpath()
        return path
    }

    /// The name, shortened with "…" until it fits the middle circle.
    private func fitted(_ name: String, font: Font, width: CGFloat, in context: GraphicsContext) -> GraphicsContext.ResolvedText {
        var kept = name.count
        var text = context.resolve(Text(name).font(font))
        while text.measure(in: CGSize(width: CGFloat.infinity, height: .infinity)).width > width, kept > 1 {
            kept -= 1
            text = context.resolve(Text(name.prefix(kept) + "…").font(font))
        }
        return text
    }
}
