import SwiftUI

/// A small picture of the exact place to go: System Settings › Privacy & Security › Full Disk Access, with Sweep's
/// switch turning on. Drawn, not a screenshot, so it never shows another Mac's list of apps. With Reduce Motion the
/// switch is simply shown on.
struct FullDiskAccessIllustration: View {
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.left").font(.callout.weight(.semibold)).foregroundStyle(.tertiary)
                Text("Privacy & Security › Full Disk Access").font(.callout.weight(.semibold))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            Divider()
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 30, height: 30)
                Text("Sweep").font(.body.weight(.medium))
                Spacer()
                ZStack(alignment: on ? .trailing : .leading) {
                    Capsule().fill(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
                    Circle().fill(.white).shadow(color: .black.opacity(0.2), radius: 1, y: 1).padding(2)
                }
                .frame(width: 40, height: 24)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(on ? AnyShapeStyle(.tint.opacity(0.08)) : AnyShapeStyle(.clear))
        }
        .frame(width: 420)
        .background(.background, in: .rect(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator))
        .shadow(color: .black.opacity(0.08), radius: 10, y: 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("In System Settings, open Privacy & Security, then Full Disk Access, and turn on the switch next to Sweep.")
        .task {
            guard !reduceMotion else { on = true; return }
            // Off for a beat, then on, then a long look at it on: a slow loop that shows the one action needed.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.2))
                withAnimation(.spring(duration: 0.35, bounce: 0.2)) { on = true }
                try? await Task.sleep(for: .seconds(2.6))
                withAnimation(.easeOut(duration: 0.25)) { on = false }
            }
        }
    }
}
