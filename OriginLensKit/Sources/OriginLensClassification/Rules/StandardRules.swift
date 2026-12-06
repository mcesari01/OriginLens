import Foundation
import OriginLensCore

/// The built-in rule set. To add a rule, append a definition to one of the groups below, add a unit test
/// in `StandardRulesTests`, bump `RuleCatalog.version`, and regenerate `docs/CLASSIFICATION_RULES.md`.
enum StandardRules {
    static let all: [ClassificationRule] =
        applicationsAndSettings + caches + logsAndTemporary + developer + virtualMachines + downloadsAndMedia + fallbacks

    // Size constants
    static let megabyte: Int64 = 1_048_576
    static let gigabyte: Int64 = 1_073_741_824

    // swiftlint:disable:next function_parameter_count
    static func rule(
        _ id: String,
        priority: Int,
        paths: [String] = [],
        kinds: KindFilter = .any,
        extensions: Set<String> = [],
        parentMarkers: ProjectMarkers = [],
        ownMarkers: ProjectMarkers = [],
        minimumSize: Int64 = 0,
        excluding: [String] = [],
        category: FileCategory,
        path categoryPath: [String]? = nil,
        safety: SafetyLevel,
        confidence: Double,
        action: RecommendedAction,
        origin: OriginHint = .none,
        scope: RuleScope = .item,
        reproducible: Bool = false,
        packageManaged: Bool = false,
        safeAfterDays: Int? = nil,
        activeWithinDays: Int = 2,
        owners: [String] = [],
        refines: String? = nil,
        fallback: Bool = false,
        prefersChildren: Bool = false,
        evidence: [String] = [],
        explanation: String
    ) -> ClassificationRule {
        ClassificationRule(
            id: id,
            priority: priority,
            match: RuleMatch(
                paths: paths, kinds: kinds, extensions: extensions, parentMarkers: parentMarkers,
                ownMarkers: ownMarkers, minimumSize: minimumSize, excluding: excluding
            ),
            category: category,
            categoryPath: categoryPath.map { $0.map { L10n.string("rulePath.\($0)", $0) } },
            safety: safety,
            confidence: confidence,
            explanation: L10n.string("rule.\(id).explanation", explanation),
            action: action,
            origin: origin,
            scope: scope,
            reproducible: reproducible,
            packageManaged: packageManaged,
            safeWhenUnmodifiedForDays: safeAfterDays,
            activeWithinDays: activeWithinDays,
            ownerBundleIdentifiers: owners,
            evidence: evidence.enumerated().map { L10n.string("rule.\(id).evidence.\($0.offset)", $0.element) },
            refines: refines,
            isFallback: fallback,
            prefersChildrenAsCandidates: prefersChildren
        )
    }

    static let cacheLocationEvidence = "Located in ~/Library/Caches, where apps keep data they can download or rebuild."

    // MARK: - Applications, settings and personal data

    static let applicationsAndSettings: [ClassificationRule] = [
        rule(
            "trash.contents", priority: 990, paths: ["~/.Trash/*"],
            category: .trash, path: ["Trash"], safety: .reviewRequired, confidence: 0.99, action: .ignore, scope: .subtree,
            evidence: ["Located in your Trash."],
            explanation: "Already in the Trash. Empty the Trash in Finder to free this space."
        ),
        rule(
            "apps.bundle.applications", priority: 700, paths: ["/Applications/*.app", "/Applications/**/*.app", "~/Applications/*.app"],
            kinds: [.package, .directory],
            category: .applications, path: ["Applications"], safety: .highRisk, confidence: 0.95, action: .keep,
            origin: .nodeName, scope: .subtree,
            evidence: ["An application bundle in an Applications folder."],
            explanation: "{name} is an installed application, not a cleanup candidate. To remove an app, use Finder or the app's own uninstaller so its helpers are removed too."
        ),
        rule(
            "apps.bundle.downloads", priority: 760, paths: ["~/Downloads/*.app", "~/Downloads/**/*.app"], kinds: [.package, .directory],
            category: .applications, path: ["Applications", "App copy in Downloads"], safety: .reviewRequired, confidence: 0.85,
            action: .review, origin: .nodeName, scope: .subtree,
            evidence: ["An application bundle stored in Downloads rather than Applications."],
            explanation: "A copy of {name} in your Downloads folder. This is often left over after installing; if the app is installed in Applications, this copy is probably not needed."
        ),
        rule(
            "apps.bundle.other", priority: 300, paths: ["**/*.app"], kinds: [.package, .directory],
            category: .applications, path: ["Applications"], safety: .highRisk, confidence: 0.8, action: .keep,
            origin: .nodeName, scope: .subtree,
            evidence: ["An application bundle."],
            explanation: "{name} is an application bundle. Apps are not cleanup candidates by default."
        ),
        rule(
            "settings.preferences", priority: 850, paths: ["~/Library/Preferences/**"],
            category: .applicationSupport, path: ["Application Support Data", "Preferences"], safety: .highRisk, confidence: 0.95,
            action: .keep, scope: .subtree,
            evidence: ["Located in ~/Library/Preferences, where apps store their settings."],
            explanation: "This folder appears to contain application settings and user data. It is not recommended for automatic removal."
        ),
        rule(
            "appsupport.folder", priority: 400, paths: ["~/Library/Application Support/*"],
            category: .applicationSupport, path: ["Application Support Data"], safety: .highRisk, confidence: 0.8, action: .keep,
            origin: .nodeName, scope: .container,
            evidence: ["Located in ~/Library/Application Support, where apps keep databases, downloaded content and state."],
            explanation: "Application support data for {origin}. Apps keep databases, downloaded content and settings here; removing it can reset or break the app."
        ),
        rule(
            "appsupport.sandbox-container", priority: 400, paths: ["~/Library/Containers/*"],
            category: .applicationSupport, path: ["Application Support Data", "App Sandbox Container"], safety: .highRisk,
            confidence: 0.85, action: .keep, origin: .nodeName, scope: .container,
            evidence: ["Located in ~/Library/Containers, the private storage of a sandboxed app."],
            explanation: "Private storage of the sandboxed app {origin}. It holds the app's documents, settings and caches; remove it only by uninstalling the app."
        ),
        rule(
            "appsupport.group-container", priority: 400, paths: ["~/Library/Group Containers/*"],
            category: .applicationSupport, path: ["Application Support Data", "Shared App Group Data"], safety: .highRisk,
            confidence: 0.85, action: .keep, origin: .nodeName, scope: .container,
            evidence: ["Located in ~/Library/Group Containers, where related apps share data."],
            explanation: "Data shared between apps from the same developer ({origin}). Removing it can lose data in several apps at once."
        ),
        rule(
            "userdata.ios-backups", priority: 950, paths: ["~/Library/Application Support/MobileSync/Backup"],
            category: .userData, path: ["User Data", "iPhone & iPad Backups"], safety: .highRisk, confidence: 0.97, action: .archive,
            origin: .fixed("Finder device backups"), scope: .subtree,
            evidence: ["Location used by Finder for local iPhone and iPad backups."],
            explanation: "Local backups of your iPhone or iPad. Remove old backups from Finder › your device › Manage Backups so the right ones are deleted."
        ),
        rule(
            "userdata.photos-library", priority: 950, paths: ["**/*.photoslibrary"], kinds: [.package, .directory],
            category: .userData, path: ["User Data", "Photos Library"], safety: .highRisk, confidence: 0.97, action: .archive,
            origin: .fixed("Photos"), scope: .subtree,
            evidence: ["A Photos library package."],
            explanation: "A Photos library containing your pictures and edits. Manage it from the Photos app; never remove it to free space."
        ),
        rule(
            "userdata.git-repository", priority: 960, paths: ["**/.git"], kinds: .containers,
            category: .userData, path: ["User Data", "Source Control", "Git Repository Data"], safety: .highRisk, confidence: 0.95,
            action: .keep, scope: .subtree,
            evidence: ["A .git folder holds a repository's complete history."],
            explanation: "Version-control history for the project “{parent}”. It cannot be recreated unless every change was pushed to a remote."
        ),
        rule(
            "library.saved-state", priority: 800, paths: ["~/Library/Saved Application State/*"],
            category: .caches, path: ["Caches", "Saved Window State"], safety: .lowRisk, confidence: 0.9, action: .moveToTrash,
            origin: .nodeName, scope: .subtree, reproducible: true, safeAfterDays: 30,
            evidence: ["Located in ~/Library/Saved Application State, used to reopen windows after a restart."],
            explanation: "Window positions saved by {origin} so it can restore windows. Apps recreate it automatically; you would only lose restored windows."
        ),
        rule(
            "library.fonts", priority: 800, paths: ["~/Library/Fonts"],
            category: .userData, path: ["User Data", "Fonts"], safety: .highRisk, confidence: 0.95, action: .keep, scope: .subtree,
            evidence: ["Location of fonts installed for your account."],
            explanation: "Fonts installed for your account. Documents may render incorrectly without them."
        ),
        rule(
            "library.system-managed", priority: 700,
            paths: [
                "~/Library/Biome", "~/Library/Trial", "~/Library/Daemon Containers", "~/Library/Metadata",
                "~/Library/Assistant", "~/Library/Suggestions", "~/Library/IdentityServices", "~/Library/Sharing",
                "~/Library/Autosave Information", "~/Library/LanguageModeling", "~/Library/Weather", "~/Library/Shortcuts",
                "~/Library/PersonalizationPortrait", "~/Library/DuetExpertCenter", "~/Library/Application Scripts",
                "~/Library/Keyboard", "~/Library/Spelling", "~/Library/Staging", "~/Library/StatusKit", "~/Library/Translation",
            ],
            category: .systemData, path: ["System Data", "macOS Service Data"], safety: .highRisk, confidence: 0.85, action: .keep,
            scope: .subtree,
            evidence: ["A folder maintained by macOS services for your account."],
            explanation: "Data maintained by macOS services (such as Siri, Spotlight or autosave). Removing it can break system features or lose unsaved work."
        ),
    ]

    // MARK: - Caches

    static let caches: [ClassificationRule] = [
        rule(
            "cache.safari", priority: 900, paths: ["~/Library/Caches/com.apple.Safari", "~/Library/Containers/com.apple.Safari/Data/Library/Caches"],
            category: .browserData, path: ["Browser Data", "Safari", "Cache"], safety: .lowRisk, confidence: 0.95, action: .moveToTrash,
            origin: .fixed("Safari"), scope: .subtree, reproducible: true, safeAfterDays: 30, owners: ["com.apple.Safari"],
            evidence: [cacheLocationEvidence, "The folder name matches Safari's bundle identifier."],
            explanation: "Likely cache generated by Safari. It can normally be recreated, but the browser may need to rebuild it."
        ),
        rule(
            "cache.chromium-browsers", priority: 900,
            paths: ["~/Library/Caches/com.google.Chrome", "~/Library/Caches/com.microsoft.edgemac", "~/Library/Caches/com.brave.Browser", "~/Library/Caches/com.operasoftware.Opera"],
            category: .browserData, path: ["Browser Data", "Browser Cache"], safety: .lowRisk, confidence: 0.93, action: .moveToTrash,
            origin: .nodeName, scope: .subtree, reproducible: true, safeAfterDays: 30,
            owners: ["com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser", "com.operasoftware.Opera"],
            evidence: [cacheLocationEvidence, "The folder name matches a web browser's bundle identifier."],
            explanation: "Likely cache generated by {origin}. It can normally be recreated, but the browser may need to rebuild it."
        ),
        rule(
            "cache.browser-nested", priority: 900,
            paths: ["~/Library/Caches/Google/Chrome", "~/Library/Caches/BraveSoftware/*", "~/Library/Caches/Firefox/Profiles", "~/Library/Caches/Mozilla/*", "~/Library/Caches/Microsoft Edge/*"],
            category: .browserData, path: ["Browser Data", "Browser Cache"], safety: .lowRisk, confidence: 0.92, action: .moveToTrash,
            origin: .parentName, scope: .subtree, reproducible: true, safeAfterDays: 30, refines: "cache.user",
            evidence: [cacheLocationEvidence, "The folder structure matches a web browser's cache."],
            explanation: "Browser cache kept by {origin}. It can normally be regenerated; web pages may load a little slower at first."
        ),
        rule(
            "cache.browser-profile", priority: 880,
            paths: [
                "~/Library/Application Support/Google/Chrome/*/Cache", "~/Library/Application Support/Google/Chrome/*/Code Cache",
                "~/Library/Application Support/Google/Chrome/*/GPUCache", "~/Library/Application Support/Google/Chrome/*/Service Worker/CacheStorage",
                "~/Library/Application Support/BraveSoftware/Brave-Browser/*/Cache", "~/Library/Application Support/BraveSoftware/Brave-Browser/*/Code Cache",
                "~/Library/Application Support/Microsoft Edge/*/Cache", "~/Library/Application Support/Microsoft Edge/*/Code Cache",
                "~/Library/Application Support/Arc/User Data/*/Cache", "~/Library/Application Support/Arc/User Data/*/Code Cache",
            ],
            kinds: .containers,
            category: .browserData, path: ["Browser Data", "Profile Cache"], safety: .lowRisk, confidence: 0.9, action: .moveToTrash,
            origin: .componentAfterAnchor(2), scope: .subtree, reproducible: true, safeAfterDays: 30,
            evidence: ["A cache folder inside a browser profile. Bookmarks, history and passwords are stored elsewhere in the profile."],
            explanation: "Web cache inside a {origin} profile. It can normally be regenerated; quit the browser before removing it."
        ),
        rule(
            "cache.electron-app", priority: 860,
            paths: [
                "~/Library/Application Support/*/Cache", "~/Library/Application Support/*/Code Cache", "~/Library/Application Support/*/GPUCache",
                "~/Library/Application Support/*/CachedData", "~/Library/Application Support/*/Service Worker/CacheStorage",
                "~/Library/Application Support/*/DawnCache", "~/Library/Application Support/*/DawnGraphiteCache", "~/Library/Application Support/*/DawnWebGPUCache",
            ],
            kinds: .containers,
            category: .caches, path: ["Caches", "App Web Cache"], safety: .lowRisk, confidence: 0.85, action: .moveToTrash,
            origin: .componentAfterAnchor(2), scope: .subtree, reproducible: true, safeAfterDays: 30,
            evidence: ["A Chromium-style cache folder inside an app's support folder (common in Electron apps such as Slack or VS Code)."],
            explanation: "Web content cache used by {origin}. It can normally be regenerated; the app may start a little slower once."
        ),
        rule(
            "cache.xcode", priority: 900, paths: ["~/Library/Caches/com.apple.dt.Xcode"],
            category: .caches, path: ["Caches", "Xcode"], safety: .lowRisk, confidence: 0.95, action: .moveToTrash,
            origin: .fixed("Xcode"), scope: .subtree, reproducible: true, safeAfterDays: 14, owners: ["com.apple.dt.Xcode"],
            evidence: [cacheLocationEvidence],
            explanation: "Likely cache generated by Xcode. It can normally be regenerated. Quit Xcode before removing it."
        ),
        rule(
            "cache.package-managers", priority: 900,
            paths: [
                "~/Library/Caches/Homebrew", "~/Library/Caches/pip", "~/Library/Caches/Yarn", "~/Library/Caches/CocoaPods",
                "~/Library/Caches/org.swift.swiftpm", "~/Library/Caches/go-build", "~/Library/Caches/ms-playwright",
                "~/Library/Caches/pnpm", "~/Library/Caches/deno", "~/Library/Caches/node-gyp", "~/Library/Caches/Cypress",
                "~/Library/Caches/typescript", "~/Library/Caches/electron", "~/Library/Caches/pypoetry", "~/Library/Caches/uv",
                "~/.cache/pip", "~/.cache/yarn", "~/.cache/uv", "~/.cache/pre-commit", "~/.cache/huggingface/hub",
            ],
            category: .packageManagerCaches, path: ["Developer Artifacts", "Package Manager Caches"], safety: .lowRisk, confidence: 0.93,
            action: .moveToTrash, origin: .nodeName, scope: .subtree, reproducible: true, packageManaged: true, safeAfterDays: 30,
            evidence: ["Download cache of a package manager or developer tool."],
            explanation: "Download cache of {origin}. Packages are downloaded again the next time they are needed, which uses bandwidth and time but loses no work."
        ),
        rule(
            "cache.jetbrains", priority: 900, paths: ["~/Library/Caches/JetBrains"],
            category: .caches, path: ["Caches", "JetBrains IDEs"], safety: .lowRisk, confidence: 0.93, action: .moveToTrash,
            origin: .fixed("JetBrains IDEs"), scope: .subtree, reproducible: true, safeAfterDays: 30,
            evidence: [cacheLocationEvidence],
            explanation: "Indexes and caches of JetBrains IDEs. They are rebuilt when a project is opened, which can take a while for large projects."
        ),
        rule(
            "cache.user", priority: 500, paths: ["~/Library/Caches/*"],
            category: .caches, path: ["Caches"], safety: .lowRisk, confidence: 0.85, action: .moveToTrash,
            origin: .nodeName, scope: .subtree, reproducible: true, safeAfterDays: 30,
            evidence: [cacheLocationEvidence],
            explanation: "Likely cache generated by {origin}. It can normally be regenerated."
        ),
        rule(
            "cache.sandboxed-app", priority: 820, paths: ["~/Library/Containers/*/Data/Library/Caches"], kinds: .containers,
            category: .caches, path: ["Caches", "Sandboxed App Cache"], safety: .lowRisk, confidence: 0.88, action: .moveToTrash,
            origin: .componentAfterAnchor(2), scope: .subtree, reproducible: true, safeAfterDays: 30,
            evidence: ["The Caches folder inside a sandboxed app's container."],
            explanation: "Likely cache generated by {origin}. It can normally be regenerated."
        ),
        rule(
            "cache.mail-downloads", priority: 900, paths: ["~/Library/Containers/com.apple.mail/Data/Library/Mail Downloads"],
            category: .caches, path: ["Caches", "Mail Attachment Copies"], safety: .lowRisk, confidence: 0.9, action: .moveToTrash,
            origin: .fixed("Mail"), scope: .subtree, reproducible: true, safeAfterDays: 30,
            evidence: ["Mail stores copies of attachments you opened here; the originals stay in your messages."],
            explanation: "Copies of attachments you opened in Mail. The originals remain in your mailbox, so Mail can recreate them."
        ),
        rule(
            "cache.home-dotcache", priority: 500, paths: ["~/.cache/*"],
            category: .caches, path: ["Caches", "Command-Line Tool Cache"], safety: .lowRisk, confidence: 0.8, action: .moveToTrash,
            origin: .nodeName, scope: .subtree, reproducible: true, safeAfterDays: 30,
            evidence: ["Located in ~/.cache, the conventional cache folder for command-line tools."],
            explanation: "Cache kept by the command-line tool {origin}. It can normally be regenerated."
        ),
        rule(
            "cache.cachedir-tag", priority: 450, kinds: .containers, ownMarkers: .cachedirTag,
            category: .caches, path: ["Caches", "Tagged Cache Folder"], safety: .lowRisk, confidence: 0.9, action: .moveToTrash,
            origin: .nodeName, scope: .subtree, reproducible: true, safeAfterDays: 30,
            evidence: ["Contains a CACHEDIR.TAG file, a standard marker tools use to declare a folder as disposable cache."],
            explanation: "The tool that created this folder marked it as a cache (CACHEDIR.TAG). It can normally be regenerated."
        ),
    ]

    // MARK: - Logs and temporary files

    static let logsAndTemporary: [ClassificationRule] = [
        rule(
            "logs.diagnostic-reports", priority: 900, paths: ["~/Library/Logs/DiagnosticReports", "~/Library/Application Support/CrashReporter"],
            category: .crashReports, path: ["Logs", "Crash Reports"], safety: .lowRisk, confidence: 0.95, action: .moveToTrash,
            origin: .fixed("macOS crash reporter"), scope: .subtree, reproducible: false, safeAfterDays: 30, activeWithinDays: 1,
            evidence: ["Location where macOS writes crash and hang reports."],
            explanation: "Crash and hang reports written by macOS. They help diagnose problems but are not needed once you are not troubleshooting."
        ),
        rule(
            "logs.device-logs", priority: 900, paths: ["~/Library/Developer/Xcode/iOS Device Logs"],
            category: .crashReports, path: ["Logs", "Device Logs"], safety: .lowRisk, confidence: 0.9, action: .moveToTrash,
            origin: .fixed("Xcode"), scope: .subtree, safeAfterDays: 30,
            evidence: ["Logs Xcode copied from connected devices."],
            explanation: "Crash logs Xcode copied from connected devices. Xcode copies them again from the device when needed."
        ),
        rule(
            "logs.user", priority: 500, paths: ["~/Library/Logs/*"],
            category: .logs, path: ["Logs"], safety: .lowRisk, confidence: 0.88, action: .moveToTrash,
            origin: .nodeName, scope: .subtree, safeAfterDays: 30, activeWithinDays: 1,
            evidence: ["Located in ~/Library/Logs, where apps record diagnostic information."],
            explanation: "Log files written by {origin}. Logs are only useful for troubleshooting; apps create new ones as needed."
        ),
        rule(
            "logs.sandboxed-app", priority: 820, paths: ["~/Library/Containers/*/Data/Library/Logs"], kinds: .containers,
            category: .logs, path: ["Logs", "Sandboxed App Logs"], safety: .lowRisk, confidence: 0.85, action: .moveToTrash,
            origin: .componentAfterAnchor(2), scope: .subtree, safeAfterDays: 30, activeWithinDays: 1,
            evidence: ["The Logs folder inside a sandboxed app's container."],
            explanation: "Log files written by {origin}. Logs are only useful for troubleshooting."
        ),
        rule(
            "logs.file", priority: 200, kinds: .file, extensions: ["log"], minimumSize: 10 * megabyte,
            category: .logs, path: ["Logs", "Log File"], safety: .reviewRequired, confidence: 0.7, action: .review,
            origin: .parentName, safeAfterDays: nil, activeWithinDays: 1,
            evidence: ["The file has a .log extension."],
            explanation: "A large log file in “{parent}”. Logs are rarely needed later, but check that nothing is still writing to it and that you are not troubleshooting."
        ),
        rule(
            "temp.sandboxed-app", priority: 820, paths: ["~/Library/Containers/*/Data/tmp"], kinds: .containers,
            category: .temporaryFiles, path: ["Temporary Files", "Sandboxed App Temporary Files"], safety: .lowRisk, confidence: 0.85,
            action: .moveToTrash, origin: .componentAfterAnchor(2), scope: .subtree, reproducible: true, safeAfterDays: 7, activeWithinDays: 1,
            evidence: ["The tmp folder inside a sandboxed app's container."],
            explanation: "Temporary files created by {origin}. Apps are expected to recreate temporary files; quit the app before removing them."
        ),
        rule(
            "temp.incomplete-download", priority: 780, paths: ["~/Downloads/**"], kinds: .any,
            extensions: ["crdownload", "download", "part", "partial", "opdownload"],
            category: .temporaryFiles, path: ["Temporary Files", "Incomplete Download"], safety: .reviewRequired, confidence: 0.85,
            action: .review, activeWithinDays: 1,
            evidence: ["The extension is used by browsers for downloads that have not finished."],
            explanation: "An unfinished download. If no download is in progress, it is not usable and can be removed."
        ),
        rule(
            "temp.files", priority: 150, kinds: .file, extensions: ["tmp", "temp"],
            category: .temporaryFiles, path: ["Temporary Files"], safety: .reviewRequired, confidence: 0.6, action: .review,
            activeWithinDays: 1,
            evidence: ["The file has a temporary-file extension."],
            explanation: "A file named like a temporary file. Programs sometimes leave these behind, but some keep data in them while running."
        ),
    ]
}
