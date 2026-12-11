import Charts
import SwiftUI
import SweepCore

/// The first page: twelve tiles that sum up storage, junk, security and health. Every tile only reads;
/// clicking one opens its page. The Scan button starts the full disk scan Space Lens shares.
struct OverviewView: View {
    let model: OverviewModel
    let spaceLens: SpaceLensModel
    let cleanup: CleanupModel
    /// My Clutter's own results, so the tiles and its tabs show the same numbers.
    let clutter: MyClutterModel
    /// Applications' own results, likewise.
    let applications: ApplicationsModel
    /// Protection's results, for the Security tile's malware line.
    let protection: ProtectionModel
    @Binding var selection: SidebarItem?
    @Environment(\.sweepReduceTransparency) private var reduceTransparency

    var body: some View {
        ScrollView {
            BentoLayout {
                storage.bentoSpan(columns: 2, rows: 2)
                security.bentoSpan(columns: 2)
                memory.bentoSpan(columns: 2)
                reclaimable.bentoSpan(columns: 2)
                battery
                trash
                developerJunk.bentoSpan(columns: 2)
                largeOld.bentoSpan(columns: 2)
                backgroundItems
                lastCleanup
                duplicates
                apps
            }
            .frame(maxWidth: 1_320)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Overview")
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItem(placement: .primaryAction) { scanButton.labelStyle(.titleAndIcon) }
        }
        .task { await model.refreshQuick() }
        // Cleanup's own scan fills the Reclaimable tile, and the Cleanup page is ready when opened.
        .task { await cleanup.scanIfNeeded() }
        .task {
            await clutter.loadIfNeeded(.largeOld)
            await clutter.loadIfNeeded(.duplicates)
        }
        .task {
            await applications.loadIfNeeded(.updates)
            await applications.loadIfNeeded(.apps)
        }
        .onAppear {
            model.startSampling()
            #if DEBUG
            spaceLens.startIfRequested()
            #endif
        }
        .onDisappear { model.stopSampling() }
    }

    // MARK: Header

    private var subtitle: String {
        if spaceLens.isScanning {
            guard let fraction = spaceLens.progressFraction else { return "Scanning…" }
            return "Scanning · \(fraction.formatted(.percent.precision(.fractionLength(0))))"
        }
        if let finished = spaceLens.finishedAt, spaceLens.report != nil {
            return "Disk scanned \(finished.formatted(date: .omitted, time: .shortened))"
        }
        return "Scan the disk to see what's using it"
    }

    @ViewBuilder private var scanButton: some View {
        if spaceLens.isScanning {
            Button("Stop Scan", systemImage: "stop.fill") { spaceLens.cancel() }
                .keyboardShortcut(.cancelAction)
                .help("Stop the scan. Nothing has been changed.")
        } else {
            Button("Scan", systemImage: "magnifyingglass") { spaceLens.scan() }
                .prominentButton(solid: reduceTransparency)
                .keyboardShortcut("r")
                .help("Scan the whole disk, read-only")
        }
    }

    // MARK: Tiles

    private func open(_ item: SidebarItem) -> () -> Void { { selection = item } }

    private var quick: OverviewModel.Quick? { model.quick }

    @ViewBuilder private var storage: some View {
        let ring = spaceLens.report.map(StorageRing.init(report:)) ?? StorageRing(quick: quick)
        Tile(title: "Storage", symbol: "internaldrive", opens: .spaceLens, value: ring?.spokenValue ?? "Loading",
             note: spaceLens.report != nil ? nil : spaceLens.isScanning ? "Splits by kind when the scan finishes" : "Scan to split used space by kind", action: open(.spaceLens)) {
            if let ring { ring } else { Skeleton(lines: 4) }
        }
    }

    @ViewBuilder private var security: some View {
        let checks: [(String, SecurityStatus.State)] = quick.map {
            [("System Integrity", $0.security.systemIntegrity), ("Gatekeeper", $0.security.gatekeeper),
             ("FileVault", $0.security.fileVault), ("Firewall", $0.security.firewall)]
        } ?? []
        let on = checks.count(where: { $0.1 == .on })
        let xprotect = quick?.security.xprotectVersion.map { "XProtect \($0) · " } ?? ""
        Tile(title: "Security", symbol: "checkmark.shield", opens: .protection,
             value: checks.isEmpty ? "Loading" : "\(on) of 4 protections on. "
                + checks.map { "\($0.0) \($0.1.word)" }.joined(separator: ", "),
             note: xprotect + malwareNote, action: open(.protection)) {
            if checks.isEmpty {
                Skeleton()
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    TileDetail(on == 4 ? "All 4 protections are on" : "\(on) of 4 protections are on")
                    Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
                        GridRow { check(checks[0]); check(checks[1]) }
                        GridRow { check(checks[2]); check(checks[3]) }
                    }
                }
            }
        }
    }

    private var malwareNote: String {
        if protection.isCheckingMalware { return "Checking for malware" }
        guard let findings = protection.findings, protection.malwareSummary != nil else { return "Malware Check not run yet" }
        return findings.isEmpty ? "No known malware" : findings.count == 1 ? "1 threat found" : "\(findings.count) threats found"
    }

    private func check(_ item: (String, SecurityStatus.State)) -> some View {
        Label {
            Text(item.0)
        } icon: {
            Image(systemName: item.1.symbol).foregroundStyle(item.1.color)
        }
        .font(.callout)
    }

    @ViewBuilder private var memory: some View {
        let used = model.memoryUsed.last
        let top = model.topProcess.map { "Busiest: \($0.name), \($0.cpuPercent.formatted(.number.precision(.fractionLength(0))))% CPU" }
        Tile(title: "Memory & CPU", symbol: "memorychip", opens: .performance,
             value: used.map { "\($0)% memory in use, pressure \(model.pressure?.word ?? "unknown"). \(top ?? "")" } ?? "Loading",
             note: top, action: open(.performance)) {
            if let used {
                HStack(alignment: .bottom, spacing: 20) {
                    VStack(alignment: .leading, spacing: 4) {
                        TileValue(text: "\(used)%")
                        HStack(spacing: 6) {
                            Circle().fill(model.pressure?.color ?? .secondary).frame(width: 8, height: 8)
                            TileDetail("Pressure \(model.pressure?.word ?? "unknown")")
                        }
                    }
                    .fixedSize()
                    // The newest sample sits at the right edge, like Activity Monitor, and older ones scroll left.
                    let start = OverviewModel.samplesKept - model.memoryUsed.count
                    Chart(Array(model.memoryUsed.enumerated()), id: \.offset) { sample in
                        AreaMark(x: .value("Sample", start + sample.offset), y: .value("In use", sample.element))
                            .foregroundStyle(.linearGradient(colors: [.orange.opacity(0.35), .orange.opacity(0.05)],
                                                             startPoint: .top, endPoint: .bottom))
                        LineMark(x: .value("Sample", start + sample.offset), y: .value("In use", sample.element))
                            .foregroundStyle(.orange)
                        if sample.offset == model.memoryUsed.count - 1 {
                            PointMark(x: .value("Sample", start + sample.offset), y: .value("In use", sample.element))
                                .foregroundStyle(.orange)
                                .symbolSize(30)
                        }
                    }
                    .chartXScale(domain: 0...(OverviewModel.samplesKept - 1))
                    .chartYScale(domain: 0...100)
                    .chartXAxis(.hidden)
                    .chartYAxis(.hidden)
                    .frame(maxHeight: 56)
                    .accessibilityHidden(true)
                }
            } else {
                Skeleton()
            }
        }
    }

    /// Cleanup's own scan: what it ticks (safe, app closed) as the headline, everything it found as the detail.
    @ViewBuilder private var reclaimable: some View {
        let result = cleanup.result
        let ticked = result?.preselectedBytes ?? 0
        let found = result?.items.reduce(0) { $0 + $1.bytes } ?? 0
        Tile(title: "Reclaimable junk", symbol: "bubbles.and.sparkles", opens: .cleanup,
             value: result.map { "\(ticked.bytesText) ticked to clean, \(found.bytesText) found in \($0.items.count) items" }
                 ?? "Checking", action: open(.cleanup)) {
            if let result {
                VStack(alignment: .leading, spacing: 4) {
                    TileValue(text: ticked.bytesText)
                    TileDetail("ticked to clean · \(found.bytesText) found in \(result.items.count.formatted()) items")
                        .lineLimit(1)
                }
            } else if let problem = cleanup.problem {
                TileDetail(problem)
            } else {
                Skeleton()
            }
        }
    }

    @ViewBuilder private var battery: some View {
        Tile(title: "Battery", symbol: "battery.100percent", opens: .performance,
             value: batteryValue, action: open(.performance)) {
            if let quick {
                if let battery = quick.battery {
                    VStack(alignment: .leading, spacing: 4) {
                        TileValue(text: "\(battery.maximumCapacityPercent)%")
                        TileDetail(battery.designCycleCount.map { "\(battery.cycleCount) of \($0.formatted()) cycles" }
                                   ?? "\(battery.cycleCount) cycles")
                    }
                } else {
                    TileDetail("This Mac has no battery.")
                }
            } else {
                Skeleton()
            }
        }
    }

    private var batteryValue: String {
        guard let quick else { return "Loading" }
        guard let battery = quick.battery else { return "No battery" }
        return "Maximum capacity \(battery.maximumCapacityPercent)%, \(battery.cycleCount) cycles"
    }

    @ViewBuilder private var trash: some View {
        let node = quick?.trash
        Tile(title: "Trash", symbol: "trash", opens: .cleanup,
             value: node.map { "\($0.allocatedBytes.bytesText), \($0.itemCount) items" } ?? "Loading",
             note: "Empty it from the Finder", action: open(.cleanup)) {
            if let quick {
                if let node = quick.trash, node.kind != .unreadable {
                    VStack(alignment: .leading, spacing: 4) {
                        TileValue(text: node.itemCount == 0 ? "Empty" : node.allocatedBytes.bytesText)
                        if node.itemCount > 0 { TileDetail(node.itemCount == 1 ? "1 item" : "\(node.itemCount.formatted()) items") }
                    }
                } else {
                    TileDetail("Sweep can't read the Trash without Full Disk Access.")
                }
            } else {
                Skeleton()
            }
        }
    }

    @ViewBuilder private var developerJunk: some View {
        let found = spaceLens.report.map { DeveloperJunk.measure(in: $0.home) }
        let total = found?.reduce(0) { $0 + $1.bytes } ?? 0
        Tile(title: "Developer junk", symbol: "hammer", opens: .cleanup,
             value: found.map { $0.isEmpty ? "None found" : "\(total.bytesText) in \($0.count) places" } ?? "Not measured yet",
             note: "Each tool's own command is in Cleanup", action: open(.cleanup)) {
            if let found {
                if found.isEmpty {
                    TileDetail("No build caches or downloaded models found.")
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        TileValue(text: total.bytesText)
                        // As many chips as fit whole, largest first.
                        ViewThatFits(in: .horizontal) {
                            chips(found.prefix(4))
                            chips(found.prefix(3))
                            chips(found.prefix(2))
                            chips(found.prefix(1))
                        }
                    }
                }
            } else if spaceLens.isScanning {
                Skeleton()
            } else {
                TileDetail("Scan to measure Xcode, simulators, package caches and models.")
            }
        }
    }

    private func chips(_ found: ArraySlice<(item: DeveloperJunk, bytes: Int64)>) -> some View {
        HStack(spacing: 6) {
            ForEach(found, id: \.item.id) { Chip(text: "\($0.item.title) \($0.bytes.bytesText)") }
        }
    }

    @ViewBuilder private var largeOld: some View {
        let files = clutter.busy.contains(.largeOld) ? nil : clutter.largeOld
        let total = files?.reduce(0) { $0 + $1.item.bytes } ?? 0
        Tile(title: "Large & old files", symbol: "doc.badge.clock", opens: .myClutter,
             value: files.map { $0.isEmpty ? "None found" : "\(total.bytesText) in \($0.count) files" } ?? "Loading",
             action: openClutter(.largeOld)) {
            if let files {
                if files.isEmpty {
                    TileDetail("No files \(clutter.largeOldRule).")
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        TileValue(text: total.bytesText)
                        TileDetail("\(files.count) \(files.count == 1 ? "file" : "files") \(clutter.largeOldRule)")
                        Text(files.prefix(2).map(\.item.name).joined(separator: ", "))
                            .font(.caption)
                            .foregroundStyle(.readableSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            } else {
                Skeleton()
            }
        }
    }

    @ViewBuilder private var duplicates: some View {
        let groups = clutter.busy.contains(.duplicates) ? nil : clutter.duplicates
        let back = clutter.duplicatesBack ?? 0
        Tile(title: "Duplicates", symbol: "doc.on.doc", opens: .myClutter,
             value: groups.map { $0.isEmpty ? "None found" : "\(back.bytesText) in \($0.count) sets of copies" } ?? "Loading",
             action: openClutter(.duplicates)) {
            if let groups {
                if groups.isEmpty {
                    TileDetail("No identical files in your folders.")
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        TileValue(text: back.bytesText)
                        TileDetail("back if you keep one copy of each of \(groups.count.formatted()) sets")
                    }
                }
            } else {
                Skeleton()
            }
        }
    }

    private func openClutter(_ tab: MyClutterModel.Tab) -> () -> Void {
        { clutter.tab = tab; selection = .myClutter }
    }

    @ViewBuilder private var backgroundItems: some View {
        Tile(title: "Background items", symbol: "gearshape.2", opens: .performance,
             value: quick.map { "\($0.launchItems) items start with your Mac" } ?? "Loading",
             note: "Review and disable in Performance", action: open(.performance)) {
            if let quick {
                VStack(alignment: .leading, spacing: 4) {
                    TileValue(text: quick.launchItems.formatted())
                    TileDetail("start with your Mac")
                }
            } else {
                Skeleton()
            }
        }
    }

    @ViewBuilder private var lastCleanup: some View {
        let last = quick?.lastCleanup
        Tile(title: "Last cleanup", symbol: "clock.arrow.circlepath", opens: .history,
             value: quick == nil ? "Loading" : last.map { "\($0.date.formatted(.relative(presentation: .named))), \($0.bytes.bytesText)" }
                ?? "No cleanups yet",
             action: open(.history)) {
            if let quick {
                if let last = quick.lastCleanup {
                    VStack(alignment: .leading, spacing: 4) {
                        TileValue(text: last.bytes.bytesText)
                        TileDetail("\(last.items) items, \(last.date.formatted(.relative(presentation: .named)))")
                    }
                } else {
                    TileDetail("No cleanups yet. Every one will be listed in History, with Restore.")
                }
            } else {
                Skeleton()
            }
        }
    }

    /// The Applications page's own numbers: apps, unused for 6 months, updates found.
    @ViewBuilder private var apps: some View {
        let count = applications.apps?.count, unused = applications.unusedCount, updates = applications.updateCount
        Tile(title: "Apps", symbol: SidebarItem.applications.systemImage, opens: .applications,
             value: count.map { "\($0) apps, \(unused ?? 0) not opened for 6 months, \(updates.map(String.init) ?? "some") updates" } ?? "Loading",
             action: { applications.tab = .apps; applications.unusedMonths = 6; selection = .applications }) {
            if let count {
                VStack(alignment: .leading, spacing: 4) {
                    TileValue(text: count.formatted())
                    TileDetail("apps · \(unused ?? 0) not opened for 6 months")
                    if let updates { TileDetail(updates == 1 ? "1 update" : "\(updates) updates") }
                }
            } else {
                Skeleton()
            }
        }
    }
}
