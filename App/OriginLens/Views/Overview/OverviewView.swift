import OriginLensCore
import OriginLensScanner
import SwiftUI

struct OverviewView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if case .failed(let message) = model.scan.phase {
                    ErrorBanner(message: message) { model.scan.dismissError() }
                }
                if model.scan.isScanning {
                    ScanProgressPanel()
                } else if model.scan.session == nil {
                    EmptyStateView(
                        title: String(localized: "No Scan Yet"),
                        message: String(localized: "Scan your Home folder to see what uses space and what can safely be cleaned up."),
                        symbolName: "externaldrive.badge.questionmark",
                        actionTitle: String(localized: "Scan Home Folder"),
                        action: { model.startScan(kind: .home) }
                    )
                    .frame(minHeight: 360)
                    .accessibilityIdentifier("overviewEmptyState")
                }
                if let session = model.scan.session, !model.scan.isScanning {
                    StatusStrip(session: session)
                    HStack(alignment: .top, spacing: 18) {
                        StorageSummaryCard(session: session)
                        SuggestedCleanupCard()
                    }
                    CategoriesCard(categories: session.summary.categories, total: session.summary.allocatedBytes)
                    if model.shouldOfferSupportAfterScan {
                        SupportCard(dismissible: true)
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 1_100, alignment: .leading)
        }
    }
}

struct ErrorBanner: View {
    let message: String
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.octagon.fill").foregroundStyle(.orange)
            Text(message).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button(String(localized: "Dismiss"), action: dismiss)
        }
        .card(padding: 12)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("scanErrorBanner")
    }
}

struct StatusStrip: View {
    @Environment(AppModel.self) private var model
    let session: ScanSession

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: session.state == .completed ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(session.state == .completed ? .green : .orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.scope.displayName)
                    .font(.headline)
                Text(statusText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("scanStatusText")
            }
            Spacer()
            if session.summary.issueCount > 0 {
                Button {
                    model.section = .diagnostics
                } label: {
                    Label(Plural.unreadable(session.summary.issueCount), systemImage: "exclamationmark.triangle")
                }
                .buttonStyle(.bordered)
            }
            if model.scan.persistenceWarning != nil {
                Image(systemName: "externaldrive.badge.exclamationmark")
                    .foregroundStyle(.orange)
                    .help(model.scan.persistenceWarning ?? "")
            }
        }
        .card(padding: 14)
        .accessibilityElement(children: .contain)
    }

    private var statusText: String {
        let when = (session.finishedAt ?? session.startedAt).formatted(date: .abbreviated, time: .shortened)
        let duration = session.duration.map { Duration.seconds($0).formatted(.units(allowed: [.minutes, .seconds], width: .abbreviated)) } ?? ""
        switch session.state {
        case .completed: return String(localized: "Completed \(when) · \(duration)")
        default: return "\(session.state.title) · \(when)"
        }
    }
}

struct StorageSummaryCard: View {
    let session: ScanSession

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(String(localized: "Storage"), systemImage: "internaldrive")
                .font(.headline)
            if let volume = session.volume, let total = volume.totalCapacity, total > 0 {
                let used = volume.usedCapacity ?? 0
                VStack(alignment: .leading, spacing: 6) {
                    GeometryReader { proxy in
                        let usedWidth = proxy.size.width * CGFloat(Double(used) / Double(total))
                        let scannedWidth = min(usedWidth, proxy.size.width * CGFloat(Double(session.summary.allocatedBytes) / Double(total)))
                        ZStack(alignment: .leading) {
                            Capsule().fill(.quaternary)
                            Capsule().fill(Color.accentColor.opacity(0.35)).frame(width: usedWidth)
                            Capsule().fill(Color.accentColor.gradient).frame(width: scannedWidth)
                        }
                    }
                    .frame(height: 12)
                    .accessibilityElement()
                    .accessibilityLabel(String(localized: "\(used.bytesText) used of \(total.bytesText)"))
                    Text(String(localized: "\(volume.name): \(used.bytesText) used of \(total.bytesText) · \((volume.availableForImportantUsage ?? volume.availableCapacity ?? 0).bytesText) available"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    // A scan of the whole disk is compared with the disk, so the difference needs a reason.
                    if session.scope.rootPath == "/", used > session.summary.allocatedBytes {
                        Text(String(localized: "\((used - session.summary.allocatedBytes).bytesText) not measured: space macOS keeps for itself (snapshots, virtual memory, its own volumes) and folders OriginLens could not read, listed in Diagnostics."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("unmeasuredSpace")
                    }
                }
            }
            HStack {
                StatTile(title: String(localized: "Scanned"), value: session.summary.allocatedBytes.bytesText, detail: String(localized: "on disk"), symbolName: "square.stack.3d.up")
                StatTile(title: String(localized: "Files"), value: session.summary.fileCount.formatted(), symbolName: "doc")
                StatTile(title: String(localized: "Folders"), value: session.summary.directoryCount.formatted(), symbolName: "folder")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("storageSummaryCard")
    }
}

struct SuggestedCleanupCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(String(localized: "Suggested Cleanup"), systemImage: "sparkles")
                .font(.headline)
            if model.suggestions.isComputing {
                ProgressView(String(localized: "Analyzing…"))
            } else {
                HStack(alignment: .firstTextBaseline) {
                    StatTile(
                        title: String(localized: "Up to"),
                        value: model.suggestions.suggestedReclaimableBytes.bytesText,
                        detail: String(localized: "\(model.suggestions.safeReclaimableBytes.bytesText) is regenerable data")
                    )
                    .accessibilityIdentifier("suggestedReclaimable")
                    StatTile(
                        title: String(localized: "Need your review"),
                        value: model.suggestions.reviewItemCount.formatted(),
                        detail: String(localized: "items")
                    )
                }
                Text(String(localized: "Estimates. Space is freed when you empty the Trash; items shared with other files or snapshots may free less."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button {
                        model.section = .suggestions
                    } label: {
                        Label(String(localized: "Review Suggestions"), systemImage: "arrow.right.circle")
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("reviewSuggestionsButton")
                    Button(String(localized: "Open Explorer")) {
                        model.section = .explorer
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

struct CategoriesCard: View {
    @Environment(AppModel.self) private var model
    let categories: [CategoryAggregate]
    let total: Int64

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(String(localized: "Largest Categories"), systemImage: "chart.bar.xaxis")
                .font(.headline)
            if categories.isEmpty {
                Text(String(localized: "No data yet.")).foregroundStyle(.secondary)
            }
            ForEach(categories.prefix(10)) { aggregate in
                CategoryBarRow(aggregate: aggregate, total: max(total, 1))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

struct CategoryBarRow: View {
    let aggregate: CategoryAggregate
    let total: Int64

    var body: some View {
        HStack(spacing: 10) {
            CategoryIcon(category: aggregate.category, size: 24)
            Text(aggregate.category.title)
                .frame(width: 190, alignment: .leading)
                .lineLimit(1)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary.opacity(0.6))
                    Capsule()
                        .fill(Theme.color(for: aggregate.category).gradient)
                        .frame(width: max(4, proxy.size.width * CGFloat(Double(aggregate.allocatedBytes) / Double(total))))
                }
            }
            .frame(height: 10)
            Text(aggregate.allocatedBytes.bytesText)
                .monospacedDigit()
                .frame(width: 90, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(aggregate.category.title), \(aggregate.allocatedBytes.bytesText), \(aggregate.itemCount) items")
    }
}

/// Live scan view: animated indicator, current path, counters and live category totals.
struct ScanProgressPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let progress = model.scan.progress ?? ScanProgress()
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .center, spacing: 24) {
                ScanOrbit(fraction: progress.estimatedFraction, animate: !reduceMotion)
                    .frame(width: 120, height: 120)
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.scan.isRescanning ? String(localized: "Rescanning…") : String(localized: "Scanning \(model.scan.session?.scope.displayName ?? "")…"))
                        .font(.title2.weight(.semibold))
                        .accessibilityIdentifier("scanningTitle")
                    Text(progress.currentPath)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .accessibilityLabel(String(localized: "Current folder \(progress.currentPath)"))
                    Text(estimateText(progress))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(role: .cancel) {
                    model.scan.cancel()
                } label: {
                    Label(String(localized: "Cancel"), systemImage: "stop.fill")
                }
                .controlSize(.large)
                .accessibilityIdentifier("cancelScanPanelButton")
            }
            HStack {
                StatTile(title: String(localized: "Items discovered"), value: progress.filesDiscovered.formatted(), symbolName: "doc.on.doc")
                StatTile(title: String(localized: "Folders"), value: progress.directoriesDiscovered.formatted(), symbolName: "folder")
                StatTile(title: String(localized: "Space analyzed"), value: progress.allocatedBytes.bytesText, symbolName: "internaldrive")
                StatTile(title: String(localized: "Unreadable"), value: progress.issueCount.formatted(), symbolName: "exclamationmark.triangle")
            }
            if !progress.topCategories.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(String(localized: "Found so far")).font(.headline)
                    ForEach(progress.topCategories.prefix(6)) { aggregate in
                        CategoryBarRow(aggregate: aggregate, total: max(progress.allocatedBytes, 1))
                    }
                }
            }
        }
        .card(padding: 20)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("scanProgressPanel")
    }

    private func estimateText(_ progress: ScanProgress) -> String {
        let elapsed = Duration.seconds(progress.elapsed).formatted(.units(allowed: [.minutes, .seconds], width: .abbreviated))
        if let fraction = progress.estimatedFraction {
            return String(localized: "About \(Int(fraction * 100))% compared with the previous scan · \(elapsed)")
        }
        return String(localized: "\(progress.directoriesPending.formatted()) folders left to read · \(elapsed)")
    }
}

/// Orbiting arcs; a static ring when Reduce Motion is on.
struct ScanOrbit: View {
    let fraction: Double?
    let animate: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !animate)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = min(size.width, size.height) / 2 - 6
                var ring = Path()
                ring.addArc(center: center, radius: radius, startAngle: .zero, endAngle: .degrees(360), clockwise: false)
                context.stroke(ring, with: .color(.secondary.opacity(0.18)), lineWidth: 8)
                if let fraction {
                    var progress = Path()
                    progress.addArc(center: center, radius: radius, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * fraction), clockwise: false)
                    context.stroke(progress, with: .color(.accentColor), style: StrokeStyle(lineWidth: 8, lineCap: .round))
                } else {
                    for index in 0..<3 {
                        let speed = [1.0, -0.7, 0.45][index]
                        let start = Angle.degrees((animate ? time * 120 * speed : 0) + Double(index) * 120)
                        var arc = Path()
                        let arcRadius = radius - CGFloat(index) * 14
                        arc.addArc(center: center, radius: arcRadius, startAngle: start, endAngle: start + .degrees(70), clockwise: false)
                        context.stroke(arc, with: .color(Color.accentColor.opacity(1 - Double(index) * 0.28)), style: StrokeStyle(lineWidth: 7 - CGFloat(index) * 1.5, lineCap: .round))
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}
