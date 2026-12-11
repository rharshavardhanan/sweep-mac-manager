import Charts
import SwiftUI
import SweepCore

/// The Storage tile's ring and legend. Before a full scan it splits the disk into used, purgeable and free;
/// after one, used space is split by what it is, and the largest System Data parts are listed.
struct StorageRing: View {
    struct Slice: Identifiable {
        let title: String
        let bytes: Int64
        let color: Color
        var id: String { title }
    }

    let slices: [Slice]
    let free: Int64
    let capacity: Int64
    let topParts: [DiskReport.MeasuredPart]

    var body: some View {
        HStack(alignment: .center, spacing: 28) {
            Chart(slices) { slice in
                SectorMark(angle: .value("Size", slice.bytes), innerRadius: .ratio(0.66), angularInset: 1)
                    .cornerRadius(3)
                    .foregroundStyle(slice.color)
            }
            .chartLegend(.hidden)
            .frame(width: 172, height: 172)
            .overlay {
                VStack(spacing: 2) {
                    Text(free.bytesText).font(.title2.weight(.semibold)).monospacedDigit()
                    Text("free of \(capacity.bytesText)").font(.caption).foregroundStyle(.readableSecondary)
                }
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 7) {
                ForEach(slices) { slice in
                    HStack(spacing: 8) {
                        Circle().fill(slice.color).frame(width: 9, height: 9)
                        Text(slice.title)
                        Spacer(minLength: 12)
                        Text(slice.bytes.bytesText).monospacedDigit().foregroundStyle(.readableSecondary)
                    }
                }
                if !topParts.isEmpty {
                    Text("Largest in System Data")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.readableSecondary)
                        .padding(.top, 8)
                    ForEach(topParts) { part in
                        HStack {
                            Text(part.part.title).lineLimit(1)
                            Spacer(minLength: 12)
                            Text(part.bytes.bytesText).monospacedDigit()
                        }
                        .font(.caption)
                        .foregroundStyle(.readableSecondary)
                    }
                }
            }
            .font(.callout)
            .frame(maxWidth: 300)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// What VoiceOver reads for the tile.
    var spokenValue: String {
        "\(free.bytesText) free of \(capacity.bytesText). "
            + slices.map { "\($0.title) \($0.bytes.bytesText)" }.joined(separator: ", ")
    }
}

extension StorageRing {
    /// The ring from the quick checks: used, purgeable and free. Nil until the disk has been read.
    init?(quick: OverviewModel.Quick?) {
        guard let container = quick?.container, let purgeable = quick?.purgeable else { return nil }
        let used = container.capacity - container.free
        self.init(slices: [
            Slice(title: "Used", bytes: used - purgeable, color: .blue),
            Slice(title: "Purgeable", bytes: purgeable, color: .blue.opacity(0.4)),
            Slice(title: "Free", bytes: container.free, color: Color(nsColor: .quaternaryLabelColor)),
        ].filter { $0.bytes > 0 }, free: container.free, capacity: container.capacity, topParts: [])
    }

    /// The ring after a full scan: used space by what it is, each byte counted once.
    init(report: DiskReport) {
        let bytes = report.categoryBytes
        let kinds: [FileCategory] = [.apps, .developer, .media, .documents]
        let systemData = report.segment(.systemData) + report.segment(.unexplained)
        // Caches outside System Data and the macOS volumes are too small apart to earn their own colors.
        let rest = (bytes[.other] ?? 0) + (bytes[.caches] ?? 0) + report.segment(.macOS) + report.segment(.macOSSupport)
        let slices = kinds.map { Slice(title: $0.title, bytes: bytes[$0] ?? 0, color: $0.color) }
            + [Slice(title: "System Data", bytes: systemData, color: DiskReport.SegmentKind.systemData.color),
               Slice(title: "macOS and other", bytes: rest, color: .gray),
               Slice(title: "Free", bytes: report.segment(.free), color: DiskReport.SegmentKind.free.color)]
        self.init(slices: slices.filter { $0.bytes > 0 }, free: report.container.free,
                  capacity: report.container.capacity,
                  topParts: Array(report.parts.filter { $0.found && $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }.prefix(3)))
    }
}
