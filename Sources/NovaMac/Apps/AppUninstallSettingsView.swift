import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings › Apps: pick an installed app, see the files it left in the Library folders and move the
/// app with the chosen files to the Trash. Dropping an app on the page selects it.
struct AppUninstallSettingsView: View {
    @Bindable var scanner: AppUninstallScanner
    var theme: Theme
    var accent: Color
    @State private var query = ""
    @State private var confirming = false
    /// Read when the confirmation opens, never in the body.
    @State private var quitsFirst = false
    @State private var dropTargeted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(scanner: AppUninstallScanner, theme: Theme = .system, accent: Color = .accentColor) {
        self.scanner = scanner
        self.theme = theme
        self.accent = accent
    }

    private var spring: Animation? { reduceMotion ? nil : .smooth(duration: 0.32) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                AppUninstallHeader(scanner: scanner, theme: theme, accent: accent, query: $query).novaRiseIn(0)
                if let report = scanner.lastReport {
                    AppUninstallReportBanner(report: report) { scanner.dismissReport() }
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                if let app = scanner.selectedApp {
                    AppUninstallDetail(scanner: scanner, app: app, theme: theme, accent: accent) {
                        quitsFirst = scanner.isSelectedAppRunning
                        confirming = true
                    }
                    .novaRiseIn(1)
                } else {
                    AppUninstallList(scanner: scanner, theme: theme, query: query).novaRiseIn(1)
                }
            }
            .padding(.horizontal, 28).padding(.top, 14).padding(.bottom, 28)
            .animation(spring, value: scanner.selectedApp?.url)
            .animation(spring, value: scanner.lastReport)
        }
        .environment(\.locale, Localization.shared.locale)
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(accent, lineWidth: 2)
                    .padding(8).allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: { $0.isFileURL && $0.pathExtension.lowercased() == "app" }) else { return false }
            query = ""
            scanner.select(droppedURL: url)
            return true
        } isTargeted: { dropTargeted = $0 }
        .confirmationDialog(confirmTitle, isPresented: $confirming, titleVisibility: .visible) {
            Button(L(quitsFirst ? "apps.quitAndTrash" : "apps.moveToTrash"), role: .destructive) { scanner.uninstall() }
            Button(L("action.cancel"), role: .cancel) {}
        }
        .onAppear { scanner.loadIfNeeded() }
    }

    private var confirmTitle: String {
        String(format: L("apps.confirm.title"), scanner.selectedCount, AppUninstallText.bytes(scanner.selectedSize))
    }
}

// MARK: - Header

private struct AppUninstallHeader: View {
    @Bindable var scanner: AppUninstallScanner
    var theme: Theme
    var accent: Color
    @Binding var query: String

    var body: some View {
        NovaCard(theme: theme, padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    NovaIconTile(symbol: "square.grid.2x2.fill", color: .blue, size: 36)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L("apps.title")).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        Group {
                            if scanner.listStatus == .loaded {
                                Text(String(format: L("apps.count"), scanner.apps.count))
                            } else {
                                Text(L("apps.loading"))
                            }
                        }
                        .font(.system(size: 11.5, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 12)
                    accessBadge
                    Button { scanner.reload() } label: { Label(L("apps.refresh"), systemImage: "arrow.clockwise") }
                        .labelStyle(.iconOnly)
                        .help(L("apps.refresh"))
                        .disabled(scanner.listStatus == .loading || scanner.isUninstalling)
                }
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField(L("apps.searchField"), text: $query)
                        .textFieldStyle(.plain)
                        .accessibilityLabel(L("apps.searchField"))
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.borderless).foregroundStyle(.tertiary)
                            .accessibilityLabel(L("apps.clearSearch"))
                    }
                }
                .font(.system(size: 13))
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.06)))
                .onSubmit {
                    if scanner.selectedApp == nil, let first = AppUninstallList.filter(scanner.apps, query).first { scanner.select(first) }
                }
                .onChange(of: query) { _, text in
                    if !text.isEmpty, scanner.selectedApp != nil, !scanner.isUninstalling { scanner.select(nil) }
                }
            }
        }
    }

    @ViewBuilder private var accessBadge: some View {
        switch scanner.fullDiskAccess {
        case .granted:
            Label(L("apps.fullDiskAccess.on"), systemImage: "checkmark.shield.fill")
                .font(.system(size: 11.5, weight: .medium)).foregroundStyle(.green)
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(Capsule().fill(Color.green.opacity(0.12)))
        case .denied, .unknown:
            Button { FullDiskAccess.openSettings() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "lock.fill").font(.system(size: 10.5, weight: .bold)).foregroundStyle(.orange)
                    Text(L("apps.fullDiskAccess"))
                }
            }
            .help(L("apps.fullDiskAccess.help"))
        }
    }
}

// MARK: - List

private struct AppUninstallList: View {
    @Bindable var scanner: AppUninstallScanner
    var theme: Theme
    var query: String

    static func filter(_ apps: [UninstallApp], _ query: String) -> [UninstallApp] {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return apps }
        return apps.filter { $0.name.localizedCaseInsensitiveContains(text) || $0.bundleID.localizedCaseInsensitiveContains(text) }
    }

    var body: some View {
        let apps = Self.filter(scanner.apps, query)
        NovaCard(theme: theme, padding: 0) {
            if scanner.listStatus != .loaded {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L("apps.loading")).font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 28)
                .accessibilityElement(children: .combine)
            } else if apps.isEmpty {
                Label(L(query.isEmpty ? "apps.empty" : "apps.noResults"), systemImage: query.isEmpty ? "square.dashed" : "magnifyingglass")
                    .font(.system(size: 12.5, weight: .medium)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).padding(.vertical, 28)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(apps.enumerated()), id: \.element.id) { index, app in
                        if index > 0 {
                            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5).padding(.leading, 52)
                        }
                        AppUninstallRow(app: app, size: scanner.appSizes[app.url]) { scanner.select(app) }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }
}

private struct AppUninstallRow: View {
    var app: UninstallApp
    var size: Int64?
    var open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                Image(nsImage: AppUninstallText.icon(app.url)).resizable().interpolation(.high)
                    .frame(width: 28, height: 28).accessibilityHidden(true)
                Text(app.name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 12)
                if let size {
                    Text(AppUninstallText.bytes(size)).font(.system(size: 12, weight: .medium)).monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14).padding(.vertical, 7)
            .contentShape(Rectangle())
            .background(Color.primary.opacity(hovering ? 0.04 : 0))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(app.name)
        .accessibilityValue(size.map(AppUninstallText.bytes) ?? "")
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Detail

private struct AppUninstallDetail: View {
    @Bindable var scanner: AppUninstallScanner
    var app: UninstallApp
    var theme: Theme
    var accent: Color
    var requestTrash: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            NovaCard(theme: theme, padding: 0) {
                header
                Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5).padding(.leading, 60)
                AppUninstallItemRow(url: app.url, name: app.name, size: scanner.appSizes[app.url], isPartial: false,
                                    badge: nil, isSelected: binding(app.url))
                    .padding(.horizontal, 14).padding(.vertical, 6)
            }
            switch scanner.leftoverStatus {
            case .scanning, .idle:
                NovaCard(theme: theme, padding: 0) {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(L("apps.searching")).font(.system(size: 12.5)).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 24)
                    .accessibilityElement(children: .combine)
                }
            case .scanned:
                leftoverSection
                if !scanner.unreadableRoots.isEmpty { noAccessSection }
            }
            footer
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button { scanner.select(nil) } label: { Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold)) }
                .buttonStyle(.borderless)
                .disabled(scanner.isUninstalling)
                .accessibilityLabel(L("apps.back"))
                .help(L("apps.back"))
            Image(nsImage: AppUninstallText.icon(app.url)).resizable().interpolation(.high)
                .frame(width: 36, height: 36).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text(verbatim: app.bundleID).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            }
            Spacer(minLength: 12)
            Button { NSWorkspace.shared.activateFileViewerSelecting([app.url]) } label: {
                Label(L("apps.reveal"), systemImage: "magnifyingglass")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
    }

    @ViewBuilder private var leftoverSection: some View {
        let groups = scanner.groups
        VStack(alignment: .leading, spacing: 8) {
            Text(L("apps.leftovers")).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.secondary)
                .padding(.horizontal, 8).accessibilityAddTraits(.isHeader)
            NovaCard(theme: theme, padding: 0) {
                if groups.isEmpty {
                    Label(L("apps.noLeftovers"), systemImage: "checkmark.circle")
                        .font(.system(size: 12.5, weight: .medium)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity).padding(.vertical, 22)
                } else {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(groups.enumerated()), id: \.element.category) { index, group in
                            if index > 0 { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5) }
                            Text(AppUninstallText.name(group.category)).font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.secondary).padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 2)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(group.items) { item in
                                AppUninstallItemRow(url: item.url, name: item.name, size: item.size, isPartial: item.isPartial,
                                                    badge: badge(for: item), isSelected: binding(item.url))
                            }
                            .padding(.horizontal, 14)
                        }
                    }
                    .padding(.bottom, 8)
                }
            }
        }
    }

    private func badge(for item: Leftover) -> AppUninstallItemRow.Badge? {
        if item.requiresAdmin { return .admin }
        if item.confidence == .name { return .byName }
        return nil
    }

    /// Folders that exist but could not be listed: never shown as empty.
    private var noAccessSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("apps.noAccess")).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.orange)
                .padding(.horizontal, 8).accessibilityAddTraits(.isHeader)
            NovaCard(theme: theme, padding: 0) {
                ForEach(Array(scanner.unreadableRoots.enumerated()), id: \.offset) { index, root in
                    if index > 0 { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5).padding(.leading, 40) }
                    HStack(spacing: 10) {
                        Image(systemName: "lock.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(.orange)
                            .frame(width: 18).accessibilityHidden(true)
                        Text(AppUninstallText.path(root)).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 12)
                        if let url = root.url(home: FileManager.default.homeDirectoryForCurrentUser) {
                            Button { NSWorkspace.shared.open(url) } label: { Label(L("apps.openInFinder"), systemImage: "arrow.up.forward") }
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .accessibilityElement(children: .contain)
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if scanner.isUninstalling {
                ProgressView().controlSize(.small).accessibilityLabel(L("apps.moveToTrash"))
            }
            Spacer(minLength: 8)
            Text(String(format: L("apps.selected"), scanner.selectedCount, AppUninstallText.bytes(scanner.selectedSize)))
                .font(.system(size: 11.5, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
            Button(action: requestTrash) { Label(L("apps.moveToTrash"), systemImage: "trash") }
                .buttonStyle(.novaProminent(.red, large: false))
                .disabled(scanner.selectedCount == 0 || scanner.isUninstalling || scanner.leftoverStatus != .scanned)
        }
        .padding(.horizontal, 8)
    }

    private func binding(_ url: URL) -> Binding<Bool> {
        Binding(get: { scanner.selection.contains(url) }, set: { on in
            if on { scanner.selection.insert(url) } else { scanner.selection.remove(url) }
        })
    }
}

private struct AppUninstallItemRow: View {
    enum Badge { case admin, byName }

    var url: URL
    var name: String
    var size: Int64?
    var isPartial: Bool
    var badge: Badge?
    @Binding var isSelected: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 9) {
            Toggle(name, isOn: $isSelected).toggleStyle(.checkbox).labelsHidden()
            Image(nsImage: AppUninstallText.icon(url)).resizable().interpolation(.high)
                .frame(width: 18, height: 18).accessibilityHidden(true)
            Text(name).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(isSelected ? .primary : .secondary)
            if let badge { badgeView(badge) }
            Spacer(minLength: 12)
            Text(size.map { AppUninstallText.bytes($0) + (isPartial ? "+" : "") } ?? "—")
                .font(.system(size: 12, weight: .medium)).monospacedDigit()
                .foregroundStyle(size == nil ? .tertiary : .primary)
                .frame(minWidth: 62, alignment: .trailing)
            Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: {
                Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.borderless)
            .opacity(hovering ? 1 : 0)
            .help(L("apps.reveal"))
            .accessibilityLabel(L("apps.reveal") + ", " + name)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(hovering ? 0.05 : 0)))
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: L("apps.reveal")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    private func badgeView(_ badge: Badge) -> some View {
        let (symbol, key, color): (String, String, Color) = switch badge {
        case .admin: ("lock.fill", "apps.badge.admin", .orange)
        case .byName: ("textformat", "apps.badge.byName", .secondary)
        }
        return HStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 8.5, weight: .bold))
            Text(L(key))
        }
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(color)
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(Capsule().fill(color.opacity(0.14)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L(key))
    }
}

// MARK: - Report

private struct AppUninstallReportBanner: View {
    var report: UninstallReport
    var dismiss: () -> Void
    private var trashed: Int { report.count(.trashed) }
    private var failed: Int { report.count(.failed) }
    private var skipped: Int { report.count(.skipped) }
    private var color: Color { trashed > 0 && failed == 0 && skipped == 0 ? .green : .orange }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: color == .green ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 16, weight: .semibold)).foregroundStyle(color).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(report.appName).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                HStack(spacing: 8) {
                    if trashed > 0 {
                        Text(String(format: L("apps.result.trashed"), trashed, AppUninstallText.bytes(report.trashedBytes)))
                    }
                    if failed > 0 { Text(String(format: L("apps.result.failed"), failed)).foregroundStyle(.orange) }
                    if skipped > 0 { Text(String(format: L("apps.result.skipped"), skipped)).foregroundStyle(.secondary) }
                }
                .font(.system(size: 11.5, weight: .medium)).monospacedDigit().lineLimit(1)
            }
            Spacer(minLength: 8)
            Button { AppUninstallText.openTrash() } label: { Label(L("apps.openTrash"), systemImage: "arrow.up.forward") }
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

// MARK: - Text and icons

@MainActor enum AppUninstallText {
    static func bytes(_ value: Int64) -> String {
        max(0, value).formatted(.byteCount(style: .file).locale(Localization.shared.locale))
    }

    static func name(_ category: LeftoverCategory) -> String { L("apps.category." + category.rawValue) }

    /// The folder as the user knows it: "~/Library/Containers", "/Library/LaunchDaemons".
    static func path(_ root: LeftoverRoot) -> String {
        (root.isSystem ? "/" : "~/") + root.components.joined(separator: "/")
    }

    private static var icons: [String: NSImage] = [:]

    /// Finder's icon for an app bundle; a type icon for leftovers, so drawing a row never reads inside
    /// another app's container. Cached per path for the app's lifetime.
    static func icon(_ url: URL) -> NSImage {
        if let cached = icons[url.path] { return cached }
        let ext = url.pathExtension.lowercased()
        let image: NSImage
        if ext == "app" {
            image = NSWorkspace.shared.icon(forFile: url.path)
        } else if let type = UTType(filenameExtension: ext), !ext.isEmpty, ext.count <= 12, !ext.contains("-") {
            image = NSWorkspace.shared.icon(for: type)
        } else {
            image = NSWorkspace.shared.icon(for: .folder)
        }
        if icons.count > 800 { icons.removeAll() }
        icons[url.path] = image
        return image
    }

    static func openTrash() {
        NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true))
    }
}
