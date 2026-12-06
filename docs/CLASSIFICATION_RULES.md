# Classification Rule Reference

Generated from `RuleCatalog.standard` (catalog version 1, 84 rules).
Regenerate with `swift run --package-path OriginLensKit originlens-rules > docs/CLASSIFICATION_RULES.md`.

## How rules are evaluated

1. **Hard protections first.** `ProtectedPathPolicy` protects system locations (`/System`, `/private`, `/usr`, `/bin`,
   `/sbin`, `/var`, `/Library`, …), the home folder itself, structural folders (`~/Library`, `~/Downloads`, …),
   keychains, credential folders and credential-like files anywhere, other users' folders and volume roots. It also sets
   a *high-risk floor* for preferences, personal app data (Mail, Messages, Photos, Safari…) and cloud-synced folders.
   Rules can never make an item more permissive than this policy.
2. **Highest priority wins.** Rules are evaluated in descending priority; the first matching rule classifies the item.
3. **Scope.** `subtree` rules claim everything below the match (only their `inside` refinements are evaluated there);
   `container` rules are inherited by descendants unless a more specific rule matches, and lower-priority matches inside
   a container can never be more permissive than the container; `item` rules apply to the matched item only.
4. **Stage 2 evidence.** When an item is explained, OriginLens adds age, activity, subtree contents (credentials,
   repositories, databases), installed/running owner apps and download metadata. Stage 2 can make an item stricter; it
   relaxes safety only for stale regenerable data with no signs of use (`Low risk` → `Safe`), installers of apps that are
   already installed, and sandbox containers whose app is no longer installed (`High risk` → `Review required`).
5. **Unknown means review.** Items no rule recognizes get the `Unknown` safety level and the `review` action.

## Rules

| Identifier | Priority | Matches | Category | Safety | Confidence | Action | Scope |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `trash.contents` | 990 | `~/.Trash/*` | Trash | Review required | 99% | No action needed | subtree |
| `userdata.git-repository` | 960 | `**/.git` | User Data › Source Control › Git Repository Data | High risk | 95% | Keep | subtree |
| `dev.simulator.caches` | 950 | `~/Library/Developer/CoreSimulator/Caches` | Developer Artifacts › Xcode › Simulator Data › Caches | Low risk | 92% | Move to Trash | subtree |
| `dev.simulator.devices` | 950 | `~/Library/Developer/CoreSimulator/Devices` | Developer Artifacts › Xcode › Simulator Data › Devices | Review required | 95% | Review before removing | subtree |
| `dev.xcode.archives` | 950 | `~/Library/Developer/Xcode/Archives` | Developer Artifacts › Xcode › Archives | Review required | 95% | Review before removing | subtree |
| `dev.xcode.derived-data` | 950 | `~/Library/Developer/Xcode/DerivedData` | Developer Artifacts › Xcode › DerivedData | Low risk | 97% | Move to Trash | subtree |
| `dev.xcode.device-support` | 950 | `~/Library/Developer/Xcode/iOS DeviceSupport`<br>`~/Library/Developer/Xcode/watchOS DeviceSupport`<br>`~/Library/Developer/Xcode/tvOS DeviceSupport`<br>`~/Library/Developer/Xcode/visionOS DeviceSupport`<br>`~/Library/Developer/Xcode/macOS DeviceSupport` | Developer Artifacts › Xcode › Device Support Files | Low risk | 95% | Move to Trash | subtree |
| `userdata.ios-backups` | 950 | `~/Library/Application Support/MobileSync/Backup` | User Data › iPhone & iPad Backups | High risk | 97% | Consider archiving | subtree |
| `userdata.photos-library` | 950 | `**/*.photoslibrary` | User Data › Photos Library | High risk | 97% | Consider archiving | subtree |
| `vm.docker-desktop` | 950 | `~/Library/Containers/com.docker.docker/Data/vms` | Virtual Machines & Containers › Containers › Docker Data | High risk | 95% | Keep | subtree |
| `dev.xcode.derived-data.intermediates` | 945 | `~/Library/Developer/Xcode/DerivedData/*/Build/Intermediates.noindex`<br>`~/Library/Developer/Xcode/DerivedData/*/Index.noindex`<br>`~/Library/Developer/Xcode/DerivedData/*/SourcePackages`<br>`~/Library/Developer/Xcode/DerivedData/ModuleCache.noindex`<br>inside `dev.xcode.derived-data` | Developer Artifacts › Xcode › DerivedData › Intermediate Build Data | Low risk | 95% | Move to Trash | subtree |
| `dev.xcode.derived-data.project` | 940 | `~/Library/Developer/Xcode/DerivedData/*`<br>inside `dev.xcode.derived-data` | Developer Artifacts › Xcode › DerivedData › Project Build Data | Low risk | 95% | Move to Trash | subtree |
| `dev.xcode.derived-data.products` | 930 | `~/Library/Developer/Xcode/DerivedData/*/Build/Products`<br>inside `dev.xcode.derived-data` | Developer Artifacts › Xcode › DerivedData › Build Products | Low risk | 95% | Move to Trash | subtree |
| `dev.home-package-caches` | 920 | `~/.npm/_cacache`<br>`~/.npm/_npx`<br>`~/.pnpm-store`<br>`~/Library/pnpm/store`<br>`~/.cargo/registry`<br>`~/.cargo/git`<br>`~/go/pkg/mod`<br>`~/.m2/repository`<br>`~/.cocoapods/repos`<br>`~/.pub-cache`<br>`~/.nuget/packages`<br>`~/.bun/install/cache`<br>`~/.gradle/caches`<br>`~/.gradle/wrapper/dists`<br>`~/.gradle/daemon`<br>`~/.conda/pkgs`<br>`~/.android/cache`<br>`~/.yarn/berry/cache`<br>`~/.sbt/boot`<br>`~/.ivy2/cache`<br>`~/.composer/cache`<br>`~/.gem/cache` | Developer Artifacts › Package Manager Caches | Low risk | 92% | Move to Trash | subtree |
| `dev.android.system-images` | 910 | `~/Library/Android/sdk/system-images` | Virtual Machines & Containers › Android System Images | Review required | 90% | Review before removing | subtree |
| `dev.node-modules.project` | 910 | `**/node_modules`<br>parent has package.json | Developer Artifacts › JavaScript › node_modules | Low risk | 95% | Move to Trash | subtree |
| `cache.browser-nested` | 900 | `~/Library/Caches/Google/Chrome`<br>`~/Library/Caches/BraveSoftware/*`<br>`~/Library/Caches/Firefox/Profiles`<br>`~/Library/Caches/Mozilla/*`<br>`~/Library/Caches/Microsoft Edge/*`<br>inside `cache.user` | Browser Data › Browser Cache | Low risk | 92% | Move to Trash | subtree |
| `cache.chromium-browsers` | 900 | `~/Library/Caches/com.google.Chrome`<br>`~/Library/Caches/com.microsoft.edgemac`<br>`~/Library/Caches/com.brave.Browser`<br>`~/Library/Caches/com.operasoftware.Opera` | Browser Data › Browser Cache | Low risk | 93% | Move to Trash | subtree |
| `cache.jetbrains` | 900 | `~/Library/Caches/JetBrains` | Caches › JetBrains IDEs | Low risk | 93% | Move to Trash | subtree |
| `cache.mail-downloads` | 900 | `~/Library/Containers/com.apple.mail/Data/Library/Mail Downloads` | Caches › Mail Attachment Copies | Low risk | 90% | Move to Trash | subtree |
| `cache.package-managers` | 900 | `~/Library/Caches/Homebrew`<br>`~/Library/Caches/pip`<br>`~/Library/Caches/Yarn`<br>`~/Library/Caches/CocoaPods`<br>`~/Library/Caches/org.swift.swiftpm`<br>`~/Library/Caches/go-build`<br>`~/Library/Caches/ms-playwright`<br>`~/Library/Caches/pnpm`<br>`~/Library/Caches/deno`<br>`~/Library/Caches/node-gyp`<br>`~/Library/Caches/Cypress`<br>`~/Library/Caches/typescript`<br>`~/Library/Caches/electron`<br>`~/Library/Caches/pypoetry`<br>`~/Library/Caches/uv`<br>`~/.cache/pip`<br>`~/.cache/yarn`<br>`~/.cache/uv`<br>`~/.cache/pre-commit`<br>`~/.cache/huggingface/hub` | Developer Artifacts › Package Manager Caches | Low risk | 93% | Move to Trash | subtree |
| `cache.safari` | 900 | `~/Library/Caches/com.apple.Safari`<br>`~/Library/Containers/com.apple.Safari/Data/Library/Caches` | Browser Data › Safari › Cache | Low risk | 95% | Move to Trash | subtree |
| `cache.xcode` | 900 | `~/Library/Caches/com.apple.dt.Xcode` | Caches › Xcode | Low risk | 95% | Move to Trash | subtree |
| `dev.cocoapods.pods` | 900 | `**/Pods`<br>parent has Podfile | Developer Artifacts › Dependencies › CocoaPods | Low risk | 92% | Move to Trash | subtree |
| `dev.node-modules` | 900 | `**/node_modules` | Developer Artifacts › JavaScript › node_modules | Low risk | 80% | Move to Trash | subtree |
| `dev.toolchains` | 900 | `~/.rustup/toolchains`<br>`~/.nvm/versions`<br>`~/.pyenv/versions`<br>`~/.rbenv/versions`<br>`~/.sdkman/candidates`<br>`~/Library/Android/sdk`<br>`~/.swiftly/toolchains`<br>`~/Library/Developer/Toolchains` | Developer Artifacts › Installed Toolchains | High risk | 90% | Keep | container |
| `dev.xcode.previews` | 900 | `~/Library/Developer/Xcode/UserData/Previews` | Developer Artifacts › Xcode › SwiftUI Previews | Low risk | 92% | Move to Trash | subtree |
| `logs.device-logs` | 900 | `~/Library/Developer/Xcode/iOS Device Logs` | Logs › Device Logs | Low risk | 90% | Move to Trash | subtree |
| `logs.diagnostic-reports` | 900 | `~/Library/Logs/DiagnosticReports`<br>`~/Library/Application Support/CrashReporter` | Logs › Crash Reports | Low risk | 95% | Move to Trash | subtree |
| `vm.android-avd` | 900 | `~/.android/avd` | Virtual Machines & Containers › Android Emulators | Review required | 90% | Review before removing | subtree |
| `vm.bundles` | 900 | `**/*.pvm`<br>`**/*.vmwarevm`<br>`**/*.utm`<br>`**/*.vbox` | Virtual Machines & Containers › Virtual Machine | High risk | 90% | Consider archiving | subtree |
| `vm.linux-runtimes` | 900 | `~/.orbstack`<br>`~/.colima`<br>`~/.lima`<br>`~/.docker/machine`<br>`~/.minikube` | Virtual Machines & Containers › Containers › Container Runtime Data | High risk | 90% | Keep | subtree |
| `cache.browser-profile` | 880 | `~/Library/Application Support/Google/Chrome/*/Cache`<br>`~/Library/Application Support/Google/Chrome/*/Code Cache`<br>`~/Library/Application Support/Google/Chrome/*/GPUCache`<br>`~/Library/Application Support/Google/Chrome/*/Service Worker/CacheStorage`<br>`~/Library/Application Support/BraveSoftware/Brave-Browser/*/Cache`<br>`~/Library/Application Support/BraveSoftware/Brave-Browser/*/Code Cache`<br>`~/Library/Application Support/Microsoft Edge/*/Cache`<br>`~/Library/Application Support/Microsoft Edge/*/Code Cache`<br>`~/Library/Application Support/Arc/User Data/*/Cache`<br>`~/Library/Application Support/Arc/User Data/*/Code Cache` | Browser Data › Profile Cache | Low risk | 90% | Move to Trash | subtree |
| `dev.build.cmake` | 880 | `**/build`<br>`**/cmake-build-*`<br>parent has CMakeLists.txt | Developer Artifacts › Build Outputs › CMake | Low risk | 85% | Move to Trash | subtree |
| `dev.build.gradle` | 880 | `**/build`<br>`**/.gradle`<br>parent has Gradle build file | Developer Artifacts › Build Outputs › Gradle | Low risk | 88% | Move to Trash | subtree |
| `dev.build.rust-maven` | 880 | `**/target`<br>parent has Cargo.toml / pom.xml | Developer Artifacts › Build Outputs › Cargo / Maven | Low risk | 90% | Move to Trash | subtree |
| `dev.build.swiftpm` | 880 | `**/.build`<br>parent has Package.swift | Developer Artifacts › Build Outputs › Swift Package Manager | Low risk | 92% | Move to Trash | subtree |
| `dev.vscode-extensions` | 880 | `~/.vscode/extensions`<br>`~/.cursor/extensions`<br>`~/.vscode-insiders/extensions` | Developer Artifacts › Editor Extensions | Review required | 90% | Review before removing | subtree |
| `dev.build.javascript` | 870 | `**/.next`<br>`**/.nuxt`<br>`**/.parcel-cache`<br>`**/.turbo`<br>`**/.svelte-kit`<br>`**/.angular`<br>`**/.expo`<br>`**/.vite`<br>parent has package.json | Developer Artifacts › JavaScript › Framework Build Cache | Low risk | 90% | Move to Trash | subtree |
| `dev.build.xcode-local` | 870 | `**/DerivedData`<br>`**/build`<br>parent has Xcode project | Developer Artifacts › Build Outputs › Xcode Project Build | Low risk | 85% | Move to Trash | subtree |
| `cache.electron-app` | 860 | `~/Library/Application Support/*/Cache`<br>`~/Library/Application Support/*/Code Cache`<br>`~/Library/Application Support/*/GPUCache`<br>`~/Library/Application Support/*/CachedData`<br>`~/Library/Application Support/*/Service Worker/CacheStorage`<br>`~/Library/Application Support/*/DawnCache`<br>`~/Library/Application Support/*/DawnGraphiteCache`<br>`~/Library/Application Support/*/DawnWebGPUCache` | Caches › App Web Cache | Low risk | 85% | Move to Trash | subtree |
| `dev.build.javascript-dist` | 860 | `**/dist`<br>`**/build`<br>`**/out`<br>parent has package.json | Developer Artifacts › JavaScript › Build Output | Review required | 70% | Review before removing | subtree |
| `dev.dart-tool` | 860 | `**/.dart_tool`<br>parent has pubspec.yaml | Developer Artifacts › Build Outputs › Dart & Flutter | Low risk | 90% | Move to Trash | subtree |
| `dev.python.caches` | 860 | `**/__pycache__`<br>`**/.pytest_cache`<br>`**/.mypy_cache`<br>`**/.ruff_cache`<br>`**/.tox` | Developer Artifacts › Build Outputs › Python Caches | Low risk | 90% | Move to Trash | subtree |
| `dev.python.virtualenv` | 860 | `**/.venv`<br>`**/venv`<br>`**/env`<br>`**/.virtualenv`<br>contains pyvenv.cfg | Developer Artifacts › Dependencies › Python Virtual Environment | Review required | 90% | Review before removing | subtree |
| `dev.terraform` | 860 | `**/.terraform` | Developer Artifacts › Package Manager Caches › Terraform Providers | Low risk | 85% | Move to Trash | subtree |
| `dev.unity-library` | 860 | `**/Library`<br>parent has Unity project | Developer Artifacts › Build Outputs › Unity Library | Low risk | 85% | Move to Trash | subtree |
| `settings.preferences` | 850 | `~/Library/Preferences/**` | Application Support Data › Preferences | High risk | 95% | Keep | subtree |
| `cache.sandboxed-app` | 820 | `~/Library/Containers/*/Data/Library/Caches` | Caches › Sandboxed App Cache | Low risk | 88% | Move to Trash | subtree |
| `logs.sandboxed-app` | 820 | `~/Library/Containers/*/Data/Library/Logs` | Logs › Sandboxed App Logs | Low risk | 85% | Move to Trash | subtree |
| `temp.sandboxed-app` | 820 | `~/Library/Containers/*/Data/tmp` | Temporary Files › Sandboxed App Temporary Files | Low risk | 85% | Move to Trash | subtree |
| `library.fonts` | 800 | `~/Library/Fonts` | User Data › Fonts | High risk | 95% | Keep | subtree |
| `library.saved-state` | 800 | `~/Library/Saved Application State/*` | Caches › Saved Window State | Low risk | 90% | Move to Trash | subtree |
| `vm.disk-images` | 800 | ext: .qcow2 .raw .vdi .vhd .vhdx .vmdk<br>≥ 268,4 MB | Virtual Machines & Containers › Virtual Disk | High risk | 80% | Consider archiving | item |
| `temp.incomplete-download` | 780 | `~/Downloads/**`<br>ext: .crdownload .download .opdownload .part .partial | Temporary Files › Incomplete Download | Review required | 85% | Review before removing | item |
| `installer.downloads` | 770 | `~/Downloads/**`<br>ext: .dmg .mpkg .pkg .xip | Downloads › Old Installers | Review required | 90% | Review before removing | item |
| `apps.bundle.downloads` | 760 | `~/Downloads/*.app`<br>`~/Downloads/**/*.app` | Applications › App copy in Downloads | Review required | 85% | Review before removing | subtree |
| `installer.firmware` | 760 | ext: .ipsw | Downloads › Device Firmware | Low risk | 90% | Move to Trash | item |
| `archive.downloads` | 750 | `~/Downloads/**`<br>ext: .7z .bz2 .gz .lz .lzma .rar .tar .tgz .xz .zip .zst | Downloads › Archives | Review required | 85% | Review before removing | item |
| `apps.bundle.applications` | 700 | `/Applications/*.app`<br>`/Applications/**/*.app`<br>`~/Applications/*.app` | Applications | High risk | 95% | Keep | subtree |
| `library.system-managed` | 700 | `~/Library/Biome`<br>`~/Library/Trial`<br>`~/Library/Daemon Containers`<br>`~/Library/Metadata`<br>`~/Library/Assistant`<br>`~/Library/Suggestions`<br>`~/Library/IdentityServices`<br>`~/Library/Sharing`<br>`~/Library/Autosave Information`<br>`~/Library/LanguageModeling`<br>`~/Library/Weather`<br>`~/Library/Shortcuts`<br>`~/Library/PersonalizationPortrait`<br>`~/Library/DuetExpertCenter`<br>`~/Library/Application Scripts`<br>`~/Library/Keyboard`<br>`~/Library/Spelling`<br>`~/Library/Staging`<br>`~/Library/StatusKit`<br>`~/Library/Translation` | System Data › macOS Service Data | High risk | 85% | Keep | subtree |
| `cache.home-dotcache` | 500 | `~/.cache/*` | Caches › Command-Line Tool Cache | Low risk | 80% | Move to Trash | subtree |
| `cache.user` | 500 | `~/Library/Caches/*` | Caches | Low risk | 85% | Move to Trash | subtree |
| `logs.user` | 500 | `~/Library/Logs/*` | Logs | Low risk | 88% | Move to Trash | subtree |
| `cache.cachedir-tag` | 450 | contains CACHEDIR.TAG | Caches › Tagged Cache Folder | Low risk | 90% | Move to Trash | subtree |
| `appsupport.folder` | 400 | `~/Library/Application Support/*` | Application Support Data | High risk | 80% | Keep | container |
| `appsupport.group-container` | 400 | `~/Library/Group Containers/*` | Application Support Data › Shared App Group Data | High risk | 85% | Keep | container |
| `appsupport.sandbox-container` | 400 | `~/Library/Containers/*` | Application Support Data › App Sandbox Container | High risk | 85% | Keep | container |
| `dev.library-developer` | 400 | `~/Library/Developer/*` | Developer Artifacts › Developer Tools Data | High risk | 70% | Keep | container |
| `downloads.document` | 360 | `~/Downloads/**`<br>ext: .csv .doc .docx .epub .key .numbers .odp .ods .odt .pages .pdf .ppt .pptx .rtf .txt .xls .xlsx | Downloads › Downloaded Documents | Review required | 80% | Review before removing | item |
| `downloads.item` | 350 | `~/Downloads/*` | Downloads | Review required | 75% | Review before removing | container |
| `apps.bundle.other` | 300 | `**/*.app` | Applications | High risk | 80% | Keep | subtree |
| `installer.other` | 300 | ext: .dmg .iso .mpkg .pkg .xip | Old Installers › Disk Image or Installer | Review required | 70% | Review before removing | item |
| `archive.other` | 250 | ext: .7z .bz2 .gz .lz .lzma .rar .tar .tgz .xz .zip .zst<br>≥ 52,4 MB | Archives | Review required | 70% | Review before removing | item |
| `logs.file` | 200 | ext: .log<br>≥ 10,5 MB | Logs › Log File | Review required | 70% | Review before removing | item |
| `media.large` | 180 | ext: .aif .aiff .arw .avi .braw .caf .cr2 .cr3 .dng .flac .flv .m2ts .m4v .mkv .mov .mp4 .mts .mxf .nef .orf .psb .psd .r3d .raf .rw2 .wav .webm .wmv<br>≥ 52,4 MB | Large Media | High risk | 85% | Consider archiving | item |
| `temp.files` | 150 | ext: .temp .tmp | Temporary Files | Review required | 60% | Review before removing | item |
| `documents.file` | 120 | ext: .csv .doc .docx .epub .key .md .numbers .odp .ods .odt .pages .pdf .ppt .pptx .rtf .rtfd .txt .xls .xlsx | Documents | High risk | 75% | Keep | item |
| `userdata.databases` | 115 | ext: .db .realm .sqlite .sqlite3 .sqlitedb | User Data › Database | High risk | 70% | Keep | item |
| `userdata.source-code` | 110 | ext: .c .cc .cpp .cs .dart .go .h .hpp .java .js .jsx .kt .kts .lua .m .mm .php .py .rb .rs .scala .sh .sql .swift .ts .tsx .zsh | User Data › Source Code | High risk | 65% | Keep | item |
| `location.cloud-storage` | 60 | `~/Library/Mobile Documents/**`<br>`~/Library/CloudStorage/**` | User Data › Cloud-Synced Files | High risk | 80% | Keep | item |
| `location.desktop` | 60 | `~/Desktop/**` | User Data › Desktop | High risk | 60% | Keep | item |
| `location.documents` | 60 | `~/Documents/**` | Documents | High risk | 60% | Keep | item |
| `location.media-folders` | 60 | `~/Pictures/**`<br>`~/Movies/**`<br>`~/Music/**` | User Data › Media Folders | High risk | 60% | Keep | item |
