import CoreGraphics
import Foundation

/// A laid-out tile.
public struct TreemapTile<ID: Hashable & Sendable>: Sendable, Hashable {
    public let id: ID
    public let rect: CGRect
    public let weight: Double

    public init(id: ID, rect: CGRect, weight: Double) {
        self.id = id
        self.rect = rect
        self.weight = weight
    }
}

/// Squarified treemap layout (Bruls, Huizing & van Wijk). Pure and deterministic so it can be unit tested
/// and run off the main thread. Tile areas are proportional to weights; aspect ratios stay close to 1.
public enum SquarifiedTreemap {
    public static func layout<ID: Hashable & Sendable>(
        _ items: [(id: ID, weight: Double)],
        in bounds: CGRect
    ) -> [TreemapTile<ID>] {
        let positive = items.filter { $0.weight > 0 && $0.weight.isFinite }.sorted { $0.weight > $1.weight }
        guard !positive.isEmpty, bounds.width > 0, bounds.height > 0 else { return [] }
        let total = positive.reduce(0) { $0 + $1.weight }
        let area = Double(bounds.width * bounds.height)
        let scaled = positive.map { (id: $0.id, weight: $0.weight, area: $0.weight / total * area) }

        var result: [TreemapTile<ID>] = []
        result.reserveCapacity(scaled.count)
        var remaining = bounds
        var index = 0

        while index < scaled.count {
            let shortSide = Double(min(remaining.width, remaining.height))
            var row: [(id: ID, weight: Double, area: Double)] = [scaled[index]]
            var rowArea = scaled[index].area
            var next = index + 1
            while next < scaled.count {
                let candidate = scaled[next]
                let current = worstAspectRatio(row.map(\.area), rowArea: rowArea, side: shortSide)
                let withCandidate = worstAspectRatio(row.map(\.area) + [candidate.area], rowArea: rowArea + candidate.area, side: shortSide)
                if withCandidate > current { break }
                row.append(candidate)
                rowArea += candidate.area
                next += 1
            }

            // Lay the row along the short side of the remaining rectangle.
            let horizontal = remaining.width >= remaining.height
            let thickness = shortSide > 0 ? rowArea / shortSide : 0
            var offset = 0.0
            for (position, item) in row.enumerated() {
                let length = thickness > 0 ? item.area / thickness : 0
                let isLast = position == row.count - 1
                let rect: CGRect
                if horizontal {
                    // Column on the left edge; items stacked vertically.
                    let height = isLast ? Double(remaining.height) - offset : length
                    rect = CGRect(x: Double(remaining.minX), y: Double(remaining.minY) + offset, width: thickness, height: height)
                } else {
                    // Row on the top edge; items placed horizontally.
                    let width = isLast ? Double(remaining.width) - offset : length
                    rect = CGRect(x: Double(remaining.minX) + offset, y: Double(remaining.minY), width: width, height: thickness)
                }
                result.append(TreemapTile(id: item.id, rect: rect, weight: item.weight))
                offset += length
            }
            if horizontal {
                remaining = CGRect(
                    x: Double(remaining.minX) + thickness, y: Double(remaining.minY),
                    width: max(0, Double(remaining.width) - thickness), height: Double(remaining.height)
                )
            } else {
                remaining = CGRect(
                    x: Double(remaining.minX), y: Double(remaining.minY) + thickness,
                    width: Double(remaining.width), height: max(0, Double(remaining.height) - thickness)
                )
            }
            index = next
        }
        return result
    }

    /// Lays out `items` so that tiles stay large enough to read and click. Whenever a tile's shorter side, minus
    /// `padding` on each side, would be under `minimumSide`, that item and every smaller one are merged into a
    /// single tile identified by `bucket`, and the layout is computed again. An item that already carries the
    /// `bucket` identifier (items merged earlier, for example beyond a count limit) joins it.
    ///
    /// Areas stay proportional: the merged tile weighs what its items weigh together, so it can itself be small
    /// when they weigh little. A single small item is never merged on its own, since a merged tile of one would be
    /// just as small. Returns the tiles and the identifiers merged into the bucket, largest first.
    public static func layout<ID: Hashable & Sendable>(
        _ items: [(id: ID, weight: Double)],
        in bounds: CGRect,
        minimumSide: Double,
        padding: Double = 0,
        mergingInto bucket: ID
    ) -> (tiles: [TreemapTile<ID>], merged: [ID]) {
        let valid = items.filter { $0.weight > 0 && $0.weight.isFinite }
        var kept = valid.filter { $0.id != bucket }.sorted { $0.weight > $1.weight }
        var bucketWeight = valid.filter { $0.id == bucket }.reduce(0) { $0 + $1.weight }
        var merged: [ID] = []
        while true {
            let current = kept + (bucketWeight > 0 ? [(id: bucket, weight: bucketWeight)] : [])
            let tiles = layout(current, in: bounds)
            let rects = Dictionary(tiles.map { ($0.id, $0.rect) }, uniquingKeysWith: { first, _ in first })
            guard let cut = kept.firstIndex(where: { item in
                guard let rect = rects[item.id] else { return true }
                return Double(min(rect.width, rect.height)) - 2 * padding < minimumSide
            }) else { return (tiles, merged) }
            if kept.count - cut == 1 && bucketWeight == 0 { return (tiles, merged) }
            let moving = kept[cut...]
            bucketWeight += moving.reduce(0) { $0 + $1.weight }
            merged += moving.map(\.id)
            kept.removeSubrange(cut...)
        }
    }

    private static func worstAspectRatio(_ areas: [Double], rowArea: Double, side: Double) -> Double {
        guard rowArea > 0, side > 0, let largest = areas.max(), let smallest = areas.min(), smallest > 0 else {
            return .infinity
        }
        let sideSquared = side * side
        let rowSquared = rowArea * rowArea
        return max(sideSquared * largest / rowSquared, rowSquared / (sideSquared * smallest))
    }
}
