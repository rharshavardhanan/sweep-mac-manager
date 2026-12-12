import SwiftUI
import SweepCore

@main
struct SweepApp: App {
    @State private var cleanup: CleanupModel
    @State private var menuBar: MenuBarModel
    @AppStorage(SweepSettings.menuBarKey) private var showMenuBar = true

    init() {
        // Rule 2.2.6: never trigger iCloud downloads. Set once for the whole process, before anything reads a file.
        DatalessPolicy.forbidDownloads()
        SweepSettings.registerDefaults()
        _cleanup = State(initialValue: CleanupModel())
        let menuBar = MenuBarModel()
        menuBar.start()   // every 60 s, for the low-disk warning, even before the menu is first opened
        _menuBar = State(initialValue: menuBar)
        WeeklyReminder.update()
    }

    var body: some Scene {
        // One main window: the menu bar's Open Sweep brings it back rather than opening another.
        Window("Sweep", id: "main") {
            RootView(cleanup: cleanup)
                .modifier(AccessibilityOverrides())
                .frame(minWidth: 1000, minHeight: 680)
                #if DEBUG
                .task { await SelfSnapshot.runIfRequested() }
                .task { await ScanVerification.runIfRequested() }
                .task { await OffscreenSnapshot.runIfRequested(cleanup: cleanup, menuBar: menuBar) }
                #endif
        }
        .defaultSize(width: 1_280, height: 840)
        .windowToolbarStyle(.unified)
        .commands { CheckForUpdatesCommand() }
        // On first launch the welcome opens instead, and opens this window when it's done.
        .defaultLaunchBehavior(Welcome.isPending ? .suppressed : .automatic)

        // First launch only: a borderless card that grows out of the desktop (WelcomeView).
        Window("Welcome to Sweep", id: "welcome") {
            WelcomeView()
                .containerBackground(.clear, for: .window)
        }
        .windowStyle(.plain)
        .windowResizability(.contentSize)
        .windowBackgroundDragBehavior(.enabled)
        .defaultWindowPlacement { _, _ in WindowPlacement(.center) }
        .defaultLaunchBehavior(Welcome.isPending ? .presented : .suppressed)
        .restorationBehavior(.disabled)

        Settings {
            SettingsView(cleanup: cleanup)
        }

        MenuBarExtra("Sweep", systemImage: "sparkles", isInserted: $showMenuBar) {
            MenuBarView(model: menuBar)
        }
        .menuBarExtraStyle(.window)
    }
}
