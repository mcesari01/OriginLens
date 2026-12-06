import Foundation
import OriginLensCore

extension StandardRules {
    // MARK: - Developer artifacts

    static let developer: [ClassificationRule] = [
        rule(
            "dev.xcode.derived-data", priority: 950, paths: ["~/Library/Developer/Xcode/DerivedData"], kinds: .containers,
            category: .developerArtifacts, path: ["Developer Artifacts", "Xcode", "DerivedData"], safety: .lowRisk, confidence: 0.97,
            action: .moveToTrash, origin: .fixed("Xcode"), scope: .subtree, reproducible: true, safeAfterDays: 14, activeWithinDays: 1,
            owners: ["com.apple.dt.Xcode"], prefersChildren: true,
            evidence: ["Xcode's default location for build products, indexes and intermediate files."],
            explanation: "Xcode DerivedData detected. Removing it should not delete source code, but future builds may take longer."
        ),
        rule(
            "dev.xcode.derived-data.project", priority: 940, paths: ["~/Library/Developer/Xcode/DerivedData/*"], kinds: .containers,
            category: .developerArtifacts, path: ["Developer Artifacts", "Xcode", "DerivedData", "Project Build Data"], safety: .lowRisk,
            confidence: 0.95, action: .moveToTrash, origin: .nodeNameWithoutHashSuffix, scope: .subtree, reproducible: true,
            safeAfterDays: 14, activeWithinDays: 1, owners: ["com.apple.dt.Xcode"], refines: "dev.xcode.derived-data",
            evidence: ["A per-project folder inside Xcode DerivedData."],
            explanation: "Build data Xcode keeps for the project {origin}. Xcode rebuilds it on the next build; source code is stored elsewhere."
        ),
        rule(
            "dev.xcode.derived-data.products", priority: 930, paths: ["~/Library/Developer/Xcode/DerivedData/*/Build/Products"],
            kinds: .containers,
            category: .developerArtifacts, path: ["Developer Artifacts", "Xcode", "DerivedData", "Build Products"], safety: .lowRisk,
            confidence: 0.95, action: .moveToTrash, scope: .subtree, reproducible: true, safeAfterDays: 14, activeWithinDays: 1,
            refines: "dev.xcode.derived-data",
            evidence: ["Compiled apps and frameworks produced by Xcode builds."],
            explanation: "Compiled build products. Xcode produces them again on the next build."
        ),
        rule(
            "dev.xcode.derived-data.intermediates", priority: 945,
            paths: ["~/Library/Developer/Xcode/DerivedData/*/Build/Intermediates.noindex", "~/Library/Developer/Xcode/DerivedData/*/Index.noindex", "~/Library/Developer/Xcode/DerivedData/*/SourcePackages", "~/Library/Developer/Xcode/DerivedData/ModuleCache.noindex"],
            kinds: .containers,
            category: .developerArtifacts, path: ["Developer Artifacts", "Xcode", "DerivedData", "Intermediate Build Data"], safety: .lowRisk,
            confidence: 0.95, action: .moveToTrash, origin: .nodeName, scope: .subtree, reproducible: true, safeAfterDays: 14,
            activeWithinDays: 1, refines: "dev.xcode.derived-data",
            evidence: ["Intermediate files, indexes or package checkouts Xcode recreates automatically."],
            explanation: "Intermediate Xcode data ({origin}). It is recreated automatically; indexing and package resolution run again."
        ),
        rule(
            "dev.xcode.archives", priority: 950, paths: ["~/Library/Developer/Xcode/Archives"], kinds: .containers,
            category: .developerArtifacts, path: ["Developer Artifacts", "Xcode", "Archives"], safety: .reviewRequired, confidence: 0.95,
            action: .review, origin: .fixed("Xcode"), scope: .subtree,
            evidence: ["Location where Xcode stores app archives created with Product › Archive."],
            explanation: "Xcode archives of your apps. They are needed to symbolicate crash reports and to re-distribute a build, so keep archives of released versions."
        ),
        rule(
            "dev.xcode.device-support", priority: 950,
            paths: ["~/Library/Developer/Xcode/iOS DeviceSupport", "~/Library/Developer/Xcode/watchOS DeviceSupport", "~/Library/Developer/Xcode/tvOS DeviceSupport", "~/Library/Developer/Xcode/visionOS DeviceSupport", "~/Library/Developer/Xcode/macOS DeviceSupport"],
            kinds: .containers,
            category: .developerArtifacts, path: ["Developer Artifacts", "Xcode", "Device Support Files"], safety: .lowRisk, confidence: 0.95,
            action: .moveToTrash, origin: .fixed("Xcode"), scope: .subtree, reproducible: true, safeAfterDays: 60,
            owners: ["com.apple.dt.Xcode"],
            evidence: ["Debug symbols Xcode copies from devices you connected."],
            explanation: "Debug symbols copied from devices you connected for debugging. Xcode copies them again the next time that device is connected, which takes a few minutes."
        ),
        rule(
            "dev.xcode.previews", priority: 900, paths: ["~/Library/Developer/Xcode/UserData/Previews"], kinds: .containers,
            category: .developerArtifacts, path: ["Developer Artifacts", "Xcode", "SwiftUI Previews"], safety: .lowRisk, confidence: 0.92,
            action: .moveToTrash, origin: .fixed("Xcode"), scope: .subtree, reproducible: true, safeAfterDays: 14,
            owners: ["com.apple.dt.Xcode"],
            evidence: ["Simulator data Xcode uses to render SwiftUI previews."],
            explanation: "Data Xcode uses to run SwiftUI previews. It is recreated the next time a preview is shown."
        ),
        rule(
            "dev.simulator.devices", priority: 950, paths: ["~/Library/Developer/CoreSimulator/Devices"], kinds: .containers,
            category: .developerArtifacts, path: ["Developer Artifacts", "Xcode", "Simulator Data", "Devices"], safety: .reviewRequired,
            confidence: 0.95, action: .review, origin: .fixed("Simulator"), scope: .subtree,
            evidence: ["Location of simulated iPhone, iPad, Watch and TV devices."],
            explanation: "Simulated devices, including apps and data installed while testing. Prefer deleting unused simulators in Xcode › Devices and Simulators so Xcode stays consistent."
        ),
        rule(
            "dev.simulator.caches", priority: 950, paths: ["~/Library/Developer/CoreSimulator/Caches"], kinds: .containers,
            category: .developerArtifacts, path: ["Developer Artifacts", "Xcode", "Simulator Data", "Caches"], safety: .lowRisk,
            confidence: 0.92, action: .moveToTrash, origin: .fixed("Simulator"), scope: .subtree, reproducible: true, safeAfterDays: 14,
            evidence: ["Caches maintained by the CoreSimulator service."],
            explanation: "Caches of the Simulator service (for example dyld shared caches). They are rebuilt when a simulator boots."
        ),
        rule(
            "dev.library-developer", priority: 400, paths: ["~/Library/Developer/*"], kinds: .containers,
            category: .developerArtifacts, path: ["Developer Artifacts", "Developer Tools Data"], safety: .highRisk, confidence: 0.7,
            action: .keep, origin: .nodeName, scope: .container,
            evidence: ["Located in ~/Library/Developer, used by Xcode and other developer tools."],
            explanation: "Data used by developer tools ({origin}). Some of it (such as toolchains or signing assets) cannot simply be recreated."
        ),
        rule(
            "dev.node-modules.project", priority: 910, paths: ["**/node_modules"], kinds: .containers, parentMarkers: .packageJSON,
            category: .developerArtifacts, path: ["Developer Artifacts", "JavaScript", "node_modules"], safety: .lowRisk,
            confidence: 0.95, action: .moveToTrash, origin: .parentName, scope: .subtree, reproducible: true, packageManaged: true,
            safeAfterDays: 60, activeWithinDays: 7,
            evidence: ["A node_modules folder next to a package.json file."],
            explanation: "Dependencies installed by npm, Yarn or pnpm for the project “{parent}”. Running the package manager's install command recreates this folder."
        ),
        rule(
            "dev.node-modules", priority: 900, paths: ["**/node_modules"], kinds: .containers,
            category: .developerArtifacts, path: ["Developer Artifacts", "JavaScript", "node_modules"], safety: .lowRisk,
            confidence: 0.8, action: .moveToTrash, origin: .parentName, scope: .subtree, reproducible: true, packageManaged: true,
            activeWithinDays: 7,
            evidence: ["A folder named node_modules, the conventional location of JavaScript dependencies."],
            explanation: "JavaScript dependencies in “{parent}”. No package.json was found next to it, so check the project before removing it; dependencies can normally be reinstalled."
        ),
        rule(
            "dev.cocoapods.pods", priority: 900, paths: ["**/Pods"], kinds: .containers, parentMarkers: .podfile,
            category: .developerArtifacts, path: ["Developer Artifacts", "Dependencies", "CocoaPods"], safety: .lowRisk, confidence: 0.92,
            action: .moveToTrash, origin: .parentName, scope: .subtree, reproducible: true, packageManaged: true, safeAfterDays: 60,
            activeWithinDays: 7,
            evidence: ["A Pods folder next to a Podfile."],
            explanation: "CocoaPods dependencies for “{parent}”. Running pod install recreates them."
        ),
        rule(
            "dev.build.gradle", priority: 880, paths: ["**/build", "**/.gradle"], kinds: .containers, parentMarkers: .gradle,
            category: .buildOutputs, path: ["Developer Artifacts", "Build Outputs", "Gradle"], safety: .lowRisk, confidence: 0.88,
            action: .moveToTrash, origin: .parentName, scope: .subtree, reproducible: true, safeAfterDays: 30, activeWithinDays: 3,
            evidence: ["A build folder next to a Gradle build file."],
            explanation: "Gradle build output for “{parent}”. The next build recreates it."
        ),
        rule(
            "dev.build.cmake", priority: 880, paths: ["**/build", "**/cmake-build-*"], kinds: .containers, parentMarkers: .cmake,
            category: .buildOutputs, path: ["Developer Artifacts", "Build Outputs", "CMake"], safety: .lowRisk, confidence: 0.85,
            action: .moveToTrash, origin: .parentName, scope: .subtree, reproducible: true, safeAfterDays: 30, activeWithinDays: 3,
            evidence: ["A build folder next to CMakeLists.txt."],
            explanation: "CMake build output for “{parent}”. Re-running the build recreates it."
        ),
        rule(
            "dev.build.rust-maven", priority: 880, paths: ["**/target"], kinds: .containers, parentMarkers: [.cargo, .maven],
            category: .buildOutputs, path: ["Developer Artifacts", "Build Outputs", "Cargo / Maven"], safety: .lowRisk, confidence: 0.9,
            action: .moveToTrash, origin: .parentName, scope: .subtree, reproducible: true, safeAfterDays: 30, activeWithinDays: 3,
            evidence: ["A target folder next to Cargo.toml or pom.xml."],
            explanation: "Compiler output for “{parent}”. The next cargo or Maven build recreates it (a full rebuild can take a while)."
        ),
        rule(
            "dev.build.swiftpm", priority: 880, paths: ["**/.build"], kinds: .containers, parentMarkers: .swiftPackage,
            category: .buildOutputs, path: ["Developer Artifacts", "Build Outputs", "Swift Package Manager"], safety: .lowRisk,
            confidence: 0.92, action: .moveToTrash, origin: .parentName, scope: .subtree, reproducible: true, safeAfterDays: 30,
            activeWithinDays: 3,
            evidence: ["A .build folder next to Package.swift."],
            explanation: "Swift Package Manager build folder for “{parent}”. swift build recreates it."
        ),
        rule(
            "dev.build.javascript", priority: 870,
            paths: ["**/.next", "**/.nuxt", "**/.parcel-cache", "**/.turbo", "**/.svelte-kit", "**/.angular", "**/.expo", "**/.vite"],
            kinds: .containers, parentMarkers: .packageJSON,
            category: .buildOutputs, path: ["Developer Artifacts", "JavaScript", "Framework Build Cache"], safety: .lowRisk,
            confidence: 0.9, action: .moveToTrash, origin: .parentName, scope: .subtree, reproducible: true, safeAfterDays: 30,
            activeWithinDays: 3,
            evidence: ["A framework build/cache folder next to package.json."],
            explanation: "Build cache of a JavaScript framework for “{parent}”. The dev server or build recreates it."
        ),
        rule(
            "dev.build.javascript-dist", priority: 860, paths: ["**/dist", "**/build", "**/out"], kinds: .containers,
            parentMarkers: .packageJSON,
            category: .buildOutputs, path: ["Developer Artifacts", "JavaScript", "Build Output"], safety: .reviewRequired,
            confidence: 0.7, action: .review, origin: .parentName, scope: .subtree, reproducible: true, activeWithinDays: 3,
            evidence: ["A dist/build/out folder next to package.json."],
            explanation: "Probably build output for “{parent}”. Some projects keep hand-written or published files here, so check before removing."
        ),
        rule(
            "dev.build.xcode-local", priority: 870, paths: ["**/DerivedData", "**/build"], kinds: .containers, parentMarkers: .xcodeProject,
            category: .buildOutputs, path: ["Developer Artifacts", "Build Outputs", "Xcode Project Build"], safety: .lowRisk,
            confidence: 0.85, action: .moveToTrash, origin: .parentName, scope: .subtree, reproducible: true, safeAfterDays: 30,
            activeWithinDays: 3,
            evidence: ["A build folder next to an Xcode project."],
            explanation: "Xcode build output stored inside the project “{parent}”. The next build recreates it."
        ),
        rule(
            "dev.python.caches", priority: 860, paths: ["**/__pycache__", "**/.pytest_cache", "**/.mypy_cache", "**/.ruff_cache", "**/.tox"],
            kinds: .containers,
            category: .buildOutputs, path: ["Developer Artifacts", "Build Outputs", "Python Caches"], safety: .lowRisk, confidence: 0.9,
            action: .moveToTrash, origin: .parentName, scope: .subtree, reproducible: true, safeAfterDays: 30, activeWithinDays: 3,
            evidence: ["A folder name Python tools use for bytecode and test caches."],
            explanation: "Python bytecode or tool cache in “{parent}”. Python recreates it automatically."
        ),
        rule(
            "dev.python.virtualenv", priority: 860, paths: ["**/.venv", "**/venv", "**/env", "**/.virtualenv"], kinds: .containers,
            ownMarkers: .pythonVirtualEnvironment,
            category: .developerArtifacts, path: ["Developer Artifacts", "Dependencies", "Python Virtual Environment"],
            safety: .reviewRequired, confidence: 0.9, action: .review, origin: .parentName, scope: .subtree, reproducible: true,
            packageManaged: true, activeWithinDays: 7,
            evidence: ["Contains pyvenv.cfg, the marker of a Python virtual environment."],
            explanation: "Python virtual environment for “{parent}”. It can be recreated from the project's requirements, but packages installed by hand would need reinstalling."
        ),
        rule(
            "dev.dart-tool", priority: 860, paths: ["**/.dart_tool"], kinds: .containers, parentMarkers: .dartPubspec,
            category: .buildOutputs, path: ["Developer Artifacts", "Build Outputs", "Dart & Flutter"], safety: .lowRisk, confidence: 0.9,
            action: .moveToTrash, origin: .parentName, scope: .subtree, reproducible: true, safeAfterDays: 30, activeWithinDays: 3,
            evidence: ["A .dart_tool folder next to pubspec.yaml."],
            explanation: "Dart/Flutter tool data for “{parent}”. flutter pub get and the next build recreate it."
        ),
        rule(
            "dev.unity-library", priority: 860, paths: ["**/Library"], kinds: .containers, parentMarkers: .unityProject,
            category: .buildOutputs, path: ["Developer Artifacts", "Build Outputs", "Unity Library"], safety: .lowRisk, confidence: 0.85,
            action: .moveToTrash, origin: .parentName, scope: .subtree, reproducible: true, safeAfterDays: 30, activeWithinDays: 3,
            evidence: ["A Library folder in a folder that contains Assets and ProjectSettings (a Unity project)."],
            explanation: "Unity's imported-asset cache for “{parent}”. Unity rebuilds it when the project is opened, which can take a long time."
        ),
        rule(
            "dev.terraform", priority: 860, paths: ["**/.terraform"], kinds: .containers,
            category: .packageManagerCaches, path: ["Developer Artifacts", "Package Manager Caches", "Terraform Providers"],
            safety: .lowRisk, confidence: 0.85, action: .moveToTrash, origin: .parentName, scope: .subtree, reproducible: true,
            packageManaged: true, safeAfterDays: 30, activeWithinDays: 3,
            evidence: ["A .terraform folder holding downloaded providers and modules."],
            explanation: "Terraform providers and modules downloaded for “{parent}”. terraform init downloads them again. State files are stored elsewhere."
        ),
        rule(
            "dev.home-package-caches", priority: 920,
            paths: [
                "~/.npm/_cacache", "~/.npm/_npx", "~/.pnpm-store", "~/Library/pnpm/store", "~/.cargo/registry", "~/.cargo/git",
                "~/go/pkg/mod", "~/.m2/repository", "~/.cocoapods/repos", "~/.pub-cache", "~/.nuget/packages", "~/.bun/install/cache",
                "~/.gradle/caches", "~/.gradle/wrapper/dists", "~/.gradle/daemon", "~/.conda/pkgs", "~/.android/cache", "~/.yarn/berry/cache",
                "~/.sbt/boot", "~/.ivy2/cache", "~/.composer/cache", "~/.gem/cache",
            ],
            kinds: .containers,
            category: .packageManagerCaches, path: ["Developer Artifacts", "Package Manager Caches"], safety: .lowRisk, confidence: 0.92,
            action: .moveToTrash, origin: .nodeName, scope: .subtree, reproducible: true, packageManaged: true, safeAfterDays: 30,
            activeWithinDays: 3,
            evidence: ["A package manager's shared download cache in your home folder."],
            explanation: "Shared download cache of a package manager ({origin}). Packages are downloaded again when a project needs them."
        ),
        rule(
            "dev.toolchains", priority: 900,
            paths: ["~/.rustup/toolchains", "~/.nvm/versions", "~/.pyenv/versions", "~/.rbenv/versions", "~/.sdkman/candidates", "~/Library/Android/sdk", "~/.swiftly/toolchains", "~/Library/Developer/Toolchains"],
            kinds: .containers,
            category: .developerArtifacts, path: ["Developer Artifacts", "Installed Toolchains"], safety: .highRisk, confidence: 0.9,
            action: .keep, origin: .nodeName, scope: .container,
            evidence: ["A folder where a version manager installs language runtimes or SDKs."],
            explanation: "Installed language runtimes or SDKs ({origin}). Projects stop building if a version they need is removed; use the version manager to uninstall versions."
        ),
        rule(
            "dev.android.system-images", priority: 910, paths: ["~/Library/Android/sdk/system-images"], kinds: .containers,
            category: .virtualMachines, path: ["Virtual Machines & Containers", "Android System Images"], safety: .reviewRequired,
            confidence: 0.9, action: .review, origin: .fixed("Android SDK"), scope: .subtree, reproducible: true,
            evidence: ["Emulator system images downloaded by the Android SDK Manager."],
            explanation: "Android emulator system images. They can be downloaded again with the SDK Manager, but emulators using them will not start until then."
        ),
        rule(
            "dev.vscode-extensions", priority: 880, paths: ["~/.vscode/extensions", "~/.cursor/extensions", "~/.vscode-insiders/extensions"],
            kinds: .containers,
            category: .developerArtifacts, path: ["Developer Artifacts", "Editor Extensions"], safety: .reviewRequired, confidence: 0.9,
            action: .review, origin: .fixed("Visual Studio Code"), scope: .subtree, reproducible: true,
            evidence: ["The folder where the editor installs extensions."],
            explanation: "Installed editor extensions. They can be reinstalled from the marketplace, but you would need to set them up again."
        ),
    ]

    // MARK: - Virtual machines and containers

    static let virtualMachines: [ClassificationRule] = [
        rule(
            "vm.docker-desktop", priority: 950, paths: ["~/Library/Containers/com.docker.docker/Data/vms"], kinds: .containers,
            category: .virtualMachines, path: ["Virtual Machines & Containers", "Containers", "Docker Data"], safety: .highRisk,
            confidence: 0.95, action: .keep, origin: .fixed("Docker Desktop"), scope: .subtree, owners: ["com.docker.docker"],
            evidence: ["Docker Desktop stores its Linux virtual machine disk here."],
            explanation: "Docker Desktop's virtual disk. It holds your images, containers and volumes; use docker system prune or Docker Desktop's Troubleshoot menu instead of removing it."
        ),
        rule(
            "vm.linux-runtimes", priority: 900, paths: ["~/.orbstack", "~/.colima", "~/.lima", "~/.docker/machine", "~/.minikube"],
            kinds: .containers,
            category: .virtualMachines, path: ["Virtual Machines & Containers", "Containers", "Container Runtime Data"], safety: .highRisk,
            confidence: 0.9, action: .keep, origin: .nodeName, scope: .subtree,
            evidence: ["A container runtime's virtual machine data."],
            explanation: "Virtual machine data of a container runtime ({origin}). Removing it deletes containers, images and volumes; use the tool's own cleanup commands."
        ),
        rule(
            "vm.bundles", priority: 900, paths: ["**/*.pvm", "**/*.vmwarevm", "**/*.utm", "**/*.vbox"], kinds: [.package, .directory, .file],
            category: .virtualMachines, path: ["Virtual Machines & Containers", "Virtual Machine"], safety: .highRisk, confidence: 0.9,
            action: .archive, origin: .nodeName, scope: .subtree,
            evidence: ["A virtual machine bundle (Parallels, VMware, UTM or VirtualBox)."],
            explanation: "A complete virtual machine ({name}), including its operating system and files. Archive it to external storage if you no longer use it."
        ),
        rule(
            "vm.disk-images", priority: 800, kinds: .file, extensions: ["vmdk", "qcow2", "vdi", "vhd", "vhdx", "raw"], minimumSize: 256 * megabyte,
            category: .virtualMachines, path: ["Virtual Machines & Containers", "Virtual Disk"], safety: .highRisk, confidence: 0.8,
            action: .archive, origin: .parentName,
            evidence: ["A large file with a virtual disk extension."],
            explanation: "A virtual machine disk. It may contain an entire system and its files; archive it rather than removing it."
        ),
        rule(
            "vm.android-avd", priority: 900, paths: ["~/.android/avd"], kinds: .containers,
            category: .virtualMachines, path: ["Virtual Machines & Containers", "Android Emulators"], safety: .reviewRequired,
            confidence: 0.9, action: .review, origin: .fixed("Android Emulator"), scope: .subtree,
            evidence: ["Location of Android Virtual Devices."],
            explanation: "Android emulator devices, including apps and data installed while testing. Delete unused devices from Android Studio's Device Manager."
        ),
    ]

    // MARK: - Downloads, installers, archives and media

    static let downloadsAndMedia: [ClassificationRule] = [
        rule(
            "installer.downloads", priority: 770, paths: ["~/Downloads/**"], kinds: [.file, .package],
            extensions: ["dmg", "pkg", "mpkg", "xip"],
            category: .oldInstallers, path: ["Downloads", "Old Installers"], safety: .reviewRequired, confidence: 0.9, action: .review,
            origin: .none,
            evidence: ["A disk image or installer package in your Downloads folder."],
            explanation: "A disk image or installer package. These are usually not needed once the app is installed."
        ),
        rule(
            "installer.firmware", priority: 760, kinds: .file, extensions: ["ipsw"],
            category: .oldInstallers, path: ["Downloads", "Device Firmware"], safety: .lowRisk, confidence: 0.9, action: .moveToTrash,
            origin: .fixed("Finder / Apple Configurator"), reproducible: true, safeAfterDays: 30,
            evidence: ["An .ipsw firmware file for an Apple device."],
            explanation: "A firmware file for an iPhone, iPad or other Apple device. It is downloaded again when needed for a restore or update."
        ),
        rule(
            "installer.other", priority: 300, kinds: [.file, .package], extensions: ["dmg", "pkg", "mpkg", "xip", "iso"],
            category: .oldInstallers, path: ["Old Installers", "Disk Image or Installer"], safety: .reviewRequired, confidence: 0.7,
            action: .review,
            evidence: ["The file has a disk image or installer extension."],
            explanation: "A disk image or installer. It may be an installer you no longer need, or an image containing unique files."
        ),
        rule(
            "archive.downloads", priority: 750, paths: ["~/Downloads/**"], kinds: .file,
            extensions: ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "zst", "lz", "lzma"],
            category: .archives, path: ["Downloads", "Archives"], safety: .reviewRequired, confidence: 0.85, action: .review,
            evidence: ["A compressed archive in your Downloads folder."],
            explanation: "A downloaded archive. If you already extracted what you need, it may be removable, but its contents could be the only copy."
        ),
        rule(
            "archive.other", priority: 250, kinds: .file,
            extensions: ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "zst", "lz", "lzma"], minimumSize: 50 * megabyte,
            category: .archives, path: ["Archives"], safety: .reviewRequired, confidence: 0.7, action: .review,
            evidence: ["The file has a compressed archive extension."],
            explanation: "A large compressed archive. It may be a backup or the only copy of its contents, so review it before removing."
        ),
        rule(
            "downloads.document", priority: 360, paths: ["~/Downloads/**"], kinds: [.file, .package],
            extensions: ["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "txt", "rtf", "odt", "ods", "odp", "csv", "epub"],
            category: .documents, path: ["Downloads", "Downloaded Documents"], safety: .reviewRequired, confidence: 0.8, action: .review,
            evidence: ["A document stored in your Downloads folder."],
            explanation: "A document you downloaded. It may be the only copy you have, so OriginLens only suggests reviewing it."
        ),
        rule(
            "downloads.item", priority: 350, paths: ["~/Downloads/*"],
            category: .downloads, path: ["Downloads"], safety: .reviewRequired, confidence: 0.75, action: .review, scope: .container,
            evidence: ["Located in your Downloads folder."],
            explanation: "Something you downloaded. OriginLens cannot tell whether you still need it."
        ),
        rule(
            "media.large", priority: 180, kinds: .file,
            extensions: [
                "mov", "mp4", "m4v", "mkv", "avi", "wmv", "flv", "webm", "mts", "m2ts", "braw", "r3d", "mxf",
                "wav", "aif", "aiff", "flac", "caf", "cr2", "cr3", "nef", "arw", "dng", "raf", "orf", "rw2", "psd", "psb",
            ],
            minimumSize: 50 * megabyte,
            category: .largeMedia, path: ["Large Media"], safety: .highRisk, confidence: 0.85, action: .archive, origin: .parentName,
            evidence: ["A large file with a video, audio or camera RAW extension."],
            explanation: "A large media file. It is probably something you recorded, created or collected; consider archiving it to external storage instead of removing it."
        ),
    ]

    // MARK: - Fallbacks (lowest priority)

    static let fallbacks: [ClassificationRule] = [
        rule(
            "documents.file", priority: 120, kinds: [.file, .package],
            extensions: ["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "txt", "rtf", "rtfd", "md", "odt", "ods", "odp", "csv", "epub"],
            category: .documents, path: ["Documents"], safety: .highRisk, confidence: 0.75, action: .keep, fallback: true,
            evidence: ["The file has a document extension."],
            explanation: "A document. OriginLens never suggests removing documents."
        ),
        rule(
            "userdata.databases", priority: 115, kinds: .file, extensions: ["sqlite", "sqlite3", "db", "realm", "sqlitedb"],
            category: .userData, path: ["User Data", "Database"], safety: .highRisk, confidence: 0.7, action: .keep, fallback: true,
            evidence: ["The file has a database extension."],
            explanation: "A database file. Apps and projects often keep irreplaceable data in databases."
        ),
        rule(
            "userdata.source-code", priority: 110, kinds: .file,
            extensions: ["swift", "m", "mm", "h", "c", "cc", "cpp", "hpp", "js", "jsx", "ts", "tsx", "py", "rb", "go", "rs", "java", "kt", "kts", "cs", "php", "scala", "dart", "lua", "sh", "zsh", "sql"],
            category: .userData, path: ["User Data", "Source Code"], safety: .highRisk, confidence: 0.65, action: .keep, fallback: true,
            evidence: ["The file has a source-code extension."],
            explanation: "Source code. OriginLens never suggests removing source code."
        ),
        rule(
            "location.documents", priority: 60, paths: ["~/Documents/**"],
            category: .documents, path: ["Documents"], safety: .highRisk, confidence: 0.6, action: .keep, fallback: true,
            evidence: ["Located in your Documents folder."],
            explanation: "Stored in your Documents folder, so OriginLens treats it as your data."
        ),
        rule(
            "location.desktop", priority: 60, paths: ["~/Desktop/**"],
            category: .userData, path: ["User Data", "Desktop"], safety: .highRisk, confidence: 0.6, action: .keep, fallback: true,
            evidence: ["Located on your Desktop."],
            explanation: "Stored on your Desktop, so OriginLens treats it as your data."
        ),
        rule(
            "location.media-folders", priority: 60, paths: ["~/Pictures/**", "~/Movies/**", "~/Music/**"],
            category: .userData, path: ["User Data", "Media Folders"], safety: .highRisk, confidence: 0.6, action: .keep, fallback: true,
            evidence: ["Located in your Pictures, Movies or Music folder."],
            explanation: "Stored in one of your media folders, so OriginLens treats it as your data."
        ),
        rule(
            "location.cloud-storage", priority: 60, paths: ["~/Library/Mobile Documents/**", "~/Library/CloudStorage/**"],
            category: .userData, path: ["User Data", "Cloud-Synced Files"], safety: .highRisk, confidence: 0.8, action: .keep,
            fallback: true,
            evidence: ["Located in a folder synced with iCloud Drive or another cloud provider."],
            explanation: "Synced with a cloud service. Removing it here can remove it from all of your devices."
        ),
    ]
}
