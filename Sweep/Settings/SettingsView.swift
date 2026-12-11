import ServiceManagement
import SwiftUI
import SweepCore
import UniformTypeIdentifiers

/// Sweep › Settings: General, Scan, Safety, Network and Advanced. Every switch starts in its safe position:
/// Dry run on, permanent removal off, network features off, nothing at login.
struct SettingsView: View {
    let cleanup: CleanupModel
    @AppStorage("SweepSettingsTab") private var tab = Tab.general

    enum Tab: String, CaseIterable {
        case general, scan, safety, network, advanced
    }

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }.tag(Tab.general)
            ScanSettings().tabItem { Label("Scan", systemImage: "folder.badge.minus") }.tag(Tab.scan)
            SafetySettings(cleanup: cleanup).tabItem { Label("Safety", systemImage: "checkmark.shield") }.tag(Tab.safety)
            NetworkSettings().tabItem { Label("Network", systemImage: "network") }.tag(Tab.network)
            AdvancedSettings(cleanup: cleanup).tabItem { Label("Advanced", systemImage: "wrench.and.screwdriver") }.tag(Tab.advanced)
        }
        .frame(width: 560)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct GeneralSettings: View {
    @AppStorage(SweepSettings.menuBarKey) private var menuBar = true
    @AppStorage(SweepSettings.notificationsKey) private var notifications = true
    @AppStorage(SweepSettings.weeklyKey) private var weekly = false
    @AppStorage(SweepSettings.lowDiskKey) private var lowDiskGB = 10
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginProblem: String?

    var body: some View {
        Form {
            Section {
                Toggle("Show Sweep in the menu bar", isOn: $menuBar)
                Toggle(isOn: $openAtLogin) {
                    Text("Open Sweep at login")
                    Text(loginProblem ?? "Off unless you turn it on. macOS lists it under Login Items.")
                }
                .onChange(of: openAtLogin) { _, on in setOpenAtLogin(on) }
            }
            Section("Notifications") {
                Toggle("Allow Sweep's notifications", isOn: $notifications)
                Toggle(isOn: $weekly) {
                    Text("Remind me weekly to run Smart Care")
                    Text("While Sweep or its menu-bar item is running.")
                }
                .disabled(!notifications)
                .onChange(of: weekly) { WeeklyReminder.update() }
                Picker("Warn when free space drops below", selection: $lowDiskGB) {
                    ForEach([5, 10, 20, 50], id: \.self) { Text("\($0) GB").tag($0) }
                }
                .disabled(!notifications)
            }
        }
        .formStyle(.grouped)
    }

    private func setOpenAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginProblem = nil
        } catch {
            loginProblem = "Couldn't change it: \(error.localizedDescription)"
        }
        let enabled = SMAppService.mainApp.status == .enabled
        if enabled != openAtLogin { openAtLogin = enabled }
    }
}

private struct ScanSettings: View {
    @State private var excluded = SweepSettings.excluded
    @State private var selection: Set<String> = []
    @State private var choosing = false

    var body: some View {
        Form {
            Section {
                if excluded.isEmpty {
                    Text("No folders excluded.").foregroundStyle(.readableSecondary)
                } else {
                    List(excluded, id: \.self, selection: $selection) { path in
                        Label {
                            Text(path).lineLimit(1).truncationMode(.middle)
                        } icon: {
                            Image(systemName: "folder")
                        }
                    }
                    .frame(minHeight: 120)
                }
                HStack {
                    Button("Add Folder…") { choosing = true }
                    Button("Remove") {
                        save(excluded.filter { !selection.contains($0) })
                        selection = []
                    }
                    .disabled(selection.isEmpty)
                }
            } header: {
                Text("Excluded folders")
            } footer: {
                Text("Sweep never lists or removes anything in these folders, on any page. Space Lens still shows how much room they take. Cleanup rules look in your home folder; Space Lens and My Clutter scan any folder or disk you choose.")
                    .foregroundStyle(.readableSecondary)
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            save(Array(Set(excluded + urls.map(\.path))).sorted())
        }
    }

    private func save(_ paths: [String]) {
        UserDefaults.standard.set(paths, forKey: SweepSettings.excludedKey)
        excluded = paths
    }
}

private struct SafetySettings: View {
    let cleanup: CleanupModel
    @AppStorage(SweepSettings.dryRunKey) private var dryRun = true
    @AppStorage(SweepSettings.permanentKey) private var permanent = false
    @State private var confirmingReal = false
    @State private var confirmingPermanent = false
    @State private var typed = ""

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { dryRun }, set: { on in
                    if on { dryRun = true } else { typed = ""; confirmingReal = true }
                })) {
                    Text("Dry run")
                    Text(dryRunNote)
                }
            } footer: {
                Text("Every cleanup still checks each item again just before it acts, journals it first, and lists it in History.")
                    .foregroundStyle(.readableSecondary)
            }
            Section("Removal") {
                Picker("Removed items go", selection: Binding(get: { permanent }, set: { on in
                    if on { confirmingPermanent = true } else { permanent = false }
                })) {
                    Text("To the Trash, so you can put them back").tag(false)
                    Text("Away permanently, skipping the Trash").tag(true)
                }
                .pickerStyle(.radioGroup)
                if permanent {
                    Label("Items skip the Trash and can't be put back. Sweep asks a second time, with the total size, before every permanent removal.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
        .alert("Let Sweep change files on this Mac?", isPresented: $confirmingReal) {
            TextField("Type real", text: $typed)
            Button("Turn Off Dry Run", role: .destructive) { if typed.lowercased() == "real" { dryRun = false } }
            Button("Keep Dry Run", role: .cancel) {}
        } message: {
            Text("With Dry run off, cleanups move items to the Trash (or delete them, if you chose that), quarantine and Disable really move files, and the helper runs its commands. Type “real” to confirm.")
        }
        .confirmationDialog("Delete permanently instead of moving to the Trash?", isPresented: $confirmingPermanent) {
            Button("Delete Permanently", role: .destructive) { permanent = true }
        } message: {
            Text("Removed items won't be in the Trash, so neither you nor Sweep can put them back.")
        }
    }

    private var dryRunNote: String {
        #if DEBUG
        cleanup.fixtureRoot == nil
            ? "This Debug build always previews your Mac, whatever this switch says. In a test fixture, off means real runs there."
            : "Off: runs in this test fixture really move its files."
        #else
        dryRun ? "On: Sweep shows what it would do and changes nothing on your Mac." : "Off: cleanups really change files on your Mac."
        #endif
    }
}

private struct NetworkSettings: View {
    var body: some View {
        Form {
            Section {
                ForEach(NetworkGate.Feature.allCases, id: \.self) { feature in
                    NetworkToggle(feature: feature)
                }
                UpdatesToggle()
            } footer: {
                Text("Each starts off. With all of them off, Sweep never connects to the internet. It never uploads a file.")
                    .foregroundStyle(.readableSecondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct NetworkToggle: View {
    let feature: NetworkGate.Feature
    @AppStorage private var on: Bool

    init(feature: NetworkGate.Feature) {
        self.feature = feature
        _on = AppStorage(wrappedValue: false, ProtectionModel.key(feature))
    }

    var body: some View {
        Toggle(isOn: $on) {
            switch feature {
            case .sparkleFeeds:
                Text("Check apps' update feeds")
                Text("Reads the public Sparkle feed each app names, to list updates in Applications.")
            case .virusTotal:
                Text("Ask VirusTotal about threats")
                Text("Sends only a file's SHA-256 fingerprint, with your own API key (set in Protection › Security).")
            case .softwareUpdate:
                Text("Check for macOS updates")
                Text("Runs softwareupdate -l, which asks Apple's servers what's pending.")
            }
        }
    }
}

private struct AdvancedSettings: View {
    let cleanup: CleanupModel
    @State private var exportMessage: String?
    @State private var confirmingUninstall = false
    @State private var uninstallReport: [String]?

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    Button("Export Log…") { Task { await export() } }
                } label: {
                    Text("Sweep's log")
                    Text(exportMessage ?? "The last 7 days of Sweep's own messages. File paths stay hidden in them.")
                }
            } header: {
                Text("Diagnostics")
            }
            Section {
                LabeledContent {
                    Button("Uninstall Sweep…", role: .destructive) { confirmingUninstall = true }
                } label: {
                    Text("Uninstall Sweep completely")
                    Text("Removes the helper and the login item, and moves Sweep's data to the Trash. Then drag Sweep to the Trash.")
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Uninstall Sweep?", isPresented: $confirmingUninstall) {
            Button("Uninstall", role: .destructive) {
                Task { uninstallReport = await Uninstaller.run(cleanup: cleanup, helper: HelperClient()) }
            }
        } message: {
            Text("Sweep's History, its quarantine vault and its Disabled login items move to the Trash. Quarantined files stay unable to run.")
        }
        .alert("Uninstall", isPresented: Binding(get: { uninstallReport != nil }, set: { if !$0 { uninstallReport = nil } })) {
            Button("Quit Sweep") { NSApp.terminate(nil) }
            Button("Stay Open", role: .cancel) {}
        } message: {
            Text((uninstallReport ?? []).joined(separator: "\n"))
        }
    }

    private func export() async {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Sweep log.txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        exportMessage = await LogExport.write(to: url) ? "Saved to \(url.lastPathComponent)." : "Couldn't export the log."
    }
}

/// Writes Sweep's recent log, as `log show` prints it, to a file the user chose.
enum LogExport {
    static func write(to url: URL) async -> Bool {
        await Task.detached {
            guard FileManager.default.createFile(atPath: url.path, contents: nil),
                  let file = try? FileHandle(forWritingTo: url) else { return false }
            defer { try? file.close() }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
            process.arguments = ["show", "--predicate", "subsystem BEGINSWITH \"io.github.rharshavardhanan.Sweep\"", "--last", "7d", "--info", "--style", "compact"]
            process.standardOutput = file
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { return false }
            process.waitUntilExit()
            return process.terminationStatus == 0
        }.value
    }
}
