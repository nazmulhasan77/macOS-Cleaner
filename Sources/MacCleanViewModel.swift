import AppKit
import Combine
import Foundation

enum SidebarFilter: Hashable, Identifiable {
    case all
    case safety(SafetyLevel)
    case category(ItemCategory)

    var id: String {
        switch self {
        case .all: return "all"
        case .safety(let s): return "safety_\(s.rawValue)"
        case .category(let c): return "cat_\(c.rawValue)"
        }
    }

    var title: String {
        switch self {
        case .all: return "All Storage"
        case .safety(let s): return s.rawValue
        case .category(let c): return c.rawValue
        }
    }
}

@MainActor
final class MacCleanViewModel: ObservableObject {
    @Published var summary = DiskSummary(totalBytes: 0, usedBytes: 0, freeBytes: 0)
    @Published var items: [StorageItem] = []
    @Published var tccBlockedPaths: [String] = []
    @Published var isScanning = false
    @Published var isCleaning = false
    @Published var filter: SidebarFilter = .all
    @Published var searchText = ""
    @Published var moveToTrash = false
    @Published var showConfirmSheet = false
    @Published var showChromePrompt = false
    @Published var statusBanner: String?

    init() {
        rescan()
    }

    var filteredItems: [StorageItem] {
        items.filter { item in
            let matchesFilter: Bool
            switch filter {
            case .all:
                matchesFilter = true
            case .safety(let level):
                matchesFilter = item.safety == level
            case .category(let cat):
                matchesFilter = item.category == cat
            }
            guard matchesFilter else { return false }
            let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if query.isEmpty { return true }
            return item.name.lowercased().contains(query) ||
                item.path.lowercased().contains(query) ||
                item.recommendation.lowercased().contains(query)
        }
    }

    var selectedItems: [StorageItem] {
        items.filter { $0.isSelected && $0.action.isCleanable }
    }

    var selectedBytes: Int64 {
        selectedItems.reduce(0) { $0 + $1.sizeBytes }
    }

    func totalBytes(for safety: SafetyLevel) -> Int64 {
        items.filter { $0.safety == safety }.reduce(0) { $0 + $1.sizeBytes }
    }

    func totalBytes(for category: ItemCategory) -> Int64 {
        items.filter { $0.category == category }.reduce(0) { $0 + $1.sizeBytes }
    }

    func count(for safety: SafetyLevel) -> Int {
        items.filter { $0.safety == safety }.count
    }

    func rescan() {
        guard !isScanning else { return }
        isScanning = true
        Task.detached(priority: .userInitiated) {
            let result = DiskScanner.scanAll()
            await MainActor.run {
                self.summary = result.summary
                self.items = result.items
                self.tccBlockedPaths = result.tccBlockedPaths
                self.isScanning = false
            }
        }
    }

    func toggleSelection(for id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        guard items[idx].action.isCleanable else { return }
        items[idx].isSelected.toggle()
    }

    func selectAllSafe() {
        for i in items.indices where items[i].safety == .safe && items[i].action.isCleanable {
            items[i].isSelected = true
        }
    }

    func deselectAll() {
        for i in items.indices {
            items[i].isSelected = false
        }
    }

    func requestClean() {
        guard !selectedItems.isEmpty else { return }
        let needsChrome = selectedItems.contains { $0.requiresChromeQuit }
        if needsChrome && DiskCleaner.isChromeRunning() {
            showChromePrompt = true
        } else {
            showConfirmSheet = true
        }
    }

    func quitChromeAndConfirm() {
        showChromePrompt = false
        Task.detached(priority: .userInitiated) {
            _ = DiskCleaner.quitChromeGracefully()
            await MainActor.run {
                self.showConfirmSheet = true
            }
        }
    }

    func skipChromeAndConfirm() {
        for i in items.indices where items[i].requiresChromeQuit {
            items[i].isSelected = false
        }
        showChromePrompt = false
        if !selectedItems.isEmpty {
            showConfirmSheet = true
        }
    }

    func executeClean() {
        let targets = selectedItems
        let trashFlag = moveToTrash
        showConfirmSheet = false
        guard !targets.isEmpty else { return }

        isCleaning = true
        statusBanner = nil
        Task.detached(priority: .userInitiated) {
            let beforeFree = DiskScanner.readDiskSummary().freeBytes
            let outcome = DiskCleaner.clean(items: targets, moveToTrash: trashFlag)
            let updatedScan = DiskScanner.scanAll()
            let afterFree = updatedScan.summary.freeBytes
            let delta = max(outcome.reclaimedBytes, afterFree - beforeFree)

            await MainActor.run {
                self.summary = updatedScan.summary
                self.items = updatedScan.items
                self.tccBlockedPaths = updatedScan.tccBlockedPaths
                self.isCleaning = false
                if outcome.failed.isEmpty {
                    self.statusBanner = "Cleaned \(outcome.succeeded.count) item(s) — freed \(formatBytes(delta))."
                } else {
                    let firstErr = outcome.failed.first.map { "\($0.0): \($0.1)" } ?? ""
                    self.statusBanner = "Cleaned \(outcome.succeeded.count) item(s) (\(formatBytes(delta))); \(outcome.failed.count) skipped (\(firstErr))."
                }
            }
        }
    }

    func revealInFinder(_ path: String) {
        let url = URL(fileURLWithPath: path)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }
}
