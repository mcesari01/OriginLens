import Foundation
import Observation
import OriginLensClassification
import OriginLensCore
import OriginLensUninstall

/// Removing an application together with the data it left behind.
///
/// The controller only assembles the assessment; nothing is moved here. Selected items are handed to the
/// ordinary cleanup review, so an uninstall gets the same dry run, Trash-only move, journal and undo as
/// every other cleanup in OriginLens.
@MainActor
@Observable
final class UninstallController {
    private(set) var applications: [InstalledApplication] = []
    private(set) var isLoading = false
    private(set) var isAssessing = false
    private(set) var selectedApplication: InstalledApplication?
    private(set) var assessment: UninstallAssessment?
    /// Identifiers of the items the user chose.
    var selection: Set<String> = []
    var search = ""
    /// Community knowledge, when it is turned on. Assigned by `AppModel.applyKnowledgeProvider`.
    var refiner: (any ClassificationRefiner)?

    private let catalog: any ApplicationCatalog
    private let classifier: ClassificationEngine
    private let inventory: any ApplicationInventory
    private let homeDirectory: URL
    private var assessmentTask: Task<Void, Never>?

    init(environment: AppEnvironment) {
        catalog = environment.applicationCatalog
        classifier = environment.classifier
        inventory = environment.inventory
        homeDirectory = environment.homeDirectory
    }

    var filteredApplications: [InstalledApplication] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return applications }
        return applications.filter {
            $0.name.localizedCaseInsensitiveContains(query) || $0.bundleIdentifier.localizedCaseInsensitiveContains(query)
        }
    }

    var selectedItems: [UninstallItem] {
        (assessment?.allItems ?? []).filter { selection.contains($0.id) }
    }

    var selectedBytes: Int64 { selectedItems.reduce(0) { $0 + $1.allocatedBytes } }
    var canAddToReview: Bool { assessment?.refusal == nil && !selectedItems.isEmpty }

    func loadApplications() async {
        guard applications.isEmpty, !isLoading else { return }
        isLoading = true
        let catalog = catalog
        applications = await Task.detached(priority: .userInitiated) { catalog.applications() }.value
        isLoading = false
    }

    /// Reloads the list and the current assessment, for example after the user quit the app being removed.
    func refresh() async {
        isLoading = true
        let catalog = catalog
        applications = await Task.detached(priority: .userInitiated) { catalog.applications() }.value
        isLoading = false
        if let selectedApplication {
            await select(selectedApplication)
        }
    }

    func select(_ application: InstalledApplication) async {
        assessmentTask?.cancel()
        selectedApplication = application
        assessment = nil
        selection = []
        isAssessing = true

        let assessor = UninstallAssessor(
            classifier: classifier,
            locator: LeftoverLocator(homeDirectory: homeDirectory),
            inventory: inventory,
            refiner: refiner
        )
        let task = Task.detached(priority: .userInitiated) { assessor.assess(application) }
        let result = await task.value
        guard !Task.isCancelled, selectedApplication == application else { return }
        assessment = result
        selection = result.defaultSelection
        isAssessing = false
        Announcer.announce(String(localized: "\(result.allItems.count) items belong to \(application.name)."))
    }

    func clearSelectedApplication() {
        assessmentTask?.cancel()
        selectedApplication = nil
        assessment = nil
        selection = []
    }

    func toggle(_ item: UninstallItem) {
        if selection.contains(item.id) {
            selection.remove(item.id)
        } else {
            selection.insert(item.id)
        }
    }

    func isSelected(_ item: UninstallItem) -> Bool { selection.contains(item.id) }

    func selectAll() {
        selection = Set((assessment?.allItems ?? []).map(\.id))
    }

    func selectNone() {
        selection = []
    }
}
