import SwiftUI
import SweepCore

/// Big files you haven't opened for months, largest first, with the size, age and kind as filters.
struct LargeOldTab: View {
    @Bindable var model: MyClutterModel
    @Binding var focus: UUID?

    var body: some View {
        Group {
            if let all = model.largeOld {
                let shown = all.filter { model.kind == nil || $0.kind == model.kind }
                if shown.isEmpty {
                    ClutterEmpty(title: "No large, old files", symbol: "checkmark.circle", message: emptyMessage)
                } else {
                    List(selection: $focus) {
                        Section {
                            ForEach(shown) { found in
                                ClutterRow(item: found.item, detail: detail(found), model: model).tag(found.id)
                            }
                        } header: {
                            Text("Nothing is ticked for you: a file you rarely open can still be your only copy")
                        }
                    }
                    .quickLookOnSpace(focus, in: shown.map(\.item), model: model)
                }
            } else {
                ProgressView("Looking for large files…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .safeAreaBar(edge: .top, spacing: 0) { filters }
    }

    private var filters: some View {
        HStack(spacing: 18) {
            Picker("Larger than", selection: $model.minimumBytes) {
                ForEach(model.sizeChoices, id: \.self) { Text($0.bytesText).tag($0) }
            }
            .fixedSize()
            Picker("Not opened for", selection: $model.unusedMonths) {
                ForEach(MyClutterModel.monthChoices, id: \.self) { Text($0 == 12 ? "a year" : "\($0) months").tag($0) }
            }
            .fixedSize()
            KindPicker(kind: $model.kind)
            Spacer()
            if model.busy.contains(.largeOld) { ProgressView().controlSize(.small) }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }

    private func detail(_ found: LargeOldItem) -> String {
        [found.kind.title, "last opened \(found.lastUsed.formatted(.relative(presentation: .named)))",
         ClutterPaths.folder(of: found.item.path, home: model.cleanup.home)].joined(separator: " · ")
    }

    private var emptyMessage: String {
        let kind = model.kind.map { "\($0.pluralTitle.lowercased()) " } ?? "files "
        let age = model.unusedMonths == 12 ? "a year" : "\(model.unusedMonths) months"
        return "Sweep found no \(kind)over \(model.minimumBytes.bytesText) left unopened for \(age) in your home folder. It doesn't look in Library, where apps keep their own data."
    }
}

/// Every kind, or one.
struct KindPicker: View {
    @Binding var kind: FileKind?

    var body: some View {
        Picker("Kind", selection: $kind) {
            Text("All kinds").tag(FileKind?.none)
            Divider()
            ForEach(FileKind.allCases, id: \.self) { Text($0.pluralTitle).tag(FileKind?.some($0)) }
        }
        .fixedSize()
    }
}

enum ClutterPaths {
    /// The folder a file is in, written from home ("~/Movies"), as people say it.
    static func folder(of path: String, home: String) -> String {
        let folder = (path as NSString).deletingLastPathComponent
        if folder == home { return "~" }
        return folder.hasPrefix(home + "/") ? "~" + folder.dropFirst(home.count) : folder
    }
}
