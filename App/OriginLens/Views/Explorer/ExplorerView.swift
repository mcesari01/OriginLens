import OriginLensCore
import SwiftUI

struct ExplorerView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var explorer = model.explorer
        VStack(spacing: 0) {
            if let snapshot = explorer.snapshot {
                ExplorerHeader(snapshot: snapshot)
                Divider()
                if !explorer.searchText.isEmpty {
                    SearchResultsList()
                } else if explorer.mode == .map {
                    StorageMapView(snapshot: snapshot)
                        .padding(12)
                } else {
                    NodeTableView(snapshot: snapshot)
                }
            } else if model.scan.isScanning {
                ProgressView(String(localized: "Waiting for the first results…"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                EmptyStateView(
                    title: String(localized: "Nothing to Explore Yet"),
                    message: String(localized: "Run a scan to see a map of what uses space."),
                    symbolName: "square.grid.3x3.topleft.filled",
                    actionTitle: String(localized: "Scan Home Folder"),
                    action: { model.startScan(kind: .home) }
                )
            }
        }
        .onChange(of: explorer.searchText) { model.refreshExplorer() }
        .onChange(of: model.scan.treeRevision) { model.refreshExplorer() }
        .onChange(of: model.settings.settings.sizeMode) { model.refreshExplorer() }
        .onAppear { model.refreshExplorer() }
    }
}

struct ExplorerModePicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var explorer = model.explorer
        Picker(String(localized: "View"), selection: $explorer.mode) {
            ForEach(ExplorerMode.allCases) { mode in
                Label(mode.title, systemImage: mode.symbolName).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .help(String(localized: "Switch between the storage map and the list"))
        .accessibilityIdentifier("explorerModePicker")
    }
}

struct ExplorerSearchField: View {
    @Environment(AppModel.self) private var model
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var explorer = model.explorer
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(String(localized: "Search names"), text: $explorer.searchText)
                .textFieldStyle(.plain)
                .focused($focused)
                .onKeyPress(.escape) {
                    explorer.searchText = ""
                    focused = false
                    return .handled
                }
            if !explorer.searchText.isEmpty {
                Button {
                    explorer.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(String(localized: "Clear search"))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(width: 220)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 7))
        .accessibilityIdentifier("explorerSearchField")
    }
}

struct ExplorerHeader: View {
    @Environment(AppModel.self) private var model
    let snapshot: ExplorerSnapshot

    var body: some View {
        HStack(spacing: 10) {
            Button {
                model.explorer.goUp(tree: model.scan.tree, sizeMode: model.settings.settings.sizeMode, revision: model.scan.treeRevision)
            } label: {
                Image(systemName: "chevron.up")
            }
            .disabled(snapshot.focus.parentID == nil)
            .help(String(localized: "Enclosing folder"))
            .keyboardShortcut(.upArrow, modifiers: .command)
            .accessibilityLabel(String(localized: "Go to enclosing folder"))
            .accessibilityIdentifier("explorerUpButton")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(Array(snapshot.breadcrumbs.enumerated()), id: \.element.id) { index, crumb in
                        if index > 0 {
                            Image(systemName: "chevron.compact.right").foregroundStyle(.tertiary)
                        }
                        Button(crumb.name) {
                            model.explorer.drill(into: crumb.id, tree: model.scan.tree, sizeMode: model.settings.settings.sizeMode, revision: model.scan.treeRevision)
                        }
                        .buttonStyle(.plain)
                        .font(index == snapshot.breadcrumbs.count - 1 ? .callout.weight(.semibold) : .callout)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(index == snapshot.breadcrumbs.count - 1 ? Color.accentColor.opacity(0.12) : .clear, in: Capsule())
                        .accessibilityIdentifier("breadcrumb.\(crumb.name)")
                    }
                }
            }
            Spacer()
            Text("\(snapshot.focus.size(for: model.settings.settings.sizeMode).bytesText) · \(Plural.files(snapshot.focus.fileCount))")
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            if snapshot.focus.scanState != .complete {
                Label(snapshot.focus.scanState.title, systemImage: "hourglass")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            ExplorerSearchField()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Location"))
    }
}

struct CategoryFilterMenu: View {
    @Environment(AppModel.self) private var model
    static let families: [FileCategory] = [.caches, .logs, .browserData, .developerArtifacts, .downloads, .applications, .largeMedia, .virtualMachines, .archives, .userData, .documents, .systemData, .unknown]

    var body: some View {
        @Bindable var explorer = model.explorer
        Menu {
            Button(String(localized: "Show All")) { explorer.highlightedFamilies = [] }
            Divider()
            ForEach(Self.families) { family in
                Toggle(isOn: Binding(
                    get: { explorer.highlightedFamilies.contains(family) },
                    set: { isOn in
                        if isOn { explorer.highlightedFamilies.insert(family) } else { explorer.highlightedFamilies.remove(family) }
                    }
                )) {
                    Label(family.title, systemImage: family.symbolName)
                }
            }
        } label: {
            Label(String(localized: "Highlight"), systemImage: explorer.highlightedFamilies.isEmpty ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
        }
        .help(String(localized: "Highlight categories"))
    }
}

struct SearchResultsList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let results = model.explorer.searchResults
        if results.isEmpty {
            ContentUnavailableView.search(text: model.explorer.searchText)
        } else {
            List(results) { node in
                Button {
                    model.explorer.searchText = ""
                    model.show(node.id)
                } label: {
                    HStack {
                        CategoryIcon(category: node.compactClassification.category, size: 22)
                        VStack(alignment: .leading) {
                            Text(node.name)
                            Text(DisplayPath.abbreviated(node.path, home: model.environment.homeDirectory)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        SafetyBadge(level: node.safetyLevel, compact: true)
                        Text((node.allocatedByteSize ?? node.byteSize).bytesText).monospacedDigit().frame(width: 80, alignment: .trailing)
                    }
                    // A plain button answers only where something is drawn; the whole row should.
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("searchResultRow.\(node.name)")
            }
        }
    }
}

/// Context actions shared by the map and the list.
struct NodeContextMenu: View {
    @Environment(AppModel.self) private var model
    let nodeID: NodeID

    var body: some View {
        if let node = model.scan.tree?.node(nodeID) {
            Button {
                model.select(nodeID)
                model.showInspector = true
            } label: {
                Label(String(localized: "Why Is This Here?"), systemImage: "questionmark.circle")
            }
            Button {
                model.select(nodeID)
                model.showInspector = true
            } label: {
                Label(String(localized: "Is It Safe to Remove?"), systemImage: "checkmark.shield")
            }
            Divider()
            if node.kind.isContainer {
                Button {
                    model.explorer.drill(into: nodeID, tree: model.scan.tree, sizeMode: model.settings.settings.sizeMode, revision: model.scan.treeRevision)
                } label: {
                    Label(String(localized: "Open"), systemImage: "arrow.down.right.circle")
                }
            }
            Button {
                model.revealInFinder(node.url)
            } label: {
                Label(String(localized: "Show in Finder"), systemImage: "finder")
            }
            if node.canBeReviewedForCleanup {
                if model.cleanup.contains(path: node.path) {
                    Button {
                        model.cleanup.remove(path: node.path)
                    } label: {
                        Label(String(localized: "Remove from Review"), systemImage: "minus.circle")
                    }
                } else {
                    Button {
                        model.addToReview(nodeID: nodeID)
                    } label: {
                        Label(String(localized: "Add to Review"), systemImage: "plus.circle")
                    }
                }
            }
            if node.kind.isContainer && !node.isSmallItemsGroup {
                Button {
                    model.rescan(nodeID)
                } label: {
                    Label(String(localized: "Rescan Folder"), systemImage: "arrow.clockwise")
                }
                .disabled(model.scan.isScanning)
            }
            Divider()
            if !node.isSmallItemsGroup && node.depth > 0 {
                Button {
                    model.excludeFromFutureScans(path: node.path)
                } label: {
                    Label(String(localized: "Exclude from Future Scans"), systemImage: "eye.slash")
                }
            }
        }
    }
}
