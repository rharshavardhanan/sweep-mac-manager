import SwiftUI
import SweepCore

/// Every installed app with its size (the app plus the leftovers that are surely its own), where it came from and
/// when it was last opened. Selecting one shows its leftovers in the inspector, with Uninstall and Reset.
struct AppsTab: View {
    @Bindable var model: ApplicationsModel

    var body: some View {
        Group {
            if model.apps != nil {
                let shown = model.shownApps
                if shown.isEmpty {
                    ClutterEmpty(title: "No unused apps", symbol: "checkmark.circle",
                                 message: "Every app here was opened in the last \(model.unusedMonths.map { $0 == 12 ? "year" : "\($0) months" } ?? "while").")
                } else {
                    List(selection: $model.focus) {
                        ForEach(shown) { AppRow(app: $0, detail: model.details[$0.path]).tag($0.path) }
                    }
                }
            } else {
                ProgressView("Looking for apps…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .safeAreaBar(edge: .top, spacing: 0) { filters }
    }

    private var filters: some View {
        HStack(spacing: 18) {
            Picker("Sort by", selection: $model.sort) {
                ForEach(ApplicationsModel.Sort.allCases) { Text($0.title).tag($0) }
            }
            .fixedSize()
            Picker("Show", selection: $model.unusedMonths) {
                Text("All apps").tag(Int?.none)
                Divider()
                ForEach(ApplicationsModel.monthChoices, id: \.self) {
                    Text($0 == 12 ? "Not opened for a year" : "Not opened for \($0) months").tag(Int?.some($0))
                }
            }
            .fixedSize()
            Spacer()
            if model.busy.contains(.apps) {
                // Sizes fill in after the list appears.
                ProgressView().controlSize(.small)
                Text("Measuring \(model.details.count) of \(model.apps?.count ?? 0)")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.readableSecondary)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }
}

private struct AppRow: View {
    let app: AppInfo
    let detail: ApplicationsModel.Detail?

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                .resizable()
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name).lineLimit(1)
                Text(line).font(.callout).foregroundStyle(.readableSecondary).lineLimit(1)
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 12)
            if app.isApple { Chip(text: "Made by Apple") }
            Text(detail.map { $0.bytes.bytesText } ?? "–")
                .monospacedDigit()
                .foregroundStyle(.readableSecondary)
                .frame(minWidth: 72, alignment: .trailing)
        }
        .padding(.vertical, 2)
        .contextMenu { PathActions(path: app.path) }
        .accessibilityElement(children: .combine)
    }

    private var line: String {
        let opened = app.lastUsed.map { "opened \($0.formatted(.relative(presentation: .named)))" } ?? "never opened"
        return [app.version.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }, app.source.title, opened]
            .compactMap(\.self).joined(separator: " · ")
    }
}
