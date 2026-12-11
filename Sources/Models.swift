import Foundation

enum SafetyLevel: String, CaseIterable, Identifiable, Hashable {
    case safe = "Safe to Clean"
    case optional = "Optional / Review"
    case important = "Important / Keep"

    var id: String { rawValue }

    var sortOrder: Int {
        switch self {
        case .safe: return 0
        case .optional: return 1
        case .important: return 2
        }
    }

    var badgeSummary: String {
        switch self {
        case .safe:
            return "100% safe cache or obsolete file. Apps recreate it automatically if needed."
        case .optional:
            return "Large optional data (models, VMs, project deps, or large downloads). Review before deleting."
        case .important:
            return "Active app, runtime, or core system data. Recommended to keep."
        }
    }
}

enum ItemCategory: String, CaseIterable, Identifiable, Hashable {
    case browsers = "Browsers"
    case xcode = "Xcode & iOS"
    case android = "Android & Mobile"
    case aiModels = "AI Models"
    case vmsDocker = "VMs & Docker"
    case packageCaches = "Package Caches"
    case ideAppCaches = "IDE & App Caches"
    case projectDeps = "Project Deps"
    case largeFiles = "Large Files"
    case systemTrash = "System & Trash"
    case applications = "Applications"

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .browsers: return "globe"
        case .xcode: return "hammer.fill"
        case .android: return "smartphone"
        case .aiModels: return "cpu"
        case .vmsDocker: return "shippingbox.fill"
        case .packageCaches: return "archivebox.fill"
        case .ideAppCaches: return "wrench.and.screwdriver.fill"
        case .projectDeps: return "folder.badge.gearshape"
        case .largeFiles: return "doc.richtext.fill"
        case .systemTrash: return "trash.fill"
        case .applications: return "square.grid.2x2.fill"
        }
    }
}

enum CleanAction: Hashable {
    case removeItem(path: String, requiresAdmin: Bool)
    case removeChildren(path: String, requiresAdmin: Bool)
    case shellCommand(command: String, description: String)
    case emptyTrash
    case inspectOnly(reason: String)

    var isCleanable: Bool {
        if case .inspectOnly = self { return false }
        return true
    }

    var requiresAdmin: Bool {
        switch self {
        case .removeItem(_, let admin), .removeChildren(_, let admin):
            return admin
        default:
            return false
        }
    }
}

struct StorageItem: Identifiable, Hashable {
    let id: UUID
    let name: String
    let path: String
    let category: ItemCategory
    let safety: SafetyLevel
    let recommendation: String
    let impactNote: String
    let sizeBytes: Int64
    let action: CleanAction
    let requiresChromeQuit: Bool
    var isSelected: Bool

    init(
        id: UUID = UUID(),
        name: String,
        path: String,
        category: ItemCategory,
        safety: SafetyLevel,
        recommendation: String,
        impactNote: String,
        sizeBytes: Int64,
        action: CleanAction,
        requiresChromeQuit: Bool = false,
        isSelected: Bool = false
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.category = category
        self.safety = safety
        self.recommendation = recommendation
        self.impactNote = impactNote
        self.sizeBytes = sizeBytes
        self.action = action
        self.requiresChromeQuit = requiresChromeQuit
        self.isSelected = isSelected
    }
}

struct DiskSummary: Sendable {
    let totalBytes: Int64
    let usedBytes: Int64
    let freeBytes: Int64

    var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(usedBytes) / Double(totalBytes)))
    }
}

func formatBytes(_ bytes: Int64) -> String {
    let formatter = ByteCountFormatter()
    formatter.allowedUnits = [.useGB, .useMB, .useKB]
    formatter.countStyle = .file
    formatter.includesUnit = true
    return formatter.string(fromByteCount: bytes)
}
