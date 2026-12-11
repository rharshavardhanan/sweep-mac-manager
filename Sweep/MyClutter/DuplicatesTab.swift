import SwiftUI
import SweepCore

/// Files with exactly the same bytes, one section per set of copies. Select Duplicates ticks all but one copy
/// (the keep rule picks which); a set can never have every copy ticked.
struct DuplicatesTab: View {
    @Bindable var model: MyClutterModel
    @Binding var focus: UUID?
    /// Opens the shared review sheet (here, for Replace with Clones).
    let review: () -> Void

    var body: some View {
        Group {
            if let groups = model.duplicates, !model.busy.contains(.duplicates) {
                if groups.isEmpty {
                    ClutterEmpty(title: "No duplicates", symbol: "checkmark.circle", message: emptyMessage)
                } else {
                    let items = groups.flatMap { $0.files.compactMap { model.duplicateItems[$0.id] } }
                    List(selection: $focus) {
                        ForEach(groups) { group in
                            Section {
                                ForEach(group.files) { file in
                                    if let item = model.duplicateItems[file.id] {
                                        ClutterRow(item: item, detail: detail(file), chip: chip(file), model: model)
                                            .tag(item.id)
                                    }
                                }
                            } header: {
                                GroupHeader(group: group, model: model)
                            }
                        }
                    }
                    .quickLookOnSpace(focus, in: items, model: model)
                }
            } else {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Comparing files… \(model.duplicatesChecked.formatted()) checked")
                        .monospacedDigit()
                        .foregroundStyle(.readableSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .safeAreaBar(edge: .top, spacing: 0) { controls }
    }

    private var controls: some View {
        HStack(spacing: 14) {
            FoldersMenu(model: model)
            Picker("Keep", selection: keepChoice) {
                Text("Oldest copy").tag(KeepChoice.oldest)
                Text("Shortest path").tag(KeepChoice.shortestPath)
                Text(insideTitle).tag(KeepChoice.inside)
            }
            .fixedSize()
            Button("Select Duplicates") { model.autoSelectDuplicates() }
                .disabled(model.duplicates?.isEmpty ?? true)
                .help("Tick every copy except the one the Keep rule picks")
            Spacer()
            Button("Replace with Clones…") {
                model.reviewAction = .replaceWithClones
                review()
            }
            .disabled(!model.selectedItems.contains { $0.rule.id == "duplicate" })
            .help("Keep every file where it is, but make the ticked copies share the kept copy's space")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }

    private enum KeepChoice: Hashable { case oldest, shortestPath, inside }

    /// The picker shows three choices; picking "inside a folder" asks which folder.
    private var keepChoice: Binding<KeepChoice> {
        Binding {
            switch model.keepRule {
            case .oldest: .oldest
            case .shortestPath: .shortestPath
            case .inside: .inside
            }
        } set: { choice in
            switch choice {
            case .oldest: model.keepRule = .oldest; model.autoSelectDuplicates()
            case .shortestPath: model.keepRule = .shortestPath; model.autoSelectDuplicates()
            case .inside: model.keepInsideFolder()
            }
        }
    }

    private var insideTitle: String {
        if case .inside(let folder) = model.keepRule {
            return "Copy in " + ClutterPaths.folder(of: folder + "/x", home: model.cleanup.home)
        }
        return "Copy in a folder…"
    }

    private func detail(_ file: DuplicateFile) -> String {
        [ClutterPaths.folder(of: file.path, home: model.cleanup.home),
         "modified \(file.modified.formatted(date: .abbreviated, time: .omitted))"].joined(separator: " · ")
    }

    private func chip(_ file: DuplicateFile) -> String? {
        if DuplicateSelection.isProtected(file.path) { return "Protected" }
        if (file.cloneRefCount ?? 0) > 1 { return "Shares space" }
        return nil
    }

    private var emptyMessage: String {
        "Sweep found no files over 1 KB with the same contents in the folders it looked in. It skips Library, Photos libraries, app bundles and Git folders."
    }
}

/// "photo.jpg · 3 copies of 33.6 MB" on the left, the space the ticked copies would really give back on the right.
private struct GroupHeader: View {
    let group: DuplicateGroup
    let model: MyClutterModel

    var body: some View {
        let ticked = group.files.filter { model.selection.contains($0.id) }.count
        let back = group.reclaimableBytes(removing: model.selection)
        HStack {
            Text("\((group.files[0].path as NSString).lastPathComponent) · \(group.files.count) copies of \(group.files[0].allocatedBytes.bytesText)")
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            if ticked > 0 {
                Text(back == 0 ? "Nothing back: these copies already share space" : "\(back.bytesText) back")
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The folders Duplicates and Similar Photos look in, with Add Folder… and a way to stop looking in one.
struct FoldersMenu: View {
    let model: MyClutterModel

    var body: some View {
        Menu {
            ForEach(model.duplicateFolders, id: \.self) { folder in
                Button("Stop Looking in \(name(folder))") { model.removeDuplicateFolder(folder) }
                    .disabled(model.duplicateFolders.count == 1)
            }
            Divider()
            Button("Add Folder…") { model.addDuplicateFolder() }
        } label: {
            Text(model.duplicateFolders.count == 1 ? "In 1 folder" : "In \(model.duplicateFolders.count) folders")
        }
        .fixedSize()
        .help(model.duplicateFolders.map(name).joined(separator: ", "))
    }

    private func name(_ folder: String) -> String { ClutterPaths.folder(of: folder + "/x", home: model.cleanup.home) }
}
