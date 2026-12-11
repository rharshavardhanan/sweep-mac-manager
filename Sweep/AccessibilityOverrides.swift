import SwiftUI

extension EnvironmentValues {
    /// Reduce Motion from System Settings or, in Debug builds, `-SweepReduceMotion YES` (for screenshots).
    @Entry var sweepReduceMotion = false
    /// Reduce Transparency the same way, or `-SweepReduceTransparency YES`.
    @Entry var sweepReduceTransparency = false
}

/// Combines each system accessibility setting with its Debug override, so every view reads one value.
struct AccessibilityOverrides: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        content
            .environment(\.sweepReduceMotion, reduceMotion || Self.debugFlag("SweepReduceMotion"))
            .environment(\.sweepReduceTransparency, reduceTransparency || Self.debugFlag("SweepReduceTransparency"))
    }

    private static func debugFlag(_ key: String) -> Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: key)
        #else
        false
        #endif
    }
}

extension View {
    /// The prominent glass button, or a solid one when Reduce Transparency is on.
    @ViewBuilder func prominentButton(solid: Bool) -> some View {
        if solid { buttonStyle(.borderedProminent) } else { buttonStyle(.glassProminent) }
    }
}

extension ShapeStyle where Self == Color {
    /// Secondary text that stays above 4.5:1 on Sweep's cards. macOS's secondary label color measures 3.9:1 on a
    /// light card, so light mode uses a darker gray (about 5.9:1); dark mode keeps the system color (about 5.5:1).
    static var readableSecondary: Color {
        Color(nsColor: NSColor(name: "readableSecondary") { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? .secondaryLabelColor : .black.withAlphaComponent(0.62)
        })
    }
}

extension LabeledContent where Label == Text, Content == Text {
    /// A row whose value is in `.readableSecondary`: the form's default grey falls just under 4.5:1 on some rows.
    init(_ title: String, readable value: String) {
        self.init { Text(value).foregroundStyle(.readableSecondary) } label: { Text(title) }
    }
}
