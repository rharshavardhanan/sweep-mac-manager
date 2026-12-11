import SwiftUI
import SweepCore

/// What's directly inside Downloads, newest first, by age. An installer for an app you already have says so.
struct DownloadsTab: View {
    @Bindable var model: MyClutterModel
    @Binding var focus: UUID?

    var body: some View {
        Group {
            if let all = model.downloads {
                let shown = all.filter { model.kind == nil || $0.kind == model.kind }
                if shown.isEmpty {
                    ClutterEmpty(title: model.kind == nil ? "Downloads is empty" : "Nothing of this kind",
                                 symbol: "arrow.down.circle", message: "Sweep lists what's directly inside your Downloads folder.")
                } else {
                    List(selection: $focus) {
                        ForEach(DownloadAge.allCases, id: \.self) { age in
                            let group = shown.filter { $0.age == age }.sorted { $0.item.bytes > $1.item.bytes }
                            if !group.isEmpty {
                                Section {
                                    ForEach(group) { found in
                                        ClutterRow(item: found.item, detail: detail(found),
                                                   chip: found.looksInstalled.map { "Looks installed: \($0)" }, model: model)
                                            .tag(found.id)
                                    }
                                } header: {
                                    HStack {
                                        Text(age.title)
                                        Spacer()
                                        Text("\(group.count == 1 ? "1 item" : "\(group.count) items") · \(group.reduce(0) { $0 + $1.item.bytes }.bytesText)")
                                            .monospacedDigit()
                                    }
                                    .accessibilityElement(children: .combine)   // one header, read as one line
                                }
                            }
                        }
                    }
                    .quickLookOnSpace(focus, in: shown.map(\.item), model: model)
                }
            } else {
                ProgressView("Looking in Downloads…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .safeAreaBar(edge: .top, spacing: 0) {
            HStack(spacing: 18) {
                KindPicker(kind: $model.kind)
                if let installers = model.downloads?.filter({ $0.looksInstalled != nil }), !installers.isEmpty {
                    Text("\(installers.count == 1 ? "1 installer" : "\(installers.count) installers") for apps you already have")
                        .foregroundStyle(.readableSecondary)
                }
                Spacer()
                if model.busy.contains(.downloads) { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
    }

    private func detail(_ found: DownloadItem) -> String {
        let snapshot = found.item.candidate.snapshot
        let kind = snapshot.kind == .directory ? "Folder" : found.kind.title
        let date = Date(timeIntervalSince1970: TimeInterval(snapshot.modifiedSeconds))
        return "\(kind) · added \(date.formatted(.relative(presentation: .named)))"
    }
}
