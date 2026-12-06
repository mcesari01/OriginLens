import OriginLensCore
import SwiftUI

/// Layered block map: rounded blocks sized by space, grouped by category color families, with the next level
/// drawn inside each block. Risk is shown with badges and outline styles in addition to color.
struct StorageMapView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let snapshot: ExplorerSnapshot
    @State private var hovered: MapTile.Identity?
    @State private var showingOthers = false
    @FocusState private var isFocused: Bool

    /// Blocks whose shorter side would be under this are merged into one “more items” block, which lists them:
    /// smaller blocks could be neither read nor clicked.
    static let minimumBlockSide: Double = 24
    /// Space between neighbouring blocks, on each side.
    static let blockPadding: CGFloat = 2.5

    struct PlacedTile: Identifiable {
        let tile: MapTile
        let rect: CGRect
        let inner: [(rect: CGRect, inner: MapTile.Inner)]
        var id: MapTile.Identity { tile.id }
    }

    var body: some View {
        GeometryReader { proxy in
            let placed = layout(in: CGRect(origin: .zero, size: proxy.size))
            ZStack(alignment: .topLeading) {
                if placed.isEmpty {
                    ContentUnavailableView(
                        String(localized: "Empty Folder"),
                        systemImage: "folder",
                        description: Text(snapshot.focus.scanState == .inaccessible
                            ? String(localized: "OriginLens could not read this folder. See Diagnostics for details.")
                            : String(localized: "This folder contains no measurable items."))
                    )
                    .frame(width: proxy.size.width, height: proxy.size.height)
                }
                ForEach(placed) { item in
                    TileView(
                        tile: item.tile,
                        inner: item.inner,
                        size: item.rect.size,
                        isSelected: item.tile.nodeID != nil && item.tile.nodeID == model.explorer.selectedID,
                        isHovered: hovered == item.id,
                        isEmphasised: model.explorer.isEmphasised(item.tile.displayCategory),
                        isInReview: item.tile.nodeID.flatMap { model.scan.tree?.path(of: $0) }.map { model.cleanup.contains(path: $0) } ?? false
                    )
                    .frame(width: item.rect.width, height: item.rect.height)
                    .offset(x: item.rect.minX, y: item.rect.minY)
                    .onHover { inside in
                        if inside { hovered = item.id } else if hovered == item.id { hovered = nil }
                    }
                    .onTapGesture(count: 2) { open(item.tile) }
                    .simultaneousGesture(TapGesture().onEnded { select(item.tile) })
                    .contextMenu {
                        if let id = item.tile.nodeID { NodeContextMenu(nodeID: id) }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(accessibilityLabel(for: item.tile))
                    .accessibilityHint(accessibilityHint(for: item.tile))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAddTraits(item.tile.nodeID == model.explorer.selectedID ? .isSelected : [])
                    .accessibilityAction { select(item.tile) }
                    .accessibilityAction(named: String(localized: "Open")) { open(item.tile) }
                    .accessibilityIdentifier(item.tile.identity == .others ? "mapTile.others" : "mapTile.\(item.tile.name)")
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .popover(
                isPresented: $showingOthers,
                attachmentAnchor: .rect(.rect(placed.first { $0.id == .others }?.rect ?? .zero)),
                arrowEdge: .top
            ) {
                if let others = placed.first(where: { $0.id == .others })?.tile {
                    MapOthersList(tile: others) { showingOthers = false }
                }
            }
            .id(snapshot.focus.id)
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.985)))
            .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: snapshot.focus.id)
            .overlay(alignment: .bottom) { hoverCard(placed) }
        }
        .background(Theme.canvasBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(.return) {
            guard let id = model.explorer.selectedID, let tile = snapshot.tiles.first(where: { $0.nodeID == id }) else { return .ignored }
            open(tile)
            return .handled
        }
        .onKeyPress(.escape) {
            model.explorer.goUp(tree: model.scan.tree, sizeMode: model.settings.settings.sizeMode, revision: model.scan.treeRevision)
            return .handled
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            moveSelection(press.key)
            return .handled
        }
        .onAppear { isFocused = true }
        .onChange(of: snapshot.focus.id) { showingOthers = false }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Storage map of \(snapshot.focus.name)"))
        .accessibilityIdentifier("storageMap")
    }

    private func layout(in bounds: CGRect) -> [PlacedTile] {
        let inset = bounds.insetBy(dx: 4, dy: 4)
        let result = SquarifiedTreemap.layout(
            snapshot.tiles.map { (id: $0.identity, weight: Double($0.size)) },
            in: inset,
            minimumSide: Self.minimumBlockSide,
            padding: Double(Self.blockPadding),
            mergingInto: MapTile.Identity.others
        )
        var byID = Dictionary(uniqueKeysWithValues: snapshot.tiles.map { ($0.identity, $0) })
        if !result.merged.isEmpty {
            // Blocks too small to see join the “more items” block, with those beyond the count limit.
            let small = result.merged.compactMap { byID[$0] }
            let earlier = byID[.others]
            byID[.others] = .others(
                count: small.count + (earlier?.itemCount ?? 0),
                size: small.reduce(0) { $0 + $1.size } + (earlier?.size ?? 0),
                members: small.compactMap(\.nodeID) + (earlier?.members ?? [])
            )
        }
        return result.tiles.compactMap { placed in
            guard let tile = byID[placed.id] else { return nil }
            let rect = placed.rect.insetBy(dx: Self.blockPadding, dy: Self.blockPadding)
            guard rect.width >= 2, rect.height >= 2 else { return nil }
            var innerRects: [(CGRect, MapTile.Inner)] = []
            let headerHeight: CGFloat = rect.height > 70 && rect.width > 90 ? 34 : 0
            let content = CGRect(x: 6, y: headerHeight + 6, width: rect.width - 12, height: rect.height - headerHeight - 12)
            if !tile.inner.isEmpty, content.width > 24, content.height > 18 {
                let innerLayout = SquarifiedTreemap.layout(tile.inner.enumerated().map { (id: $0.offset, weight: Double($0.element.size)) }, in: content)
                innerRects = innerLayout.map { ($0.rect.insetBy(dx: 1.5, dy: 1.5), tile.inner[$0.id]) }
            }
            return PlacedTile(tile: tile, rect: rect, inner: innerRects)
        }
    }

    private func select(_ tile: MapTile) {
        isFocused = true
        if tile.identity == .others {
            showingOthers = true
            return
        }
        guard let id = tile.nodeID else { return }
        model.select(id)
    }

    private func open(_ tile: MapTile) {
        if tile.identity == .others {
            showingOthers = true
            return
        }
        guard let id = tile.nodeID else { return }
        if tile.isDrillable {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
                model.explorer.drill(into: id, tree: model.scan.tree, sizeMode: model.settings.settings.sizeMode, revision: model.scan.treeRevision)
            }
            model.select(nil)
        } else {
            model.select(id)
            model.showInspector = true
        }
    }

    private func moveSelection(_ key: KeyEquivalent) {
        let placed = layout(in: CGRect(x: 0, y: 0, width: 1_000, height: 700))
        guard !placed.isEmpty else { return }
        guard let currentID = model.explorer.selectedID, let current = placed.first(where: { $0.tile.nodeID == currentID }) else {
            select(placed[0].tile)
            return
        }
        let origin = CGPoint(x: current.rect.midX, y: current.rect.midY)
        let candidates = placed.filter { item in
            guard item.tile.nodeID != nil, item.id != current.id else { return false }
            switch key {
            case .leftArrow: return item.rect.midX < origin.x - 1
            case .rightArrow: return item.rect.midX > origin.x + 1
            case .upArrow: return item.rect.midY < origin.y - 1
            default: return item.rect.midY > origin.y + 1
            }
        }
        let best = candidates.min { lhs, rhs in
            distance(lhs.rect, from: origin, key: key) < distance(rhs.rect, from: origin, key: key)
        }
        if let best { select(best.tile) }
    }

    private func distance(_ rect: CGRect, from origin: CGPoint, key: KeyEquivalent) -> CGFloat {
        let dx = rect.midX - origin.x
        let dy = rect.midY - origin.y
        let isHorizontal = key == .leftArrow || key == .rightArrow
        return isHorizontal ? abs(dx) + abs(dy) * 2 : abs(dy) + abs(dx) * 2
    }

    private func accessibilityLabel(for tile: MapTile) -> String {
        if tile.identity == .others { return [tile.name, tile.size.bytesText].joined(separator: ", ") }
        var parts = [tile.name, tile.size.bytesText, tile.category.title, tile.safety.title]
        if tile.state != .complete { parts.append(tile.state.title) }
        return parts.joined(separator: ", ")
    }

    private func accessibilityHint(for tile: MapTile) -> String {
        if tile.identity == .others { return String(localized: "Lists the items too small to show on the map") }
        return tile.isDrillable ? String(localized: "Double-click or press Return to open") : ""
    }

    private func hoverDetail(_ tile: MapTile) -> String {
        if tile.identity == .others { return String(localized: "Click to list them") }
        if tile.displayCategory != tile.category {
            return String(localized: "Mostly \(tile.displayCategory.title) · \(Plural.items(tile.itemCount))")
        }
        return "\(tile.category.title) · \(Plural.items(tile.itemCount))"
    }

    @ViewBuilder
    private func hoverCard(_ placed: [PlacedTile]) -> some View {
        if let hovered, let tile = placed.first(where: { $0.id == hovered })?.tile {
            HStack(spacing: 10) {
                CategoryIcon(category: tile.displayCategory, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(tile.name).font(.callout.weight(.semibold)).lineLimit(1)
                    Text(hoverDetail(tile))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(tile.size.bytesText).font(.callout.monospacedDigit())
                if tile.identity != .others {
                    SafetyBadge(level: tile.safety)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
            .padding(12)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// The items merged into the map's “more items” block, listed: the map has no room to show them one by one.
struct MapOthersList: View {
    @Environment(AppModel.self) private var model
    let tile: MapTile
    let dismiss: () -> Void

    var body: some View {
        let nodes = members
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tile.name).font(.headline)
                Text(String(localized: "\(tile.size.bytesText) in total. Too small to show one by one on the map."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(nodes, id: \.id) { node in
                        Button {
                            model.select(node.id)
                            model.showInspector = true
                        } label: {
                            row(node)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("mapOthersRow.\(node.name)")
                    }
                }
            }
            .frame(width: 400, height: min(CGFloat(max(nodes.count, 1)) * 30, 320))
            HStack {
                Spacer()
                Button(String(localized: "Show in List")) {
                    model.explorer.mode = .list
                    dismiss()
                }
                .accessibilityIdentifier("mapOthersShowList")
            }
        }
        .padding(14)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mapOthersList")
    }

    private var members: [FileNode] {
        let sizeMode = model.settings.settings.sizeMode
        let nodes = model.scan.tree?.read { reader in
            tile.members.compactMap { reader.contains($0) ? reader.fileNode($0) : nil }
        } ?? []
        return nodes.sorted { $0.size(for: sizeMode) > $1.size(for: sizeMode) }
    }

    private func row(_ node: FileNode) -> some View {
        HStack(spacing: 8) {
            CategoryIcon(category: node.compactClassification.category, size: 20)
            Text(node.name).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            Text(node.size(for: model.settings.settings.sizeMode).bytesText)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            SafetyBadge(level: model.explorer.snapshot?.effectiveSafety[node.id] ?? node.safetyLevel, compact: true)
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
    }
}

struct TileView: View {
    let tile: MapTile
    let inner: [(rect: CGRect, inner: MapTile.Inner)]
    let size: CGSize
    let isSelected: Bool
    let isHovered: Bool
    let isEmphasised: Bool
    let isInReview: Bool

    var body: some View {
        let radius = min(10, min(size.width, size.height) / 4)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let base = tile.kind == .smallItems ? Color.secondary.opacity(0.35) : Theme.color(for: tile.displayCategory)
        ZStack(alignment: .topLeading) {
            shape.fill(
                LinearGradient(
                    colors: [base.opacity(isHovered ? 1 : 0.92), base.opacity(isHovered ? 0.82 : 0.72)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
            )
            if tile.displayCategory == .unknown || tile.kind == .smallItems {
                HatchPattern().clipShape(shape).opacity(0.22)
            }
            if !inner.isEmpty {
                let colors = Dictionary(uniqueKeysWithValues: Set(inner.map(\.inner.category)).map { ($0, Theme.color(for: $0)) })
                Canvas { context, _ in
                    for item in inner {
                        let path = Path(roundedRect: item.rect, cornerRadius: min(5, min(item.rect.width, item.rect.height) / 4))
                        context.fill(path, with: .color((colors[item.inner.category] ?? .gray).opacity(0.9)))
                        context.fill(path, with: .color(.white.opacity(0.12)))
                        context.stroke(path, with: .color(.white.opacity(0.35)), lineWidth: 0.75)
                        if item.inner.safety == .protected || item.inner.safety == .highRisk {
                            context.stroke(path, with: .color(.white.opacity(0.55)), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                        }
                    }
                }
                .allowsHitTesting(false)
            }
            if size.width > 64 && size.height > 30 {
                VStack(alignment: .leading, spacing: 0) {
                    Text(tile.name)
                        .font(.system(size: size.width > 160 ? 13 : 11, weight: .semibold))
                        .lineLimit(1)
                    Text(tile.size.bytesText)
                        .font(.system(size: size.width > 160 ? 11 : 10))
                        .monospacedDigit()
                        .opacity(0.85)
                }
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
                .padding(.horizontal, 8)
                .padding(.top, 6)
                .padding(.trailing, 22)
            }
            if size.width > 30 && size.height > 30 && tile.kind != .smallItems {
                Image(systemName: tile.safety.symbolName)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(4)
                    .background(Theme.safetyColor(tile.safety).opacity(0.9), in: Circle())
                    .padding(5)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
            if isInReview {
                Image(systemName: "checklist")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(4)
                    .background(Color.accentColor, in: Circle())
                    .padding(5)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
            if tile.state == .pending || tile.state == .scanning, size.width > 40, size.height > 40 {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .overlay { outline(shape) }
        .opacity(isEmphasised ? 1 : 0.28)
        .contentShape(shape)
    }

    @ViewBuilder
    private func outline(_ shape: RoundedRectangle) -> some View {
        if isSelected {
            shape.strokeBorder(Color.accentColor, lineWidth: 3)
        } else if tile.safety == .protected {
            ZStack {
                shape.strokeBorder(.white.opacity(0.75), lineWidth: 1.5)
                shape.inset(by: 3).strokeBorder(.white.opacity(0.45), lineWidth: 1)
            }
        } else if tile.safety == .highRisk {
            shape.strokeBorder(.white.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
        } else if isHovered {
            shape.strokeBorder(.white.opacity(0.8), lineWidth: 1.5)
        }
    }
}

struct HatchPattern: View {
    var body: some View {
        Canvas { context, size in
            var path = Path()
            let step: CGFloat = 7
            var x: CGFloat = -size.height
            while x < size.width {
                path.move(to: CGPoint(x: x, y: size.height))
                path.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += step
            }
            context.stroke(path, with: .color(.white), lineWidth: 1)
        }
        .allowsHitTesting(false)
    }
}
