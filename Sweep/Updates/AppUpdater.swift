import Combine
import Sparkle
import SwiftUI

/// Sweep's own updates, through Sparkle: it reads the release feed, checks each download's EdDSA signature against
/// the key built into Sweep, replaces the app and relaunches it. This folder is the only place Sparkle is used
/// (SourceGuardTests), and it is the one network door besides NetworkGate.
///
/// Off until the user asks: Info.plist sets `SUEnableAutomaticChecks` to NO, so Sparkle never checks or asks on its
/// own, and sends no details about the Mac. The user turns on daily checks (Settings › Network, or the welcome's last
/// step) or clicks Check for Updates…, which is one check they asked for.
///
/// It starts only in a build that names a feed and a public key. `scripts/release.sh` adds both; any other build,
/// including every Debug build and every fork built from source, has neither and shows no update controls.
@MainActor @Observable
final class AppUpdater {
    static let shared = AppUpdater()

    @ObservationIgnored private let controller: SPUStandardUpdaterController?
    @ObservationIgnored private var watch: AnyCancellable?
    /// False while a check is already running, so the menu item can't start a second one.
    private(set) var canCheck = false

    var isAvailable: Bool { controller != nil }

    /// Daily background checks. Kept by Sparkle in Sweep's defaults; mirrored here so SwiftUI redraws.
    var checksDaily: Bool {
        didSet { controller?.updater.automaticallyChecksForUpdates = checksDaily }
    }

    private init() {
        let info = Bundle.main.infoDictionary ?? [:]
        let configured = [info["SUFeedURL"], info["SUPublicEDKey"]].allSatisfy { ($0 as? String)?.isEmpty == false }
        controller = configured ? SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil) : nil
        checksDaily = controller?.updater.automaticallyChecksForUpdates ?? false
        watch = controller?.updater.publisher(for: \.canCheckForUpdates).sink { [weak self] can in
            MainActor.assumeIsolated { self?.canCheck = can }
        }
    }

    func checkNow() {
        controller?.checkForUpdates(nil)
    }
}

/// Sweep › Check for Updates…, under About Sweep. Only in builds that can update.
struct CheckForUpdatesCommand: Commands {
    var body: some Commands {
        CommandGroup(after: .appInfo) {
            if AppUpdater.shared.isAvailable {
                Button("Check for Updates…") { AppUpdater.shared.checkNow() }
                    .disabled(!AppUpdater.shared.canCheck)
            }
        }
    }
}

/// The updates switch, for Settings › Network and the welcome's last step. Nothing in a build that can't update.
struct UpdatesToggle: View {
    @Bindable private var updater = AppUpdater.shared

    var body: some View {
        if updater.isAvailable {
            Toggle(isOn: $updater.checksDaily) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Check for new versions of Sweep")
                    Text("Once a day, asks GitHub for a small file naming the newest version. Updates are signed, and nothing about your Mac is sent.")
                        .font(.callout)
                        .foregroundStyle(.readableSecondary)
                }
            }
            .toggleStyle(.switch)
        }
    }
}
