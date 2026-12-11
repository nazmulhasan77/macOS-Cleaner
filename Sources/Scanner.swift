import Foundation

struct ScanResult: Sendable {
    let summary: DiskSummary
    let items: [StorageItem]
    let tccBlockedPaths: [String]
}

enum DiskScanner {
    private static let fm = FileManager.default
    private static var home: String { NSHomeDirectory() }

    static func scanAll() -> ScanResult {
        let summary = readDiskSummary()
        var items: [StorageItem] = []
        var tccBlocked: [String] = []

        scanBrowsers(into: &items)
        scanXcode(into: &items)
        scanAndroid(into: &items)
        scanAIModels(into: &items)
        scanVMsAndDocker(into: &items)
        scanPackageCaches(into: &items)
        scanIDEAndAppCaches(into: &items)
        scanSystemAndTrash(into: &items, tccBlocked: &tccBlocked)
        scanProjectsAndLargeFiles(into: &items, tccBlocked: &tccBlocked)
        scanApplications(into: &items)

        let sorted = items
            .filter { $0.sizeBytes > 1_000_000 } // > 1 MB
            .sorted {
                if $0.safety.sortOrder != $1.safety.sortOrder {
                    return $0.safety.sortOrder < $1.safety.sortOrder
                }
                return $0.sizeBytes > $1.sizeBytes
            }

        return ScanResult(summary: summary, items: sorted, tccBlockedPaths: tccBlocked)
    }

    // MARK: - Disk Summary

    static func readDiskSummary() -> DiskSummary {
        let dataURL = URL(fileURLWithPath: "/System/Volumes/Data")
        if let values = try? dataURL.resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ]) {
            let total = Int64(values.volumeTotalCapacity ?? 0)
            let avail = values.volumeAvailableCapacityForImportantUsage ?? Int64(values.volumeAvailableCapacity ?? 0)
            let used = max(0, total - avail)
            if total > 0 {
                return DiskSummary(totalBytes: total, usedBytes: used, freeBytes: avail)
            }
        }
        return DiskSummary(totalBytes: 0, usedBytes: 0, freeBytes: 0)
    }

    // MARK: - Browsers

    private static func scanBrowsers(into items: inout [StorageItem]) {
        addDir(
            name: "Google Chrome Cache",
            path: "\(home)/Library/Caches/Google/Chrome",
            category: .browsers,
            safety: .safe,
            recommendation: "Safe to clean. Cached web images & scripts only.",
            impactNote: "Bookmarks, passwords, logins, extensions, and history stay untouched.",
            childrenOnly: true,
            requiresChromeQuit: true,
            into: &items
        )

        addDir(
            name: "GoogleUpdater CRX Cache",
            path: "\(home)/Library/Application Support/Google/GoogleUpdater/crx_cache",
            category: .browsers,
            safety: .safe,
            recommendation: "Safe to clean. Old Chrome updater package cache.",
            impactNote: "Does not affect Chrome profiles or logins.",
            childrenOnly: true,
            requiresChromeQuit: true,
            into: &items
        )

        addDir(
            name: "Chrome Extension & Component CRX Cache",
            path: "\(home)/Library/Application Support/Google/Chrome/extensions_crx_cache",
            category: .browsers,
            safety: .safe,
            recommendation: "Safe to clean. Cached extension installer archives.",
            impactNote: "Installed extensions remain installed.",
            childrenOnly: true,
            requiresChromeQuit: true,
            into: &items
        )

        addDir(
            name: "Chrome Component CRX Cache",
            path: "\(home)/Library/Application Support/Google/Chrome/component_crx_cache",
            category: .browsers,
            safety: .safe,
            recommendation: "Safe to clean. Cached browser component installers.",
            impactNote: "Safe to remove when Chrome is closed.",
            childrenOnly: true,
            requiresChromeQuit: true,
            into: &items
        )

        let chromeRoot = "\(home)/Library/Application Support/Google/Chrome"
        if let entries = try? fm.contentsOfDirectory(atPath: chromeRoot) {
            for entry in entries where entry == "Default" || entry.hasPrefix("Profile ") {
                let profilePath = "\(chromeRoot)/\(entry)"
                let indexedDBPath = "\(profilePath)/IndexedDB"
                if let origins = try? fm.contentsOfDirectory(atPath: indexedDBPath) {
                    for origin in origins where origin.hasSuffix(".indexeddb.blob") {
                        let originBase = origin.replacingOccurrences(of: ".indexeddb.blob", with: "")
                        let blobPath = "\(indexedDBPath)/\(origin)"
                        let bytes = dirSizeBytes(blobPath)
                        if bytes > 50_000_000 {
                            let domain = originBase
                                .replacingOccurrences(of: "https_", with: "")
                                .replacingOccurrences(of: "_0", with: "")
                            items.append(StorageItem(
                                name: "Chrome (\(entry)) Site Storage: \(domain)",
                                path: blobPath,
                                category: .browsers,
                                safety: .optional,
                                recommendation: "Optional. Large site IndexedDB (e.g. YouTube offline downloads/cache).",
                                impactNote: "Deletes offline cached data for \(domain) only. Bookmarks, passwords, and logins stay safe.",
                                sizeBytes: bytes,
                                action: .removeItem(path: blobPath, requiresAdmin: false),
                                requiresChromeQuit: true
                            ))
                        }
                    }
                }

                addDir(
                    name: "Chrome (\(entry)) Service Worker Cache",
                    path: "\(profilePath)/Service Worker",
                    category: .browsers,
                    safety: .optional,
                    recommendation: "Optional. Web app offline service worker cache.",
                    impactNote: "Sites re-cache scripts automatically on next visit.",
                    minBytes: 50_000_000,
                    childrenOnly: true,
                    requiresChromeQuit: true,
                    into: &items
                )
            }
        }
    }

    // MARK: - Xcode & iOS

    private static func scanXcode(into items: inout [StorageItem]) {
        let unavailCount = countUnavailableSimulators()
        if unavailCount > 0 {
            items.append(StorageItem(
                name: "Unavailable Xcode Simulators (\(unavailCount) devices)",
                path: "\(home)/Library/Developer/CoreSimulator/Devices",
                category: .xcode,
                safety: .safe,
                recommendation: "Safe to clean. Old iOS simulator devices from previous Xcode versions.",
                impactNote: "Runs `xcrun simctl delete unavailable`; keeps active simulators.",
                sizeBytes: Int64(unavailCount) * 400_000_000,
                action: .shellCommand(
                    command: "xcrun simctl delete unavailable",
                    description: "Remove unavailable iOS simulator devices"
                )
            ))
        }

        addDir(
            name: "Xcode DerivedData",
            path: "\(home)/Library/Developer/Xcode/DerivedData",
            category: .xcode,
            safety: .safe,
            recommendation: "Safe to clean. Temporary Xcode build indexes & intermediates.",
            impactNote: "Next Xcode build will regenerate indexes.",
            childrenOnly: true,
            into: &items
        )

        addDir(
            name: "Xcode iOS DeviceSupport",
            path: "\(home)/Library/Developer/Xcode/iOS DeviceSupport",
            category: .xcode,
            safety: .safe,
            recommendation: "Safe to clean. Debug symbol caches from connected iPhones.",
            impactNote: "Automatically re-downloaded if you debug an iPhone via Xcode.",
            childrenOnly: true,
            into: &items
        )

        addDir(
            name: "Active CoreSimulator Devices",
            path: "\(home)/Library/Developer/CoreSimulator/Devices",
            category: .xcode,
            safety: .optional,
            recommendation: "Optional. Installed iOS Simulator device data.",
            impactNote: "Keeping active simulators avoids re-creating test devices.",
            minBytes: 100_000_000,
            childrenOnly: false,
            actionOverride: .inspectOnly(reason: "Manage individual simulators in Xcode -> Window -> Devices and Simulators"),
            into: &items
        )

        addDir(
            name: "System Developer Runtimes & CLI Tools",
            path: "/Library/Developer",
            category: .xcode,
            safety: .important,
            recommendation: "Important. CoreSimulator runtimes & Apple Command Line Tools.",
            impactNote: "Required for Xcode, Swift, git, and iOS builds.",
            actionOverride: .inspectOnly(reason: "Core system developer frameworks"),
            into: &items
        )
    }

    // MARK: - Android & Mobile

    private static func scanAndroid(into items: inout [StorageItem]) {
        let avdRoot = "\(home)/.android/avd"
        if let avds = try? fm.contentsOfDirectory(atPath: avdRoot) {
            for avd in avds where avd.hasSuffix(".avd") {
                let avdPath = "\(avdRoot)/\(avd)"
                let snapPath = "\(avdPath)/snapshots"
                addDir(
                    name: "Android AVD Snapshots (\(avd))",
                    path: snapPath,
                    category: .android,
                    safety: .safe,
                    recommendation: "Safe to clean. Emulator quick-boot state snapshots.",
                    impactNote: "Emulator still works normally (performs a clean cold boot next time).",
                    childrenOnly: true,
                    into: &items
                )

                addDir(
                    name: "Android Emulator Image (\(avd))",
                    path: avdPath,
                    category: .android,
                    safety: .optional,
                    recommendation: "Optional. Virtual Android phone disk image.",
                    impactNote: "Delete only if you no longer use this Android emulator.",
                    childrenOnly: false,
                    into: &items
                )
            }
        }

        addDir(
            name: "Android NDK (Native C/C++ Kit)",
            path: "\(home)/Library/Android/sdk/ndk",
            category: .android,
            safety: .optional,
            recommendation: "Optional. Needed only for C/C++ native Android builds.",
            impactNote: "Safe to remove for standard Flutter/Kotlin apps; re-installable in Android Studio.",
            childrenOnly: false,
            into: &items
        )

        addDir(
            name: "Android SDK",
            path: "\(home)/Library/Android/sdk",
            category: .android,
            safety: .important,
            recommendation: "Important for Android/Flutter development.",
            impactNote: "Contains platforms, build-tools, emulator, and system images.",
            actionOverride: .inspectOnly(reason: "Manage SDK components inside Android Studio -> SDK Manager"),
            into: &items
        )
    }

    // MARK: - AI Models

    private static func scanAIModels(into items: inout [StorageItem]) {
        addDir(
            name: "HuggingFace Cache",
            path: "\(home)/.cache/huggingface",
            category: .aiModels,
            safety: .safe,
            recommendation: "Safe to clean if you don't need cached HF downloads offline.",
            impactNote: "Transformers/Diffusers re-download models when needed.",
            childrenOnly: true,
            into: &items
        )

        let lmModels = "\(home)/.lmstudio/models"
        if let owners = try? fm.contentsOfDirectory(atPath: lmModels) {
            for owner in owners where !owner.hasPrefix(".") {
                let ownerPath = "\(lmModels)/\(owner)"
                if let repos = try? fm.contentsOfDirectory(atPath: ownerPath) {
                    for repo in repos where !repo.hasPrefix(".") {
                        let repoPath = "\(ownerPath)/\(repo)"
                        addDir(
                            name: "LM Studio Model: \(owner)/\(repo)",
                            path: repoPath,
                            category: .aiModels,
                            safety: .optional,
                            recommendation: "Optional. Downloaded local LLM weights.",
                            impactNote: "Delete if you no longer run this local model in LM Studio.",
                            childrenOnly: false,
                            into: &items
                        )
                    }
                }
            }
        }

        addDir(
            name: "LM Studio Backends & Extensions",
            path: "\(home)/.lmstudio/extensions",
            category: .aiModels,
            safety: .optional,
            recommendation: "Optional. llama.cpp / MLX runtime backends for LM Studio.",
            impactNote: "LM Studio re-downloads active backends when launched.",
            childrenOnly: true,
            into: &items
        )

        addDir(
            name: "Ollama Local Models",
            path: "\(home)/.ollama/models",
            category: .aiModels,
            safety: .optional,
            recommendation: "Optional. Downloaded Ollama models.",
            impactNote: "Manage individual models with `ollama rm <model>`.",
            minBytes: 50_000_000,
            childrenOnly: false,
            actionOverride: .inspectOnly(reason: "Use `ollama list` and `ollama rm` to remove specific models"),
            into: &items
        )
    }

    // MARK: - VMs & Docker

    private static func scanVMsAndDocker(into items: inout [StorageItem]) {
        let utmDocs = "\(home)/Library/Containers/com.utmapp.UTM/Data/Documents"
        if let vms = try? fm.contentsOfDirectory(atPath: utmDocs) {
            for vm in vms where vm.hasSuffix(".utm") {
                addDir(
                    name: "UTM Virtual Machine: \(vm)",
                    path: "\(utmDocs)/\(vm)",
                    category: .vmsDocker,
                    safety: .optional,
                    recommendation: "Optional. Full virtual machine disk image (e.g. Windows 11).",
                    impactNote: "Warning: Deletes the entire VM and any files stored inside it.",
                    childrenOnly: false,
                    into: &items
                )
            }
        }

        addDir(
            name: "Docker Desktop Disk Image (Docker.raw)",
            path: "\(home)/Library/Containers/com.docker.docker",
            category: .vmsDocker,
            safety: .optional,
            recommendation: "Optional. Holds Docker images, containers, and volumes.",
            impactNote: "Best cleaned inside Docker Desktop or via `docker system prune -af`.",
            minBytes: 100_000_000,
            childrenOnly: false,
            actionOverride: .inspectOnly(reason: "Start Docker Desktop and run `docker system prune -af --volumes`"),
            into: &items
        )
    }

    // MARK: - Package Caches

    private static func scanPackageCaches(into items: inout [StorageItem]) {
        addDir(
            name: "npm Cache (_cacache)",
            path: "\(home)/.npm/_cacache",
            category: .packageCaches,
            safety: .safe,
            recommendation: "Safe to clean. Downloaded npm package tarballs.",
            impactNote: "Does not remove installed project or global packages.",
            childrenOnly: true,
            into: &items
        )

        addDir(
            name: "Gradle Build Caches",
            path: "\(home)/.gradle/caches",
            category: .packageCaches,
            safety: .safe,
            recommendation: "Safe to clean. Downloaded Java/Android Gradle artifacts.",
            impactNote: "Next Gradle build re-downloads required dependencies.",
            childrenOnly: true,
            into: &items
        )

        addDir(
            name: "Gradle Daemon & Temp",
            path: "\(home)/.gradle/daemon",
            category: .packageCaches,
            safety: .safe,
            recommendation: "Safe to clean. Old Gradle daemon logs.",
            impactNote: "Zero impact on projects.",
            childrenOnly: true,
            into: &items
        )

        addDir(
            name: "Flutter / Dart Pub Cache",
            path: "\(home)/.pub-cache",
            category: .packageCaches,
            safety: .safe,
            recommendation: "Safe to clean. Cached Dart/Flutter packages.",
            impactNote: "Run `flutter pub get` when building a Flutter project again.",
            childrenOnly: true,
            into: &items
        )

        addDir(
            name: "Homebrew Download Cache",
            path: "\(home)/Library/Caches/Homebrew",
            category: .packageCaches,
            safety: .safe,
            recommendation: "Safe to clean. Downloaded `.bottle` / installer archives.",
            impactNote: "Installed Homebrew formulas remain intact.",
            childrenOnly: true,
            into: &items
        )

        addDir(
            name: "pip / uv Python Caches",
            path: "\(home)/.cache/uv",
            category: .packageCaches,
            safety: .safe,
            recommendation: "Safe to clean. Cached Python wheel downloads.",
            impactNote: "Existing virtual environments remain intact.",
            childrenOnly: true,
            into: &items
        )

        addDir(
            name: "Homebrew Cellar & Caskroom",
            path: "/opt/homebrew",
            category: .packageCaches,
            safety: .important,
            recommendation: "Important. Installed CLI tools (dart, gcc, openjdk, go, etc.).",
            impactNote: "Use `brew list` / `brew uninstall <pkg>` to remove unused formulas.",
            actionOverride: .inspectOnly(reason: "Manage packages with `brew list` and `brew uninstall`"),
            into: &items
        )

        // Global nvm packages > 50 MB
        let nvmVersions = "\(home)/.nvm/versions/node"
        if let versions = try? fm.contentsOfDirectory(atPath: nvmVersions) {
            for ver in versions where !ver.hasPrefix(".") {
                let modulesDir = "\(nvmVersions)/\(ver)/lib/node_modules"
                if let pkgs = try? fm.contentsOfDirectory(atPath: modulesDir) {
                    for pkg in pkgs where pkg != "npm" && pkg != "corepack" && !pkg.hasPrefix(".") {
                        let pkgPath = "\(modulesDir)/\(pkg)"
                        addDir(
                            name: "Global Node Package: \(pkg) (\(ver))",
                            path: pkgPath,
                            category: .packageCaches,
                            safety: .optional,
                            recommendation: "Optional. Globally installed npm CLI tool.",
                            impactNote: "Delete only if you no longer use `\(pkg)` from terminal.",
                            minBytes: 50_000_000,
                            childrenOnly: false,
                            into: &items
                        )
                    }
                }
            }
        }
    }

    // MARK: - IDE & App Caches

    private static func scanIDEAndAppCaches(into items: inout [StorageItem]) {
        addDir(
            name: "VS Code Cached Extension VSIXs",
            path: "\(home)/Library/Application Support/Code/CachedExtensionVSIXs",
            category: .ideAppCaches,
            safety: .safe,
            recommendation: "Safe to clean. Old extension `.vsix` installers.",
            impactNote: "Your installed VS Code extensions and settings stay intact.",
            childrenOnly: true,
            into: &items
        )

        addDir(
            name: "VS Code Browser/GPU/Code Caches",
            path: "\(home)/Library/Application Support/Code/Cache",
            category: .ideAppCaches,
            safety: .safe,
            recommendation: "Safe to clean. Electron/Chromium caches for VS Code.",
            impactNote: "Rebuilt automatically by VS Code.",
            childrenOnly: true,
            into: &items
        )

        addDir(
            name: "VS Code Workspace Storage",
            path: "\(home)/Library/Application Support/Code/User/workspaceStorage",
            category: .ideAppCaches,
            safety: .optional,
            recommendation: "Optional. Per-project UI state & language server indexes.",
            impactNote: "Safe to clear, though extensions may re-index open projects.",
            minBytes: 50_000_000,
            childrenOnly: true,
            into: &items
        )

        addDir(
            name: "AWS CLI / SDK Cache",
            path: "\(home)/Library/Caches/aws",
            category: .ideAppCaches,
            safety: .safe,
            recommendation: "Safe to clean. Temporary AWS CLI/SSO cache.",
            impactNote: "Re-created on next `aws` command.",
            childrenOnly: true,
            into: &items
        )

        addDir(
            name: "User App Logs (~/Library/Logs)",
            path: "\(home)/Library/Logs",
            category: .ideAppCaches,
            safety: .safe,
            recommendation: "Safe to clean. Diagnostic application log files.",
            impactNote: "Zero impact on installed applications.",
            childrenOnly: true,
            into: &items
        )

        addDir(
            name: "GeoServices & Misc Apple Caches",
            path: "\(home)/Library/Caches/GeoServices",
            category: .ideAppCaches,
            safety: .safe,
            recommendation: "Safe to clean. Cached Apple Maps tiles.",
            impactNote: "Re-downloaded automatically if Maps is used.",
            childrenOnly: true,
            into: &items
        )

        // System-level caches (requires Admin password / Touch ID prompt)
        addDir(
            name: "Logi Options+ Installer Cache",
            path: "/Library/Application Support/Logi/LogiOptionsPlus/cache",
            category: .ideAppCaches,
            safety: .safe,
            recommendation: "Safe to clean (asks admin password). Logitech update installer cache.",
            impactNote: "Logi Options+ app and mouse/keyboard profiles stay intact.",
            childrenOnly: true,
            requiresAdmin: true,
            into: &items
        )

        addDir(
            name: "Logi Options+ Depots Cache",
            path: "/Library/Application Support/Logi/LogiOptionsPlus/depots",
            category: .ideAppCaches,
            safety: .safe,
            recommendation: "Safe to clean (asks admin password). Old Logi firmware/depot cache.",
            impactNote: "Logi Options+ stays functional.",
            childrenOnly: true,
            requiresAdmin: true,
            into: &items
        )

        let premiereAppExists = fm.fileExists(atPath: "/Applications/Adobe Premiere Pro 2025") ||
            fm.fileExists(atPath: "/Applications/Adobe Premiere Pro")
        if !premiereAppExists {
            addDir(
                name: "Leftover Adobe Premiere Pro Support",
                path: "/Library/Application Support/Adobe/Premiere Pro",
                category: .ideAppCaches,
                safety: .safe,
                recommendation: "Safe to clean (asks admin password). Premiere Pro is not installed.",
                impactNote: "Photoshop 2025 and Acrobat DC are unaffected.",
                childrenOnly: false,
                requiresAdmin: true,
                into: &items
            )
        }
    }

    // MARK: - System & Trash

    private static func scanSystemAndTrash(into items: inout [StorageItem], tccBlocked: inout [String]) {
        let trashPath = "\(home)/.Trash"
        if isDirectoryAccessible(trashPath) {
            let bytes = dirSizeBytes(trashPath)
            if bytes > 1_000_000 {
                items.append(StorageItem(
                    name: "Trash (~/.Trash)",
                    path: trashPath,
                    category: .systemTrash,
                    safety: .safe,
                    recommendation: "Safe to clean. Files you already moved to Trash.",
                    impactNote: "Emptying Trash permanently removes deleted items.",
                    sizeBytes: bytes,
                    action: .emptyTrash
                ))
            }
        } else {
            tccBlocked.append(trashPath)
        }
    }

    // MARK: - Project Dependencies & Large Files

    private static func scanProjectsAndLargeFiles(into items: inout [StorageItem], tccBlocked: inout [String]) {
        let scanRoots = [
            "\(home)/Desktop",
            "\(home)/Downloads",
            "\(home)/Documents",
            "\(home)/AndroidStudioProjects"
        ]

        let targetDirs: Set<String> = ["node_modules", ".venv", "venv", "build"]
        for root in scanRoots {
            guard fm.fileExists(atPath: root) else { continue }
            guard isDirectoryAccessible(root) else {
                tccBlocked.append(root)
                continue
            }

            let rootURL = URL(fileURLWithPath: root)
            guard let enumerator = fm.enumerator(
                at: rootURL,
                includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                options: [.skipsPackageDescendants]
            ) else { continue }

            while let fileURL = enumerator.nextObject() as? URL {
                let depth = fileURL.pathComponents.count - rootURL.pathComponents.count
                if depth > 4 {
                    enumerator.skipDescendants()
                    continue
                }
                let values = try? fileURL.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                let isDir = values?.isDirectory ?? false
                let name = fileURL.lastPathComponent

                if isDir {
                    if targetDirs.contains(name) {
                        enumerator.skipDescendants()
                        let bytes = dirSizeBytes(fileURL.path)
                        if bytes > 25_000_000 {
                            let parentName = fileURL.deletingLastPathComponent().lastPathComponent
                            items.append(StorageItem(
                                name: "Project \(name) (\(parentName))",
                                path: fileURL.path,
                                category: .projectDeps,
                                safety: .optional,
                                recommendation: "Optional. Re-installable via `npm install`, `uv/pip`, or `flutter build`.",
                                impactNote: "Clean if this project is archived or idle.",
                                sizeBytes: bytes,
                                action: .removeItem(path: fileURL.path, requiresAdmin: false)
                            ))
                        }
                    }
                } else if let fileSize = values?.fileSize, Int64(fileSize) > 150_000_000 {
                    items.append(StorageItem(
                        name: "Large File: \(name)",
                        path: fileURL.path,
                        category: .largeFiles,
                        safety: .optional,
                        recommendation: "Optional. Large file (>150 MB) in \(rootURL.lastPathComponent).",
                        impactNote: "Review before deleting (e.g. installer .dmg/.zip or video export).",
                        sizeBytes: Int64(fileSize),
                        action: .removeItem(path: fileURL.path, requiresAdmin: false)
                    ))
                }
            }
        }
    }

    // MARK: - Applications (Visibility Breakdown)

    private static func scanApplications(into items: inout [StorageItem]) {
        let appsRoot = "/Applications"
        guard let entries = try? fm.contentsOfDirectory(atPath: appsRoot) else { return }
        var appEntries: [(String, String, Int64)] = []
        for entry in entries where !entry.hasPrefix(".") {
            let p = "\(appsRoot)/\(entry)"
            let bytes = dirSizeBytes(p)
            if bytes > 300_000_000 {
                appEntries.append((entry, p, bytes))
            }
        }
        for (entry, path, bytes) in appEntries.sorted(by: { $0.2 > $1.2 }).prefix(12) {
            items.append(StorageItem(
                name: entry,
                path: path,
                category: .applications,
                safety: .important,
                recommendation: "Important. Installed application.",
                impactNote: "Uninstall via Finder / Applications only if you no longer use this app.",
                sizeBytes: bytes,
                action: .inspectOnly(reason: "Uninstall applications directly from /Applications or Finder")
            ))
        }
    }

    // MARK: - Helpers

    private static func addDir(
        name: String,
        path: String,
        category: ItemCategory,
        safety: SafetyLevel,
        recommendation: String,
        impactNote: String,
        minBytes: Int64 = 1_000_000,
        childrenOnly: Bool = false,
        requiresAdmin: Bool = false,
        requiresChromeQuit: Bool = false,
        actionOverride: CleanAction? = nil,
        into items: inout [StorageItem]
    ) {
        guard fm.fileExists(atPath: path) else { return }
        let bytes = dirSizeBytes(path)
        guard bytes >= minBytes else { return }

        let action: CleanAction
        if let override = actionOverride {
            action = override
        } else if childrenOnly {
            action = .removeChildren(path: path, requiresAdmin: requiresAdmin)
        } else {
            action = .removeItem(path: path, requiresAdmin: requiresAdmin)
        }

        items.append(StorageItem(
            name: name,
            path: path,
            category: category,
            safety: safety,
            recommendation: recommendation,
            impactNote: impactNote,
            sizeBytes: bytes,
            action: action,
            requiresChromeQuit: requiresChromeQuit
        ))
    }

    private static func isDirectoryAccessible(_ path: String) -> Bool {
        (try? fm.contentsOfDirectory(atPath: path)) != nil
    }

    private static func dirSizeBytes(_ path: String) -> Int64 {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/du")
        proc.arguments = ["-xsk", path]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            if let str = String(data: data, encoding: .utf8),
               let firstToken = str.split(whereSeparator: { $0.isWhitespace }).first,
               let kb = Int64(firstToken) {
                return kb * 1024
            }
        } catch {
            return 0
        }
        return 0
    }

    private static func countUnavailableSimulators() -> Int {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        proc.arguments = ["simctl", "list", "devices", "unavailable"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            guard let out = String(data: data, encoding: .utf8) else { return 0 }
            return out.split(separator: "\n").filter { $0.contains("(") && $0.contains("unavailable") }.count
        } catch {
            return 0
        }
    }
}
