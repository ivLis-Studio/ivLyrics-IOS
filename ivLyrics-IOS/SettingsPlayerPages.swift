import SwiftUI

/// How lyrics behave: interludes and karaoke.
struct SettingsBehaviorPage: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel

    var body: some View {
        SettingsPage(.menu(.lyrics), title: settings.t("tab.lyrics"),
                     changes: [settings.karaokeBounceEffectEnabled, settings.syncedPronunciationEnabled]) {
            SettingsSection(settings.t("settings.section.interlude")) {
                SettingsGroup {
                    SettingsToggleRow(title: settings.t("setting.auto_interlude"), detail: settings.t("setting.auto_interlude_desc"),
                                      isOn: settings.binding(\.autoInstrumentalBreakEnabled), identifier: "settings.toggle.setting.auto_interlude")
                        .settingsRow("setting.auto_interlude")
                    // Labels also apply to interludes marked in the lyrics, so this stays visible when auto detection is off.
                    SettingsToggleRow(title: settings.t("setting.interlude_labels"), isOn: settings.binding(\.interludeLabelsEnabled),
                                      identifier: "settings.toggle.setting.interlude_labels")
                        .settingsRow("setting.interlude_labels")
                }
            }
            SettingsSection(settings.t("settings.section.karaoke")) { karaoke }
        }
    }

    private var karaoke: some View {
        SettingsGroup {
            SettingsToggleRow(title: settings.t("setting.synced_karaoke_animation"), detail: settings.t("setting.synced_karaoke_animation_desc"),
                              isOn: settings.binding(\.syncedLyricsKaraokeAnimationEnabled),
                              identifier: "settings.toggle.setting.synced_karaoke_animation")
                .settingsRow("setting.synced_karaoke_animation")
            SettingsSegmentedRow(title: settings.t("setting.karaoke_display_granularity"), options: SettingsOptions.karaokeUnits(settings),
                                 selection: Binding(get: { AppSettings.normalizeKaraokeDisplayGranularity(settings.karaokeDisplayGranularity) },
                                                    set: { settings.karaokeDisplayGranularity = $0 }),
                                 identifier: "settings.choice.setting.karaoke_display_granularity")
                .settingsRow("setting.karaoke_display_granularity")
            SettingsToggleRow(title: settings.t("setting.karaoke_bounce_effect"), detail: settings.t("setting.karaoke_bounce_effect_desc"),
                              isOn: settings.binding(\.karaokeBounceEffectEnabled), identifier: "settings.toggle.setting.karaoke_bounce_effect")
                .settingsRow("setting.karaoke_bounce_effect")
            // Expressive motion is a style of the bounce, so it needs the bounce on.
            SettingsConditionalRow(id: "setting.karaoke_motion_style", shown: settings.karaokeBounceEffectEnabled, controller: "setting.karaoke_bounce_effect") {
                SettingsChoiceRow(title: settings.t("setting.karaoke_motion_style"), explanation: settings.t("setting.karaoke_motion_style_desc"),
                                  options: SettingsOptions.karaokeMotions(settings),
                                  selection: Binding(get: { AppSettings.normalizeKaraokeMotionStyle(settings.karaokeMotionStyle) },
                                                     set: { settings.karaokeMotionStyle = $0 }),
                                  identifier: "settings.choice.setting.karaoke_motion_style")
            }
            SettingsToggleRow(title: settings.t("setting.synced_pronunciation"), detail: settings.t("setting.synced_pronunciation_desc"),
                              isOn: Binding(get: { settings.syncedPronunciationEnabled }, set: { model.setSyncedPronunciation($0) }),
                              identifier: "settings.toggle.setting.synced_pronunciation")
                .settingsRow("setting.synced_pronunciation")
            // The fill splits the pronunciation by sung unit, so it needs synced pronunciation.
            SettingsConditionalRow(id: "setting.pronunciation_karaoke_fill", shown: settings.syncedPronunciationEnabled, controller: "setting.synced_pronunciation") {
                SettingsToggleRow(title: settings.t("setting.pronunciation_karaoke_fill"), detail: settings.t("setting.pronunciation_karaoke_fill_desc"),
                                  isOn: Binding(get: { settings.pronunciationKaraokeFillEnabled }, set: { model.setPronunciationKaraokeFill($0) }),
                                  identifier: "settings.toggle.setting.pronunciation_karaoke_fill")
            }
        }
    }
}

/// The player screen itself, its landscape layout and Picture in Picture.
struct SettingsPlayerPage: View {
    @EnvironmentObject private var settings: AppSettings

    private var solidPip: Bool { AppSettings.normalizePipBackgroundMode(settings.pipBackgroundMode) == AppSettings.pipBackgroundSolid }

    var body: some View {
        SettingsPage(.menu(.player), title: settings.t("tab.player"), changes: [solidPip]) {
            SettingsSection {
                SettingsGroup {
                    toggle("setting.keep_screen_on", \.keepScreenOn)
                    toggle("vinyl.settings.cover_tap", \.vinylCoverTapEnabled)
                    SettingsChoiceRow(title: settings.t("setting.title_tap_action"), options: SettingsOptions.titleTaps(settings),
                                      selection: settings.binding(\.titleTapAction), identifier: "settings.choice.setting.title_tap_action")
                        .settingsRow("setting.title_tap_action")
                    toggle("setting.lyrics_not_found_notice", \.lyricsNotFoundNoticeEnabled)
                }
            }
            SettingsSection(settings.t("settings.section.landscape")) {
                SettingsGroup {
                    toggle("setting.landscape_original_lyrics", \.landscapeOriginalLyricsEnabled)
                    toggle("setting.landscape_artwork", \.landscapeArtworkEnabled)
                    toggle("setting.landscape_auto_hide", \.landscapeAutoHideControls)
                    toggle("setting.landscape_center_no_lyrics", \.landscapeCenterNoLyrics)
                }
            }
            SettingsSection(settings.t("section.pip")) {
                SettingsPipPreview()
                    .clipShape(RoundedRectangle(cornerRadius: SettingsMetrics.groupRadius, style: .continuous))
                pictureInPicture
            }
        }
    }

    private func toggle(_ key: String, _ keyPath: ReferenceWritableKeyPath<AppSettings, Bool>) -> some View {
        SettingsToggleRow(title: settings.t(key), isOn: settings.binding(keyPath), identifier: "settings.toggle.\(key)")
            .settingsRow(key)
    }

    private var pictureInPicture: some View {
        SettingsGroup {
            toggle("setting.pip_show_artwork", \.pipShowArtwork)
            SettingsChoiceRow(title: settings.t("setting.pip_background"), options: SettingsOptions.pipBackgrounds(settings),
                              selection: Binding(get: { AppSettings.normalizePipBackgroundMode(settings.pipBackgroundMode) },
                                                 set: { settings.pipBackgroundMode = $0 }),
                              identifier: "settings.choice.setting.pip_background")
                .settingsRow("setting.pip_background")
            if solidPip {
                // PiP's solid background uses the same colour as the lyrics background.
                SettingsColorRow(title: settings.t("field.solid_color"), hexColor: settings.binding(\.backgroundSolidColor), fallback: "#1e3a8a",
                                 identifier: "settings.color.pip")
                    .transition(.opacity)
            }
            SettingsSegmentedRow(title: settings.t("setting.pip_orientation"), options: SettingsOptions.pipOrientations(settings),
                                 selection: Binding(get: { AppSettings.normalizePipOrientation(settings.pipOrientation) },
                                                    set: { settings.pipOrientation = $0 }),
                                 symbols: SettingsOptions.orientationSymbols, identifier: "settings.choice.setting.pip_orientation")
                .settingsRow("setting.pip_orientation")
            SettingsSegmentedRow(title: settings.t("setting.pip_lyrics_alignment"), options: SettingsOptions.alignments(settings),
                                 selection: Binding(get: { AppSettings.normalizeLyricsAlignment(settings.pipLyricsTextAlignment) },
                                                    set: { settings.pipLyricsTextAlignment = $0 }),
                                 symbols: SettingsOptions.alignmentSymbols, physical: true, identifier: "settings.choice.setting.pip_lyrics_alignment")
                .settingsRow("setting.pip_lyrics_alignment")
            SettingsSliderRow(title: settings.t("setting.pip_lyrics_size"),
                              value: settings.slider(\.pipLyricsSizePercent, clamp: AppSettings.clampPipLyricsSizePercent), range: 50...180, standard: 150)
                .settingsRow("setting.pip_lyrics_size")
            SettingsSliderRow(title: settings.t("setting.pip_translation_size"),
                              value: settings.slider(\.pipTranslationSizePercent, clamp: AppSettings.clampPipTranslationSizePercent),
                              range: 50...250, standard: 100)
                .settingsRow("setting.pip_translation_size")
        }
    }
}

/// LP mode: sizes, motion, the tonearm and the type under the record.
struct SettingsVinylPage: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var navigator: SettingsNavigator

    var body: some View {
        SettingsPage(.menu(.vinyl), title: settings.t("vinyl.mode"), changes: [navigator.openTypographySlot]) { _ in
            SettingsVinylPreview(editing: navigator.openTypographySlot != nil)
        } content: {
            SettingsSection {
                SettingsGroup {
                    size("vinyl.settings.album_size", \.vinylAlbumSizePercent, 70...140, AppSettings.clampVinylSizePercent)
                    size("vinyl.settings.record_size", \.vinylRecordSizePercent, 70...140, AppSettings.clampVinylSizePercent)
                    toggle("vinyl.settings.animations", \.vinylAnimationsEnabled)
                    toggle("vinyl.settings.track_change_animations", \.vinylTrackChangeAnimationsEnabled)
                    size("vinyl.settings.rotation_speed", \.vinylRotationSpeedPercent, 25...300, VinylMotionPolicy.speedPercent)
                    toggle("vinyl.settings.center_rotation", \.vinylCenterRotationEnabled, detail: true)
                    toggle("vinyl.settings.lyrics", \.vinylLyricsEnabled)
                }
            }
            SettingsSection(settings.t("vinyl.settings.tonearm_title")) { tonearm }
            SettingsSection(settings.t("section.typography")) {
                SettingsGroup {
                    ForEach(AppSettings.vinylTypographySlots) { SettingsTypographyRow(slot: $0) }
                }
            }
        }
    }

    private func toggle(_ key: String, _ keyPath: ReferenceWritableKeyPath<AppSettings, Bool>, detail: Bool = false) -> some View {
        SettingsToggleRow(title: settings.t(key), detail: detail ? settings.t(key + "_desc") : "", isOn: settings.binding(keyPath),
                          identifier: "settings.toggle.\(key)")
            .settingsRow(key)
    }

    private func size(_ key: String, _ keyPath: ReferenceWritableKeyPath<AppSettings, Int>, _ range: ClosedRange<Double>,
                      _ clamp: @escaping (Int) -> Int) -> some View {
        SettingsSliderRow(title: settings.t(key), value: settings.slider(keyPath, clamp: clamp), range: range, step: 5, standard: 100,
                          identifier: "settings.slider.\(key)")
            .settingsRow(key)
    }

    private var tonearm: some View {
        SettingsGroup {
            SettingsPictureTiles(title: settings.t("vinyl.settings.tonearm_style"), options: SettingsOptions.tonearms(settings),
                                 selection: Binding(get: { AppSettings.normalizeVinylTonearmStyle(settings.vinylTonearmStyle) },
                                                    set: { settings.vinylTonearmStyle = $0 })) { SettingsTonearmPicture(style: $0.value) }
                .settingsRow("vinyl.settings.tonearm_style")
            SettingsSegmentedRow(title: settings.t("vinyl.settings.tonearm_finish"), options: SettingsOptions.tonearmFinishes(settings),
                                 selection: Binding(get: { AppSettings.normalizeVinylTonearmFinish(settings.vinylTonearmFinish) },
                                                    set: { settings.vinylTonearmFinish = $0 }),
                                 identifier: "settings.choice.vinyl.settings.tonearm_finish")
                .settingsRow("vinyl.settings.tonearm_finish")
            size("vinyl.settings.tonearm_size", \.vinylTonearmSizePercent, 80...120, AppSettings.clampVinylTonearmSizePercent)
        }
    }
}
