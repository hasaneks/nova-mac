import SwiftUI

struct HealthSettingsView: View {
    @Bindable var store: AppStore
    @State private var draft: HealthEndpointDraft?
    @State private var permissionTask: Task<Void, Never>?
    @State private var requestingPermission = false
    @State private var permissionRevision = UUID()

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    channelToggle("routine.notification", symbol: "bell", path: \.notificationEnabled)
                    channelToggle("routine.notch", symbol: "capsule", path: \.notchEnabled)
                    channelToggle("routine.sound", symbol: "speaker.wave.2", path: \.soundEnabled)
                    Spacer(minLength: 0)
                }
                if store.document.healthAlerts.notificationEnabled {
                    NotificationPermissionRow(store: store, deliveryFailed: store.healthNotifications.deliveryFailed)
                }
            }
            Section {
                HStack {
                    Label(L("health.endpoints"), systemImage: "waveform.path.ecg")
                    Spacer()
                    Button { store.refreshHealth() } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel(L("action.refresh"))
                    Button { draft = HealthEndpointDraft() } label: { Label(L("health.add"), systemImage: "plus") }
                        .disabled(!store.canAddHealthEndpoint).help(store.healthEndpointAddHelp)
                }
                if store.document.healthEndpoints.isEmpty {
                    Text(L("health.empty")).foregroundStyle(.secondary)
                }
                ForEach(store.document.healthEndpoints) { endpoint in
                    HStack(spacing: 12) {
                        HealthStatusIndicator(state: store.health.states[endpoint.id]?.state ?? .unknown)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(endpoint.name).lineLimit(1)
                            if store.health.states[endpoint.id]?.state == .credentialsUnavailable {
                                Text(L("health.state.credentialsUnavailable")).font(.caption).foregroundStyle(.orange).lineLimit(1)
                            } else if store.health.states[endpoint.id]?.state == .connectionBlocked {
                                Text(L("health.state.connectionBlocked")).font(.caption).foregroundStyle(.orange).lineLimit(1)
                            }
                        }
                        Spacer()
                        Toggle(L("health.enabled"), isOn: Binding(get: {
                            store.document.healthEndpoints.first { $0.id == endpoint.id }?.enabled ?? false
                        }, set: { enabled in
                            guard var copy = store.document.healthEndpoints.first(where: { $0.id == endpoint.id }) else { return }
                            copy.enabled = enabled
                            _ = store.saveHealthEndpoint(copy)
                        }))
                        .labelsHidden().toggleStyle(.nova)
                        .accessibilityLabel(endpoint.name + ", " + L("health.enabled"))
                        Button { draft = HealthEndpointDraft(endpoint) } label: { Image(systemName: "pencil") }
                            .accessibilityLabel(endpoint.name + ", " + L("action.edit"))
                        Button(role: .destructive) { store.removeHealthEndpoint(endpoint.id) } label: { Image(systemName: "trash") }
                            .accessibilityLabel(endpoint.name + ", " + L("action.delete"))
                    }
                }
            }
        }
        .formStyle(.grouped)
        .environment(\.locale, store.locale)
        .sheet(item: $draft) { value in
            HealthEndpointEditor(draft: value, store: store)
        }
        .onDisappear { cancelPermissionTask() }
        .onChange(of: store.document.healthAlerts.notificationEnabled) { _, enabled in
            if !enabled { cancelPermissionTask() }
        }
    }

    private func channelToggle(_ key: String, symbol: String, path: WritableKeyPath<HealthAlertPreferences, Bool>) -> some View {
        Toggle(isOn: Binding(get: { store.document.healthAlerts[keyPath: path] }, set: { enabled in
            var value = store.document.healthAlerts
            value[keyPath: path] = enabled
            store.updateHealthAlertPreferences(value)
        })) { Label(L(key), systemImage: symbol) }
            .toggleStyle(.button).accessibilityLabel(L(key))
    }
    private func cancelPermissionTask() {
        permissionRevision = UUID(); permissionTask?.cancel(); permissionTask = nil; requestingPermission = false
    }
}

private struct HealthEndpointDraft: Identifiable {
    var id = UUID()
    var name = ""
    var url = ""
    var method: HealthMethod = .get
    var minimumStatus = 200
    var maximumStatus = 299
    var interval = 60
    var timeout = 10
    var enabled = true
    var headers: [HealthHeaderDraft] = []
    init() {}
    init(_ endpoint: HealthEndpoint) {
        id = endpoint.id; name = endpoint.name; url = endpoint.url.absoluteString
        method = endpoint.method; minimumStatus = endpoint.expectedStatusMin
        maximumStatus = endpoint.expectedStatusMax; interval = Int(endpoint.interval)
        timeout = Int(endpoint.timeout); enabled = endpoint.enabled
        headers = endpoint.headers.map { HealthHeaderDraft(name: $0.name, existingCredentialID: $0.id) }
    }
    mutating func clearSecrets() {
        for index in headers.indices { headers[index].newValue = "" }
    }
    func prepared() throws -> (endpoint: HealthEndpoint, replacementValues: [UUID: String]) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let urlText = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 100, let url = URL(string: urlText) else { throw HealthDraftError.invalid }
        var references: [HealthHeaderReference] = []
        var replacementValues: [UUID: String] = [:]
        for header in headers {
            let headerName = header.name.trimmingCharacters(in: .whitespacesAndNewlines)
            try HealthHeaderValidation.validateName(headerName)
            let reference: UUID
            if header.newValue.isEmpty {
                guard let existing = header.existingCredentialID else { throw HealthDraftError.invalid }
                reference = existing
            } else {
                try HealthHeaderValidation.validateValue(header.newValue)
                reference = UUID()
                replacementValues[reference] = header.newValue
            }
            references.append(HealthHeaderReference(id: reference, name: headerName))
        }
        let endpoint = HealthEndpoint(id: id, name: name, url: url, method: method,
            expectedStatusMin: minimumStatus, expectedStatusMax: maximumStatus,
            timeout: Double(timeout), interval: Double(interval), enabled: enabled, headers: references)
        try endpoint.validate()
        return (endpoint, replacementValues)
    }
}

/// Never persisted: SecureField input only, with an optional existing opaque reference.
private struct HealthHeaderDraft: Identifiable {
    var id = UUID()
    var name = ""
    var newValue = ""
    var existingCredentialID: UUID?
}
private enum HealthDraftError: Error { case invalid }

private struct HealthEndpointEditor: View {
    @State var draft: HealthEndpointDraft
    @Bindable var store: AppStore
    @State private var invalid = false
    @State private var saveFailed = false
    @State private var saving = false
    @State private var saveTask: Task<Void, Never>?
    @State private var saveRevision = UUID()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label(L("health.endpoint"), systemImage: "waveform.path.ecg").font(.headline)
                Spacer()
            }.padding(20)
            Form {
                Section {
                    TextField(L("health.name"), text: $draft.name)
                    TextField(L("health.url"), text: $draft.url)
                        .autocorrectionDisabled()
                    Picker(L("health.method"), selection: $draft.method) {
                        ForEach(HealthMethod.allCases, id: \.self) { method in Text(method.rawValue).tag(method) }
                    }
                }
                Section(L("health.expectedStatus")) {
                    numberRow("health.statusMin", value: $draft.minimumStatus, range: 100...599)
                    numberRow("health.statusMax", value: $draft.maximumStatus, range: 100...599)
                }
                Section {
                    numberRow("health.interval", value: $draft.interval, range: 5...86400)
                    numberRow("health.timeout", value: $draft.timeout, range: 1...120)
                }
                Section {
                    ForEach($draft.headers) { $header in
                        let headerName = header.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        let headerIndex = (draft.headers.firstIndex { $0.id == header.id } ?? 0) + 1
                        HStack(spacing: 8) {
                            TextField(L("health.header.name"), text: $header.name)
                                .autocorrectionDisabled().frame(width: 140)
                                .accessibilityLabel(L("health.header.name"))
                            SecureField(L(header.existingCredentialID == nil ? "health.header.secret" : "health.header.keepSecret"), text: $header.newValue)
                                .autocorrectionDisabled().privacySensitive()
                                .accessibilityLabel(L(header.existingCredentialID == nil ? "health.header.secret" : "health.header.keepSecret"))
                            Button(role: .destructive) { draft.headers.removeAll { $0.id == header.id } } label: {
                                Image(systemName: "minus.circle")
                            }.accessibilityLabel(L("action.delete") + " " + (headerName.isEmpty ? L("health.header.name") + " \(headerIndex)" : headerName))
                        }
                    }
                    Button { draft.headers.append(HealthHeaderDraft()) } label: {
                        Label(L("health.header.add"), systemImage: "plus")
                    }.disabled(draft.headers.count >= HealthHeaderValidation.maximumHeaders)
                } header: { Label(L("health.headers"), systemImage: "lock") }
            }.formStyle(.grouped).disabled(saving)
            HStack {
                if invalid || saveFailed {
                    Label(L(invalid ? "health.invalid" : "health.credentials.failed"), systemImage: "exclamationmark.circle")
                        .foregroundStyle(.red).font(.caption)
                }
                if saving { ProgressView().controlSize(.small) }
                Spacer()
                Button(L("action.cancel")) { cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("action.save")) { save() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(saving)
            }.padding(20)
        }.frame(width: 540, height: 540).environment(\.locale, store.locale)
            .onDisappear { cancel() }
    }

    private func numberRow(_ key: String, value: Binding<Int>, range: ClosedRange<Int>) -> some View {
        HStack {
            Text(L(key)); Spacer()
            TextField("", value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = min(range.upperBound, max(range.lowerBound, $0)) }), format: .number.locale(store.locale))
                .textFieldStyle(.roundedBorder).frame(width: 76).accessibilityLabel(L(key))
            Stepper(value: value, in: range) { EmptyView() }.labelsHidden().fixedSize().accessibilityLabel(L(key))
        }
    }
    private func save() {
        guard !saving else { return }
        let prepared: (endpoint: HealthEndpoint, replacementValues: [UUID: String])
        do { prepared = try draft.prepared() } catch { invalid = true; saveFailed = false; return }
        invalid = false; saveFailed = false; saving = true
        let token = UUID(); saveRevision = token
        saveTask = Task { @MainActor in
            let saved = await store.saveHealthEndpointWithCredentials(prepared.endpoint, replacementValues: prepared.replacementValues)
            guard !Task.isCancelled, saveRevision == token else { return }
            saveTask = nil; saving = false
            if saved { draft.clearSecrets(); dismiss() }
            else { saveFailed = true }
        }
    }
    private func cancel() {
        saveRevision = UUID(); saveTask?.cancel(); saveTask = nil; saving = false
        draft.clearSecrets()
    }
}

struct HealthStatusIndicator: View {
    var state: HealthState
    var body: some View {
        Image(systemName: symbol)
            .foregroundStyle(color).font(.system(size: 14, weight: .semibold))
            .accessibilityLabel(L(state.localizationKey))
            .help(L(state.localizationKey))
    }
    var symbol: String {
        switch state {
        case .unknown: "questionmark.circle"
        case .healthy: "checkmark.circle.fill"
        case .down: "exclamationmark.circle.fill"
        case .paused: "pause.circle"
        case .networkUnavailable: "wifi.slash"
        case .credentialsUnavailable: "lock.circle"
        case .connectionBlocked: "lock.shield"
        }
    }
    private var color: Color {
        switch state {
        case .healthy: .green
        case .down: .red
        case .networkUnavailable, .credentialsUnavailable, .connectionBlocked: .orange
        case .unknown, .paused: .secondary
        }
    }
}
