import SwiftUI
import SweepCore

/// Performance: login items with a reversible Disable, a live monitor of the user's processes, and an honest
/// maintenance list. No "free up RAM": macOS manages memory, so the page shows memory pressure instead.
struct PerformanceView: View {
    @Bindable var model: PerformanceModel

    var body: some View {
        content
            .safeAreaBar(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    if let root = model.cleanup.fixtureRoot { FixtureBanner(root: root) }
                    if let message = model.message {
                        Banner(text: message, symbol: "info.circle", tint: SidebarItem.performance.accent) { model.dismissMessage() }
                    }
                }
            }
            .navigationTitle("Performance")
            .navigationSubtitle(model.cleanup.fixtureRoot == nil ? "" : "Test fixture")
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Show", selection: $model.tab) {
                        ForEach(PerformanceModel.Tab.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }
    }

    @ViewBuilder private var content: some View {
        switch model.tab {
        case .loginItems: LoginItemsTab(model: model).task { await model.loadAgents() }
        case .monitor: MonitorTab(model: model).task { await model.monitor() }
        case .maintenance: MaintenanceTab(model: model).task { await model.loadMaintenance() }
        }
    }
}

// MARK: - Login Items

private struct LoginItemsTab: View {
    let model: PerformanceModel
    @State private var confirming: PersistenceItem?

    var body: some View {
        Form {
            Section {
                if let agents = model.agents {
                    if agents.isEmpty {
                        Text("You have no launch agents of your own.").foregroundStyle(.readableSecondary)
                    }
                    ForEach(agents) { agent in
                        LabeledContent {
                            HStack(spacing: 10) {
                                if let signature = agent.signature { Chip(text: signature.title) }
                                Button("Disable…") { confirming = agent }
                            }
                        } label: {
                            Text(agent.name)
                            Text(agent.flags.first?.title ?? agent.owner ?? agent.program ?? agent.path)
                        }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            } header: {
                Text("Your launch agents")
            } footer: {
                Text("Disable unloads an agent and moves its file into Sweep's Disabled folder. Put it back from History.")
                    .foregroundStyle(.readableSecondary)
            }
            Section {
                if let items = model.systemItems {
                    ForEach(items) { item in
                        LabeledContent {
                            Text(item.enabled ? "On" : "Off").foregroundStyle(.readableSecondary)
                        } label: {
                            Text(item.name)
                            Text([item.type, item.developer].compactMap(\.self).joined(separator: " · "))
                        }
                    }
                } else {
                    LabeledContent {
                        Button("Read List") { Task { await model.loadSystemItems() } }
                            .disabled(model.helper.status != .enabled)
                    } label: {
                        Text("Login items managed by macOS")
                        Text(model.helper.status == .enabled ? "Read through Sweep's helper." : "Reading this list needs Sweep's helper (Maintenance).")
                    }
                }
                Button("Open Login Items & Extensions") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!)
                }
            } header: {
                Text("Managed by macOS")
            } footer: {
                Text("Apps add these themselves. Turn them on or off in System Settings.").foregroundStyle(.readableSecondary)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog(confirming.map { "Disable \($0.name)?" } ?? "", isPresented: Binding(
            get: { confirming != nil }, set: { if !$0 { confirming = nil } }), presenting: confirming) { agent in
            Button("Disable") { Task { await model.disable(agent) } }
            Button("Cancel", role: .cancel) {}
        } message: { agent in
            Text("\(agent.name) stops running at your next login. You can put it back from History."
                 + (model.cleanup.canMoveForReal ? "" : "\n\nThis is a dry run. \(SweepSettings.previewNote)"))
        }
    }
}

// MARK: - Monitor

private struct MonitorTab: View {
    let model: PerformanceModel
    @State private var quitting: NSRunningApplication?

    var body: some View {
        Form {
            Section {
                LabeledContent("Memory pressure") {
                    Text(model.pressure.map { $0.word.capitalized } ?? "…").foregroundStyle(model.pressure?.color ?? .secondary)
                }
                LabeledContent("Memory in use", readable: model.memoryFree.map { "\(100 - $0)%" } ?? "…")
                LabeledContent("Disk reads", readable: rate(model.diskRead))
                LabeledContent("Disk writes", readable: rate(model.diskWritten))
                LabeledContent("Up for", readable: model.uptime.map(Self.duration) ?? "…")
            } header: {
                Text("This Mac")
            } footer: {
                Text("macOS uses spare memory on purpose. Pressure, not use, says whether it's short. Disk figures count your own processes.")
                    .foregroundStyle(.readableSecondary)
            }
            Section("Using the most CPU") {
                ForEach(model.topCPU) { row in
                    LabeledContent(row.process.name) { Text(String(format: "%.1f%%", row.cpu)).monospacedDigit() }
                }
            }
            Section("Using the most memory") {
                ForEach(model.topMemory) { row in
                    LabeledContent(row.process.name) {
                        Text(Int64(clamping: row.process.memory).bytesText).monospacedDigit()
                    }
                }
            }
            Section {
                ForEach(model.apps, id: \.processIdentifier) { app in
                    LabeledContent(app.localizedName ?? "App \(app.processIdentifier)") {
                        Button("Force Quit…") { quitting = app }
                    }
                }
            } header: {
                Text("Open apps")
            } footer: {
                Text("Only your own processes are listed; others need administrator access. Force Quit loses anything unsaved in that app.")
                    .foregroundStyle(.readableSecondary)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog(quitting.map { "Force quit \($0.localizedName ?? "this app")?" } ?? "", isPresented: Binding(
            get: { quitting != nil }, set: { if !$0 { quitting = nil } }), presenting: quitting) { app in
            Button("Force Quit", role: .destructive) { model.forceQuit(app) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Anything you haven't saved in it is lost.")
        }
    }

    private func rate(_ bytes: Double?) -> String {
        bytes.map { Int64($0).bytesText + "/s" } ?? "…"
    }

    private static func duration(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.days, .hours, .minutes], width: .wide, maximumUnitCount: 2))
    }
}

// MARK: - Maintenance

private struct MaintenanceTab: View {
    let model: PerformanceModel
    @State private var confirming: PerformanceModel.Chore?

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    HStack {
                        if model.helper.status == .enabled || model.helper.status == .requiresApproval {
                            Button("Uninstall Helper") { Task { await model.helper.uninstall() } }
                        } else {
                            Button("Install Helper…") { model.helper.install() }
                        }
                    }
                } label: {
                    Text("Sweep's helper")
                    Text(model.helper.statusText)
                }
                if let problem = model.helper.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            } header: {
                Text("Helper")
            } footer: {
                Text("A small program that runs as administrator for the jobs below, and only those. It answers only Sweep, never uses the network, and quits after 30 seconds of quiet. macOS asks you to allow it in Login Items & Extensions.")
                    .foregroundStyle(.readableSecondary)
            }
            Section("Tasks") {
                ForEach(model.chores) { chore in
                    LabeledContent {
                        Button("Run…") { confirming = chore }
                    } label: {
                        Text(chore.title)
                        Text("\(chore.what) Helps when \(chore.when)")
                    }
                }
            }
            Section {
                if let snapshots = model.snapshots {
                    if snapshots.isEmpty { Text("No local snapshots on this disk.").foregroundStyle(.readableSecondary) }
                    ForEach(snapshots) { snapshot in
                        LabeledContent(snapshot.date) {
                            Button("Delete…") { Task { await model.deleteSnapshot(snapshot) } }
                        }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            } header: {
                Text("Time Machine local snapshots")
            } footer: {
                Text("macOS removes these by itself when space runs low.").foregroundStyle(.readableSecondary)
            }
            if let junk = model.systemJunk, !junk.isEmpty {
                Section {
                    ForEach(junk, id: \.title) { item in
                        LabeledContent(item.title) { Text(item.bytes.bytesText).monospacedDigit() }
                    }
                } header: {
                    Text("System junk")
                } footer: {
                    Text("Only the parts Sweep can read are counted. Clearing them needs the helper, and stays a dry run while Dry run is on.")
                        .foregroundStyle(.readableSecondary)
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog(confirming.map { "\($0.title)?" } ?? "", isPresented: Binding(
            get: { confirming != nil }, set: { if !$0 { confirming = nil } }), presenting: confirming) { chore in
            Button("Run") { Task { await model.run(chore) } }
            Button("Cancel", role: .cancel) {}
        } message: { chore in
            Text(chore.what + (SweepSettings.realRuns ? "" : "\n\nThis is a dry run: Sweep shows the exact command and changes nothing."))
        }
    }
}
