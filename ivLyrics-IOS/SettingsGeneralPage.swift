import SwiftUI

struct SettingsGeneralPage: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.settingsPalette) private var palette

    var body: some View {
        SettingsPage(.menu(.general), title: settings.t("tab.general")) {
            SettingsSection(settings.t("section.language")) {
                SettingsGroup {
                    SettingsChoiceRow(title: settings.t("setting.ui_language"), options: SettingsLanguage.all(settings), selection: uiLanguage,
                                      valueText: SettingsLanguage.own(settings.uiLang), identifier: "settings.choice.setting.ui_language")
                        .settingsRow("setting.ui_language")
                    SettingsChoiceRow(
                        title: settings.t("setting.pronunciation_language"),
                        explanation: settings.t("setting.pronunciation_language_desc"),
                        options: [SettingsChoice(value: AppSettings.outputLangSameUI, title: settings.t("language.same_as_ui"))] + SettingsLanguage.all(settings),
                        selection: outputLanguage,
                        valueText: SettingsLanguage.output(settings),
                        identifier: "settings.choice.setting.pronunciation_language"
                    )
                    .settingsRow("setting.pronunciation_language")
                    SettingsChoiceRow(title: settings.t("setting.pronunciation_notation"),
                                      explanation: settings.t("setting.pronunciation_notation_desc"),
                                      options: SettingsOptions.notations(settings), selection: notation,
                                      identifier: "settings.choice.setting.pronunciation_notation")
                        .settingsRow("setting.pronunciation_notation")
                }
            }
            SettingsSection(settings.t("settings.section.lyrics_display")) {
                SettingsGroup {
                    previewItems
                        .settingsRow("setting.main_preview")
                    SettingsToggleRow(title: settings.t("setting.metadata_translation"), isOn: metadataTranslation,
                                      identifier: "settings.toggle.metadata")
                        .settingsRow("setting.metadata_translation")
                    SettingsToggleRow(title: settings.t("setting.simplify_title"), detail: settings.t("setting.simplify_title_desc"),
                                      isOn: settings.binding(\.simplifyTitleEnabled), identifier: "settings.toggle.setting.simplify_title")
                        .settingsRow("setting.simplify_title")
                    SettingsToggleRow(title: settings.t("setting.japanese_furigana"), isOn: furigana,
                                      identifier: "settings.toggle.setting.japanese_furigana")
                        .settingsRow("setting.japanese_furigana")
                }
            }
        }
    }

    /// With every item off the main screen shows no lyrics.
    private var previewItems: some View {
        SettingsStackRow(title: settings.t("setting.main_preview")) {
            SettingsFlowLayout(spacing: 8, lineSpacing: 8) {
                chip("setting.main_preview_original", AppSettings.previewItemOriginal, palette.layerOriginal)
                chip("setting.main_preview_pronunciation", AppSettings.previewItemPronunciation, palette.layerPhonetic)
                chip("setting.main_preview_translation", AppSettings.previewItemTranslation, palette.layerTranslation)
            }
        }
    }

    private func chip(_ key: String, _ item: Int, _ dot: Color) -> some View {
        Toggle(settings.t(key), isOn: Binding(
            get: { AppSettings.previewItemEnabled(settings.previewItems, item) },
            set: { enabled in
                let items = AppSettings.normalizePreviewItems(settings.previewItems)
                settings.setPreviewItems(enabled ? items | item : items & ~item)
            }
        ))
        .toggleStyle(SettingsChipToggleStyle(dot: dot))
        .accessibilityIdentifier("settings.toggle.\(key)")
    }

    private var uiLanguage: Binding<String> {
        Binding(get: { settings.uiLang }, set: { value in
            guard settings.uiLang != value else { return }
            settings.uiLang = value
            model.uiLanguageChanged()
        })
    }

    private var outputLanguage: Binding<String> {
        Binding(get: { settings.outputLang }, set: { value in
            let normalized = AppSettings.normalizeOutputLanguage(value)
            guard settings.outputLang != normalized else { return }
            settings.outputLang = normalized
            model.outputLanguageChanged()
        })
    }

    private var notation: Binding<String> {
        Binding(get: { settings.pronunciationNotation }, set: { value in
            let normalized = AppSettings.normalizePronunciationNotation(value)
            guard settings.pronunciationNotation != normalized else { return }
            settings.pronunciationNotation = normalized
            model.pronunciationNotationChanged()
        })
    }

    private var metadataTranslation: Binding<Bool> {
        Binding(get: { settings.metadataTranslationEnabled }, set: { enabled in
            settings.metadataTranslationEnabled = enabled
            model.metadataTranslationSettingChanged(enabled: enabled)
        })
    }

    private var furigana: Binding<Bool> {
        Binding(get: { settings.japaneseFuriganaEnabled }, set: { enabled in
            settings.japaneseFuriganaEnabled = enabled
            model.japaneseFuriganaSettingChanged(enabled: enabled)
        })
    }
}
