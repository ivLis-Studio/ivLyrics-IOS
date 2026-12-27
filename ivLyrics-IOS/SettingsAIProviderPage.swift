import SwiftUI

/// Everything about one AI provider: use and place, key and model, tests, and its account if it has one.
struct SettingsAIProviderPage: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    var providerID: String

    var body: some View {
        if let provider = AppSettings.aiProviderById(providerID) {
            let used = settings.aiProviderOrder.filter { settings.aiProviderEnabled[$0] ?? false }
            SettingsPage(.aiProvider(providerID), title: provider.label, subtitle: SettingsAIProviders.description(provider, settings),
                         changes: [used, model.pollinationsConnected, model.pollinationsCanOpenLoginPage, model.pollinationsCanTestToken]) {
                if provider.isLocal {
                    SettingsNote(text: settings.t("local_ai.performance_note")).padding(.top, 16)
                }
                SettingsSection {
                    SettingsProviderUseGroup(name: provider.label, isOn: SettingsAIProviders.enabled(providerID, settings, model),
                                             identifier: "settings.ai.enabled.\(providerID)", used: used, id: providerID) { from, to in
                        SettingsAIProviders.move(used, from, to, settings, model)
                    }
                }
                if provider.isLocal {
                    LocalAISettingsPanel()
                } else if provider.pronunciationOnly {
                    SettingsSection { pronunciationTest }
                } else if !provider.isKeyless {
                    SettingsAIConnection(provider: provider, stored: settings.aiProviderProfiles[providerID])
                }
            }
        }
    }

    private var pronunciationTest: some View {
        SettingsGroup {
            SettingsActionRow(title: settings.t(model.pronunciationLabTesting ? "pollinations.status_testing" : "pollinations.test"),
                              busy: model.pronunciationLabTesting, identifier: "settings.ai.test.\(providerID)") { model.testPronunciationLab() }
                .disabled(model.pronunciationLabTesting)
        }
    }
}

/// Key, model and limits of one provider. What is typed is saved for this provider alone; which provider writes
/// research is chosen on the page with all of them.
private struct SettingsAIConnection: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.openURL) private var openURL
    let provider: AppSettings.Provider
    /// As typed. An address that was deleted stays empty here while the stored one falls back to the default.
    @State private var draft: AppSettings.AIProviderProfile

    init(provider: AppSettings.Provider, stored: AppSettings.AIProviderProfile?) {
        self.provider = provider
        _draft = State(initialValue: stored ?? .defaults(for: provider))
    }

    private func field<Value>(_ keyPath: WritableKeyPath<AppSettings.AIProviderProfile, Value>) -> Binding<Value> {
        Binding(get: { draft[keyPath: keyPath] }, set: { value in
            draft[keyPath: keyPath] = value
            settings.setAIProviderProfile(provider.id, draft)
        })
    }

    /// The model that is asked. The default keeps its saved name until another one is chosen.
    private var modelName: Binding<String> {
        Binding(get: { provider.requestModel(draft.model, baseUrl: draft.baseUrl) }, set: { value in
            guard value != provider.requestModel(draft.model, baseUrl: draft.baseUrl) else { return }
            field(\.model).wrappedValue = value
        })
    }

    /// Another server is asked for the model that this page shows.
    private var address: Binding<String> {
        Binding(get: { draft.baseUrl }, set: { value in
            if !provider.isDefaultModel(draft.model, baseUrl: value) {
                draft.model = provider.requestModel(draft.model, baseUrl: draft.baseUrl)
            }
            field(\.baseUrl).wrappedValue = value
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { sections }
    }

    @ViewBuilder
    private var sections: some View {
        if provider.id == "pollinations" {
            SettingsSection(settings.t("pollinations.account"), detail: settings.t("pollinations.account_desc")) { pollinationsAccount }
        }
        SettingsSection {
            SettingsGroup {
                SettingsStackRow(title: settings.t("field.api_key"), detail: settings.t("field.api_key_desc")) {
                    SettingsKeysField(title: settings.t("field.api_key"), text: field(\.apiKeys), identifier: "settings.ai.key")
                }
                .settingsRow("connection.field.api_key")
                if !provider.translationOnly {
                    SettingsModelRow(model: modelName, configuration: configuration)
                        .settingsRow("connection.field.model")
                    SettingsStackRow(title: settings.t("field.base_url")) {
                        SettingsTextField(title: settings.t("field.base_url"), prompt: provider.defaultBaseUrl, text: address,
                                          kind: .address, identifier: "settings.ai.base_url")
                    }
                    .settingsRow("connection.field.base_url")
                }
            }
        }
        if !provider.translationOnly {
            SettingsSection {
                SettingsGroup {
                    maxTokens
                        .settingsRow("connection.field.max_tokens")
                    SettingsSliderRow(title: settings.t("field.temperature"),
                                      value: field(\.temperature),
                                      range: 0...2, step: 0.05, unit: "", decimals: 2, standard: 0.3, identifier: "settings.ai.temperature")
                        .settingsRow("connection.field.temperature")
                }
            }
        }
        if provider.id == "chatgpt" {
            SettingsSection(settings.t("openai.connections"), detail: settings.t("openai.connections_desc")) { SettingsOpenAIConnections() }
                .settingsRow("connection.openai.connections")
        }
        SettingsSection {
            SettingsGroup {
                SettingsActionRow(title: settings.t(model.aiConnectionTesting ? "pollinations.status_testing" : "pollinations.test"),
                                  busy: model.aiConnectionTesting, identifier: "settings.ai.test.\(provider.id)") { model.testAIConnection(provider.id) }
                    .disabled(model.aiConnectionTesting)
                    .settingsRow("connection.pollinations.test")
                SettingsActionRow(title: settings.t("button.save_regenerate"), detail: settings.t("settings.ai_autosave"),
                                  identifier: "settings.ai.regenerate") { model.saveAiSettingsAndRegenerate() }
                    .settingsRow("connection.button.save_regenerate")
                if let url = URL(string: provider.apiKeyURL), !provider.apiKeyURL.trimmed.isEmpty {
                    SettingsActionRow(title: settings.t("button.get_key"), role: .link, identifier: "settings.ai.get_key") { openURL(url) }
                        .settingsRow("connection.button.get_key")
                }
            }
        }
    }

    private var configuration: AIProviderModels.Configuration {
        .init(provider: provider.id, baseURL: draft.baseUrl.trimmed.isEmpty ? provider.defaultBaseUrl : draft.baseUrl,
              apiKeys: draft.apiKeys, pollinationsAccessToken: settings.pollinationsAccessToken)
    }

    private var maxTokens: some View {
        let value = field(\.maxTokens)
        return SettingsRowLayout(spacingBelow: 0) {
            SettingsRowText(title: settings.t("field.max_tokens")).accessibilityHidden(true)
            HStack(spacing: 20) {
                SettingsNumberField(label: settings.t("field.max_tokens"), value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0) }),
                                    range: 256...65_536, step: 256, unit: "", decimals: 0, onCommit: {})
                Stepper(settings.t("field.max_tokens"), value: value, in: 256...65_536, step: 256)
                    .labelsHidden()
                    .accessibilityIdentifier("settings.ai.max_tokens")
            }
        }
        .settingsRowSurface()
    }

    private var pollinationsAccount: some View {
        SettingsGroup {
            SettingsStatusRow(text: model.pollinationsAuthStatusText, tone: model.pollinationsConnected ? .ok : .plain,
                              busy: model.pollinationsAuthInFlight, identifier: "settings.pollinations.status")
            SettingsActionRow(title: settings.t(model.pollinationsConnected ? "pollinations.reconnect" : "pollinations.connect"),
                              identifier: "settings.pollinations.connect") { model.startPollinationsLogin() }
                .disabled(model.pollinationsAuthInFlight)
            if model.pollinationsCanOpenLoginPage {
                SettingsActionRow(title: settings.t("pollinations.open_login"), role: .link) { model.openPollinationsLoginPage() }
                    .transition(.opacity)
            }
            SettingsStackRow(title: settings.t("pollinations.access_token")) {
                SettingsTextField(title: settings.t("pollinations.access_token"), text: settings.binding(\.pollinationsAccessToken), kind: .secret,
                                  identifier: "settings.pollinations.token")
            }
            .settingsRow("connection.pollinations.access_token")
            if model.pollinationsCanTestToken {
                SettingsActionRow(title: settings.t("pollinations.test"), identifier: "settings.pollinations.test") { model.testPollinationsToken() }
                    .transition(.opacity)
            }
            if model.pollinationsConnected {
                SettingsActionRow(title: settings.t("pollinations.disconnect"), role: .danger, identifier: "settings.pollinations.disconnect") {
                    model.disconnectPollinationsLogin()
                }
                .disabled(model.pollinationsAuthInFlight)
                .transition(.opacity)
            }
        }
    }
}

/// The model by its ID, or from the provider's list. The list is only asked for when it is opened.
struct SettingsModelRow: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.settingsPalette) private var palette
    @Binding var model: String
    var configuration: AIProviderModels.Configuration
    @State private var models: [AIProviderModels.Model] = []
    @State private var choosing = false
    @State private var loading: UUID?
    @State private var failed = false

    var body: some View {
        SettingsStackRow(title: settings.t("field.model")) {
            VStack(alignment: .leading, spacing: 10) {
                SettingsTextField(title: settings.t("field.model_id"), prompt: settings.t("field.model_required"), text: $model, kind: .address,
                                  identifier: "settings.ai.model")
                Button { Task { await load() } } label: {
                    SettingsButtonLabel(title: settings.t(loading == nil ? "button.choose_model" : "status.models_loading"), busy: loading != nil)
                }
                .buttonStyle(SettingsButtonStyle(fullWidth: true))
                .disabled(loading != nil)
                .accessibilityIdentifier("settings.ai.choose_model")
                if failed {
                    Text(settings.t("status.models_unavailable"))
                        .settingsText(.detail)
                        .foregroundStyle(palette.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .onChange(of: configuration) { _, _ in loading = nil; failed = false }
        .onDisappear { loading = nil }
        .settingsSheet(isPresented: $choosing) {
            SettingsChoiceSheet(title: settings.t("field.model"), options: choices, selection: model) { model = $0 }
        }
    }

    private var choices: [SettingsChoice] {
        var choices = models.map { SettingsChoice(value: $0.id, title: $0.displayName) }
        if !model.trimmed.isEmpty, !models.contains(where: { $0.id == model }) {
            choices.insert(SettingsChoice(value: model, title: model), at: 0)
        }
        return choices
    }

    @MainActor
    private func load() async {
#if DEBUG
        if DebugSettingsUIHarness.enabled { return }
#endif
        let request = UUID()
        let asked = configuration
        loading = request
        failed = false
        let catalog = try? await AIProviderModels.fetch(asked)
        // Another key, address or page in the meantime makes the answer worthless.
        guard loading == request, asked == configuration else { return }
        loading = nil
        models = catalog?.models ?? []
        failed = models.isEmpty
        choosing = !models.isEmpty
    }
}

/// More OpenAI-compatible servers, tried in this order after the main connection.
struct SettingsOpenAIConnections: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var navigator: SettingsNavigator

    var body: some View {
        let connections = settings.openAIConnections
        if !connections.isEmpty {
            SettingsReorderGroup(items: connections, onMove: move) { connection, lifted, handle in
                SettingsProviderRow(route: .openAIConnection(connection.id), title: name(connection),
                                    detail: connection.model.trimmed.isEmpty ? settings.t("status.ai_model_needed") : connection.model,
                                    warning: connection.enabled && !connection.isReady, lifted: lifted, handle: handle,
                                    isOn: SettingsOpenAIConnectionPage.binding(connection, settings).enabled, switchLabel: name(connection),
                                    identifier: "settings.openai.toggle.\(connection.id)")
            }
        }
        SettingsGroup {
            SettingsActionRow(title: settings.t("openai.add_connection"), identifier: "settings.openai.add") {
                let connection = OpenAIConnection()
                settings.openAIConnections.append(connection)
                navigator.path.append(.openAIConnection(connection.id))
            }
        }
    }

    private func name(_ connection: OpenAIConnection) -> String { connection.name.trimmed.isEmpty ? "API" : connection.name }

    private func move(_ from: Int, _ to: Int) {
        var connections = settings.openAIConnections
        guard connections.indices.contains(from), connections.indices.contains(to) else { return }
        connections.insert(connections.remove(at: from), at: to)
        settings.openAIConnections = connections
    }
}

struct SettingsOpenAIConnectionPage: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var navigator: SettingsNavigator
    var connectionID: String
    /// Kept while the page slides away after the connection was removed.
    @State private var last = OpenAIConnection()

    static func binding(_ connection: OpenAIConnection, _ settings: AppSettings) -> Binding<OpenAIConnection> {
        Binding(
            get: { settings.openAIConnections.first { $0.id == connection.id } ?? connection },
            set: { value in settings.openAIConnections = settings.openAIConnections.map { $0.id == value.id ? value : $0 } }
        )
    }

    var body: some View {
        let current = settings.openAIConnections.first { $0.id == connectionID } ?? last
        let connection = Self.binding(current, settings)
        SettingsPage(.openAIConnection(connectionID), title: current.name.trimmed.isEmpty ? "API" : current.name,
                     subtitle: settings.t("openai.connection")) {
            SettingsSection {
                SettingsGroup {
                    SettingsToggleRow(title: settings.t("lyrics.provider.enabled"), isOn: connection.enabled, identifier: "settings.openai.enabled")
                }
            }
            SettingsSection {
                SettingsGroup {
                    SettingsStackRow(title: settings.t("openai.connection_name")) {
                        SettingsTextField(title: settings.t("openai.connection_name"), prompt: "API", text: connection.name, identifier: "settings.openai.name")
                    }
                    SettingsStackRow(title: settings.t("field.base_url")) {
                        SettingsTextField(title: settings.t("field.base_url"), prompt: "https://api.openai.com/v1", text: connection.baseUrl,
                                          kind: .address, identifier: "settings.openai.base_url")
                    }
                    SettingsStackRow(title: settings.t("field.api_key")) {
                        SettingsKeysField(title: settings.t("field.api_key"), text: connection.apiKeys, identifier: "settings.openai.key")
                    }
                    SettingsModelRow(model: connection.model, configuration: .init(
                        provider: "chatgpt", baseURL: current.baseUrl.trimmed.isEmpty ? "https://api.openai.com/v1" : current.baseUrl,
                        apiKeys: current.apiKeys, pollinationsAccessToken: ""))
                }
            }
            SettingsSection {
                SettingsGroup {
                    SettingsActionRow(title: settings.t("openai.remove_connection"), role: .danger, identifier: "settings.openai.remove") {
                        // The button can still be tapped while the page slides away.
                        guard navigator.path.last == .openAIConnection(connectionID) else { return }
                        last = current
                        navigator.path.removeLast()
                        settings.openAIConnections.removeAll { $0.id == connectionID }
                    }
                }
            }
        }
    }
}
