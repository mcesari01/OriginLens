import AppKit
import Observation
import OriginLensCore
import OriginLensKnowledge

/// Owns the community-knowledge layer: which pack is active, what it says, and the feedback the user
/// gave about explanations.
///
/// Everything here is local. Packs are files (bundled, or chosen by the user), feedback is written to
/// this Mac only, and community searches are opened in the user's browser after they confirm.
@MainActor
@Observable
final class KnowledgeController {
    private(set) var base: KnowledgeBase
    private(set) var loadFailures: [String]
    private(set) var feedback: [ClassificationFeedback] = []
    /// Result of the last import, shown in Settings.
    private(set) var lastMessage: String?
    private(set) var lastMessageIsError = false

    let trust: KnowledgeTrustPolicy
    let installer: KnowledgePackInstaller?
    private let repository: any FeedbackRepository
    private let homeDirectory: String
    private let applicationVersion: String
    private let isEnabledProvider: @MainActor () -> Bool

    init(
        report: KnowledgeLoadReport,
        trust: KnowledgeTrustPolicy,
        installer: KnowledgePackInstaller?,
        feedbackRepository: any FeedbackRepository,
        homeDirectory: String,
        applicationVersion: String,
        isEnabled: @escaping @MainActor () -> Bool
    ) {
        base = report.base
        loadFailures = report.failures
        self.trust = trust
        self.installer = installer
        repository = feedbackRepository
        self.homeDirectory = homeDirectory
        self.applicationVersion = applicationVersion
        isEnabledProvider = isEnabled
    }

    // MARK: Provider

    /// The refiner used by the classification pipeline, or `nil` when the user turned the layer off.
    var provider: KnowledgeBaseClassificationProvider? {
        guard isEnabledProvider(), !base.isEmpty else { return nil }
        return KnowledgeBaseClassificationProvider(
            base: base, feedback: FeedbackSnapshot(feedback), homeDirectory: homeDirectory
        )
    }

    var descriptor: KnowledgePackDescriptor { base.descriptor }
    var isEnabled: Bool { isEnabledProvider() }

    var searchBuilder: CommunitySearchQueryBuilder {
        CommunitySearchQueryBuilder(homeDirectory: homeDirectory, knownNames: base.pack.entries.compactMap(\.creator))
    }

    var validationWarnings: [String] {
        base.issues.filter { $0.severity == .warning }.map(\.message)
    }

    // MARK: Packs

    func loadFeedback() async {
        feedback = await repository.all()
    }

    func reload() {
        let report = KnowledgeLoader.load(
            installedURL: installer?.installedURL, trust: trust, applicationVersion: applicationVersion
        )
        base = report.base
        loadFailures = report.failures
    }

    /// Lets the user install a signed pack from a file they choose. There is no downloader.
    func importPack(from url: URL) {
        guard let installer else {
            report(String(localized: "This build has no trusted knowledge-pack key, so packs cannot be installed."), isError: true)
            return
        }
        do {
            let descriptor = try installer.install(
                from: url, activeVersion: base.pack.version, applicationVersion: applicationVersion
            )
            reload()
            report(String(localized: "Installed knowledge pack version \(descriptor.version) with \(descriptor.entryCount) entries."), isError: false)
        } catch {
            // A failed install never disturbs the pack that is already in use.
            report(error.localizedDescription, isError: true)
        }
    }

    func chooseAndImportPack() {
        let panel = NSOpenPanel()
        panel.message = String(localized: "Choose a signed OriginLens knowledge pack. It is verified before anything changes.")
        panel.prompt = String(localized: "Install")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = []
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importPack(from: url)
    }

    func revertToBundledPack() {
        do {
            try installer?.removeInstalled()
            reload()
            report(String(localized: "Using the knowledge that ships with this version of OriginLens."), isError: false)
        } catch {
            report(error.localizedDescription, isError: true)
        }
    }

    // MARK: Feedback

    /// Records what the user thought of an explanation. The path is reduced to a generic pattern first.
    func record(_ verdict: FeedbackVerdict, for classification: ClassificationResult, path: String, note: String? = nil) async {
        let pattern = PathRedactor(homeDirectory: homeDirectory).genericPattern(for: path)
        let entry = ClassificationFeedback(
            genericPattern: pattern,
            ruleIdentifier: classification.ruleIdentifier,
            knowledgeEntryID: classification.knowledgeEntryID,
            category: classification.category,
            safetyLevel: classification.safetyLevel,
            verdict: verdict,
            note: note,
            appVersion: applicationVersion
        )
        try? await repository.record(entry)
        await loadFeedback()
    }

    func verdict(forPath path: String) -> FeedbackVerdict? {
        let pattern = PathRedactor(homeDirectory: homeDirectory).genericPattern(for: path)
        return FeedbackSnapshot(feedback).feedback(forPattern: pattern)?.verdict
    }

    func deleteAllFeedback() async {
        try? await repository.deleteAll()
        await loadFeedback()
    }

    /// Writes a redacted copy of the feedback to a file the user chooses. Refused unless sharing is on.
    func exportFeedback(sharingEnabled: Bool) {
        do {
            let data = try FeedbackExport.data(
                for: feedback, sharingEnabled: sharingEnabled, knowledgePackVersion: base.pack.version
            )
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "originlens-feedback.json"
            panel.message = String(localized: "This file contains generic patterns and verdicts only — no paths, file names or notes.")
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try data.write(to: url, options: [.atomic])
            report(String(localized: "Exported \(feedback.count) feedback entries. Nothing was sent anywhere."), isError: false)
        } catch {
            report(error.localizedDescription, isError: true)
        }
    }

    private func report(_ message: String, isError: Bool) {
        lastMessage = message
        lastMessageIsError = isError
    }
}
