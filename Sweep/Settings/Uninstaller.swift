import AppKit
import ServiceManagement
import SweepCore

/// Uninstall Sweep completely (Settings › Advanced): unregister the helper and the login item, move Sweep's own
/// data folder to the Trash through `RemovalEngine`, forget its settings. The app itself is then dragged to the
/// Trash by the user, as with any Mac app.
@MainActor
enum Uninstaller {
    /// Each step in words, in order. While Dry run is on, the data folder step only reports what it would do and the
    /// settings are kept.
    static func run(cleanup: CleanupModel, helper: HelperClient) async -> [String] {
        var report: [String] = []
        if helper.status == .enabled || helper.status == .requiresApproval {
            await helper.uninstall()
            report.append(helper.problem ?? "Removed the helper.")
        } else {
            report.append("The helper wasn't installed.")
        }
        if SMAppService.mainApp.status == .enabled {
            do { try await SMAppService.mainApp.unregister(); report.append("Sweep no longer opens at login.") } catch {
                report.append("Couldn't remove Sweep from login items: \(error.localizedDescription)")
            }
        }
        do {
            switch await (try cleanup.engine(dryRun: false)).removeSweepData() {
            case .movedToTrash: report.append("Moved Sweep's data (History, Quarantine, Disabled items) to the Trash.")
            case .wouldMoveToTrash: report.append("Dry run: Sweep's data folder would move to the Trash. \(SweepSettings.previewNote)")
            case .skipped(let reason): report.append("Sweep's data was left alone. \(reason.text)")
            default: break
            }
        } catch {
            report.append("Sweep's data was left alone: \(error.localizedDescription)")
        }
        if cleanup.canMoveForReal, let domain = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: domain)
            report.append("Forgot Sweep's settings.")
        }
        return report
    }
}
