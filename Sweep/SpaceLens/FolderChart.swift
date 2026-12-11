import AppKit
import QuickLook
import SwiftUI
import SweepCore

/// What the pointer is over in a chart.
enum ChartHit {
    /// An item, given as the chain of nodes from just inside the open folder down to it.
    case item([ScanNode])
    /// The sunburst's middle, which stands for the open folder itself.
    case center
}

/// A way of drawing one folder's contents. The treemap and the sunburst differ only here.
protocol ChartDrawing {
    func hit(_ point: CGPoint) -> ChartHit?
    func draw(in context: inout GraphicsContext, hovered: ScanNode?, selected: ScanNode?)
}

/// One folder drawn as a treemap or sunburst, with everything you can do to it:
/// hover for a tooltip, click to open, Space for Quick Look, right-click for Reveal in Finder and Copy Path.
struct FolderChart: View {
    let model: SpaceLensModel
    let folder: ScanNode
    let style: ChartStyle

    @State private var hovered: [ScanNode]?
    /// The last item under the pointer. Unlike `hovered` it survives the pointer moving onto an open menu.
    @State private var menuTarget: [ScanNode]?
    @State private var selected: [ScanNode]?
    @State private var pointer: CGPoint = .zero
    @State private var previewURL: URL?

    var body: some View {
        GeometryReader { proxy in
            let drawing: any ChartDrawing = switch style {
            case .treemap: TreemapDrawing(folder: folder, size: proxy.size)
            case .sunburst: SunburstDrawing(folder: folder, size: proxy.size)
            }
            Canvas { context, _ in
                drawing.draw(in: &context, hovered: hovered?.last, selected: selected?.last)
            }
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    pointer = point
                    hovered = drawing.hit(point).flatMap { if case .item(let chain) = $0 { chain } else { nil } }
                    menuTarget = hovered
                case .ended:
                    hovered = nil
                }
            }
            .onTapGesture { point in click(drawing.hit(point)) }
            .overlay(alignment: .topLeading) { tooltip(in: proxy.size) }
            .contextMenu { menu }
        }
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.space) {
            togglePreview()
            return .handled
        }
        .quickLookPreview($previewURL)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Map of \(folder.name)")
        .accessibilityChildren {
            ForEach(folder.children) { child in
                Rectangle()
                    .accessibilityLabel(child.displayName)
                    .accessibilityValue("\(child.allocatedBytes.bytesText), \(child.detail)")
                    .accessibilityAddTraits(child.canOpen ? .isButton : [])
                    .accessibilityAction { model.open([child]) }
            }
        }
    }

    private func click(_ hit: ChartHit?) {
        switch hit {
        case .item(let chain):
            if chain.last?.canOpen == true {
                withAnimation(Motion.drill) { model.open(chain) }
            } else {
                selected = chain
            }
        case .center:
            withAnimation(Motion.drill) { model.goUp() }
        case nil:
            selected = nil
        }
    }

    private func togglePreview() {
        if previewURL != nil {
            previewURL = nil
        } else if let chain = hovered ?? selected, chain.last?.kind != .cloudFolder {
            previewURL = model.url(for: chain)
        }
    }

    @ViewBuilder private var menu: some View {
        if let chain = menuTarget, let node = chain.last {
            if node.canOpen {
                Button("Open") { model.open(chain) }
            }
            if let url = model.url(for: chain) {
                if node.kind != .cloudFolder {
                    Button("Quick Look") { previewURL = url }
                }
                Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                Button("Copy Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.path, forType: .string)
                }
            }
        }
    }

    /// Floats beside the pointer, flipping to the other side near the chart's right and bottom edges.
    @ViewBuilder private func tooltip(in size: CGSize) -> some View {
        if let node = hovered?.last {
            let width: CGFloat = 240, height: CGFloat = 66
            VStack(alignment: .leading, spacing: 2) {
                Text(node.displayName).font(.headline).lineLimit(1)
                Text(node.allocatedBytes.bytesText).monospacedDigit()
                Text(node.detail).foregroundStyle(.secondary).lineLimit(1)
            }
            .font(.callout)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: width, alignment: .leading)
            .fixedSize()
            .glassEffect(.regular, in: .rect(cornerRadius: 10))
            .offset(x: pointer.x + 16 + width > size.width ? max(0, pointer.x - width - 8) : pointer.x + 16,
                    y: pointer.y + 18 + height > size.height ? max(0, pointer.y - height - 8) : pointer.y + 18)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
