import AppKit
import SweepCore
import SwiftUI
import SystemConfiguration

/// Whether this launch opens with the welcome instead of the main window. Decided once, at launch.
enum Welcome {
    static let isPending: Bool = {
        #if DEBUG
        // `-SweepWelcome <step>` opens the welcome at that step, for its screenshots and UI test; `-SweepSelect` skips it.
        if let raw = UserDefaults.standard.string(forKey: "SweepWelcome"), let step = WelcomeView.Step(name: raw) {
            UserDefaults.standard.set(step.rawValue, forKey: SweepSettings.welcomeStepKey)
            return true
        }
        if UserDefaults.standard.string(forKey: "SweepSelect") != nil { return false }
        #endif
        return !UserDefaults.standard.bool(forKey: SweepSettings.welcomeDoneKey)
    }()

    /// Debug screenshots park the window off screen; the dimmed desktop would only flicker over the user's own screen.
    static var isSnapshot: Bool {
        #if DEBUG
        UserDefaults.standard.string(forKey: "SweepSnapshot") != nil
        #else
        false
        #endif
    }
}

/// What the welcome leaves for the main window, which it opens as it closes.
@MainActor
enum WelcomeHandoff {
    /// The user just went through (or skipped) the welcome: don't greet them with the Full Disk Access page again.
    static var justFinished = false
    /// They chose Run Smart Care on the last card.
    static var runSmartCare = false
}

/// First launch only, in its own borderless window. Nothing else opens: the desktop dims, an orb in Sweep's colours
/// grows out of the middle of the screen and opens into this card, and the dim lifts. Then six short steps:
/// hello, pictures of Sweep, this Mac's disk, the safety promises, Full Disk Access, and a ready card that ends at a
/// first scan. The step is remembered, because granting Full Disk Access makes macOS quit and reopen Sweep; the
/// welcome comes back at that step, sees the grant, and moves on. Every step can be skipped, and closing the window
/// counts as skipping: the main window always opens.
struct WelcomeView: View {
    enum Step: Int, CaseIterable {
        case hello, tour, yourMac, safety, access, ready
    }

    enum Arrival {
        case seed, orb, open, leaving
    }

    static let card = CGSize(width: 880, height: 600)

    @AppStorage(SweepSettings.welcomeStepKey) private var step = Step.hello
    @State private var access = FullDiskAccess.status()
    @State private var arrival = Arrival.seed
    @State private var finished = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        let full = arrival == .open || arrival == .leaving
        steps
            .frame(width: Self.card.width, height: Self.card.height)
            // The orb is this same card seen through a small round window, which then opens to the whole card.
            .mask {
                RoundedRectangle(cornerRadius: full ? 26 : 56, style: .continuous)
                    .frame(width: full ? Self.card.width : 112, height: full ? Self.card.height : 112)
            }
            .overlay {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 72, height: 72)
                    .opacity(arrival == .orb ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .scaleEffect(arrival == .seed ? 0.4 : arrival == .leaving ? 0.97 : 1)
            .opacity(arrival == .seed || arrival == .leaving ? 0 : 1)
            .compositingGroup()
            .shadow(color: .black.opacity(0.35), radius: 40, y: 18)
            .padding(56)
            .task { await arrive() }
            .onExitCommand { finish(runSmartCare: false) }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
                // ⌘W or a close from Mission Control: treat it as Skip, so the main window still opens.
                if (note.object as? NSWindow)?.identifier?.rawValue.contains("welcome") == true {
                    finish(runSmartCare: false, animated: false)
                }
            }
            #if DEBUG
            .task { await SelfSnapshot.runIfRequested() }
            #endif
    }

    private var steps: some View {
        ZStack {
            Rectangle().fill(.background)
            switch step {
            case .hello: HelloStep(revealed: arrival == .open, next: advance).transition(stepTransition)
            case .tour: TourStep(next: advance).transition(stepTransition)
            case .yourMac: YourMacStep(next: advance).transition(stepTransition)
            case .safety: SafetyStep(next: advance).transition(stepTransition)
            case .access: AccessStep(status: $access, next: advance).transition(stepTransition)
            case .ready: ReadyStep(access: access) { finish(runSmartCare: $0) }.transition(stepTransition)
            }
        }
        .overlay(alignment: .bottom) { progress }
        .overlay(alignment: .topTrailing) {
            if step != .ready {
                Button("Skip Intro") { finish(runSmartCare: false) }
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

    /// The opening. With Reduce Motion, when resuming at a later step, or for a Debug screenshot, the card just fades in.
    private func arrive() async {
        guard arrival == .seed else { return }
        guard !reduceMotion, step == .hello, !Welcome.isSnapshot else {
            withAnimation(.easeOut(duration: 0.25)) { arrival = .open }
            return
        }
        let backdrop = Backdrop(below: NSApp.windows.first { $0.identifier?.rawValue.contains("welcome") == true })
        withAnimation(.spring(duration: 0.55, bounce: 0.2)) { arrival = .orb }
        try? await Task.sleep(for: .milliseconds(800))
        withAnimation(.spring(duration: 0.9, bounce: 0.12)) { arrival = .open }
        try? await Task.sleep(for: .milliseconds(900))
        backdrop.lift()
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

    /// Marks the welcome done, opens the main window, and closes this one.
    private func finish(runSmartCare: Bool, animated: Bool = true) {
        guard !finished else { return }
        finished = true
        UserDefaults.standard.set(true, forKey: SweepSettings.welcomeDoneKey)
        WelcomeHandoff.justFinished = true
        WelcomeHandoff.runSmartCare = runSmartCare
        openWindow(id: "main")
        guard animated, !reduceMotion else {
            dismissWindow(id: "welcome")
            return
        }
        withAnimation(.easeOut(duration: 0.2)) { arrival = .leaving }
        Task {
            try? await Task.sleep(for: .milliseconds(220))
            dismissWindow(id: "welcome")
        }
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
        .padding(.bottom, 22)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(step.rawValue + 1) of \(Step.allCases.count)")
    }
}

// MARK: - Shared pieces

/// Each step's main button: Return presses it.
private struct NextButton: View {
    var title = "Continue"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).padding(.horizontal, 12)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.extraLarge)
        .keyboardShortcut(.defaultAction)
    }
}

/// A step's heading and one line under it.
private struct StepTitle: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(spacing: 8) {
            Text(title)
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 600)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Lines rise 12 points out of a blur, each a beat after the one above. With Reduce Motion everything is simply there.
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
            .animation(.spring(duration: 0.7, bounce: 0).delay(delay), value: shown)
    }
}

private extension View {
    func entrance(_ shown: Bool, delay: Double) -> some View {
        modifier(Entrance(shown: shown, delay: delay))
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

// MARK: - 1. Hello

private struct HelloStep: View {
    /// True once the orb has opened into the card; the words arrive after that.
    let revealed: Bool
    let next: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            SweepGradient(moving: !reduceMotion)
            VStack(spacing: 18) {
                Text("Sweep")
                    .font(.system(size: 88, weight: .bold, design: .rounded))
                    .tracking(-1.5)
                    .accessibilityAddTraits(.isHeader)
                    .entrance(revealed, delay: 0.1)
                Text("Finds what's filling your Mac, and clears it with care.\nNothing leaves this Mac. Nothing is removed until you've looked.")
                    .font(.title2)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                    .frame(maxWidth: 620)
                    .entrance(revealed, delay: 0.18)
                NextButton(title: "Get Started", action: next)
                    .padding(.top, 22)
                    .entrance(revealed, delay: 0.26)
                Text("A few short steps, about a minute.")
                    .font(.callout)
                    .opacity(0.85)
                    .entrance(revealed, delay: 0.34)
            }
            .foregroundStyle(.white)
            .padding(48)
        }
        .environment(\.colorScheme, .dark)   // white type and dark glass over the colour, in either appearance
    }
}

// MARK: - 2. Meet Sweep

/// Three real pictures of Sweep (taken from a test fixture, so they show no one's files), cycling slowly. Hovering
/// pauses it; the names underneath jump straight to a picture. With Reduce Motion nothing moves on its own.
private struct TourStep: View {
    let next: () -> Void

    private struct Slide {
        let image: String
        let name: String
        let text: String
    }

    private static let slides = [
        Slide(image: "TourSmartCare", name: "Smart Care",
              text: "One scan checks junk, clutter, apps, security and speed. One button cleans what's safe."),
        Slide(image: "TourSpaceLens", name: "Space Lens",
              text: "A map of everything on your disk, System Data included, so nothing stays a mystery."),
        Slide(image: "TourReview", name: "Review",
              text: "Every clean shows its list first. Items go to the Trash, and History can put them back."),
    ]

    @State private var index = 0
    @State private var zoomed = false
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 20) {
            StepTitle(title: "Meet Sweep", subtitle: "Everything a cleaner should do, nothing it shouldn't.")
            ZStack {
                ForEach(Self.slides.indices, id: \.self) { i in
                    if i == index {
                        Image(Self.slides[i].image)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .clipShape(.rect(cornerRadius: 10, style: .continuous))
                            .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
                            .scaleEffect(zoomed ? 1.04 : 1)
                            .transition(.opacity)
                            .accessibilityLabel("A picture of \(Self.slides[i].name)")
                    }
                }
            }
            .frame(height: 290)
            HStack(spacing: 8) {
                ForEach(Self.slides.indices, id: \.self) { i in
                    Button(Self.slides[i].name) { show(i) }
                        .buttonStyle(.bordered)
                        .tint(i == index ? .accentColor : nil)
                        .controlSize(.small)
                }
            }
            Text(Self.slides[index].text)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 520, minHeight: 36)
                .id(index)
                .transition(.opacity)
            NextButton(action: next)
        }
        .padding(.horizontal, 48)
        .padding(.top, 36)
        .padding(.bottom, 52)
        .onHover { hovering = $0 }
        .task(id: index) {
            zoomed = false
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 5)) { zoomed = true }
            try? await Task.sleep(for: .seconds(4.5))
            while hovering, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(300)) }
            if !Task.isCancelled { show((index + 1) % Self.slides.count) }
        }
    }

    private func show(_ i: Int) {
        withAnimation(.easeOut(duration: 0.5)) { index = i }
    }
}

// MARK: - 3. Your Mac

/// The first little win: real numbers about this Mac in under a second, with no permission needed.
private struct YourMacStep: View {
    let next: () -> Void
    @State private var disk: (total: Int64, free: Int64)?
    @State private var filled = false

    var body: some View {
        VStack(spacing: 30) {
            StepTitle(title: "Here's your Mac right now", subtitle: caption)
            if let disk {
                bar(disk)
            }
            NextButton(action: next)
        }
        .padding(48)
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
        return "\(used) is in use. Sweep can look inside it: caches, old downloads, leftovers from apps you deleted, and System Data."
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

// MARK: - 4. Safe by design

/// Why Sweep can be trusted with Full Disk Access, in five promises that arrive one after another.
private struct SafetyStep: View {
    let next: () -> Void
    @State private var shown = false

    private static let promises: [(symbol: String, color: Color, title: String, text: String)] = [
        ("arrow.uturn.backward.circle.fill", .green, "Trash first, always",
         "Cleaned files go to the Trash, and History can put any of them back."),
        ("eye.circle.fill", .blue, "Dry run until you say so",
         "Sweep shows what it would do and changes nothing until you turn Dry run off."),
        ("lock.circle.fill", .purple, "Hands off your private things",
         "Keychains, SSH keys, Photos, Mail, Messages and iCloud Drive are never touched."),
        ("wifi.slash", .teal, "Nothing leaves your Mac",
         "No account and no analytics. The internet is used only for features you switch on."),
        ("checkmark.shield.fill", .orange, "Threats are isolated, not deleted",
         "Anything suspicious goes into a quarantine you can restore from."),
    ]

    var body: some View {
        VStack(spacing: 26) {
            StepTitle(title: "Safe by design", subtitle: "Sweep can see a lot of your Mac. Here is what it promises to do with that.")
            VStack(alignment: .leading, spacing: 16) {
                ForEach(Array(Self.promises.enumerated()), id: \.offset) { i, promise in
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: promise.symbol)
                            .font(.title)
                            .foregroundStyle(promise.color)
                            .symbolEffect(.bounce, value: shown)
                            .frame(width: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(promise.title).font(.headline)
                            Text(promise.text).foregroundStyle(.readableSecondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .entrance(shown, delay: 0.1 + Double(i) * 0.09)
                }
            }
            .frame(maxWidth: 580, alignment: .leading)
            NextButton(action: next)
                .entrance(shown, delay: 0.6)
        }
        .padding(48)
        .onAppear { shown = true }
    }
}

// MARK: - 5. Full Disk Access

private struct AccessStep: View {
    @Binding var status: FullDiskAccessStatus
    let next: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 26) {
            StepTitle(title: "One switch to turn on",
                      subtitle: "Full Disk Access lets Sweep measure everything, including the folders macOS keeps private. It only reads; the promises still hold.")
            FullDiskAccessIllustration()
            HStack(spacing: 12) {
                Button("Not Now", action: next)
                    .controlSize(.extraLarge)
                Button("Open System Settings") {
                    if let url = FullDiskAccessView.settingsURL { openURL(url) }
                }
                .buttonStyle(.glassProminent)
                .controlSize(.extraLarge)
                .keyboardShortcut(.defaultAction)
            }
            Text("macOS then asks to reopen Sweep: choose Quit & Reopen, and the welcome carries on from here.")
                .font(.callout)
                .foregroundStyle(.readableSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 520)
        }
        .padding(48)
        .task { await FullDiskAccessView.watch($status) }
    }
}

// MARK: - 6. Ready

/// The closing card: this Mac's name over Sweep's colours, what is switched on, the one real choice, and the first
/// scan one click away.
private struct ReadyStep: View {
    let access: FullDiskAccessStatus
    let finish: (_ runSmartCare: Bool) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                SweepGradient(moving: false)
                Text("\(Self.macName) is ready")
                    .font(.largeTitle.bold())
                    .lineLimit(2)
                    .foregroundStyle(.white)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 48)
                    .padding(.bottom, 26)
            }
            .frame(height: 190)
            VStack(spacing: 14) {
                row("Full Disk Access", access == .granted ? "On" : "Off. Turn it on any time from the sidebar.")
                Divider()
                row("Dry run", SweepSettings.realRuns ? "Off. Cleanups really change files." : "On. Sweep shows what it would do and changes nothing.")
                if AppUpdater.shared.isAvailable {
                    Divider()
                    UpdatesToggle()
                }
            }
            .frame(maxWidth: 600)
            .padding(.top, 30)
            Spacer(minLength: 0)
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
            .padding(.bottom, 58)
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(title)
                .frame(width: 140, alignment: .leading)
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
