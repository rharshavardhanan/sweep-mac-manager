import SwiftUI
import SweepCore

/// What plugs into macOS and Safari, by kind, with the app each one came with. Quick Look and Spotlight
/// extensions have a switch, which is a dry run while Dry run is on.
struct ExtensionsTab: View {
    let model: ApplicationsModel

    var body: some View {
        if let found = model.extensions {
            if found.isEmpty {
                ClutterEmpty(title: "No extensions", symbol: "checkmark.circle",
                             message: "No app has added anything to Safari, Quick Look or Spotlight.")
            } else {
                Form {
                    ForEach(ExtensionInfo.Point.allCases, id: \.self) { point in
                        let items = found.filter { $0.point == point }
                        if !items.isEmpty {
                            Section {
                                ForEach(items) { ExtensionRow(ext: $0, model: model) }
                            } header: {
                                header(point, count: items.count)
                            } footer: {
                                if let note = footer(point) { Text(note).foregroundStyle(.readableSecondary) }
                            }
                        }
                    }
                }
                .formStyle(.grouped)
                .safeAreaBar(edge: .top, spacing: 0) {
                    if let result = model.pluginResult { PluginResultBanner(result: result) { model.dismissPluginResult() } }
                }
            }
        } else {
            ProgressView("Looking for extensions…").frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func header(_ point: ExtensionInfo.Point, count: Int) -> some View {
        HStack {
            Text("\(point.title) · \(count)")
            Spacer()
            if point == .safari {
                Button("Open Safari") { NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Safari.app")) }
                    .help("Turn Safari extensions on or off in Safari > Settings > Extensions")
            }
        }
    }

    private func footer(_ point: ExtensionInfo.Point) -> String? {
        switch point {
        case .safari: "Safari keeps their switches in Safari > Settings > Extensions."
        case .quickLook, .spotlight: SweepSettings.realRuns ? "Turning one off runs pluginkit; History can turn it back on." : "Turning one off is a dry run: Sweep shows the exact command, and changes nothing."
        case .prefPane, .internetPlugin: nil
        }
    }
}

private struct ExtensionRow: View {
    let ext: ExtensionInfo
    let model: ApplicationsModel

    var body: some View {
        if ext.canToggle {
            // The row itself is the switch's label, like the Sparkle switch: a switch with a hidden label and its
            // text beside it had no press action for VoiceOver (the audit's "Action is missing").
            Toggle(isOn: Binding(get: { ext.enabled ?? true },
                                 set: { on in Task { await model.setExtension(ext, enabled: on) } })) { info }
                .toggleStyle(.switch)
                .help(ext.enabled == false ? "Turn it back on (dry run)" : "Turn it off (dry run)")
                .contextMenu { PathActions(path: ext.path) }
        } else {
            info
                .contextMenu { PathActions(path: ext.path) }
                .accessibilityElement(children: .combine)
        }
    }

    private var info: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: ext.owner ?? ext.path))
                .resizable()
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(ext.owner.map(appName) ?? ext.name).lineLimit(1)
                Text(line).font(.callout).foregroundStyle(.readableSecondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 12)
        }
    }

    private var line: String {
        let place = ext.owner.map { ClutterPaths.folder(of: $0, home: NSHomeDirectory()) } ?? ClutterPaths.folder(of: ext.path, home: NSHomeDirectory())
        return [ext.name, ext.version.map { "version \($0)" }, "in \(place)"].compactMap(\.self).joined(separator: " · ")
    }

    private func appName(_ path: String) -> String {
        ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }
}

/// What the last switch did: on this Mac, the exact command it would have run.
private struct PluginResultBanner: View {
    let result: (ext: ExtensionInfo, enabled: Bool, result: PluginSwitch.Result)
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                if case .dryRun(_, let command) = result.result {
                    Text(command.joined(separator: " "))
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                }
                Text(detail).font(.callout).foregroundStyle(.readableSecondary)
            }
            Spacer()
            Button("Done", action: dismiss)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background { Rectangle().fill(.purple.opacity(0.14)).background(.background) }
        .accessibilityElement(children: .contain)
    }

    private var title: String {
        let verb = result.enabled ? "turn on" : "turn off"
        return switch result.result {
        case .dryRun: "Dry run: Sweep would \(verb) \(result.ext.name)"
        case .changed: "Sweep did \(verb) \(result.ext.name)"
        case .failed(_, let status): "pluginkit couldn't \(verb) \(result.ext.name) (status \(status))"
        case .refused: "Sweep didn't \(verb) \(result.ext.name): it's already that way, or can't be switched here"
        }
    }

    private var detail: String {
        if case .dryRun = result.result { return "Nothing was changed. \(SweepSettings.previewNote)" }
        return ""
    }

    private var symbol: String {
        if case .dryRun = result.result { return "arrow.right.circle" }
        return "info.circle"
    }
}
