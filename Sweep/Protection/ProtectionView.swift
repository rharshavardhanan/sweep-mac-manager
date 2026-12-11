import SwiftUI
import SweepCore

/// Protection: Malware Check, Background Items, the Mac's own security settings, and Privacy. Everything here only
/// reads until the user asks; quarantine and the privacy cleanup each confirm first and go through `RemovalEngine`.
struct ProtectionView: View {
    @Bindable var model: ProtectionModel
    @State private var showInspector = true
    @State private var reviewing = false
    /// The files a Quarantine button asked to move, waiting for the user's yes.
    @State private var confirming: QuarantineRequest?
    @Environment(\.sweepReduceTransparency) private var reduceTransparency

    var body: some View {
        content
            .safeAreaBar(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    if let root = model.cleanup.fixtureRoot { FixtureBanner(root: root) }
                    if let message = model.quarantineMessage {
                        Banner(text: message, symbol: "archivebox", tint: .blue) { model.dismissQuarantineMessage() }
                    }
                    if let problem = model.problem {
                        Banner(text: problem, symbol: "exclamationmark.triangle.fill", tint: .orange, dismiss: nil)
                    }
                }
            }
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if model.tab == .privacy, !(model.privacyItems ?? []).isEmpty {
                    SelectionBar(count: model.selectedItems.count, bytes: model.selectedItems.reduce(0) { $0 + $1.bytes },
                                 tint: SidebarItem.protection.accent, solid: reduceTransparency) { reviewing = true }
                }
            }
            .navigationTitle("Protection")
            .navigationSubtitle(subtitle)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Show", selection: $model.tab) {
                        ForEach(ProtectionModel.Tab.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { Task { await model.refresh(model.tab) } } label: {
                        Label("Check Again", systemImage: "arrow.clockwise")
                    }
                    .keyboardShortcut("r")
                    .disabled(model.busy.contains(model.tab))
                    .help("Look again (⌘R)")
                }
                if model.tab == .background {
                    ToolbarItem {
                        Button { showInspector.toggle() } label: { Label("Inspector", systemImage: "sidebar.trailing") }
                            .help(showInspector ? "Hide the inspector" : "Show the inspector")
                    }
                }
            }
            .inspector(isPresented: Binding(get: { showInspector && model.tab == .background }, set: { showInspector = $0 })) {
                BackgroundInspector(model: model, quarantine: ask)
                    .inspectorColumnWidth(min: 300, ideal: 340, max: 440)
            }
            .sheet(isPresented: $reviewing, onDismiss: { Task { await model.finishRun() } }) {
                ReviewSheet(model: model)
            }
            .confirmationDialog(confirming.map { "Quarantine \($0.label)?" } ?? "", isPresented: Binding(
                get: { confirming != nil }, set: { if !$0 { confirming = nil } }), presenting: confirming) { request in
                Button("Quarantine") { Task { await model.quarantine(request.paths, label: request.label) } }
                Button("Cancel", role: .cancel) {}
            } message: { request in
                Text(quarantineMessage(request))
            }
            .task(id: model.tab) { await model.loadIfNeeded(model.tab) }
            #if DEBUG
            .task(id: model.persistence?.count) {
                // `-SweepQuarantine <name>` quarantines that background item once, in the fixture, for the round trip.
                if let name = UserDefaults.standard.string(forKey: "SweepQuarantine"), model.cleanup.fixtureRoot != nil,
                   let item = model.persistence?.first(where: { $0.name == name }), model.canQuarantine(item) {
                    UserDefaults.standard.removeObject(forKey: "SweepQuarantine")
                    await model.quarantine(model.quarantineFiles(item), label: item.name)
                }
            }
            #endif
    }

    @ViewBuilder private var content: some View {
        switch model.tab {
        case .malware: MalwareTab(model: model, quarantine: ask)
        case .background: BackgroundItemsTab(model: model)
        case .security: SecurityTab(model: model)
        case .privacy: PrivacyTab(model: model)
        }
    }

    private func ask(_ request: QuarantineRequest) { confirming = request }

    private func quarantineMessage(_ request: QuarantineRequest) -> String {
        let names = request.paths.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
        let preview = model.cleanup.canMoveForReal ? "" : "\n\nThis is a dry run: Sweep shows what it would do and moves nothing. \(SweepSettings.previewNote)"
        return "\(names) will move into Sweep's quarantine folder, and every permission is removed so nothing can run it. A launch agent is unloaded first. You can restore everything from the Quarantine page." + preview
    }

    private var subtitle: String {
        let place = model.cleanup.fixtureRoot == nil ? "" : "Test fixture · "
        switch model.tab {
        case .malware:
            if let progress = model.malwareProgress { return place + "\(progress.scanned.formatted()) files checked" }
            guard let findings = model.findings else { return place }
            return place + (findings.isEmpty ? "No known malware" : findings.count == 1 ? "1 threat" : "\(findings.count) threats")
        case .background:
            guard let items = model.persistence else { return place }
            let flagged = model.flaggedItems.count
            return place + "\(items.count.formatted()) items" + (flagged == 0 ? "" : " · \(flagged) worth a look")
        case .security:
            guard let security = model.security else { return place }
            let on = [security.systemIntegrity, security.gatekeeper, security.fileVault, security.firewall].filter { $0 == .on }.count
            return place + "\(on) of 4 protections on"
        case .privacy:
            guard let items = model.privacyItems else { return place }
            return place + (items.count == 1 ? "1 item" : "\(items.count) items") + " · " + items.reduce(0) { $0 + $1.bytes }.bytesText
        }
    }
}

/// Files a Quarantine button asks to move, with the name the user knows them by.
struct QuarantineRequest {
    let label: String
    let paths: [String]
}

/// A one-line message across the top of the page, with an optional close button.
struct Banner: View {
    let text: String
    let symbol: String
    let tint: Color
    let dismiss: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            // No fixedSize here: in a safe-area bar it sets off a layout loop that leaves the whole window blank.
            Label { Text(text) } icon: {
                Image(systemName: symbol).foregroundStyle(tint)
            }
            Spacer()
            if let dismiss {
                Button("Dismiss", systemImage: "xmark", action: dismiss)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Dismiss")
            }
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background { Rectangle().fill(tint.opacity(0.12)).background(.background) }
    }
}
