import SwiftUI
import SweepCore

/// What the review sheet needs from a page: its ticked items, a way to run them through
/// `RemovalEngine`, and what the last run did. Cleanup and My Clutter both supply it, so the
/// sheet (and every word of its safety copy) exists once.
@MainActor protocol ReviewRunner: AnyObject, Observable {
    var selectedItems: [CleanupItem] { get }
    var lastRun: (items: [CleanupItem], outcomes: [UUID: RemovalEngine.Outcome])? { get }
    var isRunning: Bool { get }
    /// False while Dry run is on, and always on the real Mac in Debug builds.
    var canMoveForReal: Bool { get }
    /// What a run does: move to the Trash (everywhere) or replace duplicates with clones (My Clutter).
    var action: ReviewAction { get }
    func run(dryRun: Bool) async
    func finishRun() async
}

enum ReviewAction: Equatable {
    case moveToTrash, replaceWithClones
}

extension ReviewRunner {
    var action: ReviewAction { .moveToTrash }
}

/// The last stop before anything moves: every ticked item with its full path
/// and size, the total, and the Dry run switch. After a run, the same list
/// says what happened to each item, and why when it was left alone.
struct ReviewSheet<Runner: ReviewRunner>: View {
    let model: Runner
    @Environment(\.dismiss) private var dismiss
    /// Always on for the real Mac (the switch is locked); on by default in the fixture too.
    @State private var dryRun = true
    @State private var confirmingPermanent = false

    /// Settings › Safety chose permanent removal. Clone replacement always keeps the old copy in the Trash.
    private var permanent: Bool { SweepSettings.permanent && model.action == .moveToTrash }

    var body: some View {
        let items = model.lastRun?.items ?? model.selectedItems
        VStack(spacing: 0) {
            header(items)
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            Divider()
            List {
                ForEach(byRule(items), id: \.rule.id) { group in
                    Section(group.rule.title) {
                        ForEach(group.items) { ReviewRow(item: $0, outcome: model.lastRun?.outcomes[$0.id]) }
                    }
                }
            }
            Divider()
            footer.padding(16)
        }
        .frame(width: 640, height: 580)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Review cleanup")
        #if DEBUG
        .task {
            // `-SweepCleanup dryrun|run` runs straight away for screenshots ("run" moves only in the fixture).
            switch UserDefaults.standard.string(forKey: "SweepCleanup") {
            case "dryrun": await model.run(dryRun: true)
            case "run": dryRun = false; await model.run(dryRun: false)
            default: break
            }
        }
        #endif
    }

    // MARK: Header

    @ViewBuilder private func header(_ items: [CleanupItem]) -> some View {
        let total = items.reduce(0) { $0 + $1.bytes }.bytesText
        VStack(alignment: .leading, spacing: 4) {
            if let run = model.lastRun {
                let counts = Counts(run.outcomes.values, clones: model.action == .replaceWithClones, permanent: permanent)
                Text(counts.title).font(.title2.weight(.semibold))
                Text(counts.detail).foregroundStyle(.readableSecondary)
            } else if model.action == .replaceWithClones {
                Text(dryRun ? "Try replacing \(items.count.itemsText) with clones" : "Replace \(items.count.itemsText) with clones")
                    .font(.title2.weight(.semibold))
                Text("Each becomes a clone of the copy you keep: the same contents, dates and tags, sharing its space. The old copies go to the Trash. Sweep compares every pair again just before it acts.")
                    .foregroundStyle(.readableSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if permanent {
                Text(dryRun ? "Try deleting \(items.count.itemsText) permanently" : "Delete \(items.count.itemsText) permanently")
                    .font(.title2.weight(.semibold))
                Text("\(total). Permanent removal is on in Settings: these skip the Trash and can't be put back. Sweep checks each one again just before it acts.")
                    .foregroundStyle(.readableSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(dryRun ? "Try moving \(items.count.itemsText) to the Trash" : "Move \(items.count.itemsText) to the Trash")
                    .font(.title2.weight(.semibold))
                Text("\(total). Sweep checks each one again just before it acts, and leaves alone anything that changed.")
                    .foregroundStyle(.readableSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// What a finished run did, in numbers.
    private struct Counts {
        var moved = 0, wouldMove = 0, skipped = 0
        var clones = false, permanent = false

        init(_ outcomes: some Sequence<RemovalEngine.Outcome>, clones: Bool, permanent: Bool) {
            self.clones = clones
            self.permanent = permanent
            for outcome in outcomes {
                switch outcome {
                case .movedToTrash, .replacedWithClone, .quarantined, .deleted: moved += 1
                case .wouldMoveToTrash, .wouldReplaceWithClone, .wouldQuarantine: wouldMove += 1
                case .skipped: skipped += 1
                }
            }
        }

        var title: String {
            if clones {
                return moved > 0 ? "Replaced \(moved.itemsText) with clones" : "Dry run: \(wouldMove.itemsText) would be replaced with clones"
            }
            if permanent {
                return moved > 0 ? "Deleted \(moved.itemsText) permanently" : "Dry run: \(wouldMove.itemsText) would be deleted permanently"
            }
            return moved > 0 ? "Moved \(moved.itemsText) to the Trash" : "Dry run: \(wouldMove.itemsText) would move to the Trash"
        }

        var detail: String {
            let left = skipped == 0 ? "" : "\(skipped.itemsText) left alone, with the reason below. "
            if moved > 0 && permanent { return left + "They can't be put back." }
            return left + (moved > 0 ? "Put anything back from History." : "Nothing was moved.")
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(alignment: .center, spacing: 12) {
            if model.lastRun == nil {
                Toggle(isOn: $dryRun) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Dry run")
                        Text(model.canMoveForReal
                             ? "On: nothing moves. Sweep shows what would happen."
                             : SweepSettings.previewNote)
                            .font(.callout)
                            .foregroundStyle(.readableSecondary)
                    }
                }
                .toggleStyle(.switch)
                .disabled(!model.canMoveForReal)
            }
            Spacer()
            if model.isRunning { ProgressView().controlSize(.small) }
            if model.lastRun == nil {
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(dryRun ? "Run Dry Run" : model.action == .replaceWithClones ? "Replace with Clones"
                       : permanent ? "Delete Permanently…" : "Move to Trash") {
                    // The second confirmation the safety model asks for: the total, and that it can't be undone.
                    if permanent && !dryRun && model.canMoveForReal { confirmingPermanent = true; return }
                    Task { await model.run(dryRun: dryRun || !model.canMoveForReal) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.isRunning)
                .confirmationDialog("Delete \(model.selectedItems.count.itemsText) permanently?", isPresented: $confirmingPermanent) {
                    Button("Delete Permanently", role: .destructive) { Task { await model.run(dryRun: false) } }
                } message: {
                    Text("\(model.selectedItems.reduce(0) { $0 + $1.bytes }.bytesText) will be deleted without going to the Trash. This cannot be undone.")
                }
            } else {
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .controlSize(.large)
    }

    /// The items in rule order (the list's order), one group per rule.
    private func byRule(_ items: [CleanupItem]) -> [(rule: CleanupRule, items: [CleanupItem])] {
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

/// One item: what it is, exactly where it is, its size and, after a run, what happened to it.
private struct ReviewRow: View {
    let item: CleanupItem
    let outcome: RemovalEngine.Outcome?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(nsImage: OwnerApps.icon(owner: item.owner, path: item.path))
                .resizable()
                .frame(width: 18, height: 18)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 4 }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.owner.flatMap(OwnerApps.name(for:)) ?? item.name)
                Text(item.path)
                    .font(.callout.monospaced())
                    .foregroundStyle(.readableSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                if let outcome { OutcomeLabel(outcome: outcome) }
            }
            Spacer(minLength: 12)
            Text(item.bytes.bytesText)
                .monospacedDigit()
                .foregroundStyle(.readableSecondary)
        }
        .padding(.vertical, 2)
        // Like Cleanup's rows: one named row whose path and outcome stay readable (the path is selectable text).
        .accessibilityElement(children: .contain)
        .accessibilityLabel(item.owner.flatMap(OwnerApps.name(for:)) ?? item.name)
        .accessibilityValue(item.bytes.bytesText)
    }
}

private struct OutcomeLabel: View {
    let outcome: RemovalEngine.Outcome

    var body: some View {
        // Only the symbol carries the colour; the words stay at full contrast.
        Label {
            Text(text).foregroundStyle(isSkip ? Color.primary : .readableSecondary)
        } icon: {
            Image(systemName: symbol).foregroundStyle(tint)
        }
        .font(.callout)
    }

    private var isSkip: Bool { if case .skipped = outcome { true } else { false } }

    private var text: String {
        switch outcome {
        case .movedToTrash: "Moved to the Trash"
        case .wouldMoveToTrash: "Would move to the Trash"
        case .replacedWithClone: "Replaced with a clone. The old copy is in the Trash"
        case .wouldReplaceWithClone: "Would be replaced with a clone"
        case .quarantined: "Quarantined"
        case .wouldQuarantine: "Would be quarantined"
        case .deleted: "Deleted permanently"
        case .skipped(let reason): "Left alone. \(reason.text)"
        }
    }

    private var symbol: String {
        switch outcome {
        case .movedToTrash, .replacedWithClone, .quarantined, .deleted: "checkmark.circle.fill"
        case .wouldMoveToTrash, .wouldReplaceWithClone, .wouldQuarantine: "arrow.right.circle"
        case .skipped: "exclamationmark.triangle.fill"
        }
    }

    private var tint: Color {
        switch outcome {
        case .movedToTrash, .replacedWithClone, .quarantined, .deleted: .green
        case .wouldMoveToTrash, .wouldReplaceWithClone, .wouldQuarantine: .secondary
        case .skipped: .orange
        }
    }
}

private extension Int {
    /// "1 item", "31 items".
    var itemsText: String { self == 1 ? "1 item" : "\(formatted()) items" }
}
