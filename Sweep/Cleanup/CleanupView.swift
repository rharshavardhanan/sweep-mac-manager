import SwiftUI
import SweepCore

/// The Cleanup page: what each rule found, ticked where it's safe, with the
/// reason for every item one click away. Nothing here changes a file; the
/// Review button opens the sheet where a run (or, on the real Mac, a dry run) happens.
struct CleanupView: View {
    let model: CleanupModel
    @State private var focus: Focus?
    /// Groups the person opened or closed. The rest follow `opensByDefault`.
    @State private var expanded: [String: Bool] = [:]
    @State private var showInspector = true
    @State private var reviewing = false
    #if DEBUG
    @MainActor private static var autoReviewed = false
    #endif
    @Environment(\.sweepReduceTransparency) private var reduceTransparency

    enum Focus: Hashable {
        case rule(String)
        case item(UUID)
    }

    /// One rule and what it found, in the rules file's order.
    struct RuleGroup: Identifiable {
        let rule: CleanupRule
        let items: [CleanupItem]
        var id: String { rule.id }
        var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    }

    var body: some View {
        content
            .safeAreaBar(edge: .top, spacing: 0) {
                if let root = model.fixtureRoot { FixtureBanner(root: root) }
            }
            .navigationTitle("Cleanup")
            .navigationSubtitle(subtitle)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { Task { await model.scan() } } label: {
                        Label("Scan Again", systemImage: "arrow.clockwise")
                    }
                    .keyboardShortcut("r")
                    .disabled(model.isScanning)
                    .help("Look in every place again (⌘R)")
                }
                ToolbarItem {
                    Button { showInspector.toggle() } label: {
                        Label("Inspector", systemImage: "sidebar.trailing")
                    }
                    .help(showInspector ? "Hide the inspector" : "Show the inspector")
                }
            }
            .inspector(isPresented: $showInspector) {
                CleanupInspector(focus: focus, model: model, groups: groups)
                    .inspectorColumnWidth(min: 260, ideal: 300, max: 400)
            }
            .sheet(isPresented: $reviewing, onDismiss: { Task { await model.finishRun() } }) {
                ReviewSheet(model: model)
            }
            .task { await model.scanIfNeeded() }
            #if DEBUG
            .onChange(of: model.scannedAt) {
                // Items are ready here; the tool sizes may still be measuring.
                if let rule = UserDefaults.standard.string(forKey: "SweepCleanupFocus") {
                    expanded[rule] = true
                    focus = .rule(rule)
                }
                // `-SweepCleanup review|dryrun|run` opens the review sheet once per launch, for screenshots and UI tests.
                // Once: the rescan after the run changes `scannedAt` again, and must not reopen it.
                if UserDefaults.standard.string(forKey: "SweepCleanup") != nil, !Self.autoReviewed {
                    Self.autoReviewed = true
                    reviewing = true
                }
            }
            #endif
    }

    private var groups: [RuleGroup] {
        guard let items = model.result?.items else { return [] }
        var order: [String] = [], byRule: [String: [CleanupItem]] = [:], rules: [String: CleanupRule] = [:]
        for item in items {
            if byRule[item.rule.id] == nil { order.append(item.rule.id); rules[item.rule.id] = item.rule }
            byRule[item.rule.id, default: []].append(item)
        }
        return order.compactMap { id in rules[id].map { RuleGroup(rule: $0, items: byRule[id] ?? []) } }
    }

    private var subtitle: String {
        let place = model.fixtureRoot == nil ? "" : "Test fixture · "
        if model.isScanning && model.result == nil { return place + "Checking 15 places…" }
        guard let result = model.result else { return place }
        let total = result.items.reduce(0) { $0 + $1.bytes }
        let time = model.scannedAt?.formatted(date: .omitted, time: .shortened) ?? ""
        return place + "\(total.bytesText) in \(result.items.count.formatted()) items · checked \(time)"
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        if let result = model.result {
            if result.items.isEmpty && result.tools.isEmpty {
                ContentUnavailableView {
                    Label("Nothing to clean", systemImage: "checkmark.circle")
                } description: {
                    Text("Sweep checked all 15 places and found nothing to remove.")
                }
            } else {
                list(result)
            }
        } else if let problem = model.problem {
            ContentUnavailableView {
                Label("Couldn't check", systemImage: "exclamationmark.triangle")
            } description: {
                Text(problem)
            } actions: {
                Button("Try Again") { Task { await model.scan() } }
            }
        } else if let progress = model.progress, progress.total > 0 {
            // A browser cache can take ten seconds or more, so say what's being measured.
            ProgressView(value: Double(progress.done), total: Double(progress.total)) {
                Text(progress.current.isEmpty ? "Finishing…" : "Measuring \(progress.current)…")
                    .lineLimit(1)
                    .truncationMode(.middle)
            } currentValueLabel: {
                Text("\(progress.done.formatted()) of \(progress.total.formatted()) items").monospacedDigit()
            }
            .frame(width: 340)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ProgressView("Checking 15 places…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func list(_ result: CleanupScanResult) -> some View {
        List(selection: $focus) {
            Section {
                ForEach(groups) { group in
                    DisclosureGroup(isExpanded: isExpanded(group)) {
                        ForEach(group.items) { item in
                            ItemRow(item: item, model: model).tag(Focus.item(item.id))
                        }
                    } label: {
                        RuleRow(group: group, model: model)
                    }
                    .tag(Focus.rule(group.id))
                }
            } header: {
                Text("Moved to the Trash, so you can put anything back")
            }
            if !result.tools.isEmpty || model.isMeasuringTools {
                Section {
                    ForEach(result.tools, id: \.rule.id) { ToolRow(finding: $0) }
                    if model.isMeasuringTools && result.tools.isEmpty {
                        Label {
                            Text("Measuring the caches of uv, Docker, Homebrew and other tools…")
                                .foregroundStyle(.readableSecondary)
                        } icon: {
                            ProgressView().controlSize(.small)
                        }
                    }
                } header: {
                    Text("Cleaned with their own tools")
                } footer: {
                    Text("These tools delete for good, without the Trash, so Sweep doesn't run them. Copy a command and run it in Terminal when you're ready.")
                        .foregroundStyle(.readableSecondary)
                }
            }
        }
        // A safe-area *bar* (not inset) joins the scroll edge effect: rows under it are blurred out.
        .scrollEdgeEffectStyle(.hard, for: .bottom)
        .onKeyPress(.space) {
            guard case .item(let id)? = focus, let item = result.items.first(where: { $0.id == id }) else { return .ignored }
            model.setSelected(item, !model.isSelected(item))
            return .handled
        }
        .safeAreaBar(edge: .bottom, spacing: 0) {
            SelectionBar(count: model.selection.count, bytes: model.selectedBytes, tint: SidebarItem.cleanup.accent,
                         solid: reduceTransparency) { reviewing = true }
        }
    }

    /// Small groups start open, big ones (178 caches) start closed. A default rather than
    /// state set after the scan: the list ignores expansion changed in the update that builds it.
    private func isExpanded(_ group: RuleGroup) -> Binding<Bool> {
        Binding(get: { expanded[group.id] ?? (group.items.count <= 6) },
                set: { expanded[group.id] = $0 })
    }
}

// MARK: - Rows

/// One rule: a tick box for all its items, its title and what it found.
private struct RuleRow: View {
    let group: CleanupView.RuleGroup
    let model: CleanupModel

    struct ItemToggle: Identifiable {
        let id: UUID
        let isOn: Binding<Bool>
    }

    var body: some View {
        let selectable = group.items.filter(model.canSelect)
        let toggles = selectable.map { item in
            ItemToggle(id: item.id, isOn: Binding(get: { model.isSelected(item) }, set: { model.setSelected(item, $0) }))
        }
        HStack(spacing: 10) {
            Toggle(sources: toggles, isOn: \.isOn) { Text("Clean all \(group.rule.title)") }
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(toggles.isEmpty)
            Image(systemName: RuleSymbol.name(for: group.rule.id))
                .foregroundStyle(SidebarItem.cleanup.accent)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(group.rule.title).font(.headline)
                Text(summary).font(.callout).foregroundStyle(.readableSecondary)
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 12)
            if let safety = uniformSafety { SafetyLabel(safety: safety) }
            Text(group.bytes.bytesText)
                .monospacedDigit()
                .frame(minWidth: 72, alignment: .trailing)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(group.rule.title)
        .accessibilityValue("\(group.bytes.bytesText), \(summary)")
    }

    /// "178 items: 12 ticked, 160 to review, 6 in use"
    private var summary: String {
        let items = group.items
        let ticked = items.filter(model.isSelected).count
        let review = items.filter { $0.safety != .safe }.count
        let open = items.filter(\.ownerIsRunning).count
        let protected = items.filter { $0.protectedInside != nil }.count
        var parts = ["\(ticked) ticked"]
        if review > 0 { parts.append("\(review) to review") }
        if open > 0 { parts.append("\(open) in use") }
        if protected > 0 { parts.append("\(protected) protected") }
        let count = items.count == 1 ? "1 item" : "\(items.count) items"
        return "\(count): " + parts.joined(separator: ", ")
    }

    /// The label to show when every item shares one safety level.
    private var uniformSafety: CleanupRule.Safety? {
        let levels = Set(group.items.map(\.safety))
        return levels.count == 1 ? levels.first : nil
    }
}

/// One found item: its tick box, owner app, status and size.
private struct ItemRow: View {
    let item: CleanupItem
    let model: CleanupModel

    var body: some View {
        let appName = item.owner.flatMap(OwnerApps.name(for:))
        HStack(spacing: 10) {
            Toggle(isOn: Binding(get: { model.isSelected(item) }, set: { model.setSelected(item, $0) })) {
                Text("Clean \(appName ?? item.name)")
            }
            .toggleStyle(.checkbox)
            .labelsHidden()
            .disabled(!model.canSelect(item))
            Image(nsImage: OwnerApps.icon(owner: item.owner, path: item.path))
                .resizable()
                .frame(width: 20, height: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(appName ?? item.name).lineLimit(1).truncationMode(.middle)
                if let detail = detail(appName: appName) {
                    Text(detail).font(.callout).foregroundStyle(.readableSecondary).lineLimit(1)
                }
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 12)
            if item.ownerIsRunning {
                Chip(text: "Open")
                    .help("\(appName ?? "Its app") is open. Quit it to clean this.")
            } else if let reason = item.protectedInside {
                Chip(text: "Protected")
                    .help(RemovalEngine.SkipReason.protectedItemInside(reason).text)
            }
            Text(item.bytes.bytesText)
                .monospacedDigit()
                .foregroundStyle(.readableSecondary)
                .frame(minWidth: 72, alignment: .trailing)
        }
        .contextMenu {
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)]) }
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.path, forType: .string)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(appName ?? item.name)
        .accessibilityValue([item.bytes.bytesText, detail(appName: appName),
                             item.ownerIsRunning ? "open now, quit it to clean this" : nil,
                             item.protectedInside.map { RemovalEngine.SkipReason.protectedItemInside($0).text }]
            .compactMap(\.self).joined(separator: ", "))
    }

    /// Which folder an app's name stands for, and why a cache is left for review.
    private func detail(appName: String?) -> String? {
        var parts: [String] = []
        if appName != nil { parts.append(item.name) }
        if item.rule.reviewUnlessKnownOwner, item.safety == .review {
            if item.owner.map(CacheOwner.isApple) != true {
                parts.append("Sweep can't tell which app uses this")
            } else {
                parts.append(appName == nil ? "Used by macOS" : "Apple's own")
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// A tool rule: its size and the command that cleans it, to copy and run yourself.
private struct ToolRow: View {
    let finding: ToolFinding

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: RuleSymbol.name(for: finding.rule.id))
                .foregroundStyle(.secondary)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(finding.rule.title)
                Text(finding.rule.tool ?? "").font(.callout.monospaced()).foregroundStyle(.readableSecondary)
                    .textSelection(.enabled)
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 12)
            Button("Copy", systemImage: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(finding.rule.tool ?? "", forType: .string)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help("Copy “\(finding.rule.tool ?? "")”")
            Text(finding.bytes.bytesText)
                .monospacedDigit()
                .frame(minWidth: 72, alignment: .trailing)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
    }
}

struct SafetyLabel: View {
    let safety: CleanupRule.Safety

    var body: some View {
        switch safety {
        case .safe: Label("Safe", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .review: Label("Review", systemImage: "eye").foregroundStyle(.readableSecondary)
        case .careful: Label("Careful", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }
}

/// An SF Symbol for each rule, so the list can be scanned by eye.
enum RuleSymbol {
    static func name(for ruleID: String) -> String {
        switch ruleID {
        case "user-caches": "archivebox"
        case "playwright-browsers": "theatermasks"
        case "swiftpm-cache": "swift"
        case "user-logs": "doc.text"
        case "diagnostic-reports": "exclamationmark.bubble"
        case "xcode-derived-data": "hammer"
        case "xcode-archives": "shippingbox"
        case "xcode-device-support", "simulators": "iphone"
        case "gradle-caches": "cube"
        case "android-avd": "smartphone"
        case "mail-downloads": "paperclip"
        case "torch-hub", "huggingface-hub", "keras-downloads", "ollama": "brain"
        case "old-temp-files": "clock.arrow.circlepath"
        case "homebrew": "mug"
        case "docker": "externaldrive"
        default: "shippingbox"
        }
    }
}

// MARK: - Bars

/// The floating bar under a list: what's ticked, and the way to the review sheet. Shared by Cleanup and My Clutter.
struct SelectionBar: View {
    let count: Int
    let bytes: Int64
    let tint: Color
    let solid: Bool
    let review: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 1) {
                Text(count == 1 ? "1 item selected" : "\(count.formatted()) items selected").font(.headline)
                Text(bytes.bytesText).monospacedDigit()   // primary: gray on the glass bar measured 4.0:1
                    .contentTransition(.identity)
            }
            Spacer()
            Button("Review…", action: review)
                .buttonStyle(.borderedProminent)
                .tint(tint)
                .controlSize(.large)
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(count == 0)
                .help("See exactly what will move before anything happens (⌘⌫)")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .frame(maxWidth: 560)
        .floatingBackground(solid: solid)
        .padding(.bottom, 14)
        .accessibilityElement(children: .contain)
    }
}

extension View {
    /// Liquid Glass for a control that floats over content, or a solid bar when transparency is reduced.
    @ViewBuilder func floatingBackground(solid: Bool) -> some View {
        if solid {
            background(Color(nsColor: .windowBackgroundColor), in: .capsule)
                .overlay(Capsule().strokeBorder(.separator))
                .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
        } else {
            glassEffect(.regular, in: .capsule)
        }
    }
}

/// Says plainly that this window is working on a test fixture, not the Mac's files.
struct FixtureBanner: View {
    let root: String

    var body: some View {
        Label {
            Text("Test fixture. Sweep acts only inside \(root)")
                .lineLimit(1)
                .truncationMode(.middle)
        } icon: {
            Image(systemName: "testtube.2")
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        // Solid underneath, so the tint never mixes with whatever scrolls behind the bar.
        .background { Rectangle().fill(.orange.opacity(0.18)).background(.background) }
    }
}
