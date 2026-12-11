import SwiftUI
import SweepCore

/// Apps with a newer version, by where the news comes from. Sweep never installs an update itself.
struct UpdatesTab: View {
    @Bindable var model: ApplicationsModel

    var body: some View {
        Form {
            homebrew
            appStore
            sparkle
        }
        .formStyle(.grouped)
    }

    // MARK: Homebrew

    @ViewBuilder private var homebrew: some View {
        Section {
            if !model.hasHomebrew {
                Text("Homebrew isn't installed.")
            } else if let outdated = model.brew {
                if outdated.isEmpty {
                    Text("Every Homebrew app is up to date.")
                } else {
                    ForEach(outdated, id: \.token) { cask in
                        LabeledContent {
                            HStack(spacing: 12) {
                                Text("\(cask.installed) → \(cask.current)").monospacedDigit()
                                Button("Copy Command") { copy(cask.upgradeCommand) }
                                    .help(cask.upgradeCommand)
                            }
                        } label: {
                            Text(cask.token)
                        }
                    }
                }
            } else {
                ProgressView("Asking Homebrew…")
            }
        } header: {
            Text("Homebrew")
        } footer: {
            Text("As of Homebrew's last update, checked without going online. Sweep doesn't run brew; Copy Command gives you `brew upgrade --cask <name>` for Terminal.")
                .foregroundStyle(.readableSecondary)
        }
    }

    // MARK: App Store

    @ViewBuilder private var appStore: some View {
        let apps = (model.apps ?? []).filter { $0.source == .appStore }
        if !apps.isEmpty {
            Section {
                LabeledContent {
                    Button("Open App Store Updates") {
                        if let url = URL(string: "macappstore://showUpdatesPage") { NSWorkspace.shared.open(url) }
                    }
                } label: {
                    Text(apps.map(\.name).joined(separator: ", ")).lineLimit(3)
                }
            } header: {
                Text("App Store · \(apps.count) apps")
            } footer: {
                Text("The App Store keeps their versions online, so it shows their updates itself.")
                    .foregroundStyle(.readableSecondary)
            }
        }
    }

    // MARK: Sparkle

    @ViewBuilder private var sparkle: some View {
        let feeds = (model.apps ?? []).filter { $0.source == .sparkle && $0.feedURL != nil }
        Section {
            Toggle(isOn: $model.checkFeeds) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Check Sparkle feeds")
                    Text("Asks each app's own update feed for its latest version. Only the feed's address is requested; nothing about you or your files is sent.")
                        .font(.callout)
                        .foregroundStyle(.readableSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.switch)
            if model.checkFeeds {
                ForEach(feeds.filter { model.sparkle[$0.path] != nil }) { app in
                    LabeledContent {
                        HStack(spacing: 12) {
                            Text("\(app.version ?? "?") → \(model.sparkle[app.path]?.version ?? "?")").monospacedDigit()
                            Button("Open App") { NSWorkspace.shared.open(URL(fileURLWithPath: app.path)) }
                                .help("\(app.name) updates itself: look in its menu for Check for Updates")
                        }
                    } label: {
                        Text(app.name)
                    }
                }
                Text(sparkleStatus(feeds.count)).foregroundStyle(.readableSecondary)
            }
        } header: {
            Text("Apps that update themselves · \(feeds.count) apps")
        } footer: {
            Text(model.checkFeeds ? "Feeds are read over https only." : "Off: Sweep doesn't go online.")
                .foregroundStyle(.readableSecondary)
        }
    }

    private func sparkleStatus(_ total: Int) -> String {
        let newer = model.sparkle.count
        var text = "Checked \(model.sparkleChecked) of \(total). "
        text += newer == 0 ? "None has a newer version." : "\(newer) \(newer == 1 ? "has" : "have") a newer version."
        if !model.sparkleFailed.isEmpty { text += " Couldn't read: \(model.sparkleFailed.joined(separator: ", "))." }
        return text
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
