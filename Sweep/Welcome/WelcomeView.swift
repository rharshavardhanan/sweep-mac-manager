import SweepCore
import SwiftUI
import SystemConfiguration

/// First launch only: four short steps that end at a first scan.
/// 1. Hello: moving colour and one promise.
/// 2. Your Mac: real disk numbers, measured on the spot.
/// 3. Full Disk Access: the usual page, skipped when access is already on.
/// 4. Ready: a card with what's on, the one choice (updates), and Run Smart Care.
/// The step is remembered, because granting Full Disk Access makes macOS quit and reopen Sweep; the welcome picks up
/// where it was, sees the grant, and moves on. Every step can be skipped: there is no account and no forced step.
struct WelcomeView: View {
    enum Step: Int, CaseIterable {
        case hello, yourMac, access, ready
    }

    @Binding var access: FullDiskAccessStatus
    /// Called once, with true when the user chose Run Smart Care.
    let onFinish: (_ runSmartCare: Bool) -> Void
    @AppStorage(SweepSettings.welcomeStepKey) private var step = Step.hello
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            switch step {
            case .hello: HelloStep(next: advance).transition(stepTransition)
            case .yourMac: YourMacStep(next: advance).transition(stepTransition)
            case .access:
                FullDiskAccessView(status: $access, onNotNow: advance).transition(stepTransition)
            case .ready: ReadyStep(access: access, finish: onFinish).transition(stepTransition)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) { progress }
        .overlay(alignment: .topTrailing) {
            if step != .ready {
                Button("Skip Intro") { onFinish(false) }
                    .buttonStyle(.borderless)
                    .foregroundStyle(step == .hello ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                    .padding(20)
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .smooth(duration: 0.5), value: step)
        // Granted in System Settings while this is open (or before Sweep reopened): nothing left to ask.
        .onChange(of: access, initial: true) { _, now in
            if now == .granted, step == .access { step = .ready }
        }
    }

    /// The new step arrives from the right as the old one leaves to the left, both through a short blur.
    /// With Reduce Motion they only cross-fade.
    private var stepTransition: AnyTransition {
        reduceMotion ? .opacity : .asymmetric(insertion: AnyTransition(.blurReplace).combined(with: .offset(x: 56)),
                                              removal: AnyTransition(.blurReplace).combined(with: .offset(x: -56)))
    }

    private func advance() {
        var next = Step(rawValue: step.rawValue + 1) ?? .ready
        if next == .access, access == .granted { next = .ready }
        step = next
    }

    private var progress: some View {
        HStack(spacing: 8) {
            ForEach(Step.allCases, id: \.self) { item in
                Capsule()
                    .fill(step == .hello ? AnyShapeStyle(.white) : AnyShapeStyle(.tint))
                    .opacity(item == step ? 1 : 0.3)
                    .frame(width: item == step ? 22 : 7, height: 7)
            }
        }
        .padding(.bottom, 28)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(step.rawValue + 1) of \(Step.allCases.count)")
    }
}

// MARK: - 1. Hello

private struct HelloStep: View {
    let next: () -> Void
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            SweepGradient(moving: !reduceMotion)
                .ignoresSafeArea()
            VStack(spacing: 18) {
                Text("Sweep")
                    .font(.system(size: 88, weight: .bold, design: .rounded))
                    .tracking(-1.5)
                    .accessibilityAddTraits(.isHeader)
                    .entrance(shown, delay: 0)
                Text("Finds what's filling your Mac, and clears it with care.\nNothing leaves this Mac. Nothing is removed until you've looked.")
                    .font(.title2)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                    .frame(maxWidth: 620)
                    .entrance(shown, delay: 0.08)
                Button(action: next) {
                    Text("Get Started").padding(.horizontal, 12)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.extraLarge)
                .keyboardShortcut(.defaultAction)
                .padding(.top, 22)
                .entrance(shown, delay: 0.16)
                Text("Four short steps, under a minute.")
                    .font(.callout)
                    .opacity(0.85)
                    .entrance(shown, delay: 0.24)
            }
            .foregroundStyle(.white)
            .padding(48)
        }
        .environment(\.colorScheme, .dark)   // white type and dark glass over the colour, in either appearance
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)   // the colour runs up under the title bar
        .onAppear { shown = true }
    }
}

/// The opening's one authored motion: each line rises 12 points out of a blur, a beat after the one above.
/// With Reduce Motion everything is simply there.
private extension View {
    func entrance(_ shown: Bool, delay: Double) -> some View {
        modifier(Entrance(shown: shown, delay: delay))
    }
}

private struct Entrance: ViewModifier {
    let shown: Bool
    let delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let hidden = !shown && !reduceMotion
        content
            .opacity(hidden ? 0 : 1)
            .blur(radius: hidden ? 10 : 0)
            .offset(y: hidden ? 12 : 0)
            .animation(.spring(duration: 0.7, bounce: 0).delay(delay + 0.15), value: shown)
    }
}

/// Sweep's own colours, one per module (SidebarItem.accent), drifting slowly. Deepest in the middle, where the
/// words sit, so white type stays readable over it.
struct SweepGradient: View {
    var moving = true

    var body: some View {
        TimelineView(.animation(paused: !moving)) { context in
            let t = moving ? context.date.timeIntervalSinceReferenceDate : 0
            MeshGradient(width: 3, height: 3, points: points(t), colors: [
                .teal, .blue, .purple,
                .green, .indigo, .indigo,
                .orange, .purple, .blue,
            ])
            .overlay(Color.black.opacity(0.22))
        }
        .accessibilityHidden(true)
    }

    /// The four corners stay put; the edges and the middle wander on slow, unrelated cycles.
    private func points(_ t: Double) -> [SIMD2<Float>] {
        func wave(_ speed: Double, _ phase: Double) -> Float { Float(sin(t * speed + phase)) * 0.12 }
        return [
            [0, 0], [0.5 + wave(0.31, 0), 0], [1, 0],
            [0, 0.5 + wave(0.27, 1)], [0.5 + wave(0.23, 2), 0.5 + wave(0.19, 3)], [1, 0.5 + wave(0.29, 4)],
            [0, 1], [0.5 + wave(0.21, 5), 1], [1, 1],
        ]
    }
}

// MARK: - 2. Your Mac

/// The first little win: real numbers about this Mac in under a second, with no permission needed.
private struct YourMacStep: View {
    let next: () -> Void
    @State private var disk: (total: Int64, free: Int64)?
    @State private var filled = false

    var body: some View {
        VStack(spacing: 30) {
            VStack(spacing: 10) {
                Text("Here's your Mac right now")
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(caption)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 560)
            }
            if let disk {
                bar(disk)
            }
            Button(action: next) {
                Text("Continue").padding(.horizontal, 12)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.extraLarge)
            .keyboardShortcut(.defaultAction)
        }
        .padding(48)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey,
                                                                                .volumeAvailableCapacityForImportantUsageKey])
            if let total = values?.volumeTotalCapacity, let free = values?.volumeAvailableCapacityForImportantUsage {
                disk = (Int64(total), free)
            }
            try? await Task.sleep(for: .milliseconds(250))
            filled = true
        }
    }

    private var caption: String {
        guard let disk else { return "Sweep reads your disk's numbers without asking for anything." }
        let used = (disk.total - disk.free).formatted(.byteCount(style: .file))
        return "\(used) is in use. Next, Sweep can look inside it: caches, old downloads, leftovers from apps you deleted, and System Data."
    }

    private func bar(_ disk: (total: Int64, free: Int64)) -> some View {
        let usedShare = Double(disk.total - disk.free) / Double(max(disk.total, 1))
        return VStack(alignment: .leading, spacing: 12) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule()
                        .fill(LinearGradient(colors: [.indigo, .blue, .teal], startPoint: .leading, endPoint: .trailing))
                        .frame(width: proxy.size.width * (filled ? usedShare : 0))
                        .animation(.spring(duration: 1.1, bounce: 0), value: filled)
                }
            }
            .frame(height: 22)
            HStack {
                figure("Used", disk.total - disk.free)
                Spacer()
                figure("Free", disk.free)
                Spacer()
                figure("In all", disk.total)
            }
        }
        .frame(maxWidth: 560)
        .accessibilityElement(children: .combine)
    }

    private func figure(_ title: String, _ bytes: Int64) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(bytes.formatted(.byteCount(style: .file)))
                .font(.title2.weight(.semibold))
                .monospacedDigit()
            Text(title)
                .font(.callout)
                .foregroundStyle(.readableSecondary)
        }
    }
}

// MARK: - 4. Ready

/// The closing card: this Mac's name, what is switched on, the one real choice, and the first scan one click away.
private struct ReadyStep: View {
    let access: FullDiskAccessStatus
    let finish: (_ runSmartCare: Bool) -> Void

    var body: some View {
        VStack(spacing: 30) {
            VStack(spacing: 0) {
                ZStack(alignment: .bottomLeading) {
                    SweepGradient(moving: false)
                    Text("\(Self.macName) is ready")
                        .font(.title.bold())
                        .lineLimit(2)
                        .foregroundStyle(.white)
                        .accessibilityAddTraits(.isHeader)
                        .padding(22)
                }
                .frame(height: 132)
                VStack(spacing: 14) {
                    row("Full Disk Access", access == .granted ? "On" : "Off. Turn it on any time from the sidebar.")
                    Divider()
                    row("Dry run", SweepSettings.realRuns ? "Off. Cleanups really change files." : "On. Sweep shows what it would do and changes nothing.")
                    if AppUpdater.shared.isAvailable {
                        Divider()
                        UpdatesToggle()
                    }
                }
                .padding(22)
                .background(.background)
            }
            .frame(width: 520)
            .clipShape(.rect(cornerRadius: 16))
            .shadow(color: .black.opacity(0.18), radius: 24, y: 12)
            .accessibilityElement(children: .contain)

            HStack(spacing: 12) {
                Button("Explore on My Own") { finish(false) }
                    .controlSize(.extraLarge)
                Button { finish(true) } label: {
                    Text("Run Smart Care").padding(.horizontal, 8)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.extraLarge)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(48)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(title)
                .frame(width: 130, alignment: .leading)
            Text(value)
                .foregroundStyle(.readableSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    /// The name set in System Settings › General › Sharing, read locally (Host.current() can wait on the network).
    private static var macName: String {
        SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "This Mac"
    }
}

#if DEBUG
extension WelcomeView.Step {
    /// For `-SweepWelcome <name>`.
    init?(name: String) {
        guard let step = Self.allCases.first(where: { "\($0)" == name }) else { return nil }
        self = step
    }
}
#endif
