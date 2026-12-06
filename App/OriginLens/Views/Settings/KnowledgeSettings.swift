import OriginLensCore
import OriginLensKnowledge
import SwiftUI

/// Settings for the community-knowledge layer: which pack is active, where its statements come from,
/// and what happens to the feedback you give.
struct KnowledgeSettings: View {
    @Environment(AppModel.self) private var model
    @State private var showingSources = false
    @State private var showInventory = InterfaceDefaults.disclosuresStartOpen

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section {
                Toggle(String(localized: "Explain items using OriginLens's file knowledge"), isOn: $settings.settings.intelligence.knowledgeBaseEnabled)
                    .onChange(of: settings.settings.intelligence.knowledgeBaseEnabled) { _, _ in
                        model.applyKnowledgeProvider()
                    }
                    .accessibilityIdentifier("knowledgeEnabledToggle")
                Text(String(localized: "A file inside OriginLens that adds explanations and links. It never makes anything look safer, and it needs no network connection."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section(String(localized: "Active knowledge")) {
                // One line answers “what is in use?”. The inventory is true and checkable, so it stays —
                // one level down, in the project's own words rather than in the reader's way.
                Text(String(localized: "\(model.knowledge.descriptor.entryCount) locations described · version \(model.knowledge.descriptor.version.formatted()) · \(model.knowledge.descriptor.origin.title)"))
                    .accessibilityIdentifier("knowledgeSummaryLine")
                Button(String(localized: "Show Sources and Attribution…")) { showingSources = true }
                    .accessibilityIdentifier("showKnowledgeSources")
                DisclosureGroup(String(localized: "Details"), isExpanded: $showInventory) {
                    LabeledContent(String(localized: "Name"), value: model.knowledge.descriptor.title)
                    LabeledContent(String(localized: "Version"), value: model.knowledge.descriptor.version.formatted())
                    LabeledContent(String(localized: "Comes from"), value: model.knowledge.descriptor.origin.title)
                    LabeledContent(String(localized: "Locations described"), value: model.knowledge.descriptor.entryCount.formatted())
                    LabeledContent(String(localized: "Sources"), value: model.knowledge.descriptor.sourceCount.formatted())
                    LabeledContent(String(localized: "From community reports"), value: model.knowledge.descriptor.communityEntryCount.formatted())
                    if let oldest = model.knowledge.descriptor.oldestVerification {
                        LabeledContent(String(localized: "Oldest check"), value: oldest.formatted(date: .abbreviated, time: .omitted))
                    }
                }
                .accessibilityIdentifier("knowledgeDetails")
            }

            Section(String(localized: "Updates")) {
                if model.knowledge.installer == nil {
                    Text(String(localized: "This build uses only the knowledge that ships with the app."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    HStack {
                                Button(String(localized: "Install Knowledge Update…")) { model.knowledge.chooseAndImportPack() }
                            .accessibilityIdentifier("installKnowledgePack")
                        Button(String(localized: "Use Built-in Knowledge")) { model.knowledge.revertToBundledPack() }
                            .disabled(model.knowledge.descriptor.origin != .installed)
                    }
                }
                Text(String(localized: "OriginLens never downloads anything. An update is a file you choose, it is checked before it is used, and a failed update leaves the current knowledge untouched."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let message = model.knowledge.lastMessage {
                    Label(message, systemImage: model.knowledge.lastMessageIsError ? "exclamationmark.triangle" : "checkmark.circle")
                        .font(.callout)
                        .foregroundStyle(model.knowledge.lastMessageIsError ? .orange : .green)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section(String(localized: "Your feedback")) {
                LabeledContent(String(localized: "Stored on this Mac"), value: model.knowledge.feedback.count.formatted())
                Toggle(String(localized: "Prepare feedback for sharing with the developer"), isOn: $settings.settings.intelligence.feedbackSharingOptIn)
                    .accessibilityIdentifier("feedbackSharingToggle")
                Text(String(localized: "Off by default. Feedback stays on this Mac; turning this on only lets you export an anonymous file — no paths, file names or notes — to send yourself."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Button(String(localized: "Export Redacted Feedback…")) {
                        model.knowledge.exportFeedback(sharingEnabled: model.settings.settings.intelligence.feedbackSharingOptIn)
                    }
                    .disabled(!model.settings.settings.intelligence.feedbackSharingOptIn || model.knowledge.feedback.isEmpty)
                    Button(String(localized: "Delete All Feedback"), role: .destructive) {
                        Task {
                            await model.knowledge.deleteAllFeedback()
                            model.applyKnowledgeProvider()
                        }
                    }
                    .disabled(model.knowledge.feedback.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showingSources) {
            KnowledgeSourcesSheet(pack: model.knowledge.base.pack)
        }
    }
}

/// The attribution registry, in the app: every source behind the knowledge base.
struct KnowledgeSourcesSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    let pack: KnowledgePack

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(String(localized: "Sources behind the knowledge base"), systemImage: "books.vertical")
                .font(.headline)
            Text(String(localized: "OriginLens keeps links, publishers and licence information. Summaries are written by OriginLens; no text is copied from these pages, and being listed here does not mean a publisher endorses OriginLens."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            List {
                ForEach(EvidenceTier.allCases.sorted { $0.priority < $1.priority }, id: \.self) { tier in
                    let sources = pack.sources.filter { $0.tier == tier }
                    if !sources.isEmpty {
                        Section(tier.title) {
                            ForEach(sources) { source in
                                SourceRow(source: source)
                            }
                        }
                    }
                }
            }
            .listStyle(.inset)
            HStack {
                Spacer()
                Button(String(localized: "Done")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 620, height: 520)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("knowledgeSourcesSheet")
    }
}
