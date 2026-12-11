import SwiftUI

struct ContentView: View {
    @StateObject private var vm = MacCleanViewModel()

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 220, ideal: 245, max: 290)
        } detail: {
            VStack(spacing: 0) {
                diskHeaderCard
                    .padding(.horizontal, 18)
                    .padding(.top, 14)
                    .padding(.bottom, 10)

                if let banner = vm.statusBanner {
                    statusBannerView(banner)
                        .padding(.horizontal, 18)
                        .padding(.bottom, 8)
                }

                if !vm.tccBlockedPaths.isEmpty {
                    tccBannerView
                        .padding(.horizontal, 18)
                        .padding(.bottom, 8)
                }

                Divider()

                itemListView

                Divider()

                bottomActionBar
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .searchable(text: $vm.searchText, prompt: "Search folder, app, or path...")
        .frame(minWidth: 940, minHeight: 620)
        .alert("Quit Google Chrome?", isPresented: $vm.showChromePrompt) {
            Button("Quit Chrome & Continue", role: .destructive) {
                vm.quitChromeAndConfirm()
            }
            Button("Skip Chrome Items") {
                vm.skipChromeAndConfirm()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Chrome is currently running. Quitting Chrome gracefully ensures its caches and IndexedDB are cleaned cleanly without corrupting active tabs.")
        }
        .sheet(isPresented: $vm.showConfirmSheet) {
            ConfirmCleanSheet(vm: vm)
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        List(selection: $vm.filter) {
            Section("Recommendations") {
                sidebarRow(
                    title: "All Storage",
                    icon: "internaldrive.fill",
                    tint: .primary,
                    bytes: vm.items.reduce(0) { $0 + $1.sizeBytes },
                    filter: .all
                )
                ForEach(SafetyLevel.allCases) { level in
                    sidebarRow(
                        title: level.rawValue,
                        icon: safetyIcon(level),
                        tint: safetyColor(level),
                        bytes: vm.totalBytes(for: level),
                        filter: .safety(level)
                    )
                }
            }

            Section("Categories") {
                ForEach(ItemCategory.allCases) { cat in
                    let bytes = vm.totalBytes(for: cat)
                    if bytes > 0 {
                        sidebarRow(
                            title: cat.rawValue,
                            icon: cat.iconName,
                            tint: .secondary,
                            bytes: bytes,
                            filter: .category(cat)
                        )
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func sidebarRow(
        title: String,
        icon: String,
        tint: Color,
        bytes: Int64,
        filter: SidebarFilter
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(tint)
                .frame(width: 18)
            Text(title)
                .lineLimit(1)
            Spacer()
            Text(formatBytes(bytes))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .tag(filter)
    }

    // MARK: - Disk Header Card

    private var diskHeaderCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Macintosh HD (Data Volume)")
                        .font(.headline)
                    if vm.summary.totalBytes > 0 {
                        Text("\(formatBytes(vm.summary.usedBytes)) used of \(formatBytes(vm.summary.totalBytes))  •  \(formatBytes(vm.summary.freeBytes)) available")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Scanning storage...")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                HStack(spacing: 8) {
                    Button {
                        vm.selectAllSafe()
                    } label: {
                        Label("Select All Safe", systemImage: "checkmark.circle.fill")
                    }
                    .disabled(vm.isScanning || vm.isCleaning)

                    Button("Deselect All") {
                        vm.deselectAll()
                    }
                    .disabled(vm.selectedItems.isEmpty || vm.isCleaning)

                    Button {
                        vm.rescan()
                    } label: {
                        if vm.isScanning {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Label("Rescan", systemImage: "arrow.clockwise")
                        }
                    }
                    .disabled(vm.isScanning || vm.isCleaning)
                }
            }

            segmentedStorageBar

            HStack(spacing: 16) {
                legendDot(color: .green, label: "Safe to Clean (\(formatBytes(vm.totalBytes(for: .safe))))")
                legendDot(color: .orange, label: "Optional / Review (\(formatBytes(vm.totalBytes(for: .optional))))")
                legendDot(color: .blue, label: "Important / Keep (\(formatBytes(vm.totalBytes(for: .important))))")
                Spacer()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var segmentedStorageBar: some View {
        GeometryReader { geo in
            let total = max(Double(vm.summary.totalBytes), 1)
            let safeW = max(0, Double(vm.totalBytes(for: .safe)) / total * geo.size.width)
            let optW = max(0, Double(vm.totalBytes(for: .optional)) / total * geo.size.width)
            let impW = max(0, Double(vm.totalBytes(for: .important)) / total * geo.size.width)
            let usedTotalW = vm.summary.usedFraction * geo.size.width
            let otherW = max(0, usedTotalW - safeW - optW - impW)

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
                HStack(spacing: 1) {
                    if safeW > 0 { Rectangle().fill(Color.green).frame(width: safeW) }
                    if optW > 0 { Rectangle().fill(Color.orange).frame(width: optW) }
                    if impW > 0 { Rectangle().fill(Color.blue).frame(width: impW) }
                    if otherW > 0 { Rectangle().fill(Color.gray.opacity(0.55)).frame(width: otherW) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
        }
        .frame(height: 10)
    }

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(label)
        }
    }

    // MARK: - Banners

    private func statusBannerView(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.seal.fill")
                .foregroundStyle(.green)
            Text(text)
                .font(.subheadline)
            Spacer()
            Button("Dismiss") {
                vm.statusBanner = nil
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .font(.caption)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.green.opacity(0.12)))
    }

    private var tccBannerView: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.shield.fill")
                .foregroundStyle(.orange)
            Text("Some folders require macOS Privacy permission to scan: \(vm.tccBlockedPaths.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: ", "))")
                .font(.caption)
            Spacer()
            Button("Grant Full Disk Access") {
                vm.openFullDiskAccessSettings()
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
    }

    // MARK: - Item List

    private var itemListView: some View {
        Group {
            if vm.isScanning && vm.items.isEmpty {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Scanning disk breakdown...")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if vm.filteredItems.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("No matching items in this view")
                        .font(.headline)
                    Text("Try selecting \"All Storage\" or clearing your search filter.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(vm.filteredItems) { item in
                    StorageItemRow(
                        item: item,
                        onToggle: { vm.toggleSelection(for: item.id) },
                        onReveal: { vm.revealInFinder(item.path) }
                    )
                    .listRowInsets(EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14))
                }
                .listStyle(.inset)
            }
        }
    }

    // MARK: - Bottom Bar

    private var bottomActionBar: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Selected: \(vm.selectedItems.count) item(s)  •  \(formatBytes(vm.selectedBytes))")
                    .font(.headline.monospacedDigit())
                Text(vm.filter.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Toggle("Move to Trash (instead of permanent delete)", isOn: $vm.moveToTrash)
                .toggleStyle(.checkbox)
                .font(.subheadline)

            Button {
                vm.requestClean()
            } label: {
                if vm.isCleaning {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Cleaning...")
                    }
                } else {
                    Label("Clean Selected", systemImage: "trash")
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(vm.selectedItems.contains(where: { $0.safety == .optional }) ? .orange : .red)
            .disabled(vm.selectedItems.isEmpty || vm.isCleaning || vm.isScanning)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    // MARK: - Styling Helpers

    private func safetyColor(_ level: SafetyLevel) -> Color {
        switch level {
        case .safe: return .green
        case .optional: return .orange
        case .important: return .blue
        }
    }

    private func safetyIcon(_ level: SafetyLevel) -> String {
        switch level {
        case .safe: return "checkmark.shield.fill"
        case .optional: return "exclamationmark.triangle.fill"
        case .important: return "lock.fill"
        }
    }
}

struct StorageItemRow: View {
    let item: StorageItem
    let onToggle: () -> Void
    let onReveal: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: onToggle) {
                if item.action.isCleanable {
                    Image(systemName: item.isSelected ? "checkmark.square.fill" : "square")
                        .font(.title3)
                        .foregroundStyle(item.isSelected ? Color.accentColor : Color.secondary)
                } else {
                    Image(systemName: "lock.circle")
                        .font(.title3)
                        .foregroundStyle(.secondary.opacity(0.6))
                }
            }
            .buttonStyle(.plain)
            .disabled(!item.action.isCleanable)
            .padding(.top, 2)

            Image(systemName: item.category.iconName)
                .font(.title3)
                .foregroundStyle(badgeColor)
                .frame(width: 24)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(item.name)
                        .font(.headline)
                        .lineLimit(1)

                    Text(item.safety.rawValue)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(badgeColor.opacity(0.15)))
                        .foregroundStyle(badgeColor)

                    if item.action.requiresAdmin {
                        Text("Admin")
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.secondary.opacity(0.15)))
                            .foregroundStyle(.secondary)
                    }
                }

                Text(item.path)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text("\(item.recommendation) \(item.impactNote)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 10)

            VStack(alignment: .trailing, spacing: 6) {
                Text(formatBytes(item.sizeBytes))
                    .font(.headline.monospacedDigit())

                Button(action: onReveal) {
                    Label("Finder", systemImage: "folder")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture {
            if item.action.isCleanable {
                onToggle()
            }
        }
    }

    private var badgeColor: Color {
        switch item.safety {
        case .safe: return .green
        case .optional: return .orange
        case .important: return .blue
        }
    }
}

struct ConfirmCleanSheet: View {
    @ObservedObject var vm: MacCleanViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title2)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Confirm Cleanup")
                        .font(.title3.bold())
                    Text("Selected \(vm.selectedItems.count) item(s) totaling \(formatBytes(vm.selectedBytes))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            List(vm.selectedItems) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.subheadline.weight(.medium))
                        Text(item.safety.rawValue)
                            .font(.caption2)
                            .foregroundStyle(item.safety == .safe ? .green : .orange)
                    }
                    Spacer()
                    Text(formatBytes(item.sizeBytes))
                        .font(.subheadline.monospacedDigit())
                }
            }
            .frame(minHeight: 200, maxHeight: 320)

            HStack {
                Text(vm.moveToTrash ? "User items will be moved to Trash." : "Selected items will be deleted permanently.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") {
                    vm.showConfirmSheet = false
                }
                Button("Delete Now", role: .destructive) {
                    vm.executeClean()
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
            }
        }
        .padding(20)
        .frame(width: 540)
    }
}
