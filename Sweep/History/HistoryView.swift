import SwiftUI
import SweepCore

/// Every item Sweep moved, read from the journal, with Restore, Delete Permanently and Reveal in Finder.
/// Restore goes through RemovalEngine, which puts an item back only if it is
/// still the very file Sweep moved and nothing new is in its old place.
struct HistoryView: View {
    let model: CleanupModel
    @State private var selection: Set<UUID> = []
    /// Why an item couldn't come back, shown in its Status column.
    @State private var problems: [UUID: String] = [:]
    @State private var isRestoring = false
    /// The items waiting for the Delete Permanently confirmation.
    @State private var confirmingDelete: [UUID] = []

    /// Rule titles for the Rule column ("user-caches" → "App caches").
    private static let ruleTitles: [String: String] =
        Dictionary(uniqueKeysWithValues: ((try? CleanupRules.load())?.rules ?? []).map { ($0.id, $0.title) })
            .merging([RemovalEngine.quarantineRuleID: "Quarantine", RemovalEngine.disableRuleID: "Disabled login item"]) { $1 }

    var body: some View {
        content
            .safeAreaBar(edge: .top, spacing: 0) {
                if let root = model.fixtureRoot { FixtureBanner(root: root) }
            }
            .navigationTitle("History")
            .navigationSubtitle(subtitle)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { Task { await restore(selection) } } label: {
                        Label("Restore", systemImage: "arrow.uturn.backward")
                    }
                    .disabled(restorable(selection).isEmpty || isRestoring)
                    .help("Put the selected items back where they were")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { confirmingDelete = restorable(selection) } label: {
                        Label("Delete Permanently…", systemImage: "xmark.bin")
                    }
                    .disabled(restorable(selection).isEmpty || isRestoring)
                    .help("Delete the selected items for good. This cannot be undone.")
                }
            }
            .deletePermanentlyDialog(ids: $confirmingDelete, history: model.history) { ids in
                Task { await deletePermanently(ids) }
            }
            .task {
                model.loadHistory()
                #if DEBUG
                // `-SweepHistory restoreAll` puts every moved item back, for screenshots and fixture clean-up.
                switch UserDefaults.standard.string(forKey: "SweepHistory") {
                case "restoreAll": await restore(Set(model.history.map(\.id)))
                // `-SweepHistory deleteAll` deletes for good everything still held, for the fixture proof.
                case "deleteAll": await deletePermanently(restorable(Set(model.history.map(\.id))))
                default: break
                }
                #endif
            }
    }

    @ViewBuilder private var content: some View {
        if model.history.isEmpty {
            ContentUnavailableView {
                Label("Nothing yet", systemImage: "clock.arrow.circlepath")
            } description: {
                Text("Every cleanup is listed here, with Restore.")
            }
        } else {
            Table(model.history, selection: $selection) {
                TableColumn("Date") { entry in
                    Text(entry.timestamp.formatted(date: .abbreviated, time: .shortened))
                }
                .width(min: 170, ideal: 180)
                TableColumn("Item") { entry in
                    VStack(alignment: .leading, spacing: 1) {
                        Text((entry.snapshot.path as NSString).lastPathComponent)
                        Text((entry.snapshot.path as NSString).deletingLastPathComponent)
                            .font(.caption.monospaced())
                            .foregroundStyle(.readableSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .help(entry.snapshot.path)
                    .accessibilityElement(children: .combine)   // one cell, read as "name, folder"
                }
                .width(min: 200, ideal: 290)
                TableColumn("Size") { entry in
                    Text(entry.bytes.bytesText).monospacedDigit()
                }
                .width(min: 60, ideal: 80)
                TableColumn("Rule") { entry in
                    Text(Self.ruleTitles[entry.ruleID] ?? entry.ruleID)
                }
                .width(min: 120, ideal: 200)
                TableColumn("Status") { entry in
                    StatusLabel(entry: entry, problem: problems[entry.id])
                }
                .width(min: 140, ideal: 220)
            }
            .contextMenu(forSelectionType: UUID.self) { ids in
                Button("Restore") { Task { await restore(ids) } }
                    .disabled(restorable(ids).isEmpty || isRestoring)
                Button("Reveal in Finder") { reveal(ids) }
                Divider()
                Button("Delete Permanently…", role: .destructive) { confirmingDelete = restorable(ids) }
                    .disabled(restorable(ids).isEmpty || isRestoring)
            }
        }
    }

    private var subtitle: String {
        let place = model.fixtureRoot == nil ? "" : "Test fixture · "
        let inTrash = model.history.filter {
            $0.status == .done && ![RemovalEngine.quarantineRuleID, RemovalEngine.disableRuleID].contains($0.ruleID)
        }
        guard !model.history.isEmpty else { return place + "No cleanups yet" }
        let items = model.history.count == 1 ? "1 item" : "\(model.history.count) items"
        guard !inTrash.isEmpty else { return place + "\(items) · none in the Trash" }
        return place + "\(items) · \(inTrash.count) in the Trash, " + inTrash.reduce(0) { $0 + $1.bytes }.bytesText
    }

    /// Only items still in the Trash can be put back.
    private func restorable(_ ids: Set<UUID>) -> [UUID] {
        model.history.filter { ids.contains($0.id) && $0.status == .done }.map(\.id)
    }

    private func restore(_ ids: Set<UUID>) async {
        let ids = restorable(ids)
        guard !ids.isEmpty else { return }
        isRestoring = true
        defer { isRestoring = false }
        problems.merge(await model.restore(ids)) { $1 }
    }

    private func deletePermanently(_ ids: [UUID]) async {
        guard !ids.isEmpty else { return }
        isRestoring = true
        defer { isRestoring = false }
        problems.merge(await model.deletePermanently(ids)) { $1 }
    }

    /// Shows each item where it is now: in the Trash, or back in its folder.
    private func reveal(_ ids: Set<UUID>) {
        let urls = model.history.filter { ids.contains($0.id) }.map { entry in
            URL(fileURLWithPath: entry.status == .done ? entry.trashPath ?? entry.snapshot.path : entry.snapshot.path)
        }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }
}

/// Where an item is now, in words, with a symbol carrying the colour.
private struct StatusLabel: View {
    let entry: JournalEntry
    let problem: String?

    var body: some View {
        Label {
            Text(text).lineLimit(2)
        } icon: {
            Image(systemName: symbol).foregroundStyle(tint)
        }
        .help(problem ?? text)
    }

    private var text: String {
        if let problem { return problem }
        switch entry.status {
        case .done:
            return switch entry.ruleID {
            case RemovalEngine.quarantineRuleID: "In quarantine"
            case RemovalEngine.disableRuleID: "Disabled"
            default: "In the Trash"
            }
        case .restored: return "Restored"
        case .deleted: return "Deleted permanently"
        case .pending: return "Started"
        case .failed: return "Couldn't move it"
        case .interrupted: return entry.note ?? "Interrupted"
        }
    }

    private var symbol: String {
        if problem != nil { return "exclamationmark.triangle.fill" }
        switch entry.status {
        case .done:
            return switch entry.ruleID {
            case RemovalEngine.quarantineRuleID: "lock.fill"
            case RemovalEngine.disableRuleID: "pause.circle"
            default: "trash"
            }
        case .restored: return "arrow.uturn.backward.circle.fill"
        case .deleted: return "xmark.bin"
        case .pending: return "clock"
        case .failed, .interrupted: return "exclamationmark.triangle.fill"
        }
    }

    private var tint: Color {
        if problem != nil { return .orange }
        switch entry.status {
        case .done, .pending, .deleted: return .secondary
        case .restored: return .green
        case .failed, .interrupted: return .orange
        }
    }
}

extension View {
    /// The one confirmation for Delete Permanently, shared by History and Quarantine: how many, how much space, and
    /// that it cannot be undone.
    func deletePermanentlyDialog(ids: Binding<[UUID]>, history: [JournalEntry], perform: @escaping ([UUID]) -> Void) -> some View {
        let chosen = history.filter { ids.wrappedValue.contains($0.id) }
        let count = chosen.count == 1 ? "1 item" : "\(chosen.count) items"
        return confirmationDialog("Delete \(count) permanently?", isPresented: Binding(
            get: { !ids.wrappedValue.isEmpty }, set: { if !$0 { ids.wrappedValue = [] } })) {
            Button("Delete Permanently", role: .destructive) { perform(ids.wrappedValue) }
        } message: {
            Text("\(chosen.reduce(0) { $0 + $1.bytes }.bytesText) will be deleted for good. This cannot be undone.")
        }
    }
}
