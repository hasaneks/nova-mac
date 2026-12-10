import AppKit
import SwiftUI

/// Home Assistant's own setup rows inside its manage sheet: how to set up, the address, a write-only token
/// (typed, or pasted from the clipboard after "Create token" opens the profile page), Test and the server's name.
/// A saved token is never shown again; only "•••• saved" and Remove.
struct HomeAssistantSetupRows: View {
    @Bindable var store: AppStore

    @State private var urlDraft = ""
    @State private var urlInvalid = false
    @State private var tokenDraft = ""
    @State private var saving = false
    @State private var tokenRejected = false
    @State private var saveFailed = false
    @State private var guideOpen: Bool?
    /// The clipboard's change count when a pasted token was saved; the clear offer stands while it is unchanged.
    @State private var pastedChange: Int?
    private var home: SmartHomeStore { SmartHomeStore.shared }

    var body: some View {
        Section {
            setupGuide
            urlRow
            tokenRow
            testRow
            statusRow
        }
        .onAppear { urlDraft = home.homeAssistantBaseURL }
        .task(id: home.homeAssistantCanRead) { await home.loadHomeAssistantIfNeeded() }
    }

    // MARK: Guide

    private var setupGuide: some View {
        let open = guideOpen ?? !home.homeAssistantConfigured
        return DisclosureGroup(isExpanded: Binding(get: { open }, set: { guideOpen = $0 })) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(HomeAssistantSetupGuide.steps.enumerated()), id: \.offset) { index, key in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(index + 1)").font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.secondary)
                            .frame(width: 14, alignment: .trailing)
                        Text(L(key)).font(.callout).textSelection(.enabled)
                    }
                    .accessibilityElement(children: .combine)
                }
                Link(destination: HomeAssistantSetupGuide.link.url) {
                    Label(L(HomeAssistantSetupGuide.link.titleKey), systemImage: "arrow.up.right.square")
                }
                .buttonStyle(.bordered).controlSize(.small)
                .help(HomeAssistantSetupGuide.link.url.host() ?? "")
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 2)
        } label: {
            Label(L("setup.howTo"), systemImage: "list.number").foregroundStyle(.secondary)
        }
    }

    // MARK: Connection

    @ViewBuilder private var urlRow: some View {
        HStack {
            TextField(text: $urlDraft, prompt: Text(verbatim: "http://homeassistant.local:8123")) {
                Label(L("health.url"), systemImage: "network")
            }
            .textContentType(.URL)
            .autocorrectionDisabled()
            .onChange(of: urlDraft) { urlInvalid = false }
            .onSubmit(saveURL)
            let draft = urlDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalized: String? = draft.isEmpty ? "" : HomeAssistantAPI.normalizedBaseURL(draft)?.absoluteString
            if normalized != home.homeAssistantBaseURL {
                Button(L("action.save"), action: saveURL)
            }
        }
        if urlInvalid {
            Label(L("home.url.invalid"), systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.caption)
        }
        if !home.homeAssistantConfigured {
            Label(L("home.remote"), systemImage: "globe").font(.caption).foregroundStyle(.secondary)
        }
    }

    /// The typed address when it is valid, else the saved one.
    private var tokenPage: URL? {
        (HomeAssistantAPI.normalizedBaseURL(urlDraft) ?? home.homeAssistant?.baseURL).flatMap(HomeAssistantAPI.tokenPage(base:))
    }

    private func saveURL() {
        if home.setHomeAssistantAddress(urlDraft) { urlDraft = home.homeAssistantBaseURL } else { urlInvalid = true }
    }

    @ViewBuilder private var tokenRow: some View {
        if home.homeAssistantTokenSaved == nil && home.homeAssistantKeychainLocked {
            Label(L("revenue.keychainLocked"), systemImage: "lock.fill").foregroundStyle(.orange)
        } else if home.homeAssistantTokenSaved == true {
            LabeledContent {
                HStack {
                    if pastedChange != nil {
                        Button(L("home.clipboard.clear"), systemImage: "clipboard", action: clearClipboard)
                    }
                    Button(L("revenue.key.remove"), role: .destructive) { pastedChange = nil; Task { await home.removeHomeAssistantToken() } }
                }
            } label: {
                Label(L("revenue.key.saved"), systemImage: "key.fill")
            }
        } else {
            HStack {
                SecureField(text: $tokenDraft, prompt: Text(verbatim: "eyJ…")) {
                    Label(L("deploy.token"), systemImage: "key")
                }
                .onChange(of: tokenDraft) { tokenRejected = false; saveFailed = false }
                .onSubmit(saveToken)
                Button(L("action.save"), action: saveToken).disabled(saving || tokenDraft.isEmpty)
            }
            HStack {
                Button(L("home.token.create"), systemImage: "arrow.up.right.square") {
                    if let tokenPage { NSWorkspace.shared.open(tokenPage) }
                }
                .disabled(tokenPage == nil)
                .help(tokenPage?.absoluteString ?? L("home.url.invalid"))
                Button(L("analytics.key.paste"), systemImage: "doc.on.clipboard", action: pasteToken).disabled(saving)
            }
            .controlSize(.small)
            if tokenRejected {
                Label(L("home.token.invalid"), systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.caption)
            } else if saveFailed {
                Label(L("revenue.key.saveFailed"), systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.caption)
            }
        }
    }

    private func saveToken() {
        let value = tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        tokenRejected = false; saveFailed = false
        guard !saving, !value.isEmpty else { return }
        guard HomeAssistantAPI.isValidToken(value) else { tokenRejected = true; return }
        saving = true
        Task {
            let result = await home.saveHomeAssistantToken(value)
            saving = false
            switch result {
            case .saved: tokenDraft = ""
            case .invalid: tokenRejected = true
            case .failed: saveFailed = true
            }
        }
    }

    /// Reads the clipboard once on the user's click; only a JWT-shaped token is saved.
    private func pasteToken() {
        let pasteboard = NSPasteboard.general
        let change = pasteboard.changeCount
        tokenRejected = false; saveFailed = false
        guard !saving else { return }
        guard let value = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              HomeAssistantAPI.isAccessToken(value) else { tokenRejected = true; return }
        saving = true
        Task {
            let result = await home.saveHomeAssistantToken(value)
            saving = false
            switch result {
            case .saved: tokenDraft = ""; pastedChange = change
            case .invalid: tokenRejected = true
            case .failed: saveFailed = true
            }
        }
    }

    /// Clears the clipboard only if it still holds what was pasted.
    private func clearClipboard() {
        let pasteboard = NSPasteboard.general
        if let pastedChange, pasteboard.changeCount == pastedChange { pasteboard.clearContents() }
        pastedChange = nil
    }

    private var testRow: some View {
        LabeledContent {
            Button(L("revenue.test")) { Task { await home.testHomeAssistant() } }
                .disabled(!home.homeAssistantConfigured || home.homeAssistantStatus.testResult == .running)
        } label: {
            switch home.homeAssistantStatus.testResult {
            case .running?: ProgressView().controlSize(.small)
            case .connected?: Label(L("provider.ready"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .locked?: Label(L("revenue.keychainLocked"), systemImage: "lock.fill").foregroundStyle(.orange)
            case .failed(let failure)?:
                Label(HomeText.failure(failure), systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            case nil:
                if home.homeAssistantAwaitingTest && home.homeAssistantConfigured {
                    Label(L("home.testNewAddress"), systemImage: "exclamationmark.circle.fill").foregroundStyle(.orange)
                } else {
                    Label(L("revenue.connection"), systemImage: "antenna.radiowaves.left.and.right")
                }
            }
        }
    }

    /// Server name, version and entity count once a read succeeded.
    @ViewBuilder private var statusRow: some View {
        let status = home.homeAssistantStatus
        if home.homeAssistantConfigured, status.catalogLoaded, status.failure == nil {
            LabeledContent {
                Text(String(format: L("home.entityCount"), home.homeAssistantCatalog.count)).monospacedDigit().foregroundStyle(.secondary)
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: status.info?.name ?? "Home Assistant").lineLimit(1)
                        if let version = status.info?.version {
                            Text(verbatim: version).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                } icon: {
                    Image(systemName: HomeText.symbol).foregroundStyle(.green)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}
