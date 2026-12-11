import AppKit
import Foundation

struct CleanOutcome: Sendable {
    let succeeded: [String]
    let failed: [(String, String)]
    let reclaimedBytes: Int64
}

enum DiskCleaner {
    private static let fm = FileManager.default

    static func isChromeRunning() -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").isEmpty
    }

    static func quitChromeGracefully() -> Bool {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome")
        guard !apps.isEmpty else { return true }
        for app in apps {
            app.terminate()
        }
        for _ in 0..<25 {
            if NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").isEmpty {
                return true
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }

    static func clean(items: [StorageItem], moveToTrash: Bool) -> CleanOutcome {
        var succeeded: [String] = []
        var failed: [(String, String)] = []
        var reclaimed: Int64 = 0

        var adminCommands: [(name: String, bytes: Int64, script: String)] = []

        for item in items {
            switch item.action {
            case .inspectOnly(let reason):
                failed.append((item.name, reason))

            case .shellCommand(let command, _):
                let ok = runShell(command)
                if ok {
                    succeeded.append(item.name)
                    reclaimed += item.sizeBytes
                } else {
                    failed.append((item.name, "Command failed: \(command)"))
                }

            case .emptyTrash:
                if runAppleScript("tell application \"Finder\" to empty trash") {
                    succeeded.append(item.name)
                    reclaimed += item.sizeBytes
                } else {
                    do {
                        try cleanChildren(of: item.path, moveToTrash: false)
                        succeeded.append(item.name)
                        reclaimed += item.sizeBytes
                    } catch {
                        failed.append((item.name, error.localizedDescription))
                    }
                }

            case .removeItem(let path, let requiresAdmin):
                guard isSafePath(path) else {
                    failed.append((item.name, "Blocked unsafe path"))
                    continue
                }
                if requiresAdmin {
                    let escaped = shellEscape(path)
                    adminCommands.append((item.name, item.sizeBytes, "rm -rf \(escaped)"))
                } else {
                    do {
                        try removeSingleItem(at: path, moveToTrash: moveToTrash)
                        succeeded.append(item.name)
                        reclaimed += item.sizeBytes
                    } catch {
                        failed.append((item.name, error.localizedDescription))
                    }
                }

            case .removeChildren(let path, let requiresAdmin):
                guard isSafePath(path) else {
                    failed.append((item.name, "Blocked unsafe path"))
                    continue
                }
                if requiresAdmin {
                    let escaped = shellEscape(path)
                    adminCommands.append((item.name, item.sizeBytes, "find \(escaped) -mindepth 1 -maxdepth 1 -exec rm -rf {} +"))
                } else {
                    do {
                        try cleanChildren(of: path, moveToTrash: moveToTrash)
                        succeeded.append(item.name)
                        reclaimed += item.sizeBytes
                    } catch {
                        failed.append((item.name, error.localizedDescription))
                    }
                }
            }
        }

        // Batch admin deletions into a single macOS password prompt
        if !adminCommands.isEmpty {
            let joined = adminCommands.map(\.script).joined(separator: " && ")
            let appleScript = "do shell script \"\(escapeForAppleScript(joined))\" with administrator privileges"
            if runAppleScript(appleScript) {
                for entry in adminCommands {
                    succeeded.append(entry.name)
                    reclaimed += entry.bytes
                }
            } else {
                for entry in adminCommands {
                    failed.append((entry.name, "Administrator authorization cancelled or failed"))
                }
            }
        }

        return CleanOutcome(succeeded: succeeded, failed: failed, reclaimedBytes: reclaimed)
    }

    // MARK: - Private Helpers

    private static func isSafePath(_ path: String) -> Bool {
        let home = NSHomeDirectory()
        let blocked = ["/", home, "/Users", "/Applications", "/Library", "/System", "/private", "/private/var"]
        if blocked.contains(path) { return false }
        return path.hasPrefix("\(home)/") || path.hasPrefix("/Library/Application Support/")
    }

    private static func removeSingleItem(at path: String, moveToTrash: Bool) throws {
        let url = URL(fileURLWithPath: path)
        if moveToTrash {
            try fm.trashItem(at: url, resultingItemURL: nil)
        } else {
            try fm.removeItem(at: url)
        }
    }

    private static func cleanChildren(of parent: String, moveToTrash: Bool) throws {
        let entries = try fm.contentsOfDirectory(atPath: parent)
        for entry in entries {
            let childPath = "\(parent)/\(entry)"
            guard isSafePath(childPath) else { continue }
            let url = URL(fileURLWithPath: childPath)
            if moveToTrash {
                try fm.trashItem(at: url, resultingItemURL: nil)
            } else {
                try fm.removeItem(at: url)
            }
        }
    }

    private static func runShell(_ command: String) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
        proc.arguments = ["-c", command]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    private static func runAppleScript(_ source: String) -> Bool {
        var errorDict: NSDictionary?
        if let script = NSAppleScript(source: source) {
            script.executeAndReturnError(&errorDict)
            return errorDict == nil
        }
        return false
    }

    private static func shellEscape(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func escapeForAppleScript(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
