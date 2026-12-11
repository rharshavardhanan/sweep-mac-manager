import SwiftUI
import SweepCore

/// macOS's own protections, read and never changed (each row opens its place in System Settings), plus the two
/// switches that let Protection use the network: the macOS update check and VirusTotal. Both start off.
struct SecurityTab: View {
    @Bindable var model: ProtectionModel
    @State private var key = ""

    var body: some View {
        Form {
            Section {
                if let security = model.security {
                    row("System Integrity Protection", security.systemIntegrity,
                        note: "Changed only from macOS Recovery.", settings: nil)
                    row("Gatekeeper", security.gatekeeper, note: "Checks apps before they first open.",
                        settings: "x-apple.systempreferences:com.apple.preference.security?Security")
                    row("FileVault", security.fileVault, note: "Encrypts your disk.",
                        settings: "x-apple.systempreferences:com.apple.preference.security?FileVault")
                    row("Firewall", security.firewall, note: "Blocks unwanted incoming connections.",
                        settings: "x-apple.systempreferences:com.apple.Network-Settings.extension?Firewall")
                    LabeledContent("XProtect definitions") {
                        Text([security.xprotectVersion.map { "Version \($0)" },
                              security.xprotectDate.map { "updated \($0.formatted(date: .abbreviated, time: .omitted))" }]
                            .compactMap(\.self).joined(separator: ", ").nilIfEmpty ?? "Unknown")
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            } header: {
                Text("Built into macOS")
            } footer: {
                Text("Sweep only reads these. To change one, use the button to open its place in System Settings.")
                    .foregroundStyle(.readableSecondary)
            }

            Section {
                Toggle(isOn: $model.checkSystemUpdates) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Check for macOS updates")
                        Text("Runs softwareupdate, which asks Apple's servers. Off until you turn it on.")
                            .font(.callout).foregroundStyle(.readableSecondary)
                    }
                }
                .toggleStyle(.switch)
                if model.checkSystemUpdates {
                    if let updates = model.systemUpdates {
                        if updates.isEmpty {
                            Label("macOS is up to date", systemImage: "checkmark.circle.fill").symbolRenderingMode(.multicolor)
                        } else {
                            ForEach(updates, id: \.self) { Label($0, systemImage: "arrow.down.circle") }
                            Button("Open Software Update") {
                                open("x-apple.systempreferences:com.apple.Software-Update-Settings.extension")
                            }
                        }
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
            } header: {
                Text("macOS updates")
            }

            Section {
                Toggle(isOn: $model.useVirusTotal) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ask VirusTotal about threats Sweep finds")
                        Text("Only when you press Ask VirusTotal, and only the file's SHA-256 fingerprint is sent. The file itself, its name and its location never leave your Mac.")
                            .font(.callout).foregroundStyle(.readableSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch)
                if model.useVirusTotal {
                    LabeledContent("API key") {
                        HStack {
                            SecureField("API key", text: $key, prompt: Text(model.hasVirusTotalKey ? "Saved in your Keychain" : "Paste your key"))
                                .labelsHidden()
                                .frame(maxWidth: 260)
                            Button("Save") { model.saveVirusTotalKey(key); key = "" }
                                .disabled(key.isEmpty)
                            if model.hasVirusTotalKey {
                                Button("Forget") { model.saveVirusTotalKey("") }
                            }
                        }
                    }
                }
            } header: {
                Text("VirusTotal")
            } footer: {
                Text("A free key comes with a VirusTotal account. Sweep keeps it in your Keychain.")
                    .foregroundStyle(.readableSecondary)
            }
        }
        .formStyle(.grouped)
    }

    private func row(_ title: String, _ state: SecurityStatus.State, note: String, settings: String?) -> some View {
        LabeledContent {
            HStack(spacing: 10) {
                Label(state.word, systemImage: state.symbol)
                    .foregroundStyle(state.color)
                if let settings {
                    Button("Open Settings") { open(settings) }
                        .help("Open \(title) in System Settings")
                }
            }
        } label: {
            Text(title)
            Text(note)
        }
    }

    private func open(_ url: String) {
        if let url = URL(string: url) { NSWorkspace.shared.open(url) }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
