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

    private func results(_ report: DiskReport) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Grid(horizontalSpacing: 14, verticalSpacing: 14) {
                    GridRow { storageCard(report); cleanupCard }
                    GridRow { protectionCard; performanceCard }
                    GridRow { clutterCard; developerCard(report) }
                    GridRow { applicationsCard; Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]) }
                }
            }
            .frame(maxWidth: 1_320)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
    }

    private func storageCard(_ report: DiskReport) -> some View {
        let capacity = report.container.capacity, free = report.container.free
        return ResultCard(title: "Storage", symbol: "internaldrive", accent: SidebarItem.spaceLens.accent,
                          finding: "\((capacity - free).bytesText) used", detail: "\(free.bytesText) free of \(capacity.bytesText)",
                          action: "Open Space Lens", perform: { selection = .spaceLens }) {
            ForEach(DiskReport.SegmentKind.displayOrder.filter { report.segment($0) > 0 }, id: \.self) { kind in
                DetailRow(kind.title, report.segment(kind).bytesText)
            }
        }
    }

    /// Cleanup's own scan, the same numbers as the Cleanup page.
    @ViewBuilder private var cleanupCard: some View {
        let items = cleanup.result?.items ?? []
        let found = items.reduce(0) { $0 + $1.bytes }
        // One row per rule, largest first.
        let rules = Dictionary(grouping: items, by: \.rule.title).map { ($0.key, $0.value.reduce(0) { $0 + $1.bytes }) }
            .sorted { $0.1 > $1.1 }
        ResultCard(title: "Cleanup", symbol: SidebarItem.cleanup.systemImage, accent: SidebarItem.cleanup.accent,
                   finding: cleanup.result.map { "\($0.preselectedBytes.bytesText) ticked to clean" } ?? "Checking…",
                   detail: cleanup.result == nil ? nil : "\(found.bytesText) found in \(items.count.formatted()) items. The rest is for you to review.",
                   action: "Review in Cleanup", perform: { selection = .cleanup }) {
            ForEach(rules, id: \.0) { DetailRow($0.0, $0.1.bytesText) }
        }
    }

    @ViewBuilder private var protectionCard: some View {
        let security = overview.quick?.security
        let checks: [(String, SecurityStatus.State)] = security.map {
            [("System Integrity Protection", $0.systemIntegrity), ("Gatekeeper", $0.gatekeeper),
             ("FileVault disk encryption", $0.fileVault), ("Firewall", $0.firewall)]
        } ?? []
        let on = checks.count(where: { $0.1 == .on })
        let threats = protection.isCheckingMalware ? nil : protection.findings?.count
        ResultCard(title: "Protection", symbol: SidebarItem.protection.systemImage, accent: SidebarItem.protection.accent,
                   finding: threats.map { $0 == 0 ? "No known malware" : $0 == 1 ? "1 threat found" : "\($0) threats found" }
                       ?? (checks.isEmpty ? "Checking…" : "Checking for malware…"),
                   detail: checks.isEmpty ? nil : on == 4 ? "All 4 macOS protections on" : "\(on) of 4 macOS protections on",
                   action: "Review in Protection", perform: { selection = .protection }) {
            if let summary = protection.malwareSummary, !protection.isCheckingMalware {
                DetailRow("Quick malware check", "\(summary.scanned.formatted()) files")
            }
            ForEach(checks, id: \.0) { DetailRow($0.0, $0.1.word) }
        }
    }

    @ViewBuilder private var performanceCard: some View {
        let used = overview.memoryUsed.last
        let quick = overview.quick
        ResultCard(title: "Performance", symbol: SidebarItem.performance.systemImage, accent: SidebarItem.performance.accent,
                   finding: used.map { "\($0)% memory in use" } ?? "Checking…",
                   detail: quick.map { "\($0.launchItems) background items start with your Mac" },
                   action: "Review Login Items", perform: { selection = .performance }) {
            if let pressure = overview.pressure { DetailRow("Memory pressure", pressure.word.capitalized) }
            if let top = overview.topProcess {
                DetailRow("Busiest process", "\(top.name), \(top.cpuPercent.formatted(.number.precision(.fractionLength(0))))% CPU")
            }
            if let battery = quick?.battery {
                DetailRow("Battery maximum capacity", "\(battery.maximumCapacityPercent)%")
                DetailRow("Battery cycles", battery.designCycleCount.map { "\(battery.cycleCount) of \($0.formatted())" } ?? "\(battery.cycleCount)")
            }
            if let quick { DetailRow("Background items", quick.launchItems.formatted()) }
        }
    }

    /// The Applications page's own numbers.
    @ViewBuilder private var applicationsCard: some View {
        let orphans = applications.orphans
        ResultCard(title: "Applications", symbol: SidebarItem.applications.systemImage, accent: SidebarItem.applications.accent,
                   finding: applications.apps.map { "\($0.count) apps" } ?? "Checking…",
                   detail: applications.unusedCount.map { "\($0) not opened for 6 months" },
                   action: "Review Apps", perform: { applications.tab = .apps; selection = .applications }) {
            if let updates = applications.updateCount { DetailRow("Updates found", updates.formatted()) }
            if let orphans {
                DetailRow("Leftovers of deleted apps", orphans.isEmpty ? "None"
                          : "\(orphans.reduce(0) { $0 + $1.bytes }.bytesText) from \(orphans.count)")
            }
        }
    }

    @ViewBuilder private var clutterCard: some View {
        let files = clutter.largeOld
        let total = files?.reduce(0) { $0 + $1.item.bytes } ?? 0
        ResultCard(title: "My Clutter", symbol: SidebarItem.myClutter.systemImage, accent: SidebarItem.myClutter.accent,
                   finding: files.map { $0.isEmpty ? "No large, old files" : "\(total.bytesText) in large, old files" } ?? "Checking…",
                   detail: "Files \(clutter.largeOldRule)",
                   action: "Review Files", perform: { selection = .myClutter }) {
            if let files, !files.isEmpty {
                ForEach(files.prefix(5)) { DetailRow($0.item.name, $0.item.bytes.bytesText) }
            }
            if let groups = clutter.duplicates {
                DetailRow("Duplicates", groups.isEmpty ? "None found"
                          : "\((clutter.duplicatesBack ?? 0).bytesText) in \(groups.count.formatted()) sets")
            }
            if files?.isEmpty ?? false, clutter.duplicates?.isEmpty ?? false {
                Text("Nothing to review.").font(.callout).foregroundStyle(.readableSecondary)
            }
        }
    }

    private func developerCard(_ report: DiskReport) -> some View {
        let found = DeveloperJunk.measure(in: report.home)
        let total = found.reduce(0) { $0 + $1.bytes }
        return ResultCard(title: "Developer junk", symbol: "hammer", accent: SidebarItem.cleanup.accent,
                          finding: found.isEmpty ? "None found" : "\(total.bytesText) to review",
                          detail: found.isEmpty ? nil : "Build caches, simulators, package caches and models in \(found.count) places. Each tool cleans its own cache: Cleanup shows the command.",
                          action: "Open Cleanup", perform: { selection = .cleanup }) {
            ForEach(found, id: \.item.id) { DetailRow($0.item.title, $0.bytes.bytesText) }
        }
    }
}

/// One module's results: its main finding, a Review list of the details, and its action.
private struct ResultCard<Details: View>: View {
    let title: String
    let symbol: String
    let accent: Color
    let finding: String
    var detail: String?
    let action: String
    /// The phase that brings the action, or nil when it works today.
    var phase: Int?
    var perform: () -> Void = {}
    @ViewBuilder let details: Details
    @State private var expanded = startExpanded()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text(title)
            } icon: {
                Image(systemName: symbol).foregroundStyle(accent)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.readableSecondary)
            Text(finding)
                .font(.title2.weight(.semibold))
                .monospacedDigit()
            if let detail {
                Text(detail).font(.callout).foregroundStyle(.readableSecondary)
            }
            DisclosureGroup("Review", isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 6) { details }
                    .padding(.top, 6)
            }
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                Button(action, action: perform)
                    .disabled(phase != nil)
                if let phase {
                    Text("Arrives in Phase \(phase)").font(.caption).foregroundStyle(.readableSecondary)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.fill.quaternary, in: .rect(cornerRadius: 22, style: .continuous))
    }
}

/// Debug builds only: `-SweepSmartCareExpand YES` opens every Review list, for verification screenshots.
private func startExpanded() -> Bool {
    #if DEBUG
    UserDefaults.standard.bool(forKey: "SweepSmartCareExpand")
    #else
    false
    #endif
}

/// A name and its value on one line.
private struct DetailRow: View {
    let name: String
    let value: String

    init(_ name: String, _ value: String) {
        self.name = name
        self.value = value
    }

    var body: some View {
        HStack {
            Text(name).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 12)
            Text(value).monospacedDigit().foregroundStyle(.readableSecondary)
        }
        .font(.callout)
    }
}
