import AppKit
import OriginLensCore
import SwiftUI

/// First launch: choose what to look at, see whether Full Disk Access is on, and start.
/// Deliberately contains no support or payment prompt.
struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @State private var startupDisk: VolumeInfo?

    private var choice: ScanScopeKind { model.firstScanChoice }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                header
                choices
                FullDiskAccessCard(recommended: choice == .startupDisk)
                actions
                promises
            }
            .padding(.horizontal, 40)
            .padding(.vertical, 36)
            .frame(maxWidth: 780)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.canvasBackground)
        .accessibilityIdentifier("onboarding")
        .task {
            let metadata = model.environment.metadata
            startupDisk = await Task.detached(priority: .userInitiated) {
                metadata.volumeInfo(for: URL(fileURLWithPath: "/", isDirectory: true))
            }.value
        }
    }

    private var header: some View {
        VStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 72, height: 72)
                .accessibilityHidden(true)
            Text(String(localized: "Understand your Mac before you delete anything."))
                .font(.largeTitle.weight(.semibold))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("onboardingTitle")
            Text(String(localized: "OriginLens shows what fills your disk, what made it, and what is safe to remove."))
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(String(localized: "What should OriginLens look at first?"))
                .font(.headline)
            HStack(alignment: .top, spacing: 12) {
                ScopeChoiceCard(
                    symbolName: ScanScopeKind.home.symbolName,
                    title: String(localized: "Your home folder"),
                    badge: String(localized: "Recommended"),
                    text: String(localized: "Documents, downloads, app data and caches — where most of the space you can free usually is. Quick to scan."),
                    isSelected: choice == .home
                ) { model.firstScanChoice = .home }
                .accessibilityIdentifier("onboardingChoice.home")
                ScopeChoiceCard(
                    symbolName: ScanScopeKind.startupDisk.symbolName,
                    title: ScanScopeKind.startupDisk.title,
                    badge: nil,
                    text: String(localized: "Everything on this Mac, including apps, other users' folders and system data. Takes longer."),
                    isSelected: choice == .startupDisk,
                    volume: startupDisk
                ) { model.firstScanChoice = .startupDisk }
                .accessibilityIdentifier("onboardingChoice.startupDisk")
            }
            // Both cards as tall as the taller one.
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var actions: some View {
        VStack(spacing: 12) {
            Button {
                start(choice)
            } label: {
                Label(String(localized: "Scan \(choice.title)"), systemImage: "play.fill")
                    .frame(minWidth: 220)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.extraLarge)
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("onboardingStartScanButton")

            HStack(spacing: 20) {
                Menu {
                    ForEach([ScanScopeKind.downloads, .documents, .desktop, .library, .developer, .applications], id: \.self) { kind in
                        Button {
                            start(kind)
                        } label: {
                            Label(kind.title, systemImage: kind.symbolName)
                        }
                    }
                    Divider()
                    Button {
                        model.settings.settings.hasCompletedOnboarding = true
                        model.chooseFolderAndScan()
                    } label: {
                        Label(String(localized: "Choose Folder or Volume…"), systemImage: "folder.badge.plus")
                    }
                } label: {
                    Text(String(localized: "Scan another location"))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityIdentifier("onboardingOtherLocations")

                Button(String(localized: "Skip for now")) {
                    model.settings.settings.hasCompletedOnboarding = true
                }
                .buttonStyle(.link)
                .accessibilityIdentifier("onboardingSkipButton")
            }
            .font(.callout)
        }
    }

    /// What OriginLens promises, in three short lines: the reasons people trust the scan.
    private var promises: some View {
        HStack(alignment: .top, spacing: 16) {
            promise(
                symbol: "lock.laptopcomputer",
                title: String(localized: "Stays on this Mac"),
                text: String(localized: "No account, no tracking, no network.")
            )
            promise(
                symbol: "doc.text.magnifyingglass",
                title: String(localized: "Metadata, not contents"),
                text: String(localized: "Scans read names, sizes and dates. Only the optional duplicate analysis reads file contents, on this Mac.")
            )
            promise(
                symbol: "hand.raised",
                title: String(localized: "Nothing removed without you"),
                text: String(localized: "Items go to the Trash only after your review.")
            )
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboardingPrivacy")
    }

    private func promise(symbol: String, title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(.green)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.semibold))
                Text(text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func start(_ kind: ScanScopeKind) {
        model.settings.settings.hasCompletedOnboarding = true
        model.startScan(kind: kind)
    }
}

/// One of the two first-scan choices, selectable as a whole.
private struct ScopeChoiceCard: View {
    let symbolName: String
    let title: String
    let badge: String?
    let text: String
    let isSelected: Bool
    var volume: VolumeInfo?
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    Image(systemName: symbolName)
                        .foregroundStyle(.tint)
                    Text(title)
                        .font(.headline)
                        .lineLimit(1)
                    if let badge {
                        Text(badge)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tint)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                            .fixedSize()
                    }
                    Spacer(minLength: 0)
                }
                Text(text)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let volume, let total = volume.totalCapacity, total > 0, let used = volume.usedCapacity {
                    VStack(alignment: .leading, spacing: 4) {
                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.quaternary)
                                Capsule().fill(Color.accentColor.gradient)
                                    .frame(width: proxy.size.width * CGFloat(min(1, Double(used) / Double(total))))
                            }
                        }
                        .frame(height: 6)
                        Text(String(localized: "\(used.bytesText) used of \(total.bytesText)"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 2)
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(16)
            .background(
                isSelected ? AnyShapeStyle(Color.accentColor.opacity(0.08)) : AnyShapeStyle(Theme.cardBackground),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Theme.cardStroke), lineWidth: isSelected ? 2 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// Whether Full Disk Access is on, and the way to switch it on.
///
/// macOS protects some folders (Mail, Messages, Safari and a few others) from every app until the user grants
/// Full Disk Access in System Settings. The status is checked again whenever OriginLens becomes active, so it
/// updates when the user comes back from System Settings.
struct FullDiskAccessCard: View {
    @Environment(AppModel.self) private var model
    /// A scan of the whole Mac meets more of those folders, so the card says it is recommended there.
    var recommended = false

    var body: some View {
        let status = model.permissions.state.fullDiskAccess
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: status == .granted ? "checkmark.shield.fill" : "lock.shield")
                .font(.title2)
                .foregroundStyle(status == .granted ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 6) {
                Text(title(status))
                    .font(.headline)
                    .accessibilityIdentifier("fullDiskAccessStatus")
                Text(explanation(status))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if status != .granted {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Button(String(localized: "Open Privacy & Security…")) {
                            model.permissions.openFullDiskAccessSettings()
                        }
                        .accessibilityIdentifier("openFullDiskAccessSettings")
                        Text(String(localized: "Switch on OriginLens, then choose Quit & Reopen when macOS asks."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    // macOS keeps the permission for the signature of the copy that received it, so after an
                    // update of an ad-hoc build the switch can look on while it no longer applies.
                    if status == .denied {
                        Text(String(localized: "Already switched on? macOS may be remembering an earlier copy of OriginLens: remove it from the list with −, then add it again."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("fullDiskAccessReAddHint")
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("fullDiskAccessCard")
    }

    private func title(_ status: PermissionStatus) -> String {
        switch status {
        case .granted: String(localized: "Full Disk Access is on")
        case .denied: String(localized: "Full Disk Access is off")
        case .notDetermined, .notApplicable:
            recommended ? String(localized: "Full Disk Access (recommended)") : String(localized: "Full Disk Access (optional)")
        }
    }

    private func explanation(_ status: PermissionStatus) -> String {
        switch status {
        case .granted:
            String(localized: "Folders macOS protects, such as Mail, Messages and Safari, are measured too.")
        case .denied, .notDetermined, .notApplicable:
            String(localized: "Without it, folders macOS protects — Mail, Messages, Safari and a few others — are skipped and listed after the scan. Everything else is measured.")
        }
    }
}
