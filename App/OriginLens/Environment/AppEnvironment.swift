import Foundation
import OriginLensCleanup
import OriginLensClassification
import OriginLensCore
import OriginLensKnowledge
import OriginLensPersistence
import OriginLensScanner
import OriginLensUninstall
#if DEBUG
import OriginLensTestSupport
#endif

/// Launch arguments used by UI tests. Only honoured in Debug builds; Release builds always run normally.
struct LaunchOptions {
    /// Use a synthetic home folder, in-memory storage and a simulated Trash.
    var isUITestMode = false
    var skipOnboarding = false
    /// Slows directory listing so tests can observe and cancel scans.
    var slowScan = false
    /// `sample` (default), `empty`, `large`, `duplicates` or `showcase` (a realistic, invented Mac for screenshots).
    var fixture = "sample"
    /// Replaces the build's support link in UI tests; `none` removes it, to test a build that has none.
    var supportURLOverride: String?
    /// Makes Delete Scan History and Cached Data fail in UI tests, to test how the failure is reported.
    var failSavedDataErase = false

    static func parse(_ arguments: [String] = ProcessInfo.processInfo.arguments) -> LaunchOptions {
        var options = LaunchOptions()
        #if DEBUG
        options.isUITestMode = arguments.contains("-OriginLensUITestMode")
        #endif
        options.skipOnboarding = arguments.contains("-OriginLensSkipOnboarding")
        options.slowScan = arguments.contains("-OriginLensSlowScan")
        if let index = arguments.firstIndex(of: "-OriginLensFixture"), arguments.indices.contains(index + 1) {
            options.fixture = arguments[index + 1]
        }
        #if DEBUG
        if let index = arguments.firstIndex(of: "-OriginLensSupportURL"), arguments.indices.contains(index + 1) {
            options.supportURLOverride = arguments[index + 1]
        }
        options.failSavedDataErase = arguments.contains("-OriginLensFailDataErase")
        #endif
        return options
    }
}

/// Dependency container. Everything the UI layer needs is created here, so controllers stay testable.
@MainActor
final class AppEnvironment {
    let options: LaunchOptions
    let configuration: ReleaseConfiguration
    let homeDirectory: URL
    let classifier: ClassificationEngine
    let scanRepository: any ScanSessionRepository
    let journalRepository: any CleanupJournalRepository
    let hashCache: any FileHashCacheRepository
    let settingsRepository: any SettingsRepository
    let permissionManager: PermissionManager
    let inventory: any ApplicationInventory
    /// The installed applications the uninstaller works from.
    let applicationCatalog: any ApplicationCatalog
    let trash: any TrashService
    let metadata: MetadataCollector
    let enumerator: any FileEnumerator
    let workspace: any WorkspaceActions
    /// Erases OriginLens's own saved records (Settings › Privacy); never the user's files.
    let savedData: any SavedDataEraser
    /// Set when the database could not be opened and in-memory storage is used instead.
    let storageWarning: String?
    /// Keys this build accepts for signed knowledge packs (empty in unconfigured builds).
    let knowledgeTrust: KnowledgeTrustPolicy
    /// Installs user-chosen signed packs. `nil` when no key is configured, so nothing can be installed.
    let knowledgeInstaller: KnowledgePackInstaller?
    /// Local-only store for feedback about explanations.
    let feedbackRepository: any FeedbackRepository
    /// Keeps the UI-test fixture alive for the lifetime of the app.
    private let fixtureOwner: AnyObject?

    private init(
        options: LaunchOptions,
        configuration: ReleaseConfiguration,
        homeDirectory: URL,
        classifier: ClassificationEngine,
        scanRepository: any ScanSessionRepository,
        journalRepository: any CleanupJournalRepository,
        hashCache: any FileHashCacheRepository,
        settingsRepository: any SettingsRepository,
        permissionManager: PermissionManager,
        inventory: any ApplicationInventory,
        applicationCatalog: any ApplicationCatalog,
        trash: any TrashService,
        enumerator: any FileEnumerator,
        workspace: any WorkspaceActions,
        savedData: any SavedDataEraser,
        storageWarning: String?,
        knowledgeTrust: KnowledgeTrustPolicy,
        knowledgeInstaller: KnowledgePackInstaller?,
        feedbackRepository: any FeedbackRepository,
        fixtureOwner: AnyObject?,
        metadata: MetadataCollector = MetadataCollector()
    ) {
        self.metadata = metadata
        self.options = options
        self.configuration = configuration
        self.homeDirectory = homeDirectory
        self.classifier = classifier
        self.scanRepository = scanRepository
        self.journalRepository = journalRepository
        self.hashCache = hashCache
        self.settingsRepository = settingsRepository
        self.permissionManager = permissionManager
        self.inventory = inventory
        self.applicationCatalog = applicationCatalog
        self.trash = trash
        self.enumerator = enumerator
        self.workspace = workspace
        self.savedData = savedData
        self.storageWarning = storageWarning
        self.knowledgeTrust = knowledgeTrust
        self.knowledgeInstaller = knowledgeInstaller
        self.feedbackRepository = feedbackRepository
        self.fixtureOwner = fixtureOwner
    }

    static func make() -> AppEnvironment {
        let options = LaunchOptions.parse()
        let configuration = ReleaseConfiguration(infoDictionary: Bundle.main.infoDictionary ?? [:])
        #if DEBUG
        if options.isUITestMode {
            do {
                return try uiTest(options: options, configuration: configuration)
            } catch {
                // Never fall back to the live environment: UI tests must not touch the real home folder or Trash.
                fatalError("UI-test fixture could not be created: \(error)")
            }
        }
        #endif
        return live(options: options, configuration: configuration)
    }

    private static func live(options: LaunchOptions, configuration: ReleaseConfiguration) -> AppEnvironment {
        let home = SystemPaths.realHomeDirectory
        var store: SQLiteStore?
        var warning: String?
        do {
            store = try SQLiteStore(url: SQLiteStore.defaultURL())
        } catch {
            warning = error.localizedDescription
            OriginLensLog.persistence.error("Database unavailable, using memory: \(error.localizedDescription, privacy: .public)")
        }
        let memoryScans = InMemoryScanSessionRepository()
        let memoryJournal = InMemoryCleanupJournalRepository()
        let memoryHashes = InMemoryFileHashCache()
        let savedData: any SavedDataEraser
        if let store {
            savedData = store
        } else {
            savedData = InMemorySavedDataEraser(scans: memoryScans, journal: memoryJournal, hashes: memoryHashes)
        }
        let monitor = RunningApplicationsMonitor()
        let trust = KnowledgeTrustPolicy(descriptors: configuration.knowledgePackKeys)
        let knowledgeDirectory = SQLiteStore.defaultURL().deletingLastPathComponent().appendingPathComponent("Knowledge", isDirectory: true)
        return AppEnvironment(
            options: options,
            configuration: configuration,
            homeDirectory: home,
            classifier: ClassificationEngine(homeDirectory: home),
            scanRepository: store ?? memoryScans,
            journalRepository: store ?? memoryJournal,
            hashCache: store ?? memoryHashes,
            settingsRepository: UserDefaultsSettingsRepository(),
            permissionManager: PermissionManager(store: UserDefaultsBookmarkStore(), homeDirectory: home),
            inventory: InstalledApplicationsInventory(runningBundleIdentifiers: { monitor.snapshot }),
            applicationCatalog: FolderApplicationCatalog(),
            trash: FileManagerTrashService(),
            enumerator: BulkFileEnumerator(),
            workspace: SystemWorkspaceActions(),
            savedData: savedData,
            storageWarning: warning,
            knowledgeTrust: trust,
            knowledgeInstaller: trust.isEmpty ? nil : KnowledgePackInstaller(directory: knowledgeDirectory, trust: trust),
            feedbackRepository: JSONFileFeedbackRepository(),
            fixtureOwner: nil
        )
    }

    #if DEBUG
    private static func uiTest(options: LaunchOptions, configuration: ReleaseConfiguration) throws -> AppEnvironment {
        FixtureBuilder.removeStaleFixtures(named: "UITest", in: FileManager.default.temporaryDirectory)
        let fixture = try FixtureBuilder(name: "UITest", baseDirectory: FileManager.default.temporaryDirectory)
        let home: URL
        // Applications live outside the fixture home, exactly as they do on a real Mac.
        var applicationFolders: [URL] = []
        var metadata = MetadataCollector()
        var installed: [String: String] = [
            "com.apple.Safari": "Safari", "com.google.Chrome": "Google Chrome", "com.apple.dt.Xcode": "Xcode",
            SampleHome.App.exampleIdentifier: SampleHome.App.exampleName,
        ]
        switch options.fixture {
        case "showcase":
            // A realistic, invented Mac for screenshots and demos.
            let showcase = try ShowcaseHome.build(in: fixture)
            home = showcase.home
            applicationFolders = [showcase.applications]
            installed = ShowcaseHome.installedApplications
            metadata = MetadataCollector(volumeOverride: ShowcaseHome.startupDisk)
        case "empty":
            home = try fixture.directory("home")
        case "duplicates":
            // Two identical files and one of the same size that differs, as in the manual duplicates check.
            home = try fixture.directory("home")
            let megabyte = 1_048_576
            try fixture.file("home/Transfers/original.bin", pattern: 0x11, size: 2 * megabyte, modified: FixtureBuilder.daysAgo(200))
            try fixture.file("home/Transfers/copy.bin", pattern: 0x11, size: 2 * megabyte, modified: FixtureBuilder.daysAgo(3))
            try fixture.file("home/Transfers/same-size-different.bin", pattern: 0x22, size: 2 * megabyte, modified: FixtureBuilder.daysAgo(3))
        case "large":
            // Many items rather than many bytes: 6,000 small files in 120 folders plus the sample data.
            let sample = try SampleHome.build(in: fixture)
            home = sample.home
            applicationFolders = [sample.applications]
            for folder in 0..<120 {
                for file in 0..<50 {
                    try fixture.file("home/Library/Caches/com.example.large-\(folder)/entry-\(file).cache", size: 8_192, modified: FixtureBuilder.daysAgo(90))
                }
            }
        default:
            let sample = try SampleHome.build(in: fixture)
            home = sample.home
            applicationFolders = [sample.applications]
        }
        var settings = UserSettings()
        settings.hasCompletedOnboarding = options.skipOnboarding
        var configuration = configuration
        if let override = options.supportURLOverride {
            configuration.supportURL = ExternalLinkPolicy.validatedURL(from: override)
        }
        let scans = InMemoryScanSessionRepository()
        let journal = InMemoryCleanupJournalRepository()
        let hashes = InMemoryFileHashCache()
        let savedData: any SavedDataEraser = options.failSavedDataErase
            ? FailingSavedDataEraser()
            : InMemorySavedDataEraser(scans: scans, journal: journal, hashes: hashes)
        return AppEnvironment(
            options: options,
            configuration: configuration,
            homeDirectory: home,
            classifier: ClassificationEngine.forFixture(home: home),
            scanRepository: scans,
            journalRepository: journal,
            hashCache: hashes,
            settingsRepository: InMemorySettingsRepository(settings),
            permissionManager: PermissionManager(store: InMemoryBookmarkStore(), isSandboxed: false, homeDirectory: home),
            inventory: FakeApplicationInventory(installed: installed),
            applicationCatalog: FolderApplicationCatalog(folders: applicationFolders, nestedDepth: 0),
            trash: SimulatedTrashService(trashFolder: fixture.url("SimulatedTrash")),
            enumerator: options.slowScan ? DelayedFileEnumerator(delay: 1.0) : BulkFileEnumerator(),
            workspace: RecordingWorkspaceActions(),
            savedData: savedData,
            storageWarning: nil,
            knowledgeTrust: .none,
            knowledgeInstaller: nil,
            feedbackRepository: InMemoryFeedbackRepository(),
            fixtureOwner: fixture,
            metadata: metadata
        )
    }

    /// Fails every erase, as a full or read-only disk would: UI tests check that the failure is shown, not hidden.
    private struct FailingSavedDataEraser: SavedDataEraser {
        struct Failure: LocalizedError {
            var errorDescription: String? { "The saved data could not be written (simulated for a test)." }
        }

        func eraseSavedData() async throws {
            throw Failure()
        }
    }
    #endif

    /// Loads the knowledge pack: the one inside the app bundle, or a newer signed pack the user installed.
    /// Failures never stop the app; they are reported in Diagnostics and the built-in knowledge is used.
    func loadKnowledge() -> KnowledgeLoadReport {
        KnowledgeLoader.load(
            installedURL: knowledgeInstaller?.installedURL,
            trust: knowledgeTrust,
            applicationVersion: configuration.version
        )
    }

    /// Default scope for a scope kind, relative to the (real or fixture) home folder.
    func scopeURL(for kind: ScanScopeKind) -> URL? {
        if options.isUITestMode && kind == .applications {
            return homeDirectory.appendingPathComponent("Applications")
        }
        if options.isUITestMode && kind == .startupDisk {
            // UI tests never scan the real disk: the fixture's own root stands in for it.
            return homeDirectory.deletingLastPathComponent()
        }
        return kind.defaultURL(homeDirectory: homeDirectory)
    }
}

#if DEBUG
/// Test-only enumerator that slows listings down (UI-test mode).
struct DelayedFileEnumerator: FileEnumerator {
    let base = BulkFileEnumerator()
    let delay: TimeInterval

    func listDirectory(atPath path: String, expected: FileSystemIdentity?, _ body: (RawEntry) -> Void) throws(ListingError) -> FileSystemIdentity {
        Thread.sleep(forTimeInterval: delay)
        return try base.listDirectory(atPath: path, expected: expected, body)
    }
}
#endif
