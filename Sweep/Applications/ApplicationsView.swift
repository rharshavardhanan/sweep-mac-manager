import SwiftUI
import SweepCore

/// Applications: installed apps with their leftovers, leftovers of deleted apps, updates and extensions.
/// Like Cleanup and My Clutter, nothing here changes a file; Uninstall, Reset and Review open the same sheet,
/// where a run (on the real Mac, a dry run) happens.
struct ApplicationsView: View {
    @Bindable var model: ApplicationsModel
    @State private var showInspector = true
    @State private var reviewing = false
    @Environment(\.sweepReduceTransparency) private var reduceTransparency
    #if DEBUG
    @MainActor private static var autoReviewed = false
    #endif

    var body: some View {
        content
            .safeAreaBar(edge: .top, spacing: 0) {
                if let root = model.cleanup.fixtureRoot { FixtureBanner(root: root) }
            }
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if model.tab == .leftovers {
                    SelectionBar(count: model.tickedOrphans.count, bytes: model.tickedOrphans.reduce(0) { $0 + $1.bytes },
                                 tint: SidebarItem.applications.accent, solid: reduceTransparency) { review(.orphans) }
                }
            }
            .navigationTitle("Applications")
            .navigationSubtitle(subtitle)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Show", selection: $model.tab) {
                        ForEach(ApplicationsModel.Tab.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { Task { await model.scan(model.tab) } } label: {
                        Label("Scan Again", systemImage: "arrow.clockwise")
                    }
                    .keyboardShortcut("r")
                    .disabled(model.busy.contains(model.tab))
                    .help("Look again (⌘R)")
                }
                if model.tab == .apps {
                    ToolbarItem {
                        Button { showInspector.toggle() } label: { Label("Inspector", systemImage: "sidebar.trailing") }
                            .help(showInspector ? "Hide the inspector" : "Show the inspector")
                    }
                }
            }
            .inspector(isPresented: Binding(get: { showInspector && model.tab == .apps }, set: { showInspector = $0 })) {
                AppInspector(model: model, review: review)
                    .inspectorColumnWidth(min: 300, ideal: 340, max: 440)
            }
            .sheet(isPresented: $reviewing, onDismiss: { Task { await model.finishRun() } }) {
                ReviewSheet(model: model)
            }
            .task(id: model.tab) { await model.loadIfNeeded(model.tab) }
            #if DEBUG
            .onChange(of: model.scannedAt) {
                // `-SweepAppAction uninstall|reset` opens the review for the selected app once per launch
                // (with `-SweepCleanup run` it runs, in the fixture only).
                if let action = UserDefaults.standard.string(forKey: "SweepAppAction"), !Self.autoReviewed, model.focus != nil {
                    Self.autoReviewed = true
                    review(action == "reset" ? .reset : .uninstall)
                }
            }
            #endif
    }

    @ViewBuilder private var content: some View {
        switch model.tab {
        case .apps: AppsTab(model: model)
        case .leftovers: LeftoversTab(model: model)
        case .updates: UpdatesTab(model: model)
        case .extensions: ExtensionsTab(model: model)
        }
    }

    private func review(_ pending: ApplicationsModel.Pending) {
        model.pending = pending
        reviewing = true
    }

    private var subtitle: String {
        let place = model.cleanup.fixtureRoot == nil ? "" : "Test fixture · "
        guard !model.busy.contains(model.tab) || model.tab == .apps else { return place }
        switch model.tab {
        case .apps:
            guard let apps = model.apps else { return place }
            return place + (apps.count == 1 ? "1 app" : "\(apps.count.formatted()) apps")
        case .leftovers:
            guard let groups = model.orphans else { return place }
            return place + "\(groups.count == 1 ? "1 deleted app" : "\(groups.count.formatted()) deleted apps") · \(groups.reduce(0) { $0 + $1.bytes }.bytesText)"
        case .updates:
            guard let count = model.updateCount else { return place }
            return place + (count == 1 ? "1 update" : "\(count.formatted()) updates")
        case .extensions:
            guard let found = model.extensions else { return place }
            return place + (found.count == 1 ? "1 extension" : "\(found.count.formatted()) extensions")
        }
    }
}

/// One removable thing in Applications: an optional tick box, icon, name, a line about where it is, an optional
/// chip, and its size. Shared by the inspector's leftovers and the Leftovers tab.
struct AppItemRow: View {
    let item: CleanupItem
    /// Nil shows the name alone, on up to two lines (the narrow inspector).
    let detail: String?
    var chip: String?
    /// Nil when the item can't be ticked.
    var ticked: Binding<Bool>?

    var body: some View {
        HStack(spacing: 10) {
            // An item that can't be ticked keeps an empty, disabled box, so the rows line up.
            Toggle(isOn: ticked ?? .constant(false)) { Text("Select \(item.name)") }
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(ticked == nil)
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.path))
                .resizable()
                .frame(width: 20, height: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                // A zero-width space after each dot lets a bundle ID like com.docker.docker wrap between its parts.
                Text(item.name.replacingOccurrences(of: ".", with: ".\u{200B}")).lineLimit(2).truncationMode(.middle)
                    .accessibilityLabel(item.name)
                if let detail {
                    Text(detail).font(.callout).foregroundStyle(.readableSecondary).lineLimit(2).truncationMode(.middle)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            if let chip { Chip(text: chip) }
            Text(item.bytes.bytesText)
                .monospacedDigit()
                .foregroundStyle(.readableSecondary)
                .frame(minWidth: 64, alignment: .trailing)
        }
        .padding(.vertical, 1)
        .contextMenu { PathActions(path: item.path) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(item.name)
        .accessibilityValue([item.bytes.bytesText, detail, chip].compactMap(\.self).joined(separator: ", "))
    }
}

/// Reveal in Finder and Copy Path.
struct PathActions: View {
    let path: String

    var body: some View {
        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
        Button("Copy Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(path, forType: .string)
        }
    }
}
