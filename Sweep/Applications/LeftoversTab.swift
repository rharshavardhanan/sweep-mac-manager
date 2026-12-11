import SwiftUI
import SweepCore

/// Support files of apps that are no longer installed, one section per bundle ID. Nothing is ticked for you.
struct LeftoversTab: View {
    let model: ApplicationsModel

    var body: some View {
        if let groups = model.orphans {
            if groups.isEmpty {
                ClutterEmpty(title: "No leftovers", symbol: "checkmark.circle",
                             message: "Sweep found nothing in your Library named after an app that's no longer installed.")
            } else {
                List {
                    ForEach(groups) { group in
                        Section {
                            ForEach(group.items) { item in
                                AppItemRow(item: item, detail: ClutterPaths.folder(of: item.path, home: model.cleanup.home),
                                           ticked: Binding(get: { model.isSelected(item.id) }, set: { model.setSelected(item.id, $0) }))
                            }
                        } header: {
                            header(group)
                        }
                    }
                }
                .safeAreaBar(edge: .top, spacing: 0) {
                    Text("Nothing is ticked for you: an app may live outside your Applications folders, or be reinstalled later.")
                        .font(.callout)
                        .foregroundStyle(.readableSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 8)
                }
            }
        } else {
            ProgressView("Looking for leftovers…").frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func header(_ group: OrphanGroup) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(group.bundleID).lineLimit(1).truncationMode(.middle)
                if let app = model.sameDeveloper(as: group) {
                    Text("From the same developer as \(app.name), which is installed")
                        .font(.callout)
                        .foregroundStyle(.readableSecondary)
                }
            }
            Spacer()
            Text(group.bytes.bytesText).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}
