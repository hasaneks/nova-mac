import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings › Storage: the startup disk at a glance, cleanable folders with a selective move to the Trash,
/// and folders the user handles in Finder. Nothing is scanned until the user asks.
struct StorageSettingsView: View {
    @Bindable var scanner: StorageScanner
    @Bindable var appStore: AppStore
    @State private var expanded: Set<CleanupCategory>
    /// Items the user unticked; every other listed item is selected.
    @State private var excluded: [CleanupCategory: Set<CleanupItem.ID>]
    @State private var pendingTrash: CleanupCategory?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(scanner: StorageScanner, appStore: AppStore,
         initiallyExpanded: Set<CleanupCategory> = [], initiallyExcluded: [CleanupCategory: Set<CleanupItem.ID>] = [:]) {
        self.scanner = scanner
        self.appStore = appStore
        _expanded = State(initialValue: initiallyExpanded)
        _excluded = State(initialValue: initiallyExcluded)
    }

    private var theme: Theme { appStore.mode.theme }
    private var accent: Color { appStore.sceneAppearance.accent.color }
    private var spring: Animation? { reduceMotion ? nil : .smooth(duration: 0.32) }
    private var cleanable: [CleanupCategory] { CleanupCategory.allCases.filter { CleanupRule.rule(for: $0).isCleanable } }
    private var viewOnly: [CleanupCategory] { CleanupCategory.allCases.filter { !CleanupRule.rule(for: $0).isCleanable } }
    /// The largest listed category, the full width of each row's size bar.
    private var largest: Int64 {
        CleanupCategory.allCases.map { scanner.result(for: $0) }.filter { $0.status == .scanned }.map(\.totalSize).max() ?? 0
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                StorageOverviewCard(scanner: scanner, theme: theme, accent: accent).novaRiseIn(0)
                if let outcome = scanner.lastOutcome {
                    StorageOutcomeBanner(outcome: outcome) { scanner.dismissOutcome() }
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                section(L("storage.section.cleanable"), categories: cleanable).novaRiseIn(1)
                section(L("storage.section.viewOnly"), categories: viewOnly).novaRiseIn(2)
            }
            .padding(.horizontal, 28).padding(.top, 14).padding(.bottom, 28)
            .animation(spring, value: scanner.lastOutcome)
        }
        .environment(\.locale, appStore.locale)
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { pendingTrash != nil }, set: { if !$0 { pendingTrash = nil } }),
                            titleVisibility: .visible, presenting: pendingTrash) { category in
            Button(L("storage.moveToTrash"), role: .destructive) {
                scanner.moveToTrash(category, items: selection(category))
            }
            Button(L("action.cancel"), role: .cancel) {}
        }
        .onAppear { scanner.refreshDisk() }
    }

    private func section(_ title: String, categories: [CleanupCategory]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .accessibilityAddTraits(.isHeader)
            NovaCard(theme: theme, padding: 0) {
                ForEach(Array(categories.enumerated()), id: \.element) { index, category in
                    if index > 0 {
                        Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5).padding(.leading, 60)
                    }
                    StorageCategoryCard(scanner: scanner, category: category, accent: accent,
                                        largest: largest, isExpanded: expandedBinding(category),
                                        excluded: excludedBinding(category)) { pendingTrash = category }
                }
            }
        }
    }

    private func expandedBinding(_ category: CleanupCategory) -> Binding<Bool> {
        Binding(get: { expanded.contains(category) }, set: { open in
            withAnimation(spring) { if open { expanded.insert(category) } else { expanded.remove(category) } }
        })
    }

    private func excludedBinding(_ category: CleanupCategory) -> Binding<Set<CleanupItem.ID>> {
        Binding(get: { excluded[category] ?? [] }, set: { excluded[category] = $0 })
    }

    private func selection(_ category: CleanupCategory) -> Set<CleanupItem.ID> {
        Set(scanner.result(for: category).items.map(\.id)).subtracting(excluded[category] ?? [])
    }

    private var confirmTitle: String {
        guard let pendingTrash else { return "" }
        let ids = selection(pendingTrash)
        let result = scanner.result(for: pendingTrash)
        return String(format: L("storage.confirm.title"), result.items(in: ids).count, StorageText.bytes(result.size(of: ids)))
    }
}

// MARK: - Overview

/// One slice of the usage bar: a category, the rest of used space, or free space.
private struct StorageSegment: Identifiable, Equatable {
    enum Kind: Hashable { case category(CleanupCategory), other, free }
    var kind: Kind
    var name: String
    var bytes: Int64
    var color: Color
    var id: Kind { kind }

    @MainActor static func all(_ breakdown: StorageBreakdown) -> [StorageSegment] {
        breakdown.shares.map { .init(kind: .category($0.category), name: StorageText.name($0.category), bytes: $0.bytes,
                                     color: StorageText.color($0.category)) }
            + [.init(kind: .other, name: L(breakdown.shares.isEmpty ? "storage.used" : "storage.other"), bytes: breakdown.other,
                     color: StorageText.otherColor),
               .init(kind: .free, name: L("storage.freeSpace"), bytes: breakdown.free, color: StorageText.freeColor)]
    }
}

/// The startup disk as System Settings draws it: the volume, free space in large type, one usage bar split
/// by category and an aligned legend. Hovering a slice or its legend entry singles it out.
private struct StorageOverviewCard: View {
    @Bindable var scanner: StorageScanner
    var theme: Theme
    var accent: Color
    @State private var hovered: StorageSegment.Kind?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var breakdown: StorageBreakdown? { scanner.breakdown }
    private var segments: [StorageSegment] { breakdown.map(StorageSegment.all) ?? [] }

    var body: some View {
        NovaCard(theme: theme, padding: 18) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 12) {
                    NovaIconTile(symbol: "internaldrive.fill", color: .gray, size: 36)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(scanner.diskName ?? L("storage.title")).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        if let disk = scanner.disk {
                            Text(String(format: L("storage.usedOf"), StorageText.bytes(disk.usedBytes), StorageText.bytes(disk.totalBytes)))
                                .font(.system(size: 11.5, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 12)
                    scanButton
                }
                HStack(alignment: .lastTextBaseline, spacing: 10) {
                    freeHeadline
                    Spacer(minLength: 12)
                    status
                }
                .padding(.top, 16)
                if let breakdown {
                    StorageUsageBar(segments: segments, breakdown: breakdown, hovered: $hovered)
                        .frame(height: 22).padding(.top, 12)
                        .animation(reduceMotion ? nil : .smooth(duration: 0.45), value: breakdown)
                    legend.padding(.top, 14)
                }
            }
        }
    }

    @ViewBuilder private var freeHeadline: some View {
        if let disk = scanner.disk {
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Text(StorageText.bytes(disk.freeBytes))
                    .font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(disk.isLow ? Color.orange : Color.primary)
                    .contentTransition(.numericText())
                Text(L("storage.freeSuffix")).font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            .accessibilityElement(children: .combine)
        } else {
            Text(verbatim: "—").font(.system(size: 30, weight: .semibold, design: .rounded)).foregroundStyle(.tertiary)
        }
    }

    @ViewBuilder private var status: some View {
        if scanner.isScanning {
            HStack(spacing: 8) {
                Text(scanningLine)
                    .font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
                ProgressView(value: Double(scanner.scannedCount), total: Double(CleanupCategory.allCases.count))
                    .progressViewStyle(.linear).controlSize(.small).tint(accent).frame(width: 120)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(L("storage.scanning"))
        } else if scanner.hasScanned {
            StoragePill(symbol: "sparkles", title: L("storage.reclaimable"), value: StorageText.bytes(scanner.reclaimable), color: .green)
        } else if let last = scanner.lastReclaimable {
            StoragePill(symbol: "clock.arrow.circlepath", title: L("storage.lastScan"), value: StorageText.bytes(last), color: .secondary)
        }
    }

    /// The categories being read and how many entries the scan has looked at: "Caches · 18,432 files".
    private var scanningLine: String {
        let names = CleanupCategory.allCases.filter(scanner.activeCategories.contains).map(StorageText.name)
        var parts = [names.isEmpty ? L("storage.scanning") : names.joined(separator: ", ")]
        if scanner.scannedFiles > 0 {
            parts.append(String(format: L("storage.filesScanned"),
                                scanner.scannedFiles.formatted(.number.locale(Localization.shared.locale))))
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var scanButton: some View {
        if scanner.isScanning {
            Button { scanner.cancelScan() } label: { Label(L("storage.stop"), systemImage: "stop.fill") }
        } else if scanner.hasScanned {
            Button { scanner.scan() } label: { Label(L("storage.rescan"), systemImage: "arrow.clockwise") }
                .disabled(scanner.trashingCategory != nil)
        } else {
            Button { scanner.scan() } label: { Label(L("storage.scan"), systemImage: "magnifyingglass") }
                .buttonStyle(.novaProminent(accent, large: false))
        }
    }

    /// Compact columns: swatch and name, the size beneath in bold.
    private var legend: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 128), spacing: 16, alignment: .leading)], alignment: .leading, spacing: 12) {
            ForEach(segments) { segment in
                let dimmed = hovered != nil && hovered != segment.kind
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(segment.color)
                            .overlay(RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .strokeBorder(Color.primary.opacity(segment.kind == .free ? 0.2 : 0), lineWidth: 0.5))
                            .frame(width: 9, height: 9).accessibilityHidden(true)
                        Text(segment.name).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.tail)
                    }
                    Text(StorageText.bytes(segment.bytes)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                        .padding(.leading, 15)
                }
                .opacity(dimmed ? 0.4 : 1)
                .contentShape(Rectangle())
                .onHover { inside in hovered = inside ? segment.kind : (hovered == segment.kind ? nil : hovered) }
                .accessibilityElement(children: .combine)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hovered)
    }
}

/// Small capsule with an icon, a caption and a value.
private struct StoragePill: View {
    var symbol: String
    var title: String
    var value: String
    var color: Color
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(color).accessibilityHidden(true)
            Text(title).foregroundStyle(.secondary)
            Text(value).monospacedDigit().fontWeight(.semibold)
        }
        .font(.system(size: 11.5, weight: .medium))
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(Capsule().fill(color.opacity(0.12)))
        .accessibilityElement(children: .combine)
    }
}

/// One rounded bar: used slices side by side with hairline gaps, free space as the quiet remainder.
/// The hovered slice keeps its color and the rest fade, with its name and size in a small tag above.
private struct StorageUsageBar: View {
    var segments: [StorageSegment]
    var breakdown: StorageBreakdown
    @Binding var hovered: StorageSegment.Kind?
    private let gap: CGFloat = 2
    private let minimum: CGFloat = 3

    var body: some View {
        GeometryReader { proxy in
            let widths = widths(in: proxy.size.width)
            HStack(spacing: gap) {
                ForEach(Array(segments.enumerated()), id: \.element.id) { index, segment in
                    let dimmed = hovered != nil && hovered != segment.kind
                    Rectangle()
                        .fill(segment.kind == .free ? AnyShapeStyle(segment.color)
                              : AnyShapeStyle(LinearGradient(colors: [segment.color.mix(with: .white, by: 0.12), segment.color],
                                                             startPoint: .top, endPoint: .bottom)))
                        .frame(width: widths[index])
                        .opacity(dimmed ? 0.3 : 1)
                        .contentShape(Rectangle())
                        .onHover { inside in hovered = inside ? segment.kind : (hovered == segment.kind ? nil : hovered) }
                        .help(segment.name + " · " + StorageText.bytes(segment.bytes))
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .leading)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5))
        }
        .animation(.easeOut(duration: 0.15), value: hovered)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("storage.title"))
        .accessibilityValue(segments.map { $0.name + " " + StorageText.bytes($0.bytes) }.joined(separator: ", "))
    }

    /// Proportional widths; slivers keep a visible minimum and free space absorbs the difference.
    private func widths(in total: CGFloat) -> [CGFloat] {
        let shown = segments.filter { $0.bytes > 0 }
        let available = max(0, total - gap * CGFloat(max(0, segments.count - 1)))
        var widths = segments.map { $0.bytes > 0 ? max(minimum, available * CGFloat(breakdown.fraction($0.bytes))) : 0 }
        if let free = segments.firstIndex(where: { $0.kind == .free }), !shown.isEmpty {
            let others = widths.enumerated().filter { $0.offset != free }.map(\.element).reduce(0, +)
            widths[free] = max(0, available - others)
        }
        return widths
    }
}

// MARK: - Categories

private struct StorageCategoryCard: View {
    @Bindable var scanner: StorageScanner
    var category: CleanupCategory
    var accent: Color
    var largest: Int64
    @Binding var isExpanded: Bool
    @Binding var excluded: Set<CleanupItem.ID>
    var requestTrash: () -> Void
    @State private var showsAll = false
    @State private var listHeight: CGFloat = 0
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let previewCount = 10
    private var result: CleanupCategoryResult { scanner.result(for: category) }
    private var rule: CleanupRule { CleanupRule.rule(for: category) }
    private var expandable: Bool { rule.action != .displayOnly && result.status == .scanned && !result.items.isEmpty }
    private var selected: Set<CleanupItem.ID> { Set(result.items.map(\.id)).subtracting(excluded) }

    var body: some View {
        VStack(spacing: 0) {
            if expandable {
                Button { isExpanded.toggle() } label: {
                    header.contentShape(Rectangle())
                        .background(Color.primary.opacity(hovering && !isExpanded ? 0.035 : 0))
                }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .accessibilityValue(L(isExpanded ? "storage.expanded" : "storage.collapsed"))
                // The list stays laid out at its natural height; the row opens by revealing it, so the card
                // and the rows below glide instead of jumping, and nothing slides over the header.
                itemList
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
                    .offset(y: isExpanded || reduceMotion ? 0 : -10)
                    .opacity(isExpanded ? 1 : 0)
                    .frame(height: isExpanded ? listHeight : 0, alignment: .top)
                    .clipped()
                    .allowsHitTesting(isExpanded)
                    .accessibilityHidden(!isExpanded)
            } else {
                header
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            NovaIconTile(symbol: StorageText.symbol(category), color: StorageText.color(category), size: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(StorageText.name(category)).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if result.status == .scanned && result.isPartial { StoragePartialBadge() }
                }
                subtitle.font(.system(size: 11.5, weight: .medium)).lineLimit(1)
            }
            .layoutPriority(1)
            Spacer(minLength: 12)
            trailing
            if expandable {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 14)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        // Rows with their own button keep it reachable on its own.
        .accessibilityElement(children: expandable ? .combine : .contain)
    }

    @ViewBuilder private var subtitle: some View {
        switch result.status {
        case .notScanned: Text(criteria ?? L("storage.notScanned")).foregroundStyle(.secondary)
        case .scanning: Text(L("storage.scanning")).foregroundStyle(.secondary)
        case .missing: Text(L("storage.missing")).foregroundStyle(.tertiary)
        case .noAccess: Text(L("storage.noAccess")).foregroundStyle(.orange)
        case .waitingForAccess: Text(L("storage.waitingAccess")).foregroundStyle(.orange)
        case .scanned where result.items.isEmpty: Text(L("storage.clean")).foregroundStyle(.secondary)
        case .scanned:
            Text(([String(format: L("storage.items"), result.items.count)] + (criteria.map { [$0] } ?? [])).joined(separator: " · "))
                .foregroundStyle(.secondary)
        }
    }

    /// The rule's thresholds in short form: "30+ days · 50 MB+".
    private var criteria: String? {
        var parts: [String] = []
        if let days = rule.minimumAgeDays { parts.append(String(format: L("storage.age"), days)) }
        if let size = rule.minimumSize { parts.append(StorageText.bytes(size) + "+") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @ViewBuilder private var trailing: some View {
        switch result.status {
        case .notScanned, .missing:
            Text(verbatim: "—").font(.system(size: 13, weight: .medium)).foregroundStyle(.tertiary).accessibilityHidden(true)
        case .scanning:
            ProgressView().controlSize(.small).accessibilityLabel(L("storage.scanning"))
        case .noAccess:
            Button { StorageText.openFullDiskAccess() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "lock.fill").font(.system(size: 10.5, weight: .bold)).foregroundStyle(.orange)
                    Text(L("storage.fullDiskAccess"))
                }
            }
        case .waitingForAccess:
            HStack(spacing: 10) {
                Button { scanner.retry(category) } label: { Label(L("storage.retry"), systemImage: "arrow.clockwise") }
                    .disabled(scanner.isScanning)
                Button { StorageText.openFilesAndFolders() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "lock.fill").font(.system(size: 10.5, weight: .bold)).foregroundStyle(.orange)
                        Text(L("storage.openPrivacy"))
                    }
                }
            }
        case .scanned:
            HStack(spacing: 12) {
                if scanner.trashingCategory == category {
                    ProgressView().controlSize(.small).accessibilityLabel(L("storage.moveToTrash"))
                }
                sizeColumn
                if rule.action == .displayOnly {
                    Button { StorageText.reveal(category) } label: {
                        Label(L("storage.openInFinder"), systemImage: "arrow.up.forward")
                    }
                }
            }
        }
    }

    private var sizeColumn: some View {
        VStack(alignment: .trailing, spacing: 5) {
            Text(StorageText.bytes(result.totalSize)).font(.system(size: 13.5, weight: .semibold)).monospacedDigit()
            Capsule().fill(Color.primary.opacity(0.08)).frame(width: 64, height: 4)
                .overlay(alignment: .leading) {
                    Capsule().fill(StorageText.color(category))
                        .frame(width: largest > 0 && result.totalSize > 0 ? max(4, 64 * Double(result.totalSize) / Double(largest)) : 0)
                }
                .accessibilityHidden(true)
        }
    }

    // MARK: Items

    private var itemList: some View {
        let items = showsAll ? result.items : Array(result.items.prefix(Self.previewCount))
        return VStack(alignment: .leading, spacing: 2) {
            Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 0.5).padding(.bottom, 6).padding(.trailing, -14)
            ForEach(items) { item in
                StorageItemRow(item: item, selectable: rule.isCleanable, isSelected: Binding(
                    get: { !excluded.contains(item.id) },
                    set: { if $0 { excluded.remove(item.id) } else { excluded.insert(item.id) } }))
            }
            if result.items.count > Self.previewCount {
                Button { withAnimation(reduceMotion ? nil : .smooth(duration: 0.32)) { showsAll.toggle() } } label: {
                    Text(showsAll ? L("storage.showLess") : String(format: L("storage.showAll"), result.items.count))
                }
                .buttonStyle(.novaPlain(accent))
                .padding(.leading, -6)
            }
            if rule.isCleanable { footer.padding(.top, 8) }
        }
        .padding(.leading, 52).padding(.trailing, 14).padding(.bottom, 12)
    }

    private var footer: some View {
        let ids = selected
        let allSelected = ids.count == result.items.count
        return HStack(spacing: 10) {
            Button { excluded = allSelected ? Set(result.items.map(\.id)) : [] } label: {
                Text(L(allSelected ? "storage.selectNone" : "storage.selectAll"))
            }
            .buttonStyle(.novaPlain(accent))
            .padding(.leading, -6)
            Spacer(minLength: 8)
            Text(String(format: L("storage.selected"), result.items(in: ids).count, StorageText.bytes(result.size(of: ids))))
                .font(.system(size: 11.5, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
            Button { requestTrash() } label: { Label(L("storage.moveToTrash"), systemImage: "trash") }
                .buttonStyle(.novaProminent(.red, large: false))
                .disabled(ids.isEmpty || !scanner.canMoveToTrash(category))
        }
    }
}

private struct StoragePartialBadge: View {
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 8.5, weight: .bold))
            Text(L("storage.partialShort"))
        }
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(.orange)
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(Capsule().fill(Color.orange.opacity(0.14)))
        .help(L("storage.partial"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("storage.partial"))
    }
}

private struct StorageItemRow: View {
    var item: CleanupItem
    var selectable: Bool
    @Binding var isSelected: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 9) {
            if selectable {
                Toggle(item.name, isOn: $isSelected).toggleStyle(.checkbox).labelsHidden()
            }
            Image(nsImage: StorageText.icon(item.url)).resizable().interpolation(.high)
                .frame(width: 18, height: 18).accessibilityHidden(true)
            Text(item.name).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(selectable && !isSelected ? .secondary : .primary)
            if item.isPartial { StoragePartialBadge() }
            Spacer(minLength: 12)
            if let date = item.date {
                Text(date, format: .dateTime.day().month(.abbreviated).year())
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).fixedSize()
            }
            Text(StorageText.bytes(item.size)).font(.system(size: 12, weight: .medium)).monospacedDigit()
                .frame(minWidth: 62, alignment: .trailing)
            Button { NSWorkspace.shared.activateFileViewerSelecting([item.url]) } label: {
                Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.borderless)
            .opacity(hovering ? 1 : 0)
            .help(L("storage.reveal"))
            .accessibilityLabel(L("storage.reveal") + ", " + item.name)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(hovering ? 0.05 : 0)))
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: L("storage.reveal")) { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
    }
}

// MARK: - Outcome

/// The last move to the Trash: what moved, what did not, and a way to the Trash.
private struct StorageOutcomeBanner: View {
    var outcome: StorageScanner.TrashOutcome
    var dismiss: () -> Void
    private var color: Color { outcome.moved > 0 ? .green : .orange }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: outcome.moved > 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 16, weight: .semibold)).foregroundStyle(color).accessibilityHidden(true)
            HStack(spacing: 8) {
                if outcome.moved > 0 {
                    Text(String(format: L("storage.result.movedBytes"), outcome.moved, StorageText.bytes(outcome.bytes)))
                        .monospacedDigit()
                }
                if outcome.failed > 0 {
                    Text(String(format: L("storage.result.failed"), outcome.failed)).foregroundStyle(.orange)
                }
            }
            .font(.system(size: 12.5, weight: .semibold))
            .lineLimit(1)
            Spacer(minLength: 8)
            Button { StorageText.reveal(.trash) } label: { Label(L("storage.openTrash"), systemImage: "arrow.up.forward") }
            Button(action: dismiss) { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                .buttonStyle(.borderless).foregroundStyle(.secondary)
                .accessibilityLabel(L("action.close"))
        }
        .padding(.leading, 14).padding(.trailing, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(color.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(color.opacity(0.25), lineWidth: 0.75))
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Text and actions

@MainActor enum StorageText {
    static func bytes(_ value: Int64) -> String {
        max(0, value).formatted(.byteCount(style: .file).locale(Localization.shared.locale))
    }

    static func name(_ category: CleanupCategory) -> String { L("storage.category." + category.rawValue) }

    static func symbol(_ category: CleanupCategory) -> String {
        switch category {
        case .trash: "trash.fill"
        case .oldDownloads: "arrow.down"
        case .userCaches: "shippingbox.fill"
        case .xcodeDerivedData: "hammer.fill"
        case .xcodeArchives: "archivebox.fill"
        case .developerCaches: "terminal.fill"
        case .largeFiles: "doc.fill"
        case .iosBackups: "iphone"
        }
    }

    static func color(_ category: CleanupCategory) -> Color {
        switch category {
        case .trash: .gray
        case .oldDownloads: .blue
        case .userCaches: .purple
        case .xcodeDerivedData: .indigo
        case .xcodeArchives: .teal
        case .developerCaches: .pink
        case .largeFiles: .orange
        case .iosBackups: .green
        }
    }

    /// Used space outside the listed categories.
    static let otherColor = Color(nsColor: .systemGray).opacity(0.55)
    /// Free space: the bar's quiet remainder.
    static let freeColor = Color.primary.opacity(0.07)

    private static var icons: [String: NSImage] = [:]

    /// Finder's icon for a listed item, cached per path for the page's lifetime.
    static func icon(_ url: URL) -> NSImage {
        if let cached = icons[url.path] { return cached }
        // A file gone since the scan shows its type's icon.
        let image = FileManager.default.fileExists(atPath: url.path)
            ? NSWorkspace.shared.icon(forFile: url.path)
            : NSWorkspace.shared.icon(for: UTType(filenameExtension: url.pathExtension) ?? .data)
        if icons.count > 500 { icons.removeAll() }
        icons[url.path] = image
        return image
    }

    /// View-only categories open their folder; the user handles them in Finder.
    static func reveal(_ category: CleanupCategory) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard let root = CleanupRule.rule(for: category).rootURLs(home: home).first else { return }
        NSWorkspace.shared.open(root)
    }

    static func openFilesAndFolders() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") else { return }
        NSWorkspace.shared.open(url)
    }

    static func openFullDiskAccess() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") else { return }
        NSWorkspace.shared.open(url)
    }
}
