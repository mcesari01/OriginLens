import OriginLensCleanup
import OriginLensClassification
import OriginLensCore
import OriginLensTestSupport
@testable import OriginLensUninstall
import XCTest

/// The uninstaller's promises: it finds an app's data by identifier or exact name and by nothing else,
/// it never leaves the Library, it refuses running and system applications, and everything it offers goes
/// through the same safety model and the same Trash-only cleanup as the rest of OriginLens.
final class UninstallTests: XCTestCase {
    var fixture: FixtureBuilder!
    var sample: SampleHome!
    var classifier: ClassificationEngine!

    override func setUpWithError() throws {
        fixture = try FixtureBuilder(name: "Uninstall")
        sample = try SampleHome.build(in: fixture, includeUnreadable: false)
        // Shared containers are skipped by ordinary scans, so the fixture leaves this one to the tests
        // that actually care about it — the uninstaller does look there.
        try fixture.file("home/" + SampleHome.Path.exampleAppGroupContainer + "/shared.db", size: 131_072)
        classifier = ClassificationEngine.forFixture(home: sample.home)
    }

    override func tearDown() {
        fixture.remove()
        fixture = nil
    }

    private func catalogApplications() -> [InstalledApplication] {
        FolderApplicationCatalog(folders: [sample.applications], nestedDepth: 0).applications()
    }

    private func exampleApplication() throws -> InstalledApplication {
        let application = catalogApplications().first { $0.bundleIdentifier == SampleHome.App.exampleIdentifier }
        return try XCTUnwrap(application, "The fixture ships an ExampleApp bundle")
    }

    private func assessor(running: Set<String> = [], refiner: (any ClassificationRefiner)? = nil) -> UninstallAssessor {
        UninstallAssessor(
            classifier: classifier,
            locator: LeftoverLocator(homeDirectory: sample.home),
            inventory: FakeApplicationInventory(
                installed: [SampleHome.App.exampleIdentifier: SampleHome.App.exampleName],
                running: running
            ),
            refiner: refiner
        )
    }

    // MARK: Finding applications

    func testTheCatalogReadsIdentifierNameAndVersion() throws {
        let application = try exampleApplication()
        XCTAssertEqual(application.name, SampleHome.App.exampleName)
        XCTAssertEqual(application.version, SampleHome.App.exampleVersion)
        XCTAssertFalse(application.isSystemApplication)
        XCTAssertEqual(catalogApplications().count, 2, "Both fixture applications are listed")
    }

    func testABundleWithoutAnIdentifierIsIgnored() throws {
        try fixture.file("home/Applications/Nameless.app/Contents/MacOS/Nameless", size: 1_024)
        XCTAssertEqual(catalogApplications().count, 2, "A bundle with no Info.plist has nothing to match against")
    }

    // MARK: Finding what an application left behind

    func testLeftoversAreFoundByIdentifierAndByExactName() throws {
        let items = LeftoverLocator(homeDirectory: sample.home).leftovers(for: try exampleApplication())
        let names = Set(items.map(\.name))
        XCTAssertTrue(names.contains("com.example.app"), "The cache folder named after the identifier")
        XCTAssertTrue(names.contains("com.example.app.savedState"))
        XCTAssertTrue(names.contains("ABCDE12345.com.example.app"), "A shared container carrying the identifier")
        XCTAssertTrue(names.contains("com.example.app.plist"), "The settings file")
        XCTAssertTrue(names.contains("ExampleApp"), "Folders named exactly like the app")

        let kinds = Set(items.map(\.kind))
        XCTAssertTrue(kinds.isSuperset(of: [.caches, .savedState, .groupContainer, .preferences, .applicationSupport, .logs, .applicationScripts]))
    }

    func testNamesThatMerelyStartWithTheIdentifierAreNotMatched() throws {
        let items = LeftoverLocator(homeDirectory: sample.home).leftovers(for: try exampleApplication())
        let paths = items.map(\.path)
        XCTAssertFalse(paths.contains { $0.hasSuffix("com.example.app-helper") }, "A different app's cache is not this app's")
        XCTAssertFalse(paths.contains { $0.hasSuffix("ExampleApp Pro") }, "A different app's support folder is not this app's")
    }

    func testEveryItemIsMeasuredAndReportedWithItsMatch() throws {
        let items = LeftoverLocator(homeDirectory: sample.home).leftovers(for: try exampleApplication())
        let cache = try XCTUnwrap(items.first { $0.name == "com.example.app" && $0.kind == .caches })
        XCTAssertEqual(cache.match, .bundleIdentifier)
        XCTAssertGreaterThan(cache.allocatedBytes, 0)
        XCTAssertGreaterThan(cache.itemCount, 0)

        let support = try XCTUnwrap(items.first { $0.kind == .applicationSupport })
        XCTAssertEqual(support.match, .applicationName)
        XCTAssertFalse(support.match.isCertain, "A name match is an inference, and says so")
    }

    func testNothingOutsideTheLibraryIsEverOffered() throws {
        let assessment = assessor().assess(try exampleApplication())
        let library = PathUtilities.appending("Library", to: PathUtilities.standardized(sample.home.path))
        for item in assessment.leftovers {
            XCTAssertTrue(
                PathUtilities.isPath(item.leftover.path, strictlyInside: library),
                "An uninstall only ever touches the Library: \(item.leftover.path)"
            )
        }
        XCTAssertEqual(assessment.bundle?.leftover.path, try exampleApplication().path)
    }

    // MARK: Safety

    func testARunningApplicationIsRefused() throws {
        let assessment = assessor(running: [SampleHome.App.exampleIdentifier]).assess(try exampleApplication())
        XCTAssertEqual(assessment.refusal, .applicationIsRunning(SampleHome.App.exampleName))
        XCTAssertFalse(assessment.canProceed)
        XCTAssertFalse(assessment.leftovers.isEmpty, "What was found is still shown, so the user knows what quitting will allow")
    }

    func testApplicationsThatArePartOfMacOSAreRefused() {
        let apple = InstalledApplication(
            bundleIdentifier: "com.apple.Safari", name: "Safari", url: URL(fileURLWithPath: "/Applications/Safari.app")
        )
        let assessment = assessor().assess(apple)
        XCTAssertEqual(assessment.refusal, .systemApplication)
        XCTAssertTrue(assessment.allItems.isEmpty)
    }

    func testApplicationsInAProtectedFolderAreRefused() {
        let utility = InstalledApplication(
            bundleIdentifier: "com.example.utility", name: "Utility", url: URL(fileURLWithPath: "/Applications/Utilities/Utility.app")
        )
        let assessment = assessor().assess(utility)
        guard case .protectedLocation = assessment.refusal else {
            return XCTFail("Expected a protected-location refusal, got \(String(describing: assessment.refusal))")
        }
        XCTAssertTrue(assessment.allItems.isEmpty)
    }

    func testAnItemProtectedByPolicyIsListedAsExcludedRatherThanOffered() throws {
        // An app whose name collides with a credential file name: the folder matches, but the protected-path
        // policy has the last word and the item is shown as kept, with the reason.
        try fixture.file("home/Library/Application Support/credentials/store.json", size: 1_024)
        let application = InstalledApplication(
            bundleIdentifier: "com.example.credentialtool", name: "credentials",
            url: sample.applications.appendingPathComponent("ExampleApp.app")
        )
        let assessment = assessor().assess(application)
        XCTAssertTrue(assessment.leftovers.isEmpty)
        let excluded = try XCTUnwrap(assessment.excluded.first)
        XCTAssertEqual(excluded.leftover.name, "credentials")
        XCTAssertFalse(excluded.reason.isEmpty)
    }

    func testSettingsAreNeverSelectedForYouAndStayHighRisk() throws {
        let assessment = assessor().assess(try exampleApplication())
        let preferences = try XCTUnwrap(assessment.leftovers.first { $0.kind == .preferences })
        XCTAssertEqual(preferences.safetyLevel, .highRisk, "Removing settings resets the app, so it is never routine")
        XCTAssertFalse(preferences.isSelectedByDefault)
    }

    func testOnlyRegenerableDataIsSelectedForYou() throws {
        let assessment = assessor().assess(try exampleApplication())
        for item in assessment.allItems where item.isSelectedByDefault {
            XCTAssertTrue(item.match.isCertain)
            XCTAssertLessThanOrEqual(item.safetyLevel, SafetyLevel.lowRisk)
            XCTAssertTrue([.caches, .savedState, .logs, .webData, .autosave].contains(item.kind))
        }
        XCTAssertFalse(assessment.defaultSelection.isEmpty, "The obviously regenerable data is preselected")
        XCTAssertEqual(assessment.bundle?.isSelectedByDefault, false, "The app itself is a deliberate choice")
    }

    func testAKnowledgeRefinerCanOnlyMakeAnItemStricter() throws {
        let assessment = assessor(refiner: OverconfidentRefiner()).assess(try exampleApplication())
        let preferences = try XCTUnwrap(assessment.leftovers.first { $0.kind == .preferences })
        XCTAssertEqual(preferences.safetyLevel, .highRisk, "A refiner claiming 'safe' cannot lower a protected floor")
    }

    // MARK: The ordinary cleanup path

    func testUninstallItemsGoThroughTheNormalPlannerAndNeedConfirmationForSettings() throws {
        let assessment = assessor().assess(try exampleApplication())
        let home = PathUtilities.standardized(sample.home.path)
        let requests = assessment.leftovers.map {
            CleanupRequestItem(candidate: $0.candidate, expectedFileIdentifier: nil, scanRootPath: home)
        }
        let planner = CleanupPlanner(policy: classifier.policy)

        let plan = planner.plan(requests)
        let plannedPaths = Set(plan.items.map(\.request.path))
        let preferences = try XCTUnwrap(assessment.leftovers.first { $0.kind == .preferences })
        XCTAssertFalse(plannedPaths.contains(preferences.leftover.path), "Settings need an explicit confirmation")
        XCTAssertTrue(plan.skipped.contains { $0.request.path == preferences.leftover.path && $0.reason == .highRiskNotConfirmed })

        let confirmed = planner.plan(requests, confirmedHighRiskIDs: [preferences.leftover.path])
        XCTAssertTrue(confirmed.items.contains { $0.request.path == preferences.leftover.path })
        XCTAssertGreaterThan(confirmed.totalBytes, 0)
    }

    func testTheApplicationItselfIsMovedOnlyAfterAnExplicitConfirmation() throws {
        let assessment = assessor().assess(try exampleApplication())
        let bundle = try XCTUnwrap(assessment.bundle)
        XCTAssertEqual(bundle.safetyLevel, .highRisk, "Removing an installed app is never routine")
        let request = CleanupRequestItem(
            candidate: bundle.candidate,
            expectedFileIdentifier: nil,
            scanRootPath: PathUtilities.standardized(sample.applications.path)
        )
        let planner = CleanupPlanner(policy: classifier.policy)
        XCTAssertTrue(planner.plan([request]).skipped.contains { $0.reason == .highRiskNotConfirmed })

        let confirmed = planner.plan([request], confirmedHighRiskIDs: [bundle.id])
        XCTAssertEqual(confirmed.items.count, 1, "Once confirmed it is an ordinary Trash move")
    }
}

/// A refiner that claims everything is safe. Used to prove the safety guard still applies here.
private struct OverconfidentRefiner: ClassificationRefiner {
    let identifier = "test-overconfident"

    func refine(
        _ baseline: ClassificationResult,
        context: ClassificationContext,
        inventory: (any ApplicationInventory)?,
        now: Date
    ) -> ClassificationResult {
        ClassificationResult(
            category: baseline.category,
            safetyLevel: .safe,
            confidence: 1,
            riskScore: 0,
            explanation: "Definitely fine.",
            evidence: [],
            recommendedAction: .moveToTrash,
            ruleIdentifier: baseline.ruleIdentifier
        )
    }
}
