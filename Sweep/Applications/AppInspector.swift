import SwiftUI
import SweepCore

/// The right-hand panel for the selected app: what it is, its leftovers grouped by place with a tick box each,
/// and Uninstall… / Reset…, which open the review sheet.
struct AppInspector: View {
    let model: ApplicationsModel
    let review: (ApplicationsModel.Pending) -> Void

    var body: some View {
        if let app = model.focusedApp {
            Detail(app: app, detail: model.details[app.path], model: model, review: review)
        } else {
            // Not `ContentUnavailableView`: its gray text measures 3.2:1 on the inspector in Dark Mode.
            VStack(spacing: 8) {
                Image(systemName: "sidebar.trailing").font(.system(size: 36)).foregroundStyle(.readableSecondary)
                    .accessibilityHidden(true)
                Text("No app selected").font(.headline)
                Text("Select an app to see what it keeps in your Library, and to uninstall or reset it.")
                    .foregroundStyle(.readableSecondary)
            }
            .multilineTextAlignment(.center)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct Detail: View {
    let app: AppInfo
    let detail: ApplicationsModel.Detail?
    let model: ApplicationsModel
    let review: (ApplicationsModel.Pending) -> Void

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                        .resizable()
                        .frame(width: 48, height: 48)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.name).font(.title3.weight(.semibold)).lineLimit(2)
                        if let version = app.version { Text("Version \(version)").foregroundStyle(.readableSecondary) }
                    }
                }
                if let detail {
                    LabeledContent("App", readable: detail.bundleBytes.bytesText)
                    LabeledContent("Its own leftovers", readable: detail.bytes == detail.bundleBytes ? "None" : (detail.bytes - detail.bundleBytes).bytesText)
                }
                LabeledContent("From", readable: source)
                LabeledContent("Last opened", readable: app.lastUsed?.formatted(date: .abbreviated, time: .omitted) ?? "Never, as far as Spotlight knows")
                LabeledContent("Developer ID", readable: app.teamID ?? "Not signed by a developer")
                LabeledContent("Bundle ID") { Text(app.bundleID).foregroundStyle(.readableSecondary).textSelection(.enabled) }
            }
            if let detail {
                actions(detail)
                leftovers(detail)
            } else {
                Section { ProgressView("Looking for its leftovers…") }
            }
        }
        .formStyle(.grouped)
        #if DEBUG
        // `-SweepInspectorEnd YES` opens the inspector scrolled to its last leftover, for screenshots.
        .defaultScrollAnchor(UserDefaults.standard.bool(forKey: "SweepInspectorEnd") ? .bottom : .top)
        #endif
    }

    private var source: String {
        switch app.source {
        case .homebrew(let cask): "Homebrew (\(cask))"
        case .sparkle: "Downloaded; updates itself"
        default: app.source.title
        }
    }

    @ViewBuilder private func actions(_ detail: ApplicationsModel.Detail) -> some View {
        let ticked = detail.leftovers.filter { model.canTick($0) && model.isSelected($0.id) }
        Section {
            HStack {
                Button("Uninstall…") { review(.uninstall) }
                    .buttonStyle(.borderedProminent)
                    .disabled(detail.bundle == nil)
                    .help("Move \(app.name) and its ticked leftovers to the Trash, after a review")
                Button("Reset…") { review(.reset) }
                    .disabled(ticked.isEmpty)
                    .help("Move only the ticked leftovers to the Trash; \(app.name) stays, as if just installed")
            }
            .controlSize(.large)
            if let refusal = detail.refusal {
                Text("Sweep can't uninstall this app. \(refusal)\(refusal.contains("running") ? " Quit it, then Scan Again." : "")")
                    .fixedSize(horizontal: false, vertical: true)
            }
        } footer: {
            Text("Both open a review first. Everything goes to the Trash, and History can put it back.")
                .foregroundStyle(.readableSecondary)
        }
    }

    @ViewBuilder private func leftovers(_ detail: ApplicationsModel.Detail) -> some View {
        Section {
            if detail.leftovers.isEmpty {
                Text("\(app.name) keeps nothing in your Library under its own name.")
            }
            ForEach(detail.leftovers) { leftover in
                AppItemRow(item: leftover.item, detail: note(leftover),
                           ticked: model.canTick(leftover)
                               ? Binding(get: { model.isSelected(leftover.id) }, set: { model.setSelected(leftover.id, $0) })
                               : nil)
            }
        } header: {
            let ticked = detail.leftovers.filter { model.canTick($0) && model.isSelected($0.id) }.count
            Text("Leftovers · \(ticked) of \(detail.leftovers.count) ticked")
        }
    }

    /// The Library folder it's in, and for anything not surely the app's own, why it isn't ticked.
    private func note(_ leftover: AppLeftover) -> String {
        switch leftover.match {
        case .exact: leftover.place
        case .nameOnly: "\(leftover.place) · has its name, might be another app's"
        case .sharedGroup(let other): "\(leftover.place) · shared with \(other)"
        case .needsHelper: "\(leftover.place) · system-wide, needs Sweep's helper"
        }
    }
}
