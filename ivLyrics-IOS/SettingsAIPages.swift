import SwiftUI

/// What a provider can do, what it still needs, and who answers first.
@MainActor
enum SettingsAIProviders {
    static func description(_ provider: AppSettings.Provider, _ settings: AppSettings) -> String {
        switch provider.id {
        case "deepl": return provider.description
        case KeylessTranslationProviders.bingId: return settings.t("setting.bing_translate_provider_desc")
        case KeylessTranslationProviders.googleId: return settings.t("setting.google_translate_provider_desc")
        case LocalAI.providerId: return settings.t("local_ai.description")
        default: return settings.t("provider.desc.\(provider.id)")
        }
    }

    static func abilities(_ provider: AppSettings.Provider, _ settings: AppSettings) -> String {
        [provider.pronunciationOnly ? nil : "lyrics.translation", provider.translationOnly ? nil : "lyrics.pronunciation"]
            .compactMap { $0.map(settings.t) }.joined(separator: " · ")
    }

    /// Why a provider that is on cannot answer yet; nil when it can.
    static func missing(_ provider: AppSettings.Provider, _ settings: AppSettings, _ local: LocalAI.State) -> String? {
        if provider.isKeyless { return nil }
        if provider.isLocal {
            return local.downloadedTiers.contains(.stored(settings.localAITier)) ? nil : settings.t("local_ai.status_not_downloaded")
        }
        guard let own = settings.snapshot.selectingAIProvider(provider.id) else { return nil }
        if !own.hasApiKey { return settings.t("status.ai_key_needed") }
        return provider.translationOnly || own.hasModel ? nil : settings.t("status.ai_model_needed")
    }

    /// The texts that one provider writes alone, without the order of the list.
    static func researchKinds(_ settings: AppSettings) -> String {
        ["tmi.title", "setting.cultural_annotations", "motion.direction_ai"].map(settings.t).joined(separator: " · ")
    }

    /// The first provider in use that can translate, and the first that can write pronunciation.
    static func owners(_ settings: AppSettings, _ local: LocalAI.State) -> (translation: String?, pronunciation: String?) {
        let snapshot = settings.snapshot
        let translation = snapshot.enabledAIProviderOrder.lazy.compactMap(AppSettings.aiProviderById)
            .first { !$0.pronunciationOnly && missing($0, settings, local) == nil }
        let pronunciation = snapshot.linePronunciationProviderIds.first.flatMap(AppSettings.aiProviderById)
        return (translation?.label, pronunciation?.label)
    }

    /// Whether the language of the current song has a rule of its own, which can be reset.
    static func songHasRule(_ settings: AppSettings, _ model: AppViewModel) -> Bool {
        _ = settings.languageRulesRevision
        let source = model.effectiveSelectedRuleSourceLang
        return source != AppSettings.defaultSourceLang
            && settings.snapshot.languageRules[AppSettings.normalizeSourceLanguageKey(source)] != nil
    }

    static func enabled(_ id: String, _ settings: AppSettings, _ model: AppViewModel) -> Binding<Bool> {
        Binding(get: { settings.aiProviderEnabled[id] ?? false }, set: { value in
            settings.setAIProviderEnabled(id, enabled: value)
            model.translationProviderSettingsChanged()
        })
    }

    static func move(_ used: [String], _ from: Int, _ to: Int, _ settings: AppSettings, _ model: AppViewModel) {
        settings.moveAIProvider(used[from], relativeTo: used[to], after: to > from)
        model.translationProviderSettingsChanged()
    }
}

struct SettingsAIPage: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @EnvironmentObject private var navigator: SettingsNavigator
    @Environment(\.settingsReveal) private var reveal
    @ObservedObject private var local = LocalAIController.shared

    var body: some View {
        let order = settings.aiProviderOrder
        let used = order.filter { settings.aiProviderEnabled[$0] ?? false }.compactMap(AppSettings.aiProviderById)
        let unused = order.filter { !(settings.aiProviderEnabled[$0] ?? false) }.compactMap(AppSettings.aiProviderById)
        SettingsPage(.menu(.ai), title: settings.t("tab.ai"),
                     changes: [used.map(\.id), settings.culturalAnnotationsEnabled, ownRule, navigator.culturalColumn]) {
            SettingsSection(settings.t("section.ai_lyrics") + " · " + settings.t("settings.rules.default")) { defaults }
            SettingsSection(settings.t("section.language_rules")) { songLanguage.environment(\.settingsSong, model.currentTrackKey) }
            SettingsSection(settings.t("section.provider"), detail: settings.t("setting.ai_provider_order_desc")) {
                SettingsReorderGroup(items: used, onMove: { SettingsAIProviders.move(used.map(\.id), $0, $1, settings, model) }) { provider, lifted, handle in
                    row(provider, lifted: lifted, handle: handle)
                }
            }
            if !unused.isEmpty {
                SettingsSection(settings.t("label.off")) {
                    SettingsGroup { ForEach(unused) { row($0, lifted: false, handle: nil) } }
                }
            }
            SettingsSection(settings.t("setting.cultural_annotations")) { cultural }
        }
        .onAppear { local.refresh() }
    }

    // MARK: Translation and pronunciation

    /// The rule of every language that has none of its own, with the provider that answers first.
    private var defaults: some View {
        let owners = SettingsAIProviders.owners(settings, local.state)
        return SettingsGroup {
            SettingsToggleRow(title: settings.t("lyrics.translation"), detail: owners.translation ?? settings.t("settings.provider.none"),
                              isOn: rule(AppSettings.defaultSourceLang, translation: true), identifier: "settings.toggle.translation")
                .settingsRow("ai.translation")
            SettingsToggleRow(title: settings.t("lyrics.pronunciation"), detail: owners.pronunciation ?? settings.t("settings.provider.none"),
                              isOn: rule(AppSettings.defaultSourceLang, translation: false), identifier: "settings.toggle.pronunciation")
                .settingsRow("ai.pronunciation")
            research
                .settingsRow("ai.research")
        }
    }

    /// There is something to choose once two providers are ready.
    @ViewBuilder
    private var research: some View {
        let ready = settings.snapshot.researchSnapshots.map(\.provider)
        if ready.count > 1 {
            SettingsChoiceRow(title: SettingsAIProviders.researchKinds(settings), options: ready.map { SettingsChoice(value: $0.id, title: $0.label) },
                              selection: Binding(get: { settings.snapshot.forResearch.provider.id }, set: { settings.setProvider($0) }),
                              identifier: "settings.choice.ai.research")
        } else {
            SettingsRowText(title: SettingsAIProviders.researchKinds(settings), detail: ready.first?.label ?? settings.t("settings.provider.none"))
                .settingsRowSurface()
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("settings.ai.research")
        }
    }

    private var source: String { model.effectiveSelectedRuleSourceLang }

    private var ownRule: Bool { SettingsAIProviders.songHasRule(settings, model) }

    private var songLanguage: some View {
        SettingsGroup {
            SettingsChoiceRow(
                title: settings.t("field.track_language"),
                options: [SettingsChoice(value: "auto", title: settings.autoSourceLanguageLabel(model.effectiveDetectedLyricsSourceLang))] + SettingsLanguage.all(settings),
                selection: Binding(get: { model.selectedRuleSourceLang }, set: { model.setSelectedRuleSourceLang($0) }),
                valueText: SettingsLanguage.songLanguage(settings, model),
                identifier: "settings.choice.field.track_language"
            )
            .settingsRow("field.track_language")
            if source != AppSettings.defaultSourceLang {
                let own = SettingsLanguage.own(source)
                SettingsToggleRow(title: settings.t("lyrics.translation"), detail: settings.sequence([own, SettingsLanguage.target(settings, model)]),
                                  isOn: rule(source, translation: true), identifier: "settings.toggle.rule.translation")
                SettingsToggleRow(title: settings.t("lyrics.pronunciation"), detail: own, isOn: rule(source, translation: false),
                                  identifier: "settings.toggle.rule.pronunciation")
            }
            if ownRule {
                SettingsActionRow(title: settings.t("lyrics.rule.reset"), identifier: "settings.rule.reset") {
                    settings.resetLanguageRule(sourceLang: source)
                    model.saveLanguageRuleAndRegenerate()
                }
                .settingsRow("lyrics.rule.reset")
                .transition(.opacity)
            }
        }
    }

    /// The default only reaches the current song while its language has no rule of its own, so only
    /// then are its lyrics generated again.
    private func rule(_ language: String, translation: Bool) -> Binding<Bool> {
        Binding(
            get: {
                _ = settings.languageRulesRevision
                let rule = settings.languageRule(for: language)
                return translation ? rule.translationEnabled : rule.pronunciationEnabled
            },
            set: { enabled in
                let rule = settings.languageRule(for: language)
                settings.setLanguageRule(
                    sourceLang: language,
                    translationEnabled: translation ? enabled : rule.translationEnabled,
                    pronunciationEnabled: translation ? rule.pronunciationEnabled : enabled,
                    targetLang: settings.outputLang
                )
                if language != AppSettings.defaultSourceLang || !ownRule { model.saveLanguageRuleAndRegenerate() }
            }
        )
    }

    // MARK: Providers

    private func row(_ provider: AppSettings.Provider, lifted: Bool, handle: SettingsDragHandle?) -> some View {
        let isOn = settings.aiProviderEnabled[provider.id] ?? false
        let missing = isOn ? SettingsAIProviders.missing(provider, settings, local.state) : nil
        return SettingsProviderRow(route: .aiProvider(provider.id), title: provider.label,
                                   detail: missing ?? SettingsAIProviders.abilities(provider, settings), warning: missing != nil,
                                   lifted: lifted, handle: handle, isOn: SettingsAIProviders.enabled(provider.id, settings, model),
                                   switchLabel: settings.tf("setting.ai_provider_toggle_format", provider.label),
                                   identifier: "settings.ai.toggle.\(provider.id)")
            .settingsRow("aiProvider.\(provider.id)")
    }

    // MARK: Cultural annotations

    @ViewBuilder
    private var cultural: some View {
        SettingsGroup {
            SettingsToggleRow(title: settings.t("setting.cultural_annotations"), detail: settings.t("setting.cultural_annotations_desc"),
                              isOn: Binding(get: { settings.culturalAnnotationsEnabled }, set: { enabled in
                                  settings.culturalAnnotationsEnabled = enabled
                                  model.culturalAnnotationsSettingChanged(enabled: enabled)
                              }), identifier: "settings.toggle.cultural")
                .settingsRow("setting.cultural_annotations")
        }
        if settings.culturalAnnotationsEnabled || reveal.revealed?.hasPrefix("cultural.") == true {
            SettingsLyricsPreview(annotation: navigator.culturalColumn == "vinyl" ? .vinyl : .page)
                .clipShape(RoundedRectangle(cornerRadius: SettingsMetrics.groupRadius, style: .continuous))
                .transition(.opacity)
            SettingsPartControl(
                title: settings.t("setting.cultural_annotations"),
                options: [SettingsChoice(value: "normal", title: settings.t("settings.cultural.normal")),
                          SettingsChoice(value: "vinyl", title: settings.t("vinyl.mode"))],
                selection: $navigator.culturalColumn, identifier: "settings.cultural.column"
            )
            .transition(.opacity)
            culturalStyle
                .transition(.opacity)
        }
    }

    /// Why the row that a search opened changes nothing right now.
    @ViewBuilder
    private func condition(_ id: String) -> some View {
        if !settings.culturalAnnotationsEnabled, reveal.revealed == id { SettingsConditionNote(controller: "setting.cultural_annotations") }
    }

    private var culturalStyle: some View {
        let vinyl = navigator.culturalColumn == "vinyl"
        let prefix = vinyl ? "cultural.vinyl." : "cultural.normal."
        let place = settings.t(vinyl ? "vinyl.mode" : "settings.cultural.normal") + ", "
        return SettingsGroup {
            condition(prefix + "setting.cultural_font_family")
            SettingsChoiceRow(title: settings.t("setting.cultural_font_family"), options: SettingsOptions.culturalFonts(settings),
                              selection: settings.binding(vinyl ? \.culturalAnnotationsVinylFontFamily : \.culturalAnnotationsFontFamily),
                              identifier: "settings.choice.cultural_font")
                .settingsRow(prefix + "setting.cultural_font_family")
            condition(prefix + "setting.cultural_font_size")
            SettingsSliderRow(title: settings.t("setting.cultural_font_size"), label: place + settings.t("setting.cultural_font_size"),
                              value: settings.slider(vinyl ? \.culturalAnnotationsVinylFontSize : \.culturalAnnotationsFontSize,
                                                     clamp: AppSettings.clampCulturalFontSize),
                              range: 10...28, unit: "px", standard: vinyl ? 12 : 14)
                .settingsRow(prefix + "setting.cultural_font_size")
            condition(prefix + "setting.cultural_font_weight")
            SettingsSliderRow(title: settings.t("setting.cultural_font_weight"), label: place + settings.t("setting.cultural_font_weight"),
                              value: settings.slider(vinyl ? \.culturalAnnotationsVinylFontWeight : \.culturalAnnotationsFontWeight,
                                                     clamp: AppSettings.clampCulturalFontWeight),
                              range: 100...900, step: 100, unit: "", standard: 300)
                .settingsRow(prefix + "setting.cultural_font_weight")
            condition(prefix + "setting.cultural_opacity")
            SettingsSliderRow(title: settings.t("setting.cultural_opacity"), label: place + settings.t("setting.cultural_opacity"),
                              value: settings.slider(vinyl ? \.culturalAnnotationsVinylOpacity : \.culturalAnnotationsOpacity,
                                                     clamp: AppSettings.clampCulturalOpacity),
                              range: 20...100, step: 5, standard: 60)
                .settingsRow(prefix + "setting.cultural_opacity")
        }
    }
}

/// A row that belongs to another setting. A search opens it although that setting hides it right now; the reason
/// then stands right above it.
struct SettingsConditionalRow<Row: View>: View {
    @Environment(\.settingsReveal) private var reveal
    var id: String
    var shown: Bool
    var controller: String
    @ViewBuilder var row: () -> Row

    var body: some View {
        if shown || reveal.revealed == id {
            if !shown { SettingsConditionNote(controller: controller) }
            row()
                .settingsRow(id)
                .transition(.opacity)
        }
    }
}

private struct SettingsConditionNote: View {
    @EnvironmentObject private var settings: AppSettings
    var controller: String

    var body: some View {
        SettingsStatusRow(text: settings.tf("settings.conditional_format", settings.t(controller)))
    }
}
