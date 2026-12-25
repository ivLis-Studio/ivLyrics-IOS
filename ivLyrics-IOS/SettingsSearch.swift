import Foundation

/// Every setting and action that the search on the home page finds, with the page and the row to open.
@MainActor
struct SettingsSearch {
    enum Preparation: Equatable {
        case none
        case typography(group: String, slot: String)
        case cultural(String)
        case trackTab(LyricsMetaMenuTab)
    }

    struct Entry: Identifiable {
        /// Also the identifier of the row the page scrolls to.
        let id: String
        let path: [SettingsRoute]
        let menu: SettingsMenu
        let label: String
        var description = ""
        var section = ""
        var context = ""
        var options: [String] = []
        var value = ""
        var conditional = false
        var preparation: Preparation = .none

        func place(_ settings: AppSettings) -> String {
            var parts = [settings.t(menu.titleKey)]
            for part in [section, context] where !part.isEmpty && part != label && !parts.contains(part) { parts.append(part) }
            return parts.joined(separator: " · ")
        }
    }

    let settings: AppSettings
    let model: AppViewModel

    func results(_ query: String) -> [Entry] {
        let needle = SettingsSearchText.normalized(query)
        guard !needle.isEmpty else { return [] }
        let initialsOnly = SettingsSearchText.isInitialConsonantQuery(needle)
        var scored: [(entry: Entry, score: Int)] = []
        for entry in catalog {
            let label = SettingsSearchText.normalized(entry.label)
            var score = 0
            if label == needle {
                score = 100
            } else if label.hasPrefix(needle) {
                score = 80
            } else if label.contains(needle) {
                score = 60
            } else if initialsOnly && SettingsSearchText.initialConsonants(entry.label.filter { !$0.isWhitespace }).contains(needle) {
                score = 50
            } else if entry.options.contains(where: { SettingsSearchText.normalized($0).contains(needle) }) {
                score = 35
            } else if SettingsSearchText.normalized(entry.description).contains(needle) {
                score = 30
            } else if SettingsSearchText.normalized(settings.t(entry.menu.titleKey) + entry.section + entry.context).contains(needle) {
                score = 18
            }
            if score > 0 { scored.append((entry, score)) }
        }
        return scored
            .enumerated()
            .sorted { lhs, rhs in
                if lhs.element.score != rhs.element.score { return lhs.element.score > rhs.element.score }
                if lhs.element.entry.label.count != rhs.element.entry.label.count {
                    return lhs.element.entry.label.count < rhs.element.entry.label.count
                }
                return lhs.offset < rhs.offset
            }
            .prefix(60)
            .map { $0.element.entry }
    }

    // MARK: Catalogue

    private func onOff(_ value: Bool) -> String { settings.t(value ? "label.on" : "label.off") }

    private func entry(_ id: String, _ menu: SettingsMenu, section: String = "", description: String? = nil, label: String? = nil,
                       options: [String] = [], value: String = "", context: String = "", page: SettingsRoute? = nil,
                       conditional: Bool = false, preparation: Preparation = .none) -> Entry {
        Entry(id: id, path: [.menu(menu)] + (page.map { [$0] } ?? []), menu: menu, label: label ?? settings.t(id),
              description: description.map(settings.t) ?? "", section: section.isEmpty ? "" : settings.t(section), context: context,
              options: options, value: value, conditional: conditional, preparation: preparation)
    }

    private func toggle(_ id: String, _ menu: SettingsMenu, _ section: String, _ value: Bool, description: String? = nil,
                        conditional: Bool = false) -> Entry {
        entry(id, menu, section: section, description: description ?? id + "_desc", value: onOff(value), conditional: conditional)
    }

    var catalog: [Entry] {
        var entries = track + general + lyricsProviders + aiProviders + cultural + appearance + behavior + player + vinyl + system
        if AppDistribution.isAppStore {
            // The account and update sections are not built in the App Store version.
            entries.removeAll { $0.id.hasPrefix("account.") || $0.id.hasPrefix("cloud_sync.") || $0.id.hasPrefix("update.") }
        }
        return entries
    }

    private var track: [Entry] {
        guard !model.currentTrackKey.isEmpty else { return [entry("tab.current_track", .currentTrack)] }
        func item(_ id: String, _ tab: LyricsMetaMenuTab, description: String? = nil, value: String = "") -> Entry {
            entry(id, .currentTrack, section: tab.titleKey, description: description, value: value, preparation: .trackTab(tab))
        }
        return [
            entry("tab.current_track", .currentTrack),
            item("lyrics.rule.track_language", .language),
            item("lyrics.regenerate_supplements", .language),
            item("lyrics.sync.title", .sync, description: "lyrics.sync.help", value: SettingsOffset.text(model.trackOffsetMs)),
            item("video.choose", .video),
            item("video.community", .video),
            item("lyrics.video_sync.title", .video, description: "lyrics.video_sync.help", value: SettingsOffset.text(model.videoOffsetMs)),
            item("lyrics.background.override", .background, description: "lyrics.background.override_desc"),
            item("lyrics.local.import", .lrclib, description: "lyrics.local.description"),
            item("lyrics.local.remove", .lrclib),
            item("lyrics.lrclib_search.title", .lrclib, description: "lyrics.lrclib_search.desc")
        ]
    }

    private var general: [Entry] {
        let language = "section.language"
        let display = "settings.section.lyrics_display"
        return [
            entry("setting.ui_language", .general, section: language, description: "setting.ui_language_desc",
                  options: SettingsLanguage.all(settings).flatMap { [$0.title, $0.keywords] }, value: SettingsLanguage.own(settings.uiLang)),
            entry("setting.pronunciation_language", .general, section: language, description: "setting.pronunciation_language_desc",
                  value: SettingsLanguage.output(settings)),
            entry("setting.pronunciation_notation", .general, section: language, description: "setting.pronunciation_notation_desc",
                  options: SettingsOptions.notations(settings).map(\.title)),
            entry("setting.main_preview", .general, section: display, description: "setting.main_preview_desc",
                  options: [settings.t("setting.preview_hidden"), settings.t("setting.main_preview_original"),
                            settings.t("setting.main_preview_pronunciation"), settings.t("setting.main_preview_translation")]),
            toggle("setting.metadata_translation", .general, display, settings.metadataTranslationEnabled),
            toggle("setting.simplify_title", .general, display, settings.simplifyTitleEnabled),
            toggle("setting.japanese_furigana", .general, display, settings.japaneseFuriganaEnabled)
        ]
    }

    private var lyricsProviders: [Entry] {
        let lookup = "settings.section.lookup"
        return AppSettings.lyricsProviders.map { provider in
            entry("lyricsProvider.\(provider.id)", .providers, section: "section.lyrics_providers", label: provider.name,
                  options: SettingsOptions.lyricsTypes(settings).map(\.title),
                  value: onOff(settings.lyricsProviderEnabled[provider.id] ?? true))
        } + [
            toggle("setting.lyrics_type_priority", .providers, lookup, settings.preferLyricsTypeOverProviderOrder),
            toggle("setting.sync_data_provider_priority", .providers, lookup, settings.preferSyncDataProvider),
            entry("lyrics.lrclib_endpoint.title", .providers, description: "lyrics.lrclib_endpoint.description",
                  value: settings.lrclibCustomEndpoint)
        ]
    }

    private var aiProviders: [Entry] {
        let lyrics = "section.ai_lyrics"
        let rules = "section.language_rules"
        var entries = [
            entry("ai.translation", .ai, section: lyrics, label: settings.t("lyrics.translation"), value: onOff(settings.translationEnabled)),
            entry("ai.pronunciation", .ai, section: lyrics, label: settings.t("lyrics.pronunciation"), value: onOff(settings.pronunciationEnabled)),
            entry("ai.research", .ai, section: lyrics, label: SettingsAIProviders.researchKinds(settings),
                  value: settings.snapshot.researchSnapshots.isEmpty ? "" : settings.snapshot.forResearch.provider.label),
            entry("field.track_language", .ai, section: rules, value: SettingsLanguage.songLanguage(settings, model))
        ]
        if SettingsAIProviders.songHasRule(settings, model) { entries.append(entry("lyrics.rule.reset", .ai, section: rules)) }
        entries += settings.aiProviderOrder.compactMap(AppSettings.aiProviderById).map { provider in
            entry("aiProvider.\(provider.id)", .ai, section: "section.provider", label: provider.label,
                  value: onOff(settings.aiProviderEnabled[provider.id] ?? false))
        }
        let selected = settings.snapshot.forResearch.provider
        var fields = ["field.api_key", "button.get_key", "pollinations.test", "button.save_regenerate"]
        if !selected.translationOnly { fields += ["field.model", "field.base_url", "field.max_tokens", "field.temperature"] }
        if selected.id == "chatgpt" { fields.append("openai.connections") }
        if selected.id == "pollinations" { fields.append("pollinations.access_token") }
        entries += fields.map { key in
            entry("connection.\(key)", .ai, label: settings.t(key), context: selected.label, page: .aiProvider(selected.id))
        }
        entries += ["local_ai.quality", "local_ai.device", "local_ai.idle_unload"].map { key in
            entry(key, .ai, context: LocalAI.label, page: .aiProvider(LocalAI.providerId))
        }
        return entries
    }

    private var cultural: [Entry] {
        let section = "setting.cultural_annotations"
        var entries = [toggle(section, .ai, section, settings.culturalAnnotationsEnabled)]
        let columns: [(column: String, name: String, size: Int, weight: Int, opacity: Int)] = [
            ("normal", "settings.cultural.normal", settings.culturalAnnotationsFontSize, settings.culturalAnnotationsFontWeight,
             settings.culturalAnnotationsOpacity),
            ("vinyl", "vinyl.mode", settings.culturalAnnotationsVinylFontSize, settings.culturalAnnotationsVinylFontWeight,
             settings.culturalAnnotationsVinylOpacity)
        ]
        for column in columns {
            for (key, value) in [("setting.cultural_font_family", ""), ("setting.cultural_font_size", "\(column.size)px"),
                                 ("setting.cultural_font_weight", "\(column.weight)"), ("setting.cultural_opacity", "\(column.opacity)%")] {
                entries.append(entry("cultural.\(column.column).\(key)", .ai, section: section, label: settings.t(key), value: value,
                                     context: settings.t(column.name), conditional: true, preparation: .cultural(column.column)))
            }
        }
        return entries
    }

    private func typography(_ slot: AppSettings.TypographySlot, _ menu: SettingsMenu) -> Entry {
        let style = settings.typographySettings().style(slot.id)
        let group = slot.id.hasPrefix("main_") ? "main" : "lyrics"
        return entry("typography.\(slot.id)", menu, section: "section.typography", description: "typography.slot.\(slot.id)_desc",
                     label: settings.t("typography.slot.\(slot.id)"),
                     value: "\(style.sizePercent)% · \(settings.t("typography.weight.\(style.weight)"))",
                     context: menu == .vinyl ? "" : settings.t("settings.typography.\(group)"),
                     preparation: .typography(group: group, slot: slot.id))
    }

    private var appearance: [Entry] {
        let background = "section.background"
        let speakers = "section.speaker_colors"
        return [
            entry("setting.lyrics_alignment", .appearance, section: "section.layout", description: "setting.lyrics_alignment_desc"),
            entry("setting.background_mode", .appearance, section: background, description: "setting.background_mode_desc",
                  options: SettingsOptions.backgroundModes(settings).map(\.title),
                  value: SettingsOptions.backgroundModes(settings).first { $0.value == settings.backgroundMode }?.title ?? ""),
            entry("setting.video_fallback", .appearance, section: background, conditional: true),
            entry("setting.video_aspect", .appearance, section: background, conditional: true),
            entry("setting.video_edge_to_edge", .appearance, section: background, description: "setting.video_edge_to_edge_desc", conditional: true),
            entry("setting.video_scale", .appearance, section: background, description: "setting.video_scale_desc", value: "\(settings.backgroundVideoScale)%", conditional: true),
            entry("field.solid_color", .appearance, section: background, description: "field.solid_color_desc", value: settings.backgroundSolidColor.uppercased(), conditional: true),
            entry("setting.brightness", .appearance, section: background, description: "setting.brightness_desc", value: "\(settings.backgroundBrightness)%"),
            entry("setting.blur", .appearance, section: background, description: "setting.blur_desc", value: "\(settings.backgroundBlur)%"),
            toggle("setting.noise", .appearance, background, settings.backgroundNoiseEnabled),
            toggle("setting.reduce_motion", .appearance, background, settings.backgroundReduceMotionEnabled),
            toggle("setting.artwork_fixed", .appearance, background, settings.backgroundArtworkFixed)
        ] + AppSettings.typographySlots.map { typography($0, .appearance) } + [
            toggle("setting.creator_speaker_colors", .appearance, speakers, settings.useSyncCreatorSpeakerColors),
            entry("speakers.palette", .appearance, section: speakers, label: settings.t(speakers),
                  options: ["normal", "duet", "male", "female"].map { settings.t("speaker_color.\($0)") })
        ]
    }

    private var behavior: [Entry] {
        let interlude = "settings.section.interlude"
        let karaoke = "settings.section.karaoke"
        return [
            toggle("setting.auto_interlude", .lyrics, interlude, settings.autoInstrumentalBreakEnabled),
            toggle("setting.interlude_labels", .lyrics, interlude, settings.interludeLabelsEnabled),
            toggle("setting.synced_karaoke_animation", .lyrics, karaoke, settings.syncedLyricsKaraokeAnimationEnabled),
            entry("setting.karaoke_display_granularity", .lyrics, section: karaoke, description: "setting.karaoke_display_granularity_desc",
                  options: SettingsOptions.karaokeUnits(settings).map(\.title)),
            toggle("setting.karaoke_bounce_effect", .lyrics, karaoke, settings.karaokeBounceEffectEnabled),
            entry("setting.karaoke_motion_style", .lyrics, section: karaoke, description: "setting.karaoke_motion_style_desc",
                  options: SettingsOptions.karaokeMotions(settings).map(\.title), conditional: true),
            toggle("setting.synced_pronunciation", .lyrics, karaoke, settings.syncedPronunciationEnabled),
            toggle("setting.pronunciation_karaoke_fill", .lyrics, karaoke, settings.pronunciationKaraokeFillEnabled, conditional: true)
        ]
    }

    private var player: [Entry] {
        let player = "section.player"
        let landscape = "settings.section.landscape"
        let pip = "section.pip"
        return [
            toggle("setting.keep_screen_on", .player, player, settings.keepScreenOn),
            toggle("vinyl.settings.cover_tap", .player, player, settings.vinylCoverTapEnabled),
            entry("setting.title_tap_action", .player, section: player, options: SettingsOptions.titleTaps(settings).map(\.title)),
            entry("setting.lyrics_not_found_notice", .player, section: player, value: onOff(settings.lyricsNotFoundNoticeEnabled)),
            toggle("setting.landscape_original_lyrics", .player, landscape, settings.landscapeOriginalLyricsEnabled),
            entry("setting.landscape_artwork", .player, section: landscape, value: onOff(settings.landscapeArtworkEnabled)),
            toggle("setting.landscape_auto_hide", .player, landscape, settings.landscapeAutoHideControls),
            toggle("setting.landscape_center_no_lyrics", .player, landscape, settings.landscapeCenterNoLyrics),
            toggle("setting.pip_show_artwork", .player, pip, settings.pipShowArtwork),
            entry("setting.pip_background", .player, section: pip, description: "setting.pip_background_desc",
                  options: SettingsOptions.pipBackgrounds(settings).map(\.title)),
            entry("setting.pip_orientation", .player, section: pip, description: "setting.pip_orientation_desc"),
            entry("setting.pip_lyrics_alignment", .player, section: pip, description: "setting.pip_lyrics_alignment_desc"),
            entry("setting.pip_lyrics_size", .player, section: pip, description: "setting.pip_lyrics_size_desc",
                  value: "\(AppSettings.clampPipLyricsSizePercent(settings.pipLyricsSizePercent))%"),
            entry("setting.pip_translation_size", .player, section: pip, description: "setting.pip_translation_size_desc",
                  value: "\(AppSettings.clampPipTranslationSizePercent(settings.pipTranslationSizePercent))%")
        ]
    }

    private var vinyl: [Entry] {
        let tonearm = "vinyl.settings.tonearm_title"
        func size(_ id: String, _ value: Int, section: String = "") -> Entry {
            entry(id, .vinyl, section: section, description: id + "_desc", value: "\(value)%")
        }
        return [
            size("vinyl.settings.album_size", AppSettings.clampVinylSizePercent(settings.vinylAlbumSizePercent)),
            size("vinyl.settings.record_size", AppSettings.clampVinylSizePercent(settings.vinylRecordSizePercent)),
            toggle("vinyl.settings.animations", .vinyl, "", settings.vinylAnimationsEnabled),
            toggle("vinyl.settings.track_change_animations", .vinyl, "", settings.vinylTrackChangeAnimationsEnabled),
            size("vinyl.settings.rotation_speed", settings.vinylRotationSpeedPercent),
            toggle("vinyl.settings.center_rotation", .vinyl, "", settings.vinylCenterRotationEnabled),
            toggle("vinyl.settings.lyrics", .vinyl, "", settings.vinylLyricsEnabled),
            entry("vinyl.settings.tonearm_style", .vinyl, section: tonearm, description: "vinyl.settings.tonearm_style_desc",
                  options: SettingsOptions.tonearms(settings).map(\.title)),
            entry("vinyl.settings.tonearm_finish", .vinyl, section: tonearm, description: "vinyl.settings.tonearm_finish_desc",
                  options: SettingsOptions.tonearmFinishes(settings).map(\.title)),
            size("vinyl.settings.tonearm_size", AppSettings.clampVinylTonearmSizePercent(settings.vinylTonearmSizePercent), section: tonearm)
        ] + AppSettings.vinylTypographySlots.map { typography($0, .vinyl) }
    }

    private var system: [Entry] {
        let spotify = "section.spotify_api"
        let sync = "lyrics.tab.sync"
        let tools = "section.tools"
        let cloud = "cloud_sync.section"
        var entries = [
            entry("account.discord", .system, section: "section.account", description: "creator_privacy.section_desc", label: "Discord"),
            entry("account.private", .system, section: "section.account", description: "creator_privacy.private_desc",
                  label: settings.t("creator_privacy.private_title")),
            entry(cloud, .system, description: "cloud_sync.section_desc")
        ]
        if model.creatorAccountConnected {
            entries += ["cloud_sync.refresh", "cloud_sync.upload", "cloud_sync.apply", "cloud_sync.delete"].map { entry($0, .system, section: cloud) }
        }
        entries += [
            entry("spotify.setup.guide", .system, section: spotify),
            entry("field.spotify_client_id", .system, section: spotify),
            entry("field.spotify_client_secret", .system, section: spotify, description: "field.spotify_client_secret_role"),
            entry("field.redirect_uri", .system, section: spotify, value: SpotifyRedirectConfiguration.uri),
            toggle("setting.spotify_web_api", .system, spotify, settings.spotifyWebAPIEnabled),
            entry("button.spotify_save", .system, section: spotify),
            entry("field.live_source", .system, section: spotify),
            entry("lyrics.global_sync.title", .system, section: sync, description: "lyrics.global_sync.help",
                  value: SettingsOffset.text(model.globalOffsetMs)),
            entry("lyrics.bluetooth_sync.title", .system, section: sync, description: "lyrics.bluetooth_sync.help",
                  value: SettingsOffset.text(model.bluetoothOffsetMs)),
            entry("update.check", .system, section: "section.update"),
            entry("update.release", .system, section: "section.update", label: settings.t("button.open_release")),
            entry("button.reload_current", .system, section: tools),
            entry("button.debug_log", .system, section: tools),
            entry("button.ai_cache_clear", .system, section: tools),
            entry("button.clear_current", .system, section: tools),
            entry("button.clear_all", .system, section: tools)
        ]
        if model.spotifyWebAPIAuthorizationStored {
            entries.append(entry("spotify.disconnect_oauth", .system, section: spotify, description: "spotify.disconnect_oauth_desc"))
        }
        return entries
    }
}
