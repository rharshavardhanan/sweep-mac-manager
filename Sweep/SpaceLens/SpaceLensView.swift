import SwiftUI
import SweepCore

enum ChartStyle: String {
    case treemap, sunburst
}

/// The Space Lens page: a start screen, the scan in progress, then "This Mac" and the folder maps.
struct SpaceLensView: View {
    let model: SpaceLensModel
    /// Remembered between launches. `-spaceLensChart sunburst` on the command line also sets it.
    @AppStorage("spaceLensChart") private var chart: ChartStyle = .treemap

    var body: some View {
        content
            .navigationTitle("Space Lens")
            .navigationSubtitle(subtitle)
            .toolbar { toolbar }
            #if DEBUG
            .task { model.startIfRequested() }
            #endif
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .idle:
            StartView(model: model)
        case .scanning:
            ScanningView(model: model)
        case .failed(let message):
            ContentUnavailableView {
                Label("The scan stopped", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { model.scan() }
            }
        case .ready(let report):
            if let folder = model.folder {
                FolderLevel(model: model, folder: folder, chart: chart)
            } else {
                ThisMacView(model: model, report: report)
            }
        }
    }

    private var subtitle: String {
        guard model.report != nil, let finishedAt = model.finishedAt else { return "" }
        return "Measured \(finishedAt.formatted(date: .omitted, time: .shortened))"
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            // Keyboard navigation is instant: an animation on a shortcut only slows it down.
            Button { model.goUp() } label: { Label("Back", systemImage: "chevron.backward") }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(model.trail.isEmpty)
                .help("Go to the enclosing level (⌘[)")
        }
        if model.folder != nil {
            ToolbarItem {
                Picker("Chart", selection: $chart) {
                    Text("Treemap").tag(ChartStyle.treemap)
                    Text("Sunburst").tag(ChartStyle.sunburst)
                }
                .pickerStyle(.segmented)
                .help("Show folders as rectangles or as rings")
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Button { model.scan() } label: { Label("Scan", systemImage: "arrow.clockwise") }
                .keyboardShortcut("r")
                .disabled(model.isScanning)
                .help("Measure the disk again (⌘R)")
        }
    }
}

/// Before the first scan, or after one was cancelled.
private struct StartView: View {
    let model: SpaceLensModel

    var body: some View {
        ContentUnavailableView {
            Label("See what's using your disk", systemImage: "square.split.2x2")
                .foregroundStyle(.indigo)
        } description: {
            Text("Sweep measures your home folder and the rest of the disk, then draws the space as a map you can open folder by folder. It only reads. Nothing is moved or changed.")
            if let note = model.note {
                Text(note).foregroundStyle(.secondary)
            }
        } actions: {
            Button("Scan Disk") { model.scan() }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .controlSize(.large)
        }
    }
}

/// While the scan runs: what it's doing, how far along it is, and a way out.
private struct ScanningView: View {
    let model: SpaceLensModel
    @Environment(\.sweepReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "square.split.2x2")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.indigo)
                .symbolEffect(.pulse)
                .padding(.bottom, 4)
            Text(model.progressStage)
                .font(.title2.weight(.semibold))
            Group {
                if let fraction = model.progressFraction {
                    ProgressView(value: fraction)
                } else {
                    ProgressView().progressViewStyle(.linear)
                }
            }
            .frame(width: 340)
            Text(model.progressCounts)
                .monospacedDigit()
                .contentTransition(.numericText())
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: model.progress)
            Text(model.progressFolder)
                .font(.callout.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 520)
            Button("Cancel") { model.cancel() }
                .keyboardShortcut(.cancelAction)
                .padding(.top, 6)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One folder's map, with the way back above it and the color key below.
private struct FolderLevel: View {
    let model: SpaceLensModel
    let folder: ScanNode
    let chart: ChartStyle
    @Environment(\.sweepReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                breadcrumbs
                Spacer(minLength: 0)
                Text("\(folder.allocatedBytes.bytesText) · \(folder.itemCount.formatted()) items")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            ZStack {
                FolderChart(model: model, folder: folder, style: chart)
                    .id(folder.id)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            legend
        }
        .padding(20)
    }

    private var breadcrumbs: some View {
        HStack(spacing: 6) {
            crumb("This Mac", keeping: 0)
            ForEach(model.trail.indices, id: \.self) { index in
                Image(systemName: "chevron.forward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                if index == model.trail.count - 1 {
                    Text(model.title(ofTrailAt: index)).fontWeight(.semibold).lineLimit(1)
                } else {
                    crumb(model.title(ofTrailAt: index), keeping: index + 1)
                }
            }
        }
        .font(.title3)
    }

    private func crumb(_ title: String, keeping count: Int) -> some View {
        Button(title) { withAnimation(Motion.drill) { model.goBack(to: count) } }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .help("Go to \(title)")
    }

    private var legend: some View {
        HStack(spacing: 16) {
            ForEach(FileCategory.allCases, id: \.self) { category in
                Label {
                    Text(category.title)
                } icon: {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(category.color.opacity(0.55))
                        .frame(width: 10, height: 10)
                }
            }
            Spacer(minLength: 16)
            // The longest hint that fits; none at all in a narrow window.
            ViewThatFits(in: .horizontal) {
                Text("Click a folder to open it. Space previews. Right-click for more.")
                Text("Click to open. Space previews.")
                EmptyView()
            }
            .foregroundStyle(.tertiary)
            .lineLimit(1)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }
}
