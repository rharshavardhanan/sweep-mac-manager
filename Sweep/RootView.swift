import SwiftUI
import SweepCore

/// Chooses between the first-run welcome, FDA onboarding and the main window, and re-checks access whenever Sweep comes to the front.
struct RootView: View {
    @State private var selection: SidebarItem? = .overview
    @State private var access: FullDiskAccessStatus = FullDiskAccess.status()
    @State private var showOnboarding = FullDiskAccess.status() != .granted
    @State private var showWelcome = !UserDefaults.standard.bool(forKey: SweepSettings.welcomeDoneKey)
    /// Kept here so a finished map survives switching to another sidebar page and back.
    @State private var spaceLens = SpaceLensModel()
    @State private var overview = OverviewModel()
    @State private var cleanup: CleanupModel
    /// Shares Cleanup's place (the real Mac or the same fixture) and journal, so History covers both pages.
    @State private var clutter: MyClutterModel
    /// Shares Cleanup's place and journal too.
    @State private var applications: ApplicationsModel
    /// Shares Cleanup's place and journal too, so quarantined files show in History and Quarantine.
    @State private var protection: ProtectionModel
    @State private var performance: PerformanceModel
    /// Set by the menu bar's Run Smart Care; Smart Care starts its scan and clears it.
    @State private var startSmartCare = false
    @Environment(\.scenePhase) private var scenePhase

    /// `cleanup` is made by the app, so Settings (Uninstall, Dry run) works in the same place as the pages.
    init(cleanup: CleanupModel) {
        _cleanup = State(initialValue: cleanup)
        _clutter = State(initialValue: MyClutterModel(cleanup: cleanup))
        _applications = State(initialValue: ApplicationsModel(cleanup: cleanup))
        _protection = State(initialValue: ProtectionModel(cleanup: cleanup))
        _performance = State(initialValue: PerformanceModel(cleanup: cleanup))
        #if DEBUG
        // Debug builds only: `-SweepSelect <case name>` opens that sidebar page and skips onboarding, for verification screenshots.
        if let raw = UserDefaults.standard.string(forKey: "SweepSelect"), let item = SidebarItem(rawValue: raw) {
            _selection = State(initialValue: item)
            _showOnboarding = State(initialValue: false)
            _showWelcome = State(initialValue: false)
        }
        // `-SweepWelcome <hello|yourMac|access|ready>` shows the welcome at that step, for its screenshots.
        if let raw = UserDefaults.standard.string(forKey: "SweepWelcome"), let step = WelcomeView.Step(name: raw) {
            UserDefaults.standard.set(step.rawValue, forKey: SweepSettings.welcomeStepKey)
            _showWelcome = State(initialValue: true)
        }
        #endif
    }

    var body: some View {
        Group {
            if showWelcome {
                WelcomeView(access: $access) { runSmartCare in
                    UserDefaults.standard.set(true, forKey: SweepSettings.welcomeDoneKey)
                    showWelcome = false
                    showOnboarding = false
                    if runSmartCare {
                        selection = .smartCare
                        startSmartCare = true
                    }
                }
            } else if showOnboarding && access != .granted {
                FullDiskAccessView(status: $access, onNotNow: { showOnboarding = false })
            } else {
                mainWindow
            }
        }
        .animation(.smooth, value: access)
        .animation(.smooth, value: showOnboarding)
        .animation(.smooth, value: showWelcome)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { access = FullDiskAccess.status() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .sweepRunSmartCare)) { _ in
            showOnboarding = false
            if showWelcome {
                UserDefaults.standard.set(true, forKey: SweepSettings.welcomeDoneKey)
                showWelcome = false
            }
            selection = .smartCare
            startSmartCare = true
        }
    }

    private var mainWindow: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section { ForEach(SidebarItem.modules) { row($0) } }
                Section { ForEach(SidebarItem.records) { row($0) } }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220)
            .safeAreaInset(edge: .bottom) {
                if access != .granted {
                    Button {
                        showOnboarding = true
                    } label: {
                        Label("Full Disk Access is off", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                    .buttonStyle(.borderless)
                    .padding(12)
                    .help("Show how to give Sweep Full Disk Access")
                }
            }
        } detail: {
            switch selection {
            case .overview?: OverviewView(model: overview, spaceLens: spaceLens, cleanup: cleanup, clutter: clutter, applications: applications, protection: protection, selection: $selection)
            case .smartCare?: SmartCareView(overview: overview, disk: spaceLens, cleanup: cleanup, clutter: clutter, applications: applications,
                                         protection: protection, selection: $selection, startScan: $startSmartCare)
            case .cleanup?: CleanupView(model: cleanup)
            case .history?: HistoryView(model: cleanup)
            case .myClutter?: MyClutterView(model: clutter)
            case .applications?: ApplicationsView(model: applications)
            case .protection?: ProtectionView(model: protection)
            case .performance?: PerformanceView(model: performance)
            case .quarantine?: QuarantineView(model: cleanup)
            case .spaceLens?: SpaceLensView(model: spaceLens)
            case let item?: PlaceholderView(item: item)
            case nil: EmptyView()
            }
        }
    }

    /// `listItemTint` colors the sidebar icon but lets macOS turn it white on the selection highlight.
    private func row(_ item: SidebarItem) -> some View {
        Label(item.title, systemImage: item.systemImage)
            .listItemTint(item.accent)
            .tag(item)
    }
}

/// What every section shows until its phase is built.
private struct PlaceholderView: View {
    let item: SidebarItem

    var body: some View {
        ContentUnavailableView {
            Label(item.title, systemImage: item.systemImage)
        } description: {
            Text("\(item.summary)\nArrives in Phase \(item.arrivesInPhase).")
        }
        .navigationTitle(item.title)
    }
}
