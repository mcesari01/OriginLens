import OriginLensCore
import SwiftUI

/// Sortable, virtualized list of the focused folder's contents.
struct NodeTableView: View {
    @Environment(AppModel.self) private var model
    let snapshot: ExplorerSnapshot
    @State private var sortOrder = [KeyPathComparator(\ExplorerRow.sortSize, order: .reverse)]
    @State private var selection: FileNode.ID?

    var body: some View {
        let total = max(1, snapshot.focus.size(for: model.settings.settings.sizeMode))
        let rows = snapshot.rows.map { ExplorerRow(node: $0, safety: snapshot.safety(for: $0)) }
        Table(rows.sorted(using: sortOrder), selection: $selection, sortOrder: $sortOrder) {
            TableColumn(String(localized: "Name"), value: \.node.name) { row in
                let node = row.node
                HStack(spacing: 8) {
                    CategoryIcon(category: node.compactClassification.category, size: 20)
                    Text(node.name).lineLimit(1)
                    if model.cleanup.contains(path: node.path) {
                        Image(systemName: "checklist").foregroundStyle(.tint).help(String(localized: "In cleanup review"))
                    }
                }
                .accessibilityElement(children: .combine)
            }
            .width(min: 180, ideal: 280)
            TableColumn(String(localized: "Size"), value: \.sortSize) { row in
                Text(row.node.size(for: model.settings.settings.sizeMode).bytesText).monospacedDigit()
            }
            .width(min: 70, ideal: 90)
            TableColumn(String(localized: "Share")) { row in
                let node = row.node
                ProgressView(value: Double(node.size(for: model.settings.settings.sizeMode)), total: Double(total))
                    .tint(Theme.color(for: node.compactClassification.category))
                    .accessibilityLabel(String(localized: "\(Int(Double(node.size(for: model.settings.settings.sizeMode)) / Double(total) * 100)) percent"))
            }
            .width(min: 60, ideal: 90)
            TableColumn(String(localized: "Category"), value: \.categoryTitle) { row in
                Text(row.categoryTitle).foregroundStyle(.secondary)
            }
            .width(min: 100, ideal: 150)
            TableColumn(String(localized: "Safety"), value: \.safetyRank) { row in
                SafetyBadge(level: row.safety)
            }
            .width(min: 90, ideal: 140)
            TableColumn(String(localized: "Modified"), value: \.sortModified) { row in
                Text((row.node.newestModifiedAt ?? row.node.modifiedAt)?.formatted(date: .abbreviated, time: .omitted) ?? "—")
                    .foregroundStyle(.secondary)
            }
            .width(min: 80, ideal: 110)
            TableColumn(String(localized: "Items"), value: \.fileCount) { row in
                Text(row.node.fileCount.formatted()).monospacedDigit().foregroundStyle(.secondary)
            }
            .width(min: 50, ideal: 70)
        }
        .contextMenu(forSelectionType: FileNode.ID.self) { ids in
            if let id = ids.first {
                NodeContextMenu(nodeID: id)
            }
        } primaryAction: { ids in
            guard let id = ids.first, let node = snapshot.rows.first(where: { $0.id == id }) else { return }
            if node.kind.isContainer {
                model.explorer.drill(into: id, tree: model.scan.tree, sizeMode: model.settings.settings.sizeMode, revision: model.scan.treeRevision)
            } else {
                model.select(id)
                model.showInspector = true
            }
        }
        .onChange(of: selection) { _, newValue in
            model.select(newValue)
        }
        .onAppear { selection = model.explorer.selectedID }
        .accessibilityIdentifier("explorerTable")
    }
}

/// A table row: the node plus the safety shown everywhere else (stage 2 when available).
struct ExplorerRow: Identifiable {
    let node: FileNode
    let safety: SafetyLevel

    var id: NodeID { node.id }
    var sortSize: Int64 { node.allocatedByteSize ?? node.byteSize }
    var categoryTitle: String { node.compactClassification.category.title }
    var safetyRank: UInt8 { safety.rawValue }
    var sortModified: Double { (node.newestModifiedAt ?? node.modifiedAt)?.timeIntervalSinceReferenceDate ?? 0 }
    var fileCount: Int { node.fileCount }
}
