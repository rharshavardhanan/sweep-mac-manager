import SwiftUI
import SweepCore

/// First-run screen: explains why Sweep wants Full Disk Access, opens the right Settings pane, and watches for the grant.
struct FullDiskAccessView: View {
    @Binding var status: FullDiskAccessStatus
    let onNotNow: () -> Void
    @Environment(\.openURL) private var openURL

    private static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")

    var body: some View {
        VStack(spacing: 28) {
            Image(systemName: "lock.shield")
                .font(.system(size: 64))
                .foregroundStyle(.tint)
                .symbolEffect(.pulse)
                .accessibilityHidden(true)

            VStack(spacing: 10) {
                Text("Give Sweep Full Disk Access")
                    .font(.largeTitle.bold())
                Text("macOS keeps some folders private, such as Mail, Messages and Safari data. Without access, Sweep can't measure everything on your disk, and some caches and leftovers stay hidden.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 560)
            }

            VStack(alignment: .leading, spacing: 14) {
                promise("eye", "Sweep reads your disk to show what's using space.")
                promise("arrow.uturn.backward.circle", "Nothing is removed until you review it, and removed files go to the Trash so you can put them back.")
                promise("lock", "Keychains, SSH keys, Photos, Mail and iCloud Drive are never touched.")
                promise("network.slash", "Your files never leave this Mac. No analytics, no uploads.")
            }
            .frame(maxWidth: 520, alignment: .leading)

            if status == .unknown {
                Label("Sweep can't tell whether access is on for this Mac. You can continue; some folders may be skipped.", systemImage: "questionmark.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    Button("Not Now", action: onNotNow)
                        .controlSize(.extraLarge)
                    Button("Open System Settings") {
                        if let url = Self.settingsURL { openURL(url) }
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.extraLarge)
                    .keyboardShortcut(.defaultAction)
                }
                Text("In System Settings, turn on Sweep under Privacy & Security › Full Disk Access. macOS then asks to reopen Sweep: choose Quit & Reopen, and Sweep starts with access on.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 520)
            }
        }
        .padding(48)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { await watchForGrant() }
    }

    /// Every icon gets the same 28-point slot, so the four lines of text start at the same x position.
    private func promise(_ symbol: String, _ text: String) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(.tint)
                .frame(width: 28)
        }
        .font(.body)
    }

    /// Re-probes every 2 seconds while this screen is visible. There is no notification for TCC changes, so polling is the only way.
    /// SwiftUI cancels this task when the view disappears.
    private func watchForGrant() async {
        while !Task.isCancelled {
            status = FullDiskAccess.status()
            if status == .granted { return }
            try? await Task.sleep(for: .seconds(2))
        }
    }
}
