import SwiftUI

/// Where lyrics come from: the providers in use in their order, the ones that are off, and the rules
/// for the lookup.
struct SettingsLyricsProvidersPage: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel

    var body: some View {
        let used = settings.lyricsProviderOrder.filter(isOn).compactMap(AppSettings.lyricsProviderById)
        let unused = settings.lyricsProviderOrder.filter { !isOn($0) }.compactMap(AppSettings.lyricsProviderById)
        SettingsPage(.menu(.providers), title: settings.t("tab.providers"), changes: [used.map(\.id)]) {
            SettingsSection(detail: settings.t("section.lyrics_providers_desc")) {
                SettingsReorderGroup(items: used, onMove: { move(used.map(\.id), $0, $1) }) { provider, lifted, handle in
                    row(provider, lifted: lifted, handle: handle)
                }
            }
            if !unused.isEmpty {
                SettingsSection(settings.t("label.off")) {
                    SettingsGroup { ForEach(unused) { row($0, lifted: false, handle: nil) } }
                }
            }
            SettingsSection(settings.t("settings.section.lookup")) {
                SettingsGroup {
                    SettingsToggleRow(title: settings.t("setting.lyrics_type_priority"), isOn: reloading(\.preferLyricsTypeOverProviderOrder),
                                      identifier: "settings.toggle.setting.lyrics_type_priority")
                        .settingsRow("setting.lyrics_type_priority")
                    SettingsToggleRow(title: settings.t("setting.sync_data_provider_priority"), isOn: reloading(\.preferSyncDataProvider),
                                      identifier: "settings.toggle.setting.sync_data_provider_priority")
                        .settingsRow("setting.sync_data_provider_priority")
                    SettingsStatusRow(text: settings.sequence(lookupOrder(used)), identifier: "settings.lookup.order")
                }
            }
            SettingsSection("LRCLIB") {
                SettingsGroup { LrclibEndpointSettingsView().settingsRow("lyrics.lrclib_endpoint.title") }
            }
        }
    }

    private func isOn(_ id: String) -> Bool { settings.lyricsProviderEnabled[id] ?? true }

    private func row(_ provider: AppSettings.LyricsProvider, lifted: Bool, handle: SettingsDragHandle?) -> some View {
        SettingsProviderRow(route: .lyricsProvider(provider.id), title: provider.name, detail: types(provider), lifted: lifted, handle: handle,
                            isOn: SettingsLyricsProviderPage.enabled(provider.id, settings, model),
                            switchLabel: settings.tf("setting.ai_provider_toggle_format", provider.name),
                            identifier: "settings.lyrics.toggle.\(provider.id)")
            .settingsRow("lyricsProvider.\(provider.id)")
    }

    private func types(_ provider: AppSettings.LyricsProvider) -> String {
        let allowed = SettingsOptions.lyricsTypes(settings).filter { type in
            SettingsLyricsProviderPage.offers(provider, type.value) && settings.lyricsProviderTypes[provider.id]?[type.value] ?? true
        }
        return allowed.isEmpty ? settings.t("settings.provider.none") : allowed.map(\.title).joined(separator: " · ")
    }

    private func move(_ used: [String], _ from: Int, _ to: Int) {
        settings.moveLyricsProvider(used[from], relativeTo: used[to], after: to > from)
        model.reloadLyrics(bypassCache: true)
    }

    private func reloading(_ keyPath: ReferenceWritableKeyPath<AppSettings, Bool>) -> Binding<Bool> {
        Binding(get: { settings[keyPath: keyPath] }, set: { value in
            settings[keyPath: keyPath] = value
            model.reloadLyrics(bypassCache: true)
        })
    }

    /// The order in which lyrics are tried, from the two switches above and the provider list.
    private func lookupOrder(_ used: [AppSettings.LyricsProvider]) -> [String] {
        var steps = settings.preferSyncDataProvider ? ["ivLyrics Sync"] : []
        steps += settings.preferLyricsTypeOverProviderOrder ? SettingsOptions.lyricsTypes(settings).map(\.title) : used.map(\.name)
        return steps
    }
}

/// One provider in a list: a handle for its place, its name and what it does, and a switch.
/// The rest of the row opens the provider's own page.
struct SettingsProviderRow: View {
    @Environment(\.settingsPalette) private var palette
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var route: SettingsRoute
    var title: String
    var detail: String
    var warning = false
    var lifted: Bool
    var handle: SettingsDragHandle?
    @Binding var isOn: Bool
    var switchLabel: String
    var identifier: String

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 0) {
                    link(leading: SettingsMetrics.rowInset, trailing: SettingsMetrics.rowInset)
                    HStack(spacing: 0) {
                        toggle.padding(.leading, SettingsMetrics.rowInset)
                        Spacer(minLength: 0)
                        if let handle { handle.frame(width: 44, height: 44).padding(.trailing, 12) }
                    }
                    .padding(.bottom, 12)
                }
            } else {
                HStack(spacing: 0) {
                    if let handle { handle.frame(width: 44).padding(.leading, 8) }
                    link(leading: handle == nil ? SettingsMetrics.rowInset : 8, trailing: 0)
                    toggle
                        .padding(.leading, 14)
                        .padding(.trailing, SettingsMetrics.rowInset)
                }
            }
        }
        .background(lifted ? palette.surface3 : palette.surface,
                    in: RoundedRectangle(cornerRadius: SettingsMetrics.rowRadius, style: .continuous))
    }

    private func link(leading: CGFloat, trailing: CGFloat) -> some View {
        NavigationLink(value: route) {
            SettingsTapRowLabel(
                text: SettingsRowText(title: title, detail: detail, tint: isOn ? palette.text : palette.text2,
                                      detailTint: warning ? palette.warn : nil),
                symbol: "chevron.forward", spacing: 10
            )
            .padding(.leading, leading)
            .padding(.trailing, trailing)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: SettingsMetrics.rowHeight + 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsPlainRowStyle())
        .accessibilityLabel(title)
        .accessibilityValue(detail)
        .accessibilityIdentifier(identifier.replacingOccurrences(of: ".toggle.", with: ".open."))
    }

    private var toggle: some View {
        Toggle(switchLabel, isOn: $isOn)
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(palette.accent)
            .fixedSize()
            // A little more than 44 points, which rounding to pixels can make a fraction less.
            .frame(minHeight: 48)
            .contentShape(Rectangle())
            .accessibilityIdentifier(identifier)
            .debugSettingsHitArea(identifier)
    }
}

/// On/off and the place among the providers in use, for those who do not drag.
struct SettingsProviderUseGroup: View {
    @EnvironmentObject private var settings: AppSettings
    var name: String
    var isOn: Binding<Bool>
    var identifier: String
    /// Providers in use, in order; the page's own provider is id.
    var used: [String]
    var id: String
    var move: (_ from: Int, _ to: Int) -> Void

    var body: some View {
        SettingsGroup {
            SettingsToggleRow(title: settings.t("lyrics.provider.enabled"), isOn: isOn, identifier: identifier)
            if let place = used.firstIndex(of: id), used.count > 1 {
                HStack(spacing: 8) {
                    SettingsRowText(title: "\(settings.t("section.provider")) \(place + 1)\u{00A0}/\u{00A0}\(used.count)")
                    SettingsIconButton(systemImage: "arrow.up", label: "\(name), \(settings.t("accessibility.move_up"))", filled: true) {
                        move(place, place - 1)
                    }
                    .disabled(place == 0)
                    SettingsIconButton(systemImage: "arrow.down", label: "\(name), \(settings.t("accessibility.move_down"))", filled: true) {
                        move(place, place + 1)
                    }
                    .disabled(place == used.count - 1)
                }
                .settingsRowSurface()
                .transition(.opacity)
            }
        }
    }
}

struct SettingsLyricsProviderPage: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.openURL) private var openURL
    var providerID: String

    var body: some View {
        if let provider = AppSettings.lyricsProviderById(providerID) {
            let used = settings.lyricsProviderOrder.filter { settings.lyricsProviderEnabled[$0] ?? true }
            SettingsPage(.lyricsProvider(providerID), title: provider.name, changes: [used]) {
                SettingsSection {
                    SettingsProviderUseGroup(name: provider.name, isOn: Self.enabled(providerID, settings, model),
                                             identifier: "settings.lyrics.enabled.\(providerID)", used: used, id: providerID) { from, to in
                        settings.moveLyricsProvider(used[from], relativeTo: used[to], after: to > from)
                        model.reloadLyrics(bypassCache: true)
                    }
                }
                if settings.lyricsProviderEnabled[providerID] ?? true {
                    SettingsSection(settings.t("lyrics.provider.allowed_types")) {
                        SettingsGroup {
                            ForEach(SettingsOptions.lyricsTypes(settings).filter { Self.offers(provider, $0.value) }) { type in
                                SettingsToggleRow(title: title(type, provider), isOn: allowed(type.value),
                                                  identifier: "settings.lyrics.type.\(providerID).\(type.value)")
                            }
                        }
                    }
                }
                if let url = provider.projectURL.flatMap(URL.init(string:)) {
                    SettingsSection {
                        SettingsGroup {
                            SettingsActionRow(title: settings.t("lyrics.provider.open_project"), role: .link,
                                              identifier: "settings.lyrics.project.\(providerID)") { openURL(url) }
                        }
                    }
                }
            }
        }
    }

    /// Every provider can be sung along with: by its own timing, or by ivLyrics Sync data.
    static func offers(_ provider: AppSettings.LyricsProvider, _ type: String) -> Bool {
        switch type {
        case AppSettings.lyricsTypeSynced: return provider.supportsSynced
        case AppSettings.lyricsTypePlain: return provider.supportsPlain
        default: return true
        }
    }

    static func enabled(_ id: String, _ settings: AppSettings, _ model: AppViewModel) -> Binding<Bool> {
        Binding(get: { settings.lyricsProviderEnabled[id] ?? true }, set: { value in
            settings.setLyricsProviderEnabled(id, enabled: value)
            model.reloadLyrics(bypassCache: true)
        })
    }

    private func title(_ type: SettingsChoice, _ provider: AppSettings.LyricsProvider) -> String {
        type.value == AppSettings.lyricsTypeKaraoke && !provider.supportsNativeKaraoke ? "\(type.title) (ivLyrics Sync)" : type.title
    }

    private func allowed(_ type: String) -> Binding<Bool> {
        Binding(get: { settings.lyricsProviderTypes[providerID]?[type] ?? true }, set: { value in
            settings.setLyricsProviderTypeEnabled(providerID, type: type, enabled: value)
            model.reloadLyrics(bypassCache: true)
        })
    }
}
