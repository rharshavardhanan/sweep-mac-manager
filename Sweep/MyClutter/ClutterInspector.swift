import SwiftUI
import SweepCore

/// The right-hand panel: for the selected file, what it is, where it is, and why My Clutter lists it.
struct ClutterInspector: View {
    let model: MyClutterModel
    let focus: UUID?

    var body: some View {
        if let focus, let item = model.allItems.first(where: { $0.id == focus }) {
            Detail(item: item, model: model,
                   largeOld: model.largeOld?.first { $0.id == focus },
                   download: model.downloads?.first { $0.id == focus })
        } else {
            // Not `ContentUnavailableView`: its gray text measures 3.2:1 on the inspector in Dark Mode.
            VStack(spacing: 8) {
                Image(systemName: "sidebar.trailing").font(.system(size: 36)).foregroundStyle(.readableSecondary)
                    .accessibilityHidden(true)
                Text("Nothing selected").font(.headline)
                Text("Select a file to see why it's listed. Press Space to look at it with Quick Look.")
                    .foregroundStyle(.readableSecondary)
            }
            .multilineTextAlignment(.center)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct Detail: View {
    let item: CleanupItem
    let model: MyClutterModel
    let largeOld: LargeOldItem?
    let download: DownloadItem?

    var body: some View {
        let snapshot = item.candidate.snapshot
        let modified = Date(timeIntervalSince1970: Double(snapshot.modifiedSeconds))
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: item.path))
                        .resizable()
                        .frame(width: 40, height: 40)
                        .accessibilityHidden(true)
                    Text(item.name).font(.title3.weight(.semibold)).lineLimit(2).truncationMode(.middle)
                }
                LabeledContent("Size", readable: item.bytes.bytesText)
                if let kind = largeOld?.kind ?? download?.kind {
                    LabeledContent("Kind", readable: snapshot.kind == .directory ? "Folder" : kind.title)
                }
                if let largeOld {
                    LabeledContent("Last opened", readable: largeOld.lastUsed.formatted(date: .abbreviated, time: .omitted))
                } else {
                    LabeledContent(download == nil ? "Modified" : "Added", readable: modified.formatted(date: .abbreviated, time: .shortened))
                }
                if let app = download?.looksInstalled {
                    LabeledContent("Looks installed", readable: app)
                }
            }
            Section("Location") {
                Text(ClutterPaths.folder(of: item.path, home: model.cleanup.home) + "/" + item.name)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                // Stacked: side by side, the three names don't fit the inspector's width.
                VStack(alignment: .leading, spacing: 6) { FileActions(path: item.path, model: model) }
                    .buttonStyle(.link)
            }
            if let group = model.group(containing: item.id), let file = group.files.first(where: { $0.id == item.id }) {
                Section("Copies") {
                    ForEach(group.files.filter { $0.id != item.id }) { other in
                        Text(ClutterPaths.folder(of: other.path, home: model.cleanup.home) + "/" + (other.path as NSString).lastPathComponent)
                            .font(.callout.monospaced())
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if (file.cloneRefCount ?? 0) > 1 {
                        Text("This file is already an APFS clone: it shares its space with another file, so removing it alone gives back \(file.privateBytes > 0 ? "only " + file.privateBytes.bytesText : "almost nothing").")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if DuplicateSelection.isProtected(file.path) {
                        Text("Sweep never ticks this copy: it's inside Photos, iCloud Drive or a Git project, which keep their own records of their files.")
                            .fixedSize(horizontal: false, vertical: true)
                    } else if !model.canSelect(item) {
                        Text("This is the last unticked copy. Sweep always keeps one.")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if let app = download?.looksInstalled {
                Section("Why it's probably done its job") {
                    Text("\(app) is already in your Applications folder, so this installer has probably been used. Sweep matched the names only: it never opens or mounts a disk image.")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Section("What to check") {
                Text(item.rule.why).fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
    }
}
