import OriginLensClassification
import OriginLensCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        TabView {
            GeneralSettings()
                .tabItem { Label(String(localized: "General"), systemImage: "gearshape") }
            ScanningSettings()
                .tabItem { Label(String(localized: "Scanning"), systemImage: "externaldrive") }
            KnowledgeSettings()
                .tabItem { Label(String(localized: "Knowledge"), systemImage: "books.vertical") }
            PrivacySettings()
                .tabItem { Label(String(localized: "Privacy"), systemImage: "hand.raised") }
            SupportSettings()
                .tabItem {
                    if model.links.isAvailable(.support) {
                        Label(String(localized: "Support"), systemImage: "heart")
                    } else {
                        Label(String(localized: "Links"), systemImage: "link")
                    }
                }
        }
        .frame(width: 560, height: 520)
    }
}

struct GeneralSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Picker(String(localized: "Show sizes as"), selection: $settings.settings.sizeMode) {
                ForEach(SizeMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            Text(String(localized: "“Size on disk” is what cleanup can recover. “Logical size” is what Finder shows for a file's contents."))
                .font(.caption)
                .foregroundStyle(.secondary)
            Picker(String(localized: "Suggest items larger than"), selection: $settings.settings.minimumSuggestionSize) {
                Text("100 KB").tag(Int64(102_400))
                Text("1 MB").tag(Int64(1_048_576))
                Text("10 MB").tag(Int64(10_485_760))
                Text("100 MB").tag(Int64(104_857_600))
            }
            Toggle(String(localized: "Reduce map animations"), isOn: $settings.settings.reduceVisualizationMotion)
            Button(String(localized: "Show Welcome Screen Again")) {
                model.settings.settings.hasCompletedOnboarding = false
            }
        }
        .formStyle(.grouped)
    }
}

struct ScanningSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section {
                Toggle(String(localized: "Include other apps' data (~/Library/Containers)"), isOn: $settings.settings.includeAppContainers)
                Text(String(localized: "Off by default because macOS asks for permission when an app reads other apps' data."))
                    .font(.caption).foregroundStyle(.secondary)
                Toggle(String(localized: "Enter other volumes mounted inside the scanned folder"), isOn: $settings.settings.crossVolumes)
                Picker(String(localized: "Group files smaller than"), selection: $settings.settings.retentionThreshold) {
                    Text("64 KB").tag(Int64(65_536))
                    Text("256 KB").tag(Int64(262_144))
                    Text("1 MB").tag(Int64(1_048_576))
                }
                Text(String(localized: "Small files are summarized per folder to keep scans fast and memory use low."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(String(localized: "Excluded from scans")) {
                if model.settings.settings.exclusions.isEmpty {
                    Text(String(localized: "No exclusions. Use “Exclude from Future Scans” in the Explorer.")).foregroundStyle(.secondary)
                }
                ForEach(model.settings.settings.exclusions, id: \.self) { path in
                    HStack {
                        Text(path).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button(String(localized: "Remove")) { model.settings.removeExclusion(path) }
                    }
                }
            }
            Section(String(localized: "Duplicate analysis")) {
                Picker(String(localized: "Ignore files smaller than"), selection: $settings.settings.duplicateOptions.minimumFileSize) {
                    Text("100 KB").tag(Int64(102_400))
                    Text("1 MB").tag(Int64(1_048_576))
                    Text("10 MB").tag(Int64(10_485_760))
                }
            }
            if model.permissions.isSandboxed {
                Section(String(localized: "Folders OriginLens may read")) {
                    ForEach(model.permissions.state.bookmarkedFolders, id: \.self) { path in
                        HStack {
                            Text(path).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button(String(localized: "Revoke")) { model.permissions.revoke(path: path) }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct PrivacySettings: View {
    @Environment(AppModel.self) private var model
    @State private var confirmErase = false
    @State private var isErasing = false
    @State private var erased = false
    @State private var eraseError: String?

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section(String(localized: "Privacy summary")) {
                PrivacySummaryView()
            }
            Section(String(localized: "Diagnostics")) {
                Toggle(String(localized: "Include full file paths in diagnostic logs"), isOn: $settings.settings.diagnosticPathLogging)
                Text(String(localized: "Off by default. Logs stay on this Mac in the unified log; paths are shortened unless this is enabled."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(String(localized: "Optional intelligence")) {
                Toggle(String(localized: "On-device model assistance"), isOn: $settings.settings.intelligence.localModelEnabled)
                Text(String(localized: "Placeholder for a future on-device model that helps name ambiguous items. No model is included in this version, and built-in rules always decide safety."))
                    .font(.caption).foregroundStyle(.secondary)
                Toggle(String(localized: "Remote classification (not available)"), isOn: .constant(false))
                    .disabled(true)
                Text(String(localized: "Remote processing is not implemented and is off. If it is ever added, it will require explicit consent, show exactly what would be sent (never file contents) and never make deletion decisions."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(String(localized: "Local data")) {
                Button(String(localized: "Delete Scan History and Cached Data…"), role: .destructive) {
                    erased = false
                    confirmErase = true
                }
                .disabled(isErasing || model.isWritingSavedData)
                .accessibilityIdentifier("deleteSavedDataButton")
                Text(String(localized: "Removes OriginLens's own records from this Mac: saved scan results, cached file fingerprints and the history of past cleanups. Without that history, OriginLens can no longer put back items from earlier cleanups. Your files are not deleted or moved."))
                    .font(.caption).foregroundStyle(.secondary)
                if model.isWritingSavedData {
                    Text(String(localized: "Available when no scan, cleanup or duplicate analysis is running."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if erased {
                    Label(String(localized: "Saved scan data deleted."), systemImage: "checkmark.circle")
                        .font(.caption)
                        .accessibilityIdentifier("savedDataDeleted")
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog(String(localized: "Delete all saved scan data?"), isPresented: $confirmErase) {
            Button(String(localized: "Delete Saved Data"), role: .destructive) {
                erase()
            }
            .accessibilityIdentifier("confirmDeleteSavedData")
        } message: {
            Text(String(localized: "This deletes saved scan results, cached file fingerprints and the history of past cleanups. OriginLens will no longer be able to put back items from earlier cleanups: they stay in the Trash, and you can still drag them out of it yourself. None of your files are deleted or moved."))
        }
        .alert(
            String(localized: "Saved data could not be deleted"),
            isPresented: Binding(get: { eraseError != nil }, set: { if !$0 { eraseError = nil } })
        ) {
            Button(String(localized: "OK"), role: .cancel) { eraseError = nil }
        } message: {
            Text(eraseError ?? "")
        }
    }

    /// Erases OriginLens's own records and says what happened. A failure is shown, never swallowed.
    private func erase() {
        isErasing = true
        Task {
            defer { isErasing = false }
            do {
                try await model.eraseSavedData()
                erased = true
                model.banners.show(String(localized: "Saved scan data deleted."))
            } catch {
                eraseError = String(localized: "OriginLens could not finish deleting its saved data: \(error.localizedDescription) Your files were not touched.")
            }
        }
    }
}

struct PrivacySummaryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(String(localized: "What is read: metadata only — names, sizes, dates and types of items in the folders you choose. File contents are read only if you run the optional duplicate analysis, and only on this Mac."), systemImage: "doc.text.magnifyingglass")
            Label(String(localized: "What stays on this Mac: everything. Scan results, the cleanup journal and fingerprints are stored locally."), systemImage: "lock.laptopcomputer")
            Label(String(localized: "Network: OriginLens makes no network connections. Links such as Release Notes open in your browser."), systemImage: "network.slash")
            Label(String(localized: "Optional intelligence: off. Built-in rules decide every safety level."), systemImage: "cpu")
            if model.links.isAvailable(.support) {
                Label(String(localized: "Support links: OriginLens sends nothing to the support page. Anything you enter there is between you and that site."), systemImage: "heart")
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct SupportSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            if model.links.isAvailable(.support) {
                Section {
                    SupportCard()
                }
            }
            Section(String(localized: "Links")) {
                ForEach([LinkController.Destination.website, .releaseNotes, .privacy, .contact].filter(model.links.isAvailable)) { destination in
                    Button {
                        model.links.open(destination)
                    } label: {
                        Label(destination.title, systemImage: destination.symbolName)
                    }
                }
            }
            Section(String(localized: "Updates")) {
                LabeledContent(String(localized: "Installed version"), value: model.environment.configuration.versionDescription)
                Button(String(localized: "Check for Updates on the Website")) {
                    model.links.open(.releaseNotes)
                }
                .disabled(!model.links.isAvailable(.releaseNotes))
                Text(String(localized: "OriginLens does not download updates by itself. New versions are published on the website with release notes and checksums."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
