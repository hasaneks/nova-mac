import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Metrics tab settings: per service a switch, its identifier, a write-only secret and Test.
/// A saved secret is never shown again; only "•••• saved" and Remove.
struct RevenueSettingsSection: View {
    @Bindable var store: AppStore
    private var metrics: MetricsStore { MetricsStore.shared }

    /// Scroll target of the section (nil) or of one service's rows.
    static func rowID(_ kind: MetricsProviderKind?) -> String { "metrics." + (kind?.rawValue ?? "section") }

    var body: some View {
        Section(L("notch.content.revenue")) {
            ForEach(MetricsProviderKind.allCases, id: \.self) { kind in
                MetricsProviderRows(kind: kind)
            }
            if metrics.enabledProviders.contains(where: { $0.category == .revenue }) {
                Toggle(isOn: Binding(get: { metrics.settings.newSaleMoments },
                                     set: { value in metrics.updateSettings { $0.newSaleMoments = value } })) {
                    Label(L("revenue.newSaleMoments"), systemImage: "bell.badge")
                }
                .toggleStyle(.nova)
            }
        }
        .id(Self.rowID(nil))
        .onAppear { metrics.loadKeyStateIfNeeded() }
    }
}

private struct MetricsProviderRows: View {
    let kind: MetricsProviderKind
    @State private var draft = ""
    @State private var saving = false
    @State private var rejected = false
    @State private var saveFailed = false
    /// Nil until the user toggles it: open while the service is on but not connected, or when the notch asked for it.
    @State private var guideOpen: Bool?
    private var metrics: MetricsStore { MetricsStore.shared }
    private var navigation: MetricsSetupNavigation { MetricsSetupNavigation.shared }

    var body: some View {
        let settings = metrics.settings[kind]
        Toggle(isOn: Binding(get: { settings.enabled }, set: { value in metrics.updateSettings { $0[kind].enabled = value } })) {
            Label { Text(kind.displayName) } icon: { MetricsGlyph(kind: kind).frame(width: 16, height: 16).foregroundStyle(.primary) }
        }
        .toggleStyle(.nova)
        .id(RevenueSettingsSection.rowID(kind))
        .onAppear { if navigation.consumeGuide(for: kind) { guideOpen = true } }
        .onChange(of: navigation.requestID) { _, _ in if navigation.consumeGuide(for: kind) { guideOpen = true } }
        setupGuide(enabled: settings.enabled)
        if settings.enabled {
            if kind == .railway { railwayTokenKindRow }
            if showsProjectField { projectRow(settings.projectID) }
            if kind == .googleAnalytics { breakdownRow }
            if kind == .adapty { adaptyBasisRow; adaptyTimeZoneRow }
            keyRow
            testRow
            if kind == .railway {
                Toggle(isOn: Binding(get: { metrics.settings.deployMoments },
                                     set: { value in metrics.updateSettings { $0.deployMoments = value } })) {
                    Label(L("deploy.moments"), systemImage: "bell.badge")
                }
                .toggleStyle(.nova)
            }
        }
    }

    // MARK: Guide

    /// Numbered steps and direct links to the official pages; collapsed once the service is connected.
    @ViewBuilder private func setupGuide(enabled: Bool) -> some View {
        let open = guideOpen ?? (enabled && !metrics.isConfigured(kind))
        let tokenKind = metrics.settings.railwayTokenKind
        DisclosureGroup(isExpanded: Binding(get: { open }, set: { guideOpen = $0 })) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(MetricsSetupGuide.steps(for: kind, railwayTokenKind: tokenKind).enumerated()), id: \.offset) { index, key in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(index + 1)").font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.secondary)
                            .frame(width: 14, alignment: .trailing)
                        Text(L(key)).font(.callout).textSelection(.enabled)
                    }
                    .accessibilityElement(children: .combine)
                }
                HStack(spacing: 8) {
                    ForEach(MetricsSetupGuide.links(for: kind, railwayTokenKind: tokenKind), id: \.url) { link in
                        Link(destination: link.url) {
                            Label(L(link.titleKey), systemImage: "arrow.up.right.square")
                        }
                        .buttonStyle(.bordered).controlSize(.small)
                        .help(link.url.host() ?? "")
                    }
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 2)
        } label: {
            Label(L("setup.howTo"), systemImage: "list.number").foregroundStyle(.secondary)
        }
    }

    // MARK: Adapty

    private var adaptyBasisRow: some View {
        Picker(selection: Binding(get: { metrics.settings.adaptyRevenueBasis },
                                  set: { value in metrics.updateSettings { $0.adaptyRevenueBasis = value } })) {
            ForEach(RevenueBasis.allCases, id: \.self) { basis in
                Text(L("revenue.basis." + basis.rawValue)).tag(basis)
            }
        } label: {
            Label(L("revenue.basis"), systemImage: "dollarsign.circle")
        }
    }

    /// Adapty cuts days in the app's Reporting timezone; matching it here makes "today" the dashboard's today.
    private var adaptyTimeZoneRow: some View {
        Picker(selection: Binding(get: { metrics.settings.adaptyTimeZone },
                                  set: { value in metrics.updateSettings { $0.adaptyTimeZone = value } })) {
            Text(L("revenue.timeZone.mac") + " · " + TimeZone.current.identifier).tag("")
            Divider()
            ForEach(TimeZone.knownTimeZoneIdentifiers, id: \.self) { identifier in
                Text(identifier).tag(identifier)
            }
        } label: {
            Label(L("revenue.timeZone"), systemImage: "globe")
        }
    }

    private var showsProjectField: Bool {
        switch kind.projectIDRequirement {
        case .none: false
        case .required: true
        case .optional: !(kind == .railway && metrics.settings.railwayTokenKind == .project)
        }
    }

    // MARK: Identifier

    private var projectLabel: (title: String, symbol: String, prompt: String) {
        switch kind {
        case .googleAnalytics: (L("analytics.propertyID"), "number", "123456789")
        case .railway: (L("revenue.projectID"), "number", L("deploy.allProjects"))
        default: (L("revenue.projectID"), "number", "proj1ab2c3d4")
        }
    }

    @ViewBuilder private func projectRow(_ value: String) -> some View {
        let label = projectLabel
        TextField(text: Binding(get: { metrics.settings[kind].projectID }, set: { value in
            var trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            // GA4 shows the property as "properties/123456789" in some places.
            if kind == .googleAnalytics, trimmed.hasPrefix("properties/") { trimmed.removeFirst("properties/".count) }
            metrics.updateSettings { $0[kind].projectID = trimmed }
        }), prompt: Text(label.prompt)) {
            Label(label.title, systemImage: label.symbol)
        }
        .textContentType(.none)
        .autocorrectionDisabled()
        if !value.isEmpty && !MetricsCredentialValidation.isValidProjectID(value, for: kind) {
            Label(L("revenue.projectID.invalid"), systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange).font(.caption)
        }
    }

    private var breakdownRow: some View {
        Picker(selection: Binding(get: { metrics.settings.analyticsBreakdown },
                                  set: { value in metrics.updateSettings { $0.analyticsBreakdown = value } })) {
            ForEach(AnalyticsBreakdown.allCases, id: \.self) { breakdown in
                Text(L("analytics.breakdown." + breakdown.rawValue)).tag(breakdown)
            }
        } label: {
            Label(L("analytics.top"), systemImage: "list.number")
        }
    }

    private var railwayTokenKindRow: some View {
        Picker(selection: Binding(get: { metrics.settings.railwayTokenKind },
                                  set: { value in metrics.updateSettings { $0.railwayTokenKind = value } })) {
            ForEach(RailwayTokenKind.allCases, id: \.self) { tokenKind in
                Text(L("deploy.token." + tokenKind.rawValue)).tag(tokenKind)
            }
        } label: {
            Label(L("deploy.tokenKind"), systemImage: "person.badge.key")
        }
    }

    // MARK: Secret

    @ViewBuilder private var keyRow: some View {
        if metrics.keySaved[kind] == true {
            LabeledContent {
                Button(L("revenue.key.remove"), role: .destructive) { Task { await metrics.removeKey(for: kind) } }
            } label: {
                Label(L("revenue.key.saved"), systemImage: "key.fill")
            }
        } else {
            if kind == .googleAnalytics {
                // A key file is multi-line JSON: picked from disk or pasted, never typed into a field.
                LabeledContent {
                    HStack {
                        Button(L("analytics.key.choose"), action: chooseKeyFile).disabled(saving)
                        Button(L("analytics.key.paste"), action: pasteKey).disabled(saving)
                    }
                } label: {
                    Label(L("analytics.key"), systemImage: "key")
                }
            } else {
                HStack {
                    SecureField(text: $draft, prompt: Text(keyPrompt)) {
                        Label(L(kind == .railway ? "deploy.token" : "revenue.key"), systemImage: "key")
                    }
                    .onChange(of: draft) { rejected = false; saveFailed = false }
                    .onSubmit { save(draft) }
                    Button(L("action.save")) { save(draft) }
                        .disabled(saving || draft.isEmpty)
                }
            }
            if rejected {
                Label(L(kind == .googleAnalytics ? "analytics.key.invalid" : "revenue.key.invalid"),
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange).font(.caption)
            } else if saveFailed {
                Label(L("revenue.key.saveFailed"), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange).font(.caption)
            }
        }
    }

    private var keyPrompt: String {
        switch kind {
        case .revenueCat: "sk_…"
        case .adapty: "secret_live_…"
        default: "••••••••-••••-••••"
        }
    }

    private var testRow: some View {
        LabeledContent {
            Button(L("revenue.test")) { Task { await metrics.test(kind) } }
                .disabled(!metrics.isConfigured(kind) || metrics.testResults[kind] == .running)
        } label: {
            switch metrics.testResults[kind] {
            case .running?: ProgressView().controlSize(.small)
            case .connected?: Label(L("provider.ready"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .locked?: Label(L("revenue.keychainLocked"), systemImage: "lock.fill").foregroundStyle(.orange)
            case .failed(let failure)?:
                Label(RevenueText.failure(failure), systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            case nil: Label(L("revenue.connection"), systemImage: "antenna.radiowaves.left.and.right")
            }
        }
    }

    // MARK: Saving

    private func chooseKeyFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // Key files are a few KB; anything larger is not one.
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= GoogleServiceAccount.maximumBytes,
              let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else {
            rejected = true
            return
        }
        save(text)
    }

    private func pasteKey() {
        save(NSPasteboard.general.string(forType: .string) ?? "")
    }

    private func save(_ input: String) {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        rejected = false; saveFailed = false
        guard !saving, !value.isEmpty else { rejected = !value.isEmpty || kind == .googleAnalytics; return }
        let valid = kind == .googleAnalytics ? GoogleServiceAccount.parse(value) != nil
            : MetricsCredentialValidation.isValidKey(value, for: kind)
        guard valid else { rejected = true; return }
        saving = true
        Task {
            let result = await metrics.saveKey(value, for: kind)
            saving = false
            switch result {
            case .saved: draft = ""
            case .invalid: rejected = true
            case .failed: saveFailed = true
            }
        }
    }
}
