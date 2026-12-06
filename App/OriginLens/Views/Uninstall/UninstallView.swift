import OriginLensCore
import OriginLensUninstall
import SwiftUI

/// Removing an application together with the data it left behind.
///
/// Nothing is moved from this screen. What the user selects is handed to the cleanup review, which is the
/// one place in OriginLens where items are moved — to the Trash, with a dry run and an undo.
struct UninstallView: View {
    @Environment(AppModel.self) private var model
    @State private var expandedItems: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            if model.needsHomeAccessForUninstall {
                accessBanner
            }
            content
        }
    }

    private var content: some View {
        HStack(spacing: 0) {
            applicationList
                .frame(width: 260)
            Divider()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task { await model.uninstall.loadApplications() }
    }

    /// Without access to the home folder the Library cannot be read, and an app would look as if it had left
    /// nothing behind. Saying so is better than showing an empty, reassuring list.
    private var accessBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "folder.badge.person.crop").foregroundStyle(.tint)
            // Outside the scroll view, so no fixedSize: see DuplicatesView.
            Text(String(localized: "OriginLens cannot look in your Library yet, so leftovers cannot be found. Grant access to your home folder once."))
                .font(.callout)
            Spacer(minLength: 0)
            Button(String(localized: "Grant Access")) { model.grantHomeAccessForUninstall() }
                .accessibilityIdentifier("uninstallGrantAccess")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.bar)
        .accessibilityIdentifier("uninstallAccessBanner")
    }

    // MARK: Applications

    private var applicationList: some View {
        @Bindable var uninstall = model.uninstall
        return VStack(spacing: 0) {
            TextField(String(localized: "Search apps"), text: $uninstall.search)
                .textFieldStyle(.roundedBorder)
                .padding(10)
                .accessibilityIdentifier("uninstallSearch")
            Divider()
            if model.uninstall.isLoading {
                ProgressView().controlSize(.small).frame(maxHeight: .infinity)
            } else if model.uninstall.applications.isEmpty {
                Text(String(localized: "No applications found."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding()
                    .frame(maxHeight: .infinity)
            } else {
                List {
                    ForEach(model.uninstall.filteredApplications) { application in
                        applicationRow(application)
                    }
                }
                .listStyle(.inset)
                .accessibilityIdentifier("uninstallAppList")
            }
        }
    }

    private func applicationRow(_ application: InstalledApplication) -> some View {
        let isSelected = model.uninstall.selectedApplication == application
        return Button {
            Task { await model.uninstall.select(application) }
        } label: {
            HStack(spacing: 10) {
                ApplicationIcon(url: application.url, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(application.name).lineLimit(1)
                    Text(application.version.map { String(localized: "Version \($0)") } ?? application.bundleIdentifier)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(isSelected ? Color.accentColor.opacity(0.16) : Color.clear)
        .accessibilityIdentifier("uninstallApp.\(application.bundleIdentifier)")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        if model.uninstall.isAssessing {
            ProgressView(String(localized: "Looking for what this app left behind…"))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let assessment = model.uninstall.assessment {
            assessmentView(assessment)
        } else {
            EmptyStateView(
                title: String(localized: "Uninstall an App"),
                message: String(localized: "Pick an app to see what it left behind in your Library."),
                symbolName: "app.dashed"
            )
        }
    }

    private func assessmentView(_ assessment: UninstallAssessment) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header(assessment)
                if let refusal = assessment.refusal {
                    refusalBanner(refusal)
                }
                if assessment.allItems.isEmpty {
                    Text(String(localized: "Nothing was found for this app beyond the app itself."))
                        .foregroundStyle(.secondary)
                        .card()
                } else {
                    itemsSection(assessment)
                }
                if !assessment.excluded.isEmpty {
                    excludedSection(assessment)
                }
                Text(String(localized: "Nothing is removed here — the review is the next step."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(20)
            .frame(maxWidth: 760, alignment: .leading)
        }
        .frame(maxWidth: .infinity)
        .safeAreaInset(edge: .bottom) { footer(assessment) }
    }

    private func header(_ assessment: UninstallAssessment) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ApplicationIcon(url: assessment.application.url, size: 48)
            VStack(alignment: .leading, spacing: 4) {
                Text(assessment.application.name)
                    .font(.title2.weight(.semibold))
                    .accessibilityIdentifier("uninstallAppName")
                Text(assessment.application.bundleIdentifier)
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Text(String(localized: "\(assessment.allItems.count) items · \(assessment.totalBytes.bytesText) in total, of which \(assessment.leftoverBytes.bytesText) outside the app"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("uninstallTotal")
            }
            Spacer(minLength: 0)
            Button {
                Task { await model.uninstall.refresh() }
            } label: {
                Label(String(localized: "Check Again"), systemImage: "arrow.clockwise")
            }
            .accessibilityIdentifier("uninstallRefresh")
        }
        .card()
    }

    private func refusalBanner(_ refusal: UninstallRefusal) -> some View {
        Label {
            Text(refusal.explanation)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .accessibilityIdentifier("uninstallRefusal")
    }

    private func itemsSection(_ assessment: UninstallAssessment) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(String(localized: "What belongs to this app"))
                .font(.headline)
            ForEach(assessment.allItems) { item in
                itemRow(item, isBlocked: assessment.refusal != nil)
            }
        }
    }

    private func itemRow(_ item: UninstallItem, isBlocked: Bool) -> some View {
        let binding = Binding(
            get: { model.uninstall.isSelected(item) },
            set: { _ in model.uninstall.toggle(item) }
        )
        let isExpanded = expandedItems.contains(item.id) || InterfaceDefaults.disclosuresStartOpen
        return VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: binding) {
                HStack(spacing: 8) {
                    Text(item.name)
                        .fontWeight(.medium)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .layoutPriority(1)
                    MatchBadge(match: item.match).fixedSize()
                    SafetyBadge(level: item.safetyLevel).fixedSize()
                    Spacer(minLength: 0)
                    Text(item.allocatedBytes.bytesText)
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
            .toggleStyle(.checkbox)
            .disabled(isBlocked)

            Text(item.kind.title)
                .font(.caption)
                .foregroundStyle(.secondary)

            Button {
                if expandedItems.contains(item.id) {
                    expandedItems.remove(item.id)
                } else {
                    expandedItems.insert(item.id)
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    Text(String(localized: "Show details")).font(.caption)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("uninstallItemDetails.\(item.name)")

            if isExpanded {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.kind.purpose)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(item.match.explanation)
                        .font(.caption)
                        .foregroundStyle(item.match.isCertain ? Color.secondary : Color.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(item.classification.explanation)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if item.kind == .applicationBundle {
                        Text(String(localized: "Its leftover files are listed below."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text(DisplayPath.abbreviated(item.leftover.path, home: model.environment.homeDirectory))
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .card(padding: 12)
        .accessibilityIdentifier("uninstallItem.\(item.name)")
    }

    private func excludedSection(_ assessment: UninstallAssessment) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "Found, but kept"))
                .font(.headline)
            ForEach(assessment.excluded) { excluded in
                VStack(alignment: .leading, spacing: 3) {
                    Text(excluded.leftover.name).fontWeight(.medium)
                    Text(excluded.reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card(padding: 12)
            }
        }
        .accessibilityIdentifier("uninstallExcluded")
    }

    private func footer(_ assessment: UninstallAssessment) -> some View {
        HStack(spacing: 12) {
            Button(String(localized: "Select All")) { model.uninstall.selectAll() }
                .disabled(assessment.refusal != nil)
            Button(String(localized: "Select None")) { model.uninstall.selectNone() }
                .disabled(model.uninstall.selection.isEmpty)
            Spacer()
            Text(String(localized: "\(model.uninstall.selectedItems.count) selected · \(model.uninstall.selectedBytes.bytesText)"))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .accessibilityIdentifier("uninstallSelectedSummary")
            Button {
                model.addUninstallItemsToReview(model.uninstall.selectedItems)
            } label: {
                Label(String(localized: "Add to Review"), systemImage: "checklist")
            }
            .fixedSize()
            .buttonStyle(.borderedProminent)
            .disabled(!model.uninstall.canAddToReview)
            .accessibilityIdentifier("uninstallAddToReview")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
    }
}


/// How an item was matched to the app: an identifier match is a fact, a name match is an inference.
struct MatchBadge: View {
    let match: LeftoverMatch

    var body: some View {
        Label(title, systemImage: match.isCertain ? "checkmark.seal" : "questionmark.circle")
            .font(.caption.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.15), in: Capsule())
            .foregroundStyle(tint)
            .help(match.explanation)
            .accessibilityIdentifier(match.isCertain ? "matchExact" : "matchByName")
    }

    private var title: String {
        switch match {
        case .applicationBundle: String(localized: "The app")
        case .bundleIdentifier, .bundleIdentifierFile: String(localized: "Exact match")
        case .groupIdentifier: String(localized: "Shared container")
        case .applicationName: String(localized: "Matched by name only")
        }
    }

    private var tint: Color { match.isCertain ? .secondary : .orange }
}
