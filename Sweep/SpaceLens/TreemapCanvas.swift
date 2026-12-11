import SwiftUI
import SweepCore

/// A folder as rectangles, each sized by the space it uses. Big folders also show their
/// own contents faintly inside, so you can see where to click next.
struct TreemapDrawing: ChartDrawing {
    private struct Tile {
        let node: ScanNode
        let rect: CGRect
        /// The folder's own children, drawn as a preview inside it.
        let inner: [CGRect]
    }

    private let tiles: [Tile]

    init(folder: ScanNode, size: CGSize) {
        let rects = Treemap.layout(folder.children.map { Double($0.allocatedBytes) }, in: CGRect(origin: .zero, size: size))
        tiles = zip(folder.children, rects).compactMap { node, rect in
            guard !rect.isNull, rect.width >= 2, rect.height >= 2 else { return nil }
            let tile = rect.insetBy(dx: 1, dy: 1)   // leaves a 2 pt gap between neighbours
            var inner: [CGRect] = []
            if node.canOpen, tile.width >= 120, tile.height >= 90 {
                // Below the label, inset so the preview reads as "inside" this tile.
                let area = CGRect(x: tile.minX + 5, y: tile.minY + 36, width: tile.width - 10, height: tile.height - 41)
                inner = Treemap.layout(node.children.map { Double($0.allocatedBytes) }, in: area)
                    .filter { !$0.isNull && $0.width >= 3 && $0.height >= 3 }
                    .map { $0.insetBy(dx: 0.75, dy: 0.75) }
            }
            return Tile(node: node, rect: tile, inner: inner)
        }
    }

    func hit(_ point: CGPoint) -> ChartHit? {
        tiles.first { $0.rect.contains(point) }.map { .item([$0.node]) }
    }

    func draw(in context: inout GraphicsContext, hovered: ScanNode?, selected: ScanNode?) {
        for tile in tiles {
            let color = tile.node.tint
            let radius = min(6, tile.rect.width / 4, tile.rect.height / 4)
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: tile.rect)
            // A tint of the category color, so dark labels read in Light mode and light labels in Dark mode.
            context.fill(shape, with: .color(color.opacity(tile.node === hovered ? 0.5 : 0.3)))
            context.stroke(shape, with: .color(color.opacity(0.55)), lineWidth: 1)
            for rect in tile.inner {
                let innerRadius = min(3, rect.width / 4, rect.height / 4)
                context.fill(RoundedRectangle(cornerRadius: innerRadius, style: .continuous).path(in: rect),
                             with: .color(color.opacity(0.22)))
            }
            if tile.node === selected {
                context.stroke(shape, with: .color(.primary), lineWidth: 2)
            }
            label(tile, in: context)
        }
    }

    /// Name and size in the tile's top-left corner, cut off at its edge, when the tile is big enough to read.
    private func label(_ tile: Tile, in context: GraphicsContext) {
        guard tile.rect.width >= 56, tile.rect.height >= 32 else { return }
        var layer = context
        layer.clip(to: Path(tile.rect.insetBy(dx: 6, dy: 3)))
        let origin = CGPoint(x: tile.rect.minX + 7, y: tile.rect.minY + 5)
        layer.draw(Text(tile.node.displayName).font(.caption.weight(.semibold)), at: origin, anchor: .topLeading)
        layer.draw(Text(tile.node.allocatedBytes.bytesText).font(.caption2).monospacedDigit().foregroundStyle(.secondary),
                   at: CGPoint(x: origin.x, y: origin.y + 15), anchor: .topLeading)
    }
}
