import SwiftUI
import SweepCore

/// Smart Care: one scan that runs every read-only check (the quick checks and the full disk scan Space Lens
/// and the Overview share), then one card per module with what it found. Nothing here changes a file:
/// each Run button says which phase brings it.
struct SmartCareView: View {
    let overview: OverviewModel
    let disk: SpaceLensModel
    let cleanup: CleanupModel
    let clutter: MyClutterModel
    let applications: ApplicationsModel
    /// Protection's own results: Smart Care runs its Quick malware check.
    let protection: ProtectionModel
    @Binding var selection: SidebarItem?
    /// Set by the menu bar's Run Smart Care: scan as soon as the page is showing.
    @Binding var startScan: Bool
    @Environment(\.sweepReduceMotion) private var reduceMotion
    @Environment(\.sweepReduceTransparency) private var reduceTransparency
    /// The one-button clean: opens the shared Review sheet with the safe items already ticked.
    @State private var reviewing = false
    #if DEBUG
    @State private var autoStarted = false
    #endif

    var body: some View {
        content
            .navigationTitle("Smart Care")
            .navigationSubtitle(subtitle)
            .toolbar {
                if disk.report != nil, !disk.isScanning {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Scan Again", systemImage: "arrow.clockwise", action: scan)
                            .labelStyle(.titleAndIcon)
                            .keyboardShortcut("r")
                    }
                }
            }
            .sheet(isPresented: $reviewing, onDismiss: { Task { await cleanup.finishRun() } }) {
                ReviewSheet(model: cleanup)
            }
            .task { await overview.refreshQuick() }
            .task {
                await clutter.loadIfNeeded(.largeOld)
                await clutter.loadIfNeeded(.duplicates)
            }
            .task {
                await applications.loadIfNeeded(.updates)
                await applications.loadIfNeeded(.leftovers)
                await applications.loadIfNeeded(.apps)
            }
            .onChange(of: startScan, initial: true) { _, start in
                guard start else { return }
                startScan = false
                if !disk.isScanning { scan() }
            }
            .onAppear {
                overview.startSampling()
                #if DEBUG
                // `-SweepSmartCare scan` starts a scan when the page opens, for verification screenshots.
                if !autoStarted, UserDefaults.standard.string(forKey: "SweepSmartCare") == "scan" {
                    autoStarted = true
                    scan()
                }
                #endif
            }
            .onDisappear { overview.stopSampling() }
    }

    @ViewBuilder private var content: some View {
        if disk.isScanning {
            scanning
        } else if let report = disk.report {
            results(report)
        } else {
            start
        }
    }

    private var subtitle: String {
        if disk.isScanning {
            return disk.progressFraction.map { "Scanning · \($0.formatted(.percent.precision(.fractionLength(0))))" } ?? "Scanning…"
        }
        if disk.report != nil, let finished = disk.finishedAt {
            return "Scanned at \(finished.formatted(date: .omitted, time: .shortened)). Nothing was changed."
        }
        return "One scan, read-only"
    }

    private func scan() {
        disk.scan()
        Task { await overview.refreshQuick() }
        Task { await cleanup.scan() }
        protection.checkMalware(.quick)
    }

    // MARK: Before a scan

    private var start: some View {
        VStack(spacing: 16) {
            ScanOrb(moving: false)
                .frame(width: 140, height: 140)
                .padding(.bottom, 8)
            Text("Check your whole Mac in one scan")
                .font(.title2.weight(.semibold))
            Text("Smart Care measures storage and junk, checks security and performance, and looks for clutter. It only reads: nothing is changed or removed.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.readableSecondary)
                .frame(maxWidth: 460)
            if case .failed(let message) = disk.phase {
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            } else if let note = disk.note {
                Text(note).font(.callout).foregroundStyle(.readableSecondary)
            }
            Button("Scan", systemImage: "sparkles", action: scan)
                .prominentButton(solid: reduceTransparency)
                .controlSize(.extraLarge)
                .keyboardShortcut("r")
                .padding(.top, 8)
            Text("Takes a minute or two")
                .font(.caption)
                .foregroundStyle(.readableSecondary)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: During a scan

    private var scanning: some View {
        VStack(spacing: 22) {
            ScanOrb(moving: true)
                .frame(width: 140, height: 140)
            VStack(spacing: 6) {
                Text(disk.progressStage)
                    .font(.title2.weight(.semibold))
                Text(disk.progressCounts)
                    .monospacedDigit()
                    .contentTransition(reduceMotion ? .identity : .numericText())
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: disk.progress)
                Text(disk.progressFolder)
                    .font(.callout.monospaced())
                    .foregroundStyle(.readableSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 520)
            }
            Group {
                if let fraction = disk.progressFraction {
                    ProgressView(value: fraction)
                } else {
                    ProgressView().progressViewStyle(.linear)
                }
            }
            .frame(width: 380)
            checklist
            Button("Cancel") { disk.cancel() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private struct Module: Identifiable {
        enum State { case waiting, done, later(Int) }
        let title: String
        let symbol: String
        let accent: Color
        let state: State
        var id: String { title }

        var stateText: String {
            switch state {
            case .waiting: "Checking"
            case .done: "Done"
            case .later(let phase): "Arrives in Phase \(phase)"
            }
        }
    }

    /// Each module is ticked as soon as its data has arrived.
    private var modules: [Module] {
        let quick: Module.State = overview.quick != nil ? .done : .waiting
        let disk: Module.State = self.disk.report != nil ? .done : .waiting
        return [
            Module(title: "Storage", symbol: "internaldrive", accent: SidebarItem.spaceLens.accent, state: disk),
            // Done once Cleanup's items are measured (its tool sizes may still be coming).
            Module(title: "Cleanup", symbol: SidebarItem.cleanup.systemImage, accent: SidebarItem.cleanup.accent,
                   state: cleanup.result != nil && cleanup.progress == nil ? .done : .waiting),
            Module(title: "Protection", symbol: SidebarItem.protection.systemImage, accent: SidebarItem.protection.accent,
                   state: protection.malwareSummary != nil && !protection.isCheckingMalware ? quick : .waiting),
            Module(title: "Performance", symbol: SidebarItem.performance.systemImage, accent: SidebarItem.performance.accent,
                   state: overview.memoryUsed.isEmpty ? .waiting : quick),
            Module(title: "My Clutter", symbol: SidebarItem.myClutter.systemImage, accent: SidebarItem.myClutter.accent,
                   state: ready(.largeOld, clutter.largeOld != nil)),
            Module(title: "Developer junk", symbol: "hammer", accent: SidebarItem.cleanup.accent, state: disk),
            Module(title: "Duplicates", symbol: "doc.on.doc", accent: SidebarItem.myClutter.accent,
                   state: ready(.duplicates, clutter.duplicates != nil)),
            Module(title: "Applications", symbol: SidebarItem.applications.systemImage, accent: SidebarItem.applications.accent,
                   state: applications.updateCount != nil && applications.orphans != nil
                       && !applications.busy.contains(.leftovers) ? .done : .waiting),
        ]
    }

    private func ready(_ tab: MyClutterModel.Tab, _ loaded: Bool) -> Module.State {
        loaded && !clutter.busy.contains(tab) ? .done : .waiting
    }

    private var checklist: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(modules) { module in
                HStack(spacing: 10) {
                    Image(systemName: module.symbol)
                        .foregroundStyle(module.accent)
                        .frame(width: 22)
                    Text(module.title)
                    Spacer(minLength: 24)
                    switch module.state {
                    case .waiting: ProgressView().controlSize(.small)
                    case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    case .later(let phase): Text("Arrives in Phase \(phase)").font(.caption).foregroundStyle(.readableSecondary)
                    }
                }
                .frame(height: 20)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(module.title)
                .accessibilityValue(module.stateText)
            }
        }
        .frame(width: 340)
        .padding(18)
        .background(.fill.quaternary, in: .rect(cornerRadius: 18, style: .continuous))
    }

    // MARK: After a scan

    /// The results read at a glance: the one-button clean and the disk on top, then one tile per module. Every tile
    /// is a button to its page; nothing here changes a file.
    private func results(_ report: DiskReport) -> some View {
        ScrollView {
            VStack(spacing: 14) {
                cleanHero
                // Six tiles: three across in a normal window, two when it's narrow.
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 14)], spacing: 14) {
                    storageTile(report)
                    protectionTile
                    performanceTile
                    clutterTile
                    developerTile(report)
                    applicationsTile
                }
            }
            .frame(maxWidth: 1_200)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
    }

    /// The big button: everything Sweep is sure about (caches, logs and leftovers that rebuild themselves), cleaned in
    /// one go. It opens the same Review sheet as the Cleanup page, so the user still sees the list before anything
    /// moves, and it all goes to the Trash (or is only previewed while Dry run is on).
    private var cleanHero: some View {
        let ticked = cleanup.selectedBytes
        let found = cleanup.result?.items.reduce(0) { $0 + $1.bytes } ?? 0
        return HStack(alignment: .center, spacing: 22) {
            ScanOrb(moving: cleanup.result == nil)
                .frame(width: 76, height: 76)
            VStack(alignment: .leading, spacing: 4) {
                if cleanup.result == nil {
                    Text("Looking for junk…").font(.title.bold())
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(ticked > 0 ? ticked.bytesText : "All clear")
                            .font(.system(size: 46, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(reduceMotion ? .identity : .numericText())
                        Text(ticked > 0 ? "of junk is ready to clean" : "no junk Sweep is sure about")
                            .font(.title3)
                            .foregroundStyle(.readableSecondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                }
                Text("Caches, logs and leftovers that apps rebuild on their own. You see the list first, and it all goes to the Trash.")
                    .foregroundStyle(.readableSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 16) {
                    if ticked > 0, !SweepSettings.realRuns {
                        Label(SweepSettings.previewNote, systemImage: "eye")
                            .foregroundStyle(.readableSecondary)
                    }
                    if found > ticked {
                        Button("Review all \(found.bytesText) in Cleanup") { selection = .cleanup }
                            .buttonStyle(.link)
                    }
                }
                .font(.callout)
                .padding(.top, 4)
            }
            Spacer(minLength: 0)
            Button { reviewing = true } label: {
                Label("Clean", systemImage: "sparkles")
                    .font(.title3.weight(.semibold))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 4)
            }
            .prominentButton(solid: reduceTransparency)
            .tint(SidebarItem.cleanup.accent)
            .controlSize(.extraLarge)
            .keyboardShortcut(.defaultAction)
            .disabled(ticked == 0 || cleanup.isScanning)
            .help("Review the ticked items, then move them to the Trash")
            .accessibilityLabel(ticked > 0 ? "Clean \(ticked.bytesText)" : "Clean")
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(.fill.quaternary, in: .rect(cornerRadius: 16, style: .continuous))
    }

    private func storageTile(_ report: DiskReport) -> some View {
        let capacity = report.container.capacity, free = report.container.free
        let used = capacity - free
        let fraction = capacity > 0 ? Double(used) / Double(capacity) : 0
        return ResultTile(symbol: "internaldrive", accent: SidebarItem.spaceLens.accent, title: "Storage",
                    value: used.bytesText, caption: "used of \(capacity.bytesText)",
                    detail: "\(free.bytesText) free. See what fills it in Space Lens.",
                    open: { selection = .spaceLens }) {
            CapacityBar(fraction: fraction, tint: SidebarItem.spaceLens.accent)
        }
    }

    @ViewBuilder private var protectionTile: some View {
        let security = overview.quick?.security
        let states = security.map { [$0.systemIntegrity, $0.gatekeeper, $0.fileVault, $0.firewall] } ?? []
        let on = states.count(where: { $0 == .on })
        let threats = protection.isCheckingMalware ? nil : protection.findings?.count
        ResultTile(symbol: SidebarItem.protection.systemImage, accent: SidebarItem.protection.accent, title: "Protection",
             value: threats.map { $0 == 0 ? "None" : $0.formatted() },
             caption: threats.map { $0 == 0 ? "known malware found" : $0 == 1 ? "threat to look at" : "threats to look at" }
                 ?? "Checking for malware",
             detail: states.isEmpty ? nil : on == 4 ? "All 4 macOS protections are on." : "\(on) of 4 macOS protections are on.",
             attention: (threats ?? 0) > 0 || (!states.isEmpty && on < 4),
             open: { selection = .protection })
    }

    @ViewBuilder private var performanceTile: some View {
        let used = overview.memoryUsed.last
        ResultTile(symbol: SidebarItem.performance.systemImage, accent: SidebarItem.performance.accent, title: "Performance",
             value: used.map { "\($0)%" }, caption: used == nil ? "Checking" : "memory in use",
             detail: overview.quick.map { "\($0.launchItems) background items start with your Mac." },
             open: { selection = .performance })
    }

    @ViewBuilder private var clutterTile: some View {
        let files = clutter.largeOld
        let total = files?.reduce(0) { $0 + $1.item.bytes } ?? 0
        let duplicates = clutter.duplicates.map { groups in
            groups.isEmpty ? "No duplicates."
                : "\((clutter.duplicatesBack ?? 0).bytesText) in \(groups.count == 1 ? "1 set" : "\(groups.count.formatted()) sets") of duplicates."
        }
        ResultTile(symbol: SidebarItem.myClutter.systemImage, accent: SidebarItem.myClutter.accent, title: "My Clutter",
             value: files.map { $0.isEmpty ? "None" : total.bytesText },
             caption: files == nil ? "Checking" : "in large, old files",
             detail: duplicates ?? "Files \(clutter.largeOldRule).",
             open: { selection = .myClutter })
    }

    private func developerTile(_ report: DiskReport) -> some View {
        let found = DeveloperJunk.measure(in: report.home)
        let total = found.reduce(0) { $0 + $1.bytes }
        return ResultTile(symbol: "hammer", accent: SidebarItem.cleanup.accent, title: "Developer junk",
                    value: found.isEmpty ? "None" : total.bytesText, caption: "in build and package caches",
                    detail: found.isEmpty ? nil : "In \(found.count) places. Each tool cleans its own cache; Cleanup shows the command.",
                    open: { selection = .cleanup })
    }

    @ViewBuilder private var applicationsTile: some View {
        let updates = applications.updateCount
        let unused = applications.unusedCount
        let notes = [updates.map { $0 == 0 ? "Up to date" : $0 == 1 ? "1 update" : "\($0) updates" },
                     unused.flatMap { $0 == 0 ? nil : "\($0) not opened for 6 months" }].compactMap(\.self)
        ResultTile(symbol: SidebarItem.applications.systemImage, accent: SidebarItem.applications.accent, title: "Applications",
             value: applications.apps.map { $0.count.formatted() }, caption: applications.apps == nil ? "Checking" : "apps",
             detail: notes.isEmpty ? nil : notes.joined(separator: " · ") + ".",
             open: { applications.tab = .apps; selection = .applications })
    }
}

/// One module at a glance: its number, what the number counts, one line more. The whole tile opens its page.
private struct ResultTile<Extra: View>: View {
    let symbol: String
    let accent: Color
    let title: String
    /// The big number, or nil while it is still being measured.
    let value: String?
    let caption: String
    var detail: String?
    /// Something here wants a look: the number turns orange.
    var attention = false
    let open: () -> Void
    @ViewBuilder var extra: Extra

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Image(systemName: symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(accent)
                        .frame(width: 34, height: 34)
                        .background(accent.opacity(0.16), in: .circle)
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.readableSecondary)
                    Spacer()
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.bottom, 14)
                Group {
                    if let value {
                        Text(value)
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(attention ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    } else {
                        ProgressView().controlSize(.small).frame(height: 41)
                    }
                }
                Text(caption)
                    .foregroundStyle(.readableSecondary)
                extra.padding(.top, 10)
                if let detail {
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(.readableSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 10)
                }
                Spacer(minLength: 0)
            }
            .padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(.rect(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(TileButtonStyle())
        .accessibilityLabel(title)
        .accessibilityValue([value ?? "Checking", caption, detail].compactMap(\.self).joined(separator: ", "))
        .accessibilityHint("Opens \(title)")
    }
}

extension ResultTile where Extra == EmptyView {
    init(symbol: String, accent: Color, title: String, value: String?, caption: String, detail: String? = nil,
         attention: Bool = false, open: @escaping () -> Void) {
        self.init(symbol: symbol, accent: accent, title: title, value: value, caption: caption, detail: detail,
                  attention: attention, open: open) { EmptyView() }
    }
}

/// A tile's surface: lifts a little under the pointer and gives under a press. Reduce Motion keeps it still and only
/// darkens the fill.
private struct TileButtonStyle: ButtonStyle {
    @Environment(\.sweepReduceMotion) private var reduceMotion
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let lifted = hovering && !configuration.isPressed
        configuration.label
            .background(hovering ? AnyShapeStyle(.fill.tertiary) : AnyShapeStyle(.fill.quaternary),
                        in: .rect(cornerRadius: 16, style: .continuous))
            .shadow(color: .black.opacity(lifted && !reduceMotion ? 0.10 : 0), radius: 12, y: 6)
            .scaleEffect(reduceMotion ? 1 : configuration.isPressed ? 0.98 : lifted ? 1.01 : 1)
            .animation(reduceMotion ? nil : .spring(duration: 0.25, bounce: 0.15), value: lifted)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
            .onHover { hovering = $0 }
    }
}

/// How full the disk is, as one rounded bar.
private struct CapacityBar: View {
    let fraction: Double
    let tint: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.fill.secondary)
                Capsule().fill(tint.gradient).frame(width: max(8, proxy.size.width * min(max(fraction, 0), 1)))
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}
