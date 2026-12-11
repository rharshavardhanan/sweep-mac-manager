import SwiftUI

/// Smart Care's orb: a soft mesh of blues that drifts while a scan runs. Smart Care scans are rare and
/// deliberate, so the orb may keep moving. Reduce Motion holds it still; Reduce Transparency makes it a solid fill.
struct ScanOrb: View {
    var moving: Bool
    @Environment(\.sweepReduceMotion) private var reduceMotion
    @Environment(\.sweepReduceTransparency) private var reduceTransparency

    var body: some View {
        Group {
            if reduceTransparency {
                Circle().fill(Color.accentColor)
            } else {
                PhaseAnimator(moving && !reduceMotion ? [0, 1, 2] : [0]) { phase in
                    MeshGradient(width: 3, height: 3, points: Self.points[phase], colors: Self.colors)
                } animation: { _ in
                    .easeInOut(duration: 2.2)
                }
                .clipShape(.circle)
            }
        }
        .accessibilityHidden(true)
    }

    private static let colors: [Color] = [
        .indigo, .blue, .cyan,
        .blue, .cyan, .blue,
        .purple, .indigo, .blue,
    ]

    /// Three arrangements of the mesh; the corners stay put and the middle points drift between them.
    private static let points: [[SIMD2<Float>]] = [
        [[0, 0], [0.5, 0], [1, 0], [0, 0.5], [0.5, 0.5], [1, 0.5], [0, 1], [0.5, 1], [1, 1]],
        [[0, 0], [0.3, 0], [1, 0], [0, 0.65], [0.65, 0.35], [1, 0.3], [0, 1], [0.7, 1], [1, 1]],
        [[0, 0], [0.7, 0], [1, 0], [0, 0.3], [0.35, 0.65], [1, 0.7], [0, 1], [0.3, 1], [1, 1]],
    ]
}
