import SwiftUI
import SweepCore

/// Browser history and cookies, and the Recent Items lists. Nothing is ticked for you, and a browser that is open
/// is left alone (its files are in use). Review opens the same sheet as Cleanup.
struct PrivacyTab: View {
    let model: ProtectionModel

    var body: some View {
        if let items = model.privacyItems {
            if items.isEmpty {
                ClutterEmpty(title: "Nothing to clear", symbol: "hand.raised",
                             message: "Sweep found no browser history, cookies or recent-items lists in the places it knows.")
            } else {
                List {
                    ForEach(groups(items), id: \.rule.id) { group in
                        Section {
                            ForEach(group.items) { item in
                                AppItemRow(item: item, detail: detail(item),
                                           chip: item.ownerIsRunning ? "Open" : nil,
                                           ticked: model.canSelect(item)
                                               ? Binding(get: { model.isSelected(item) }, set: { model.setSelected(item, $0) })
                                               : nil)
                            }
                        } header: {
                            // One text, so VoiceOver reads the title and the reason as one header.
                            Text("\(group.rule.title)\n\(Text(group.rule.why).font(.callout).foregroundStyle(.readableSecondary))")
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .safeAreaBar(edge: .top, spacing: 0) {
                    Text("Nothing is ticked for you. Clearing cookies signs you out of websites. Quit a browser to clear its files.")
                        .font(.callout)
                        .foregroundStyle(.readableSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 8)
                }
            }
        } else {
            ProgressView("Looking for browser data…").frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func detail(_ item: CleanupItem) -> String {
        let app = item.owner.flatMap(OwnerApps.name(for:))
        if item.ownerIsRunning { return "\(app ?? "Its app") is open, so this is left alone" }
        return app ?? ClutterPaths.folder(of: item.path, home: model.cleanup.home)
    }

    private func groups(_ items: [CleanupItem]) -> [(rule: CleanupRule, items: [CleanupItem])] {
        var groups: [(rule: CleanupRule, items: [CleanupItem])] = []
        for item in items {
            if let last = groups.indices.last, groups[last].rule.id == item.rule.id {
                groups[last].items.append(item)
            } else {
                groups.append((item.rule, [item]))
            }
        }
        return groups
    }
}
