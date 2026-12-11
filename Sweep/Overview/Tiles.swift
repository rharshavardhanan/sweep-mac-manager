import SwiftUI
import SweepCore

/// One Overview tile: a solid card with a header, its content and an optional note at the bottom.
/// Clicking it opens the sidebar page it summarizes. VoiceOver reads it as one button.
struct Tile<Content: View>: View {
    let title: String
    let symbol: String
    let opens: SidebarItem
    /// What VoiceOver reads after the title.
    let value: String
    var note: String?
    let action: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Label {
                    Text(title)
                } icon: {
                    Image(systemName: symbol).foregroundStyle(opens.accent)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.readableSecondary)
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                if let note {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.readableSecondary)
                        .lineLimit(1)
                }
            }
        }
        .buttonStyle(TileButtonStyle())
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .accessibilityHint("Opens \(opens.title)")
        .help("Open \(opens.title)")
    }
}

/// The card itself. Hover and press change the fill at once: a pointer crosses tiles too often for them to animate.
private struct TileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Card(configuration: configuration)
    }

    private struct Card: View {
        let configuration: Configuration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .padding(18)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(fill, in: .rect(cornerRadius: 22, style: .continuous))
                .contentShape(.rect(cornerRadius: 22, style: .continuous))
                .onHover { hovering = $0 }
        }

        private var fill: AnyShapeStyle {
            if configuration.isPressed { AnyShapeStyle(.fill.secondary) }
            else if hovering { AnyShapeStyle(.fill.tertiary) }
            else { AnyShapeStyle(.fill.quaternary) }
        }
    }
}

/// The tile's main figure, such as "245 GB". Rolls to a new value unless Reduce Motion is on.
struct TileValue: View {
    let text: String
    @Environment(\.sweepReduceMotion) private var reduceMotion

    var body: some View {
        Text(text)
            .font(.title.weight(.semibold))
            .monospacedDigit()
            .contentTransition(reduceMotion ? .identity : .numericText())
            .animation(.easeOut(duration: 0.15), value: text)
    }
}

/// The line under a tile's figure.
struct TileDetail: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.callout).foregroundStyle(.readableSecondary)
    }
}

/// Placeholder bars while a tile waits for its data. Pulses gently, or stays still with Reduce Motion.
struct Skeleton: View {
    var lines = 2
    @Environment(\.sweepReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            RoundedRectangle(cornerRadius: 6).frame(width: 110, height: 26)
            ForEach(0..<lines, id: \.self) { line in
                RoundedRectangle(cornerRadius: 4).frame(width: 170 - CGFloat(line) * 40, height: 11)
            }
        }
        .foregroundStyle(.fill.secondary)
        .phaseAnimator(reduceMotion ? [1.0] : [1.0, 0.45]) { bars, opacity in
            bars.opacity(opacity)
        } animation: { _ in
            .easeInOut(duration: 0.9)
        }
        .accessibilityHidden(true)
    }
}

/// A small rounded label, used for Developer junk's locations.
struct Chip: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption)
            .fixedSize()
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(.fill.tertiary, in: .capsule)
    }
}

extension SecurityStatus.State {
    var word: String {
        switch self {
        case .on: "On"
        case .off: "Off"
        case .unknown: "Unknown"
        }
    }

    var symbol: String {
        switch self {
        case .on: "checkmark.circle.fill"
        case .off: "exclamationmark.triangle.fill"
        case .unknown: "questionmark.circle"
        }
    }

    var color: Color {
        switch self {
        case .on: .green
        case .off: .orange
        case .unknown: .secondary
        }
    }
}

extension SystemLoad.Pressure {
    var word: String {
        switch self {
        case .normal: "normal"
        case .warning: "high"
        case .critical: "critical"
        }
    }

    var color: Color {
        switch self {
        case .normal: .green
        case .warning: .yellow
        case .critical: .red
        }
    }
}
