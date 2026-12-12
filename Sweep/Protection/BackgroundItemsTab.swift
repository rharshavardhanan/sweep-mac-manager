import SwiftUI
import SweepCore

/// Everything set to run or load without being opened: launch agents and daemons, cron, shell startup files,
/// browser extensions, profiles and plug-ins. Items with a reason to look closer come first.
struct BackgroundItemsTab: View {
    @Bindable var model: ProtectionModel

    var body: some View {
        if model.persistence != nil {
            List(selection: $model.focusedItem) {
                ForEach(model.backgroundGroups, id: \.title) { group in
                    Section(group.title) {
                        ForEach(group.items) { item in
                            BackgroundRow(item: item, showSource: !item.flags.isEmpty).tag(item.id)
                        }
                    }
                }
            }
            .safeAreaBar(edge: .top, spacing: 0) {
                Text("A flag is a reason to look closer, not proof of malware. Login items managed by macOS are under Performance › Login Items, read through Sweep's helper.")
                    .font(.callout)
                    .foregroundStyle(.readableSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
            }
        } else {
            ProgressView("Looking for background items…").frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct BackgroundRow: View {
    let item: PersistenceItem
    let showSource: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: item.flags.isEmpty ? "gearshape" : "exclamationmark.triangle.fill")
                .foregroundStyle(item.flags.isEmpty ? Color.secondary : .orange)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                Text(line).font(.callout).foregroundStyle(.readableSecondary).lineLimit(1).truncationMode(.middle)
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            if let signature = item.signature { Chip(text: signature.title) }
        }
        .padding(.vertical, 1)
        .contextMenu { if !item.path.isEmpty { PathActions(path: item.path) } }
        .accessibilityElement(children: .combine)
    }

    private var line: String {
        let first = item.flags.first?.title ?? item.owner ?? item.program ?? item.path
        return showSource ? "\(item.source.title) · \(first)" : first
    }
}

/// The selected item: what it runs, who signed it, every flag explained, and Quarantine for launch items.
struct BackgroundInspector: View {
    let model: ProtectionModel
    let quarantine: (QuarantineRequest) -> Void

    var body: some View {
        if let item = model.focusedItemValue {
            Form {
                Section {
                    LabeledContent("Kind", readable: item.source.title)
                    if let owner = item.owner { LabeledContent("Belongs to", readable: owner) }
                    LabeledContent("Signed by", readable: item.signature?.title ?? "Not checked")
                    if let notarized = item.signature?.notarized {
                        LabeledContent("Notarized", readable: notarized ? "Yes" : "No")
                    }
                } header: {
                    Text(item.name).font(.headline).lineLimit(2)
                }
                if !item.flags.isEmpty {
                    Section("Why it's flagged") {
                        ForEach(item.flags, id: \.self) { flag in
                            Label(flag.title, systemImage: "exclamationmark.triangle.fill")
                                .symbolRenderingMode(.multicolor)
                        }
                    }
                }
                Section("Where") {
                    if !item.path.isEmpty { path("Set up by", item.path) }
                    if let program = item.program { path("Runs", program) }
                    // A detail that only repeats the program's path is left out.
                    ForEach(item.details.filter { detail in item.program.map { !detail.contains($0) } ?? true }, id: \.self) {
                        Text($0).font(.callout).textSelection(.enabled)
                    }
                }
                Section {
                    if model.canQuarantine(item) {
                        Button("Quarantine…") {
                            quarantine(QuarantineRequest(label: item.name, paths: model.quarantineFiles(item)))
                        }
                    } else {
                        Text(item.signature?.kind == .apple
                             ? "Part of macOS, so Sweep leaves it alone."
                             : "Remove this in System Settings or in the app it belongs to. Sweep quarantines only launch items.")
                            .foregroundStyle(.readableSecondary)
                        if item.signature?.kind != .apple {
                            Button("Open Login Items & Extensions") {
                                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!)
                            }
                        }
                    }
                    if !item.path.isEmpty {
                        Button("Reveal in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                        }
                    }
                }
            }
            .formStyle(.grouped)
        } else {
            ClutterEmpty(title: "Nothing selected", symbol: "gearshape.2",
                         message: "Select an item to see what it runs, who signed it and why it's flagged.")
        }
    }

    /// The label above, the full path below it, so a long path reads left to right.
    private func path(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
            Text(value)
                .font(.callout.monospaced())
                .foregroundStyle(.readableSecondary)
                .lineLimit(3)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }
}
