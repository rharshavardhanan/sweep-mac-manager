import SwiftUI
import SweepCore

/// The whole disk in one bar, then each part of it in words: what it is, how big, and
/// for System Data, every named piece. Nothing is guessed; what Sweep can't name is "Unexplained".
struct ThisMacView: View {
    let model: SpaceLensModel
    let report: DiskReport
    @State private var showsParts = true
    @Environment(\.sweepReduceMotion) private var reduceMotion

    private var total: Int64 { max(1, report.segments.reduce(0) { $0 + $1.bytes }) }
    private var used: Int64 { report.container.capacity - report.container.free }
    private var diskName: String { report.container.volumes.first { $0.roles.contains("System") }?.name ?? "This Mac" }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(diskName).font(.title2.weight(.semibold))
                        Spacer()
                        Text("\(used.bytesText) used of \(report.container.capacity.bytesText)")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    DiskBar(report: report, total: total, open: open)
                    Text(footnote)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 6)
            }
            Section {
                ForEach(DiskReport.SegmentKind.displayOrder, id: \.self) { kind in
                    if kind == .systemData {
                        Button { withAnimation(reduceMotion ? nil : Motion.drill) { showsParts.toggle() } } label: { row(kind) }
                            .buttonStyle(.plain)
                            .help(showsParts ? "Hide the parts of System Data" : "Show the parts of System Data")
                            .accessibilityValue(showsParts ? "Expanded" : "Collapsed")
                        if showsParts {
                            ForEach(report.parts.sorted { $0.bytes > $1.bytes }) { part in
                                PartRow(part: part, percent: percent(part.bytes))
                            }
                        }
                    } else if kind.opensMap {
                        Button { open(kind) } label: { row(kind) }
                            .buttonStyle(.plain)
                            .help("Open the map of \(kind.title)")
                    } else {
                        row(kind)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func open(_ kind: DiskReport.SegmentKind) {
        let tree: SpaceLensModel.Tree? = switch kind {
        case .home: .home
        case .applicationsAndOther: .other
        default: nil
        }
        if let tree { withAnimation(Motion.drill) { model.open(tree) } }
    }

    private func row(_ kind: DiskReport.SegmentKind) -> some View {
        let bytes = report.segment(kind)
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Circle()
                .fill(kind.color)
                .frame(width: 10, height: 10)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title)
                Text(explanation(kind))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 16)
            Text(bytes.bytesText).monospacedDigit()
            Text(percent(bytes))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
            // One column for both arrows: "opens a map" points right, "shows its parts" turns down when open.
            Image(systemName: "chevron.forward")
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(kind == .systemData && showsParts ? 90 : 0))
                .opacity(kind.opensMap || kind == .systemData ? 1 : 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func percent(_ bytes: Int64) -> String {
        let share = Double(bytes) / Double(total)
        return bytes > 0 && share < 0.01 ? "<1%" : share.formatted(.percent.precision(.fractionLength(0)))
    }

    private func explanation(_ kind: DiskReport.SegmentKind) -> String {
        switch kind {
        case .home:
            return "Your home folder, apart from the parts listed under System Data."
        case .applicationsAndOther:
            return "Apps and the rest of the Data volume, apart from the parts listed under System Data."
        case .systemData:
            return "Caches, logs, app data and system files, broken into the parts below."
        case .unexplained:
            var text = "Space the Data volume uses that Sweep couldn't trace to a folder: places it can't read, file system bookkeeping, and files that changed during the scan."
            if !model.hadFullDiskAccess { text += " Turning on Full Disk Access lets Sweep explain more of it." }
            if report.overcountBytes > 0 {
                text += " Sweep counted \(report.overcountBytes.bytesText) more than the volume reports, because copies made by APFS share space."
            }
            return text
        case .macOS:
            return "The sealed, read-only system volume. Nothing here can be cleaned."
        case .macOSSupport:
            return "Preboot, Recovery and swap volumes, which macOS manages itself."
        case .free:
            return "Ready for new files now."
        }
    }

    private var footnote: String {
        var parts = ["macOS can free about \(report.purgeableBytes.bytesText) of the used space by itself when it needs room (purgeable)."]
        switch report.snapshotCount {
        case 0?: parts.append("No Time Machine local snapshots.")
        case 1?: parts.append("1 Time Machine local snapshot.")
        case let count?: parts.append("\(count) Time Machine local snapshots.")
        case nil: break
        }
        return parts.joined(separator: " ")
    }
}

/// The disk as one horizontal bar of colored parts. Home and Applications open their maps when clicked.
private struct DiskBar: View {
    let report: DiskReport
    let total: Int64
    let open: (DiskReport.SegmentKind) -> Void

    var body: some View {
        let kinds = DiskReport.SegmentKind.displayOrder.filter { report.segment($0) > 0 }
        GeometryReader { proxy in
            let room = proxy.size.width - CGFloat(max(0, kinds.count - 1)) * 2
            HStack(spacing: 2) {
                ForEach(kinds, id: \.self) { kind in
                    Rectangle()
                        .fill(kind.color)
                        .frame(width: max(1, room * CGFloat(report.segment(kind)) / CGFloat(total)))
                        .contentShape(Rectangle())
                        .onTapGesture { open(kind) }
                        .help("\(kind.title): \(report.segment(kind).bytesText)")
                        .accessibilityElement()
                        .accessibilityLabel(kind.title)
                        .accessibilityValue(report.segment(kind).bytesText)
                        .accessibilityAddTraits(kind.opensMap ? .isButton : [])
                }
            }
        }
        .frame(height: 26)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

/// One named part of System Data: what it is, where it lives, what Sweep will do about it, and its size.
/// Indented under System Data's title, with the same size, percent and arrow columns as the rows above.
private struct PartRow: View {
    let part: DiskReport.MeasuredPart
    let percent: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(part.part.title)
                Text(part.part.explanation)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                // One path per line: a path broken across lines is hard to read and to copy.
                Text(part.part.locations.map(\.display).joined(separator: "\n"))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Label(part.part.later.label, systemImage: part.part.later.symbol)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.leading, 20)   // the parent row's dot (10) and its spacing (10)
            Spacer(minLength: 16)
            Text(part.found ? part.bytes.bytesText : "Not found")
                .monospacedDigit()
                .foregroundStyle(part.found ? .primary : .secondary)
            Text(part.found ? percent : "")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
            Image(systemName: "chevron.forward").hidden()
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}
