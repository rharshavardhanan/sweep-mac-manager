import QuickLook
import SwiftUI
import SweepCore

/// My Clutter: personal files worth a second look, in four tabs. Like Cleanup, nothing here changes a file;
/// Review opens the same sheet, where a run (on the real Mac, a dry run) happens. Nothing is ticked for you.
struct MyClutterView: View {
    @Bindable var model: MyClutterModel
    @State private var focus: UUID?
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
                SelectionBar(count: model.selection.count, bytes: model.selectedBytes, tint: SidebarItem.myClutter.accent,
                             solid: reduceTransparency) {
                    model.reviewAction = .moveToTrash
                    reviewing = true
                }
            }
            .navigationTitle("My Clutter")
            .navigationSubtitle(subtitle)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Show", selection: $model.tab) {
                        ForEach(MyClutterModel.Tab.allCases) { Text($0.title).tag($0) }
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
                ToolbarItem {
                    Button { showInspector.toggle() } label: { Label("Inspector", systemImage: "sidebar.trailing") }
                        .help(showInspector ? "Hide the inspector" : "Show the inspector")
                }
            }
            .inspector(isPresented: $showInspector) {
                ClutterInspector(model: model, focus: focus)
                    .inspectorColumnWidth(min: 260, ideal: 300, max: 400)
            }
            .sheet(isPresented: $reviewing, onDismiss: { Task { await model.finishRun() } }) {
                ReviewSheet(model: model)
            }
            .quickLookPreview($model.quickLook)
            .task(id: model.tab) { await model.loadIfNeeded(model.tab) }
            .onChange(of: model.tab) { focus = nil }
            #if DEBUG
            .onChange(of: model.scannedAt) {
                // `-SweepClutterFocus <file name>` selects that item, for inspector screenshots.
                if let name = UserDefaults.standard.string(forKey: "SweepClutterFocus"),
                   let item = model.allItems.first(where: { $0.name == name }) { focus = item.id }
                // `-SweepClutterReview trash|clones` opens the review sheet once per launch (with `-SweepCleanup run` it runs).
                if let action = UserDefaults.standard.string(forKey: "SweepClutterReview"), !Self.autoReviewed {
                    Self.autoReviewed = true
                    model.reviewAction = action == "clones" ? .replaceWithClones : .moveToTrash
                    reviewing = true
                }
            }
            #endif
    }

    @ViewBuilder private var content: some View {
        switch model.tab {
        case .largeOld: LargeOldTab(model: model, focus: $focus)
        case .downloads: DownloadsTab(model: model, focus: $focus)
        case .duplicates: DuplicatesTab(model: model, focus: $focus) { reviewing = true }
        case .similar: SimilarPhotosTab(model: model, focus: $focus)
        }
    }

    private var subtitle: String {
        let place = model.cleanup.fixtureRoot == nil ? "" : "Test fixture · "
        let items: [CleanupItem]? = switch model.tab {
        case .largeOld: model.largeOld.map { $0.map(\.item) }
        case .downloads: model.downloads.map { $0.map(\.item) }
        case .duplicates: model.duplicates.map { $0.flatMap { $0.files.compactMap { model.duplicateItems[$0.id] } } }
        case .similar: model.similar.map { $0.flatMap { $0.files.compactMap { model.similarItems[$0.id] } } }
        }
        guard let items, !model.busy.contains(model.tab) else { return place }
        if model.tab == .duplicates, let groups = model.duplicates {
            return place + "\(groups.count == 1 ? "1 set" : "\(groups.count.formatted()) sets") of copies"
        }
        if model.tab == .similar, let groups = model.similar {
            return place + "\(groups.count == 1 ? "1 group" : "\(groups.count.formatted()) groups")"
        }
        let total = items.reduce(0) { $0 + $1.bytes }
        // Short: the tab picker shares the title bar, and a longer subtitle gets cut off.
        return place + "\(items.count == 1 ? "1 item" : "\(items.count.formatted()) items") · \(total.bytesText)"
    }
}

/// One listed file: its tick box, icon, name, a line about why it's here, an optional chip, and its size.
/// Shared by every My Clutter tab so they read alike.
struct ClutterRow: View {
    let item: CleanupItem
    let detail: String
    var chip: String?
    /// Pictures show a small preview in place of the file icon.
    var thumbnail = false
    let model: MyClutterModel

    var body: some View {
        HStack(spacing: 10) {
            Toggle(isOn: Binding(get: { model.isSelected(item) }, set: { model.setSelected(item, $0) })) {
                Text("Select \(item.name)")
            }
            .toggleStyle(.checkbox)
            .labelsHidden()
            .disabled(!model.canSelect(item))   // the last copy of a duplicate, or one in Photos, iCloud or Git
            if thumbnail {
                Thumbnail(side: 44) { await Thumbnail.file(item.path, side: 88) }
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: item.path))
                    .resizable()
                    .frame(width: 22, height: 22)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.callout).foregroundStyle(.readableSecondary).lineLimit(1).truncationMode(.middle)
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 12)
            if let chip { Chip(text: chip) }
            Text(item.bytes.bytesText)
                .monospacedDigit()
                .foregroundStyle(.readableSecondary)
                .frame(minWidth: 72, alignment: .trailing)
        }
        .padding(.vertical, 2)
        .contextMenu { FileActions(path: item.path, model: model) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(item.name)
        .accessibilityValue([item.bytes.bytesText, detail, chip].compactMap(\.self).joined(separator: ", "))
    }
}

/// Quick Look, Reveal in Finder and Copy Path: the same three actions in menus and the inspector.
struct FileActions: View {
    let path: String
    let model: MyClutterModel

    var body: some View {
        Button("Quick Look") { model.quickLook = URL(fileURLWithPath: path) }
        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
        Button("Copy Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(path, forType: .string)
        }
    }
}

extension View {
    /// Space bar opens Quick Look on the focused row, as in the Finder.
    func quickLookOnSpace(_ focus: UUID?, in items: [CleanupItem], model: MyClutterModel) -> some View {
        onKeyPress(.space) {
            guard let focus, let item = items.first(where: { $0.id == focus }) else { return .ignored }
            model.quickLook = model.quickLook == nil ? URL(fileURLWithPath: item.path) : nil
            return .handled
        }
    }
}

/// A plain message for a tab with nothing to show, in readable contrast (see CleanupInspector's note).
struct ClutterEmpty: View {
    let title: String
    let symbol: String
    let message: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 36)).foregroundStyle(.readableSecondary).accessibilityHidden(true)
            Text(title).font(.headline)
            Text(message).foregroundStyle(.readableSecondary).frame(maxWidth: 420)
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
