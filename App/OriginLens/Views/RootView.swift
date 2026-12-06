import AppKit
import OriginLensCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Group {
            if !model.settings.settings.hasCompletedOnboarding {
                OnboardingView()
            } else {
                NavigationSplitView {
                    SidebarView()
                        .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
                } detail: {
                    DetailView()
                        .overlay(alignment: .top) { BannerOverlay() }
                        .animation(.snappy, value: model.banners.current)
                }
            }
        }
        // The window, not the split view, carries the minimum size: a minimum on the detail column
        // makes AppKit renegotiate the split view's constraints on every display pass (macOS 26+).
        .frame(minWidth: 1_040, minHeight: 620)
        .task {
            await model.start()
            #if DEBUG
            SnapshotAutomation.runIfRequested(model: model)
            #endif
        }
        // Coming back from System Settings is when Full Disk Access may have changed.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.permissions.refresh()
        }
        .onChange(of: model.settings.settings.minimumSuggestionSize) {
            guard !model.scan.isScanning else { return }
            model.suggestions.recompute(tree: model.scan.tree, settings: model.settings.settings)
        }
        .sheet(item: $model.accessRequest) { request in
            AccessExplanationSheet(request: request)
        }
        .overlay(alignment: .bottomTrailing) {
            if model.environment.options.isUITestMode {
                // Exposes recorded link openings to UI tests without launching a browser.
                Text(model.links.lastOpenedURL?.absoluteString ?? model.environment.workspace.lastOpenedURL?.absoluteString ?? "none")
                    .font(.system(size: 1))
                    .opacity(0.01)
                    .accessibilityIdentifier("lastOpenedURL")
                    .accessibilityLabel(model.links.lastOpenedURL?.absoluteString ?? "none")
            }
        }
    }
}

struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List(selection: $model.section) {
            Section {
                row(.overview)
                row(.explorer)
                row(.suggestions, badge: model.suggestions.allCandidates.count)
                row(.duplicates, badge: model.duplicates.groups.count)
                row(.uninstall)
            }
            Section(String(localized: "Cleanup")) {
                row(.review, badge: model.cleanup.count)
                row(.history)
            }
            Section {
                row(.diagnostics, badge: model.diagnosticsBadge)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            ScopeFooter()
        }
    }

    private func row(_ section: AppSection, badge: Int = 0) -> some View {
        Label(section.title, systemImage: section.symbolName)
            .badge(badge)
            .tag(section)
            .accessibilityIdentifier("sidebar.\(section.rawValue)")
    }
}

/// Current scope and a compact scan status at the bottom of the sidebar.
struct ScopeFooter: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            if model.scan.isScanning, let progress = model.scan.progress {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(String(localized: "Scanning…")).font(.caption.weight(.semibold))
                        Text(progress.allocatedBytes.bytesText).font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            } else if let session = model.scan.session {
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.scope.displayName).font(.caption.weight(.semibold))
                    Text(session.state == .completed
                         ? String(localized: "Scanned \(session.finishedAt?.relativeDescription ?? session.startedAt.relativeDescription)")
                         : session.state.title)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(String(localized: "No scan yet")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }
}

struct DetailView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Group {
            switch model.section {
            case .overview: OverviewView()
            case .explorer: ExplorerView()
            case .suggestions: SuggestionsView()
            case .duplicates: DuplicatesView()
            case .uninstall: UninstallView()
            case .review: CleanupReviewView()
            case .history: HistoryView()
            case .diagnostics: DiagnosticsView()
            }
        }
        .background(Theme.canvasBackground)
        .inspector(isPresented: Binding(
            get: { model.showInspector && model.section.showsInspector },
            set: { model.showInspector = $0 }
        )) {
            // One column-width declaration for the whole inspector: re-declaring it per branch makes
            // the split view renegotiate its minimum size on every pass (and crash on macOS 26+).
            Group {
                if model.section == .explorer || model.section == .suggestions {
                    NodeInspectorView()
                } else {
                    InspectorPlaceholder()
                }
            }
            .inspectorColumnWidth(min: 280, ideal: 330, max: 440)
        }
        .toolbar {
            if model.section == .explorer {
                ToolbarItem(placement: .principal) {
                    ExplorerModePicker()
                }
                ToolbarItem(placement: .automatic) {
                    CategoryFilterMenu()
                }
            }
            if model.section == .suggestions {
                ToolbarItem(placement: .automatic) {
                    SuggestionsSortMenu()
                }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                ScanToolbarButtons()
            }
            // Only where there is an inspector to show: elsewhere the button would do nothing.
            if model.section.showsInspector {
                ToolbarItem(placement: .automatic) {
                    Button {
                        model.showInspector.toggle()
                    } label: {
                        Label(String(localized: "Inspector"), systemImage: "sidebar.trailing")
                    }
                    .help(String(localized: "Show or hide the inspector"))
                    .accessibilityIdentifier("toolbarInspectorButton")
                }
            }
        }
        .navigationTitle(model.section.title)
    }
}

struct InspectorPlaceholder: View {
    var body: some View {
        ContentUnavailableView(
            String(localized: "Nothing Selected"),
            systemImage: "sidebar.trailing",
            description: Text(String(localized: "Select an item in the Explorer or Suggestions to see what it is, why it exists and whether it is safe to remove."))
        )
    }
}

struct ScanToolbarButtons: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        if model.scan.isScanning {
            Button(role: .cancel) {
                model.scan.cancel()
            } label: {
                Label(String(localized: "Cancel Scan"), systemImage: "stop.circle")
            }
            .accessibilityIdentifier("cancelScanButton")
        } else {
            Menu {
                ForEach([ScanScopeKind.home, .desktop, .documents, .downloads, .library, .developer, .applications], id: \.self) { kind in
                    Button {
                        model.startScan(kind: kind)
                    } label: {
                        Label(kind.title, systemImage: kind.symbolName)
                    }
                }
                Divider()
                Button {
                    model.startScan(kind: .startupDisk)
                } label: {
                    Label(ScanScopeKind.startupDisk.title, systemImage: ScanScopeKind.startupDisk.symbolName)
                }
                Divider()
                Button {
                    model.chooseFolderAndScan()
                } label: {
                    Label(String(localized: "Choose Folder or Volume…"), systemImage: "folder.badge.plus")
                }
            } label: {
                Label(String(localized: "Scan \(model.selectedScopeKind.title)"), systemImage: "arrow.clockwise.circle")
            } primaryAction: {
                model.startScan()
            }
            .menuIndicator(.visible)
            .labelStyle(.titleAndIcon)
            .accessibilityIdentifier("toolbarScanButton")
            .help(String(localized: "Scan \(model.selectedScopeKind.title)"))
        }
    }
}

/// Explains why folder access is needed before macOS shows its folder panel.
struct AccessExplanationSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let request: AccessRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "folder.badge.person.crop")
                    .font(.system(size: 34))
                    .foregroundStyle(.tint)
                Text(String(localized: "Allow OriginLens to read “\(request.scope.displayName)”"))
                    .font(.title2.weight(.semibold))
            }
            Text(String(localized: "macOS keeps apps from reading your folders until you choose them. In the next window, select “\(request.scope.displayName)” and click Grant Access."))
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                Label(String(localized: "Only file names, sizes, dates and types are read during a scan."), systemImage: "doc.text.magnifyingglass")
                Label(String(localized: "Nothing leaves this Mac. There is no account and no upload."), systemImage: "lock.laptopcomputer")
                Label(String(localized: "Nothing is changed unless you review and confirm a cleanup."), systemImage: "hand.raised")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(String(localized: "Cancel"), role: .cancel) {
                    model.accessRequest = nil
                    dismiss()
                }
                Button(String(localized: "Choose Folder…")) {
                    dismiss()
                    model.grantAccessAndScan(request)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 480)
    }
}
