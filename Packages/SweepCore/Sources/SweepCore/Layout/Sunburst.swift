/// One arc of a sunburst: a node drawn in ring `depth` (1 = the innermost
/// ring) between two angles, in radians clockwise from 12 o'clock.
public struct SunburstSegment: Sendable {
    public let node: ScanNode
    public let depth: Int
    public let startAngle: Double
    public let endAngle: Double
}

/// Rings of arcs: the first ring is the root's children, each later ring the
/// children of the arc inside it. An arc's angle is proportional to its size.
public enum Sunburst {
    /// - Parameters:
    ///   - depth: how many rings to draw.
    ///   - minimumAngle: arcs thinner than this (radians) are left out, with
    ///     everything outside them, because they couldn't be seen anyway.
    public static func layout(_ root: ScanNode, depth: Int, minimumAngle: Double = 0.005) -> [SunburstSegment] {
        var segments: [SunburstSegment] = []
        func ring(_ parent: ScanNode, from start: Double, span: Double, level: Int) {
            guard level <= depth, parent.allocatedBytes > 0 else { return }
            var angle = start
            for child in parent.children {
                let childSpan = span * Double(child.allocatedBytes) / Double(parent.allocatedBytes)
                if childSpan >= minimumAngle {
                    segments.append(SunburstSegment(node: child, depth: level, startAngle: angle, endAngle: angle + childSpan))
                    ring(child, from: angle, span: childSpan, level: level + 1)
                }
                angle += childSpan
            }
        }
        ring(root, from: 0, span: 2 * .pi, level: 1)
        return segments
    }
}
