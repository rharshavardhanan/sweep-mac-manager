import SwiftUI
import SweepCore

/// What Malware Check isolated: each file with where it came from, what it was part of, and Restore. Restore goes
/// through RemovalEngine, which puts a file back (with its old permissions) only if it is still the very file it
/// quarantined and nothing new is in its old place. Delete Permanently removes it for good, after a confirmation.
struct QuarantineView: View {
    let model: CleanupModel
    @State private var selection: Set<UUID> = []
    @State private var problems: [UUID: String] = [:]
    @State private var isRestoring = false
    @State private var confirmingDelete: [UUID] = []

    private var entries: [JournalEntry] { model.history.filter { $0.ruleID == RemovalEngine.quarantineRuleID } }

    var body: some View {
        content
            .safeAreaBar(edge: .top, spacing: 0) {
                if let root = model.fixtureRoot { FixtureBanner(root: root) }
            }
            .navigationTitle("Quarantine")
            .navigationSubtitle(subtitle)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { Task { await restore(selection) } } label: {
                        Label("Restore", systemImage: "arrow.uturn.backward")
                    }
                    .disabled(restorable(selection).isEmpty || isRestoring)
                    .help("Put the selected files back where they were, with their old permissions")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { confirmingDelete = restorable(selection) } label: {
                        Label("Delete Permanently…", systemImage: "xmark.bin")
                    }
                    .disabled(restorable(selection).isEmpty || isRestoring)
                    .help("Delete the selected files for good. This cannot be undone.")
                }
            }
            .deletePermanentlyDialog(ids: $confirmingDelete, history: entries) { ids in
                Task {
                    isRestoring = true
                    problems.merge(await model.deletePermanently(ids)) { $1 }
                    isRestoring = false
                }
            }
            .task {
                model.loadHistory()
                #if DEBUG
                // `-SweepQuarantineRestore all` restores everything here, for the fixture round trip.
                if UserDefaults.standard.string(forKey: "SweepQuarantineRestore") == "all" {
                    await restore(Set(entries.map(\.id)))
                }
                #endif
            }
    }

    @ViewBuilder private var content: some View {
        if entries.isEmpty {
            ContentUnavailableView {
                Label("Nothing in quarantine", systemImage: "archivebox")
            } description: {
                Text("Anything you quarantine from Protection is kept here, unable to run, until you restore it.")
            }
        } else {
            Table(entries, selection: $selection) {
                TableColumn("Date") { entry in
                    Text(entry.timestamp.formatted(date: .abbreviated, time: .shortened))
                }
                .width(min: 150, ideal: 170)
                TableColumn("File") { entry in
                    VStack(alignment: .leading, spacing: 1) {
                        Text((entry.snapshot.path as NSString).lastPathComponent)
                        Text((entry.snapshot.path as NSString).deletingLastPathComponent)
                            .font(.caption.monospaced())
                            .foregroundStyle(.readableSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .help(entry.snapshot.path)
                    .accessibilityElement(children: .combine)
                }
                .width(min: 200, ideal: 300)
                TableColumn("Part of") { entry in Text(entry.note ?? "") }
                    .width(min: 120, ideal: 180)
                TableColumn("Status") { entry in
                    let problem = problems[entry.id]
                    Label {
                        Text(problem ?? (entry.status == .done ? "In quarantine" : entry.status == .restored ? "Restored"
                                         : entry.status == .deleted ? "Deleted permanently" : "Not quarantined"))
                            .lineLimit(2)
                    } icon: {
                        Image(systemName: problem != nil ? "exclamationmark.triangle.fill"
                              : entry.status == .restored ? "arrow.uturn.backward.circle.fill" : "lock.fill")
                            .foregroundStyle(problem != nil ? Color.orange : entry.status == .restored ? .green : .secondary)
                    }
                }
                .width(min: 140, ideal: 200)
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
        let held = entries.filter { $0.status == .done }.count
        return place + (held == 1 ? "1 file in quarantine" : "\(held) files in quarantine")
    }

    private func restorable(_ ids: Set<UUID>) -> [UUID] {
        entries.filter { ids.contains($0.id) && $0.status == .done }.map(\.id)
    }

    private func restore(_ ids: Set<UUID>) async {
        let ids = restorable(ids)
        guard !ids.isEmpty else { return }
        isRestoring = true
        defer { isRestoring = false }
        problems.merge(await model.restore(ids)) { $1 }
    }

    /// The vault copy while quarantined (Finder shows it locked), or the file back in its folder.
    private func reveal(_ ids: Set<UUID>) {
        let urls = entries.filter { ids.contains($0.id) }.map { entry in
            URL(fileURLWithPath: entry.status == .done ? entry.trashPath ?? entry.snapshot.path : entry.snapshot.path)
        }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }
}
