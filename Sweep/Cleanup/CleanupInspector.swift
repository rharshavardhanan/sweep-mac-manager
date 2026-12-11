import SwiftUI
import SweepCore

/// The right-hand panel: for the selected rule or item, why Sweep lists it,
/// how sure it is, and where it lives.
struct CleanupInspector: View {
    let focus: CleanupView.Focus?
    let model: CleanupModel
    let groups: [CleanupView.RuleGroup]

    var body: some View {
        switch focus {
        case .rule(let id)?:
            if let group = groups.first(where: { $0.id == id }) { RuleDetail(group: group) } else { nothingSelected }
        case .item(let id)?:
            if let item = model.result?.items.first(where: { $0.id == id }) { ItemDetail(item: item) } else { nothingSelected }
        case nil:
            nothingSelected
        }
    }

    /// Not `ContentUnavailableView`: its gray text measures 3.2:1 on the inspector in Dark Mode, below the 4.5:1 floor.
    private var nothingSelected: some View {
        VStack(spacing: 8) {
            Image(systemName: "sidebar.trailing").font(.system(size: 36)).foregroundStyle(.readableSecondary)
                .accessibilityHidden(true)
            Text("Nothing selected").font(.headline)
            Text("Select a rule or an item to see why Sweep lists it and what happens if you clean it.")
                .foregroundStyle(.readableSecondary)
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct RuleDetail: View {
    let group: CleanupView.RuleGroup

    var body: some View {
        let rule = group.rule
        Form {
            Section {
                Label {
                    Text(rule.title).font(.title3.weight(.semibold))
                } icon: {
                    Image(systemName: RuleSymbol.name(for: rule.id)).foregroundStyle(SidebarItem.cleanup.accent)
                }
                LabeledContent("Found", readable: "\(group.items.count == 1 ? "1 item" : "\(group.items.count.formatted()) items") · \(group.bytes.bytesText)")
                if rule.reviewUnlessKnownOwner {
                    LabeledContent("Level", readable: "Safe for known apps")
                } else {
                    LabeledContent("Level") { SafetyLabel(safety: rule.safety) }
                }
                LabeledContent("Comes back by itself", readable: rule.regenerates ? "Yes" : "No")
                if let days = rule.olderThanDays {
                    LabeledContent("Only items older than", readable: "\(days) days")
                }
            }
            Section(rule.safety == .safe ? "Why it's safe" : "What to check") {
                Text(rule.why).fixedSize(horizontal: false, vertical: true)
                if rule.reviewUnlessKnownOwner {
                    Text("Caches of Apple's services, or of apps Sweep can't name, are listed for you to review and never ticked.")
                        .foregroundStyle(.readableSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Section("Where Sweep looks") {
                ForEach(rule.paths, id: \.self) { path in
                    Text(path).font(.callout.monospaced()).textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct ItemDetail: View {
    let item: CleanupItem

    var body: some View {
        let appName = item.owner.flatMap(OwnerApps.name(for:))
        let url = URL(fileURLWithPath: item.path)
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(nsImage: OwnerApps.icon(owner: item.owner, path: item.path))
                        .resizable()
                        .frame(width: 40, height: 40)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(appName ?? item.name).font(.title3.weight(.semibold))
                        if appName != nil { Text(item.name).foregroundStyle(.readableSecondary) }
                    }
                }
                LabeledContent("Size", readable: item.bytes.bytesText)
                LabeledContent("Level") { SafetyLabel(safety: item.safety) }
                LabeledContent("Used by", readable: owner(appName: appName))
                LabeledContent("Modified", readable: modified.formatted(date: .abbreviated, time: .shortened))
                LabeledContent("Rule", readable: item.rule.title)
            }
            Section("Location") {
                Text((item.path as NSString).abbreviatingWithTildeInPath)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    Button("Copy Path") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(item.path, forType: .string)
                    }
                }
            }
            if let reason = item.protectedInside {
                Section("Why Sweep leaves it alone") {
                    Text(RemovalEngine.SkipReason.protectedItemInside(reason).text)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Section(item.rule.safety == .safe ? "Why it's safe" : "What to check") {
                Text(item.rule.why).fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
    }

    private var modified: Date {
        let snapshot = item.candidate.snapshot
        return Date(timeIntervalSince1970: Double(snapshot.modifiedSeconds) + Double(snapshot.modifiedNanoseconds) / 1e9)
    }

    private func owner(appName: String?) -> String {
        guard let owner = item.owner else { return "Unknown" }
        let name = appName ?? (CacheOwner.isApple(owner) ? "macOS" : owner)
        return item.ownerIsRunning ? "\(name) (open now)" : name
    }
}
