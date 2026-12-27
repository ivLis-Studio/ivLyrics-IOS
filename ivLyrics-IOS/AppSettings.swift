import Foundation
import Combine
import SwiftUI

final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    static let outputLangSameUI = "same_ui"
    static let pronunciationNotationTranslation = "translation"
    static let pronunciationNotationLatin = "latin"
    static let pronunciationNotationIPA = "ipa"
    static let defaultSourceLang = "default"
    private static let firstLanguagePromptedKey = "first_language_prompted_v1"
    static let previewOriginal = "original"
    static let previewPronunciation = "pronunciation"
    static let previewTranslation = "translation"
    static let previewItemNone = 0
    static let previewItemOriginal = 1
    static let previewItemPronunciation = 1 << 1
    static let previewItemTranslation = 1 << 2
    static let backgroundGradient = "gradient-background"
    static let backgroundBlurGradient = "blur-gradient-background"
    static let backgroundVideo = "video-background"
    static let backgroundSolid = "solid-background"
    static let typoMainTitle = "main_title"
    static let typoMainArtist = "main_artist"
    static let typoMainPreviewOriginal = "main_preview_original"
    static let typoMainPreviewPronunciation = "main_preview_pronunciation"
    static let typoMainPreviewTranslation = "main_preview_translation"
    static let typoLyricsHeaderTitle = "lyrics_header_title"
    static let typoLyricsHeaderArtist = "lyrics_header_artist"
    static let typoLyricsOriginal = "lyrics_original"
    static let typoLyricsPronunciation = "lyrics_pronunciation"
    static let typoLyricsTranslation = "lyrics_translation"
    static let typoVinylOriginal = "vinyl_original"
    static let typoVinylPronunciation = "vinyl_pronunciation"
    static let typoVinylTranslation = "vinyl_translation"
    static let typoWeightRegular = "regular"
    static let typoWeightSemibold = "semibold"
    static let typoWeightBold = "bold"
    static let speakerColorNormal = "normal"
    static let pipOrientationLandscape = "landscape"
    static let pipOrientationPortrait = "portrait"
    static let pipOrientationSquare = "square"
    static let pipBackgroundCover = "cover"
    static let pipBackgroundBlur = "blur"
    static let pipBackgroundGradient = "gradient"
    static let pipBackgroundSolid = "solid"
    static let lyricsTypeKaraoke = "karaoke"
    static let lyricsTypeSynced = "synced"
    static let lyricsTypePlain = "plain"
    static let karaokeDisplayCharacter = "character"
    static let karaokeDisplayWord = "word"
    static let karaokeDisplayLine = "line"
    static let karaokeMotionClassic = "classic"
    static let karaokeMotionExpressive = "expressive"
    static let vinylTonearmStyleS = "s"
    static let vinylTonearmStyleStraight = "straight"
    static let vinylTonearmStyleJ = "j"
    static let vinylTonearmStyleLinear = "linear"
    static let vinylTonearmFinishWhite = "white"
    static let vinylTonearmFinishSilver = "silver"
    static let vinylTonearmFinishBlack = "black"
    private static let cloudSettingKeys: Set<String> = [
        "provider", "ui_lang", "output_lang", "target_lang", "pronunciation_lang", "pronunciation_notation_v1", "language_rules_v2",
        "translation_enabled", "pronunciation_enabled", "bing_translate_enabled", "google_translate_enabled",
        "ai_provider_order_v1", "ai_provider_enabled_v1",
        "metadata_translation_enabled",
        "japanese_furigana_enabled", "cultural_annotations_enabled", "cultural_annotations_font_family",
        "cultural_annotations_font_size", "cultural_annotations_font_weight", "cultural_annotations_opacity",
        "cultural_annotations_vinyl_font_family", "cultural_annotations_vinyl_font_size",
        "cultural_annotations_vinyl_font_weight", "cultural_annotations_vinyl_opacity", "model", "max_tokens",
        "temperature", "preview_mode", "preview_items", "auto_instrumental_break", "interlude_labels_enabled",
        "synced_lyrics_karaoke_animation", "karaoke_bounce_effect", "karaoke_data_as_line_synced",
        "karaoke_display_granularity_v1", "karaoke_motion_style",
        "use_sync_creator_speaker_colors", "lyrics_text_alignment", "keep_screen_on",
        "landscape_auto_hide_controls", "landscape_center_no_lyrics", "pip_show_artwork", "pip_orientation",
        "pip_background_mode", "pip_lyrics_text_alignment", "pip_lyrics_size_percent",
        "pip_translation_size_percent", "vinyl_album_size_percent", "vinyl_record_size_percent",
        "vinyl_cover_tap_enabled", "vinyl_animations_enabled", "vinyl_center_rotation_enabled", "vinyl_lyrics_enabled",
        "vinyl_tonearm_style", "vinyl_tonearm_finish", "vinyl_tonearm_size_percent", "background_mode",
        "background_brightness", "background_blur", "background_noise", "background_reduce_motion",
        "background_solid_color", "background_video_scale", "lyrics_provider_order_v1",
        "background_video_fallback", "background_video_aspect", "background_video_edge_to_edge",
        "background_artwork_fixed",
        "title_tap_action", "landscape_original_lyrics", "landscape_artwork", "lyrics_not_found_notice",
        "vinyl_track_change_animations", "vinyl_rotation_speed_percent", "simplify_title",
        "lyrics_provider_enabled_v1", "lyrics_provider_types_v1", "lyrics_prefer_sync_data_provider",
        "lyrics_prefer_type_over_provider", "typography_settings_v1", "speaker_color_settings_v1",
        "global_sync_offset_ms", "lrclib_custom_endpoint_v1"
    ]

    static let lyricsProviders: [LyricsProvider] = [
        LyricsProvider(
            id: "open-lyrics",
            name: "Open Lyrics",
            author: "default",
            projectURL: OpenLyricsProvider.projectURL,
            supportsNativeKaraoke: true,
            supportsSynced: true,
            supportsPlain: true
        ),
        LyricsProvider(
            id: LrcRedLyricsProvider.providerId,
            name: "lrc.red",
            author: "default",
            projectURL: LrcRedLyricsProvider.projectURL,
            supportsNativeKaraoke: true,
            supportsSynced: true,
            supportsPlain: true
        ),
        LyricsProvider(
            id: "lyricsplus",
            name: "LyricsPlus",
            author: "default",
            projectURL: LyricsPlusProvider.projectURL,
            supportsNativeKaraoke: true,
            supportsSynced: true,
            supportsPlain: true
        ),
        LyricsProvider(
            id: "lrclib",
            name: "LRCLIB",
            author: "default",
            supportsNativeKaraoke: false,
            supportsSynced: true,
            supportsPlain: true
        ),
        LyricsProvider(
            id: "unison",
            name: "Unison",
            author: "default",
            projectURL: "https://github.com/better-lyrics/unison",
            defaultEnabled: false,
            supportsNativeKaraoke: true,
            supportsSynced: true,
            supportsPlain: true
        )
    ]
    static let defaultLyricsProviderOrder = lyricsProviders.map(\.id)

    static let providers: [Provider] = [
        Provider(id: "gemini", label: "Google Gemini", description: "Google AI Studio API 사용", defaultBaseUrl: "https://generativelanguage.googleapis.com/v1beta", defaultModel: "gemini-2.5-flash", successor: "gemini-3.5-flash-lite", apiKeyURL: "https://aistudio.google.com/apikey"),
        Provider(id: "chatgpt", label: "OpenAI ChatGPT", description: "OpenAI 호환 API 지원", defaultBaseUrl: "https://api.openai.com/v1", defaultModel: "gpt-4o-mini", successor: "gpt-6-luna", apiKeyURL: "https://platform.openai.com/api-keys"),
        Provider(id: "claude", label: "Anthropic Claude", description: "Claude Messages API 사용", defaultBaseUrl: "https://api.anthropic.com/v1", defaultModel: "claude-sonnet-4-20250514", successor: "claude-sonnet-5-6", apiKeyURL: "https://console.anthropic.com/settings/keys"),
        Provider(id: "openrouter", label: "OpenRouter", description: "여러 AI 모델 라우팅", defaultBaseUrl: "https://openrouter.ai/api/v1", defaultModel: "anthropic/claude-3.5-sonnet", successor: "~anthropic/claude-sonnet-latest", apiKeyURL: "https://openrouter.ai/keys"),
        Provider(id: "groq", label: "Groq", description: "빠른 OpenAI 호환 추론", defaultBaseUrl: "https://api.groq.com/openai/v1", defaultModel: "llama-3.3-70b-versatile", successor: "openai/gpt-oss-120b", apiKeyURL: "https://console.groq.com/keys"),
        Provider(id: "perplexity", label: "Perplexity", description: "Agent API 사용", defaultBaseUrl: "https://api.perplexity.ai", defaultModel: PerplexityAgentAPI.defaultModel, apiKeyURL: "https://www.perplexity.ai/settings/api"),
        Provider(id: "pollinations", label: "Pollinations.ai", description: "Pollinations OpenAI 호환 API", defaultBaseUrl: "https://gen.pollinations.ai", defaultModel: "openai", apiKeyURL: "https://enter.pollinations.ai"),
        Provider(id: "paxsenix", label: "paxsenix", description: "OpenAI 호환 API 서버", defaultBaseUrl: PaxsenixAIProvider.baseURL, defaultModel: "", apiKeyURL: PaxsenixAIProvider.dashboardURL),
        Provider(id: "deepl", label: "DeepL", description: "DeepL API Free / Pro", defaultBaseUrl: "", defaultModel: "", apiKeyURL: "https://www.deepl.com/your-account/keys")
    ]
    /// On-device translation. Appended last so existing users keep their provider order.
    static let localAIProvider = Provider(
        id: LocalAI.providerId,
        label: LocalAI.label,
        description: "",
        defaultBaseUrl: "",
        defaultModel: "",
        apiKeyURL: "",
        defaultEnabled: false,
        isLocal: true
    )
    /// Rule- and dictionary-based line pronunciation (PronunciationLabRepository), keyless and
    /// pronunciation-only. Enabled by default like the keyless translators and placed after every
    /// other provider, so the AI providers a user turned on answer first and Pronunciation Lab
    /// writes the pronunciation when they fail or none is set up. normalizedAIProviderOrder
    /// appends it to saved orders.
    static let pronunciationLabProvider = Provider(
        id: PronunciationLabRepository.providerId,
        label: PronunciationLabRepository.label,
        description: "",
        defaultBaseUrl: "",
        defaultModel: "",
        apiKeyURL: "",
        isKeyless: true,
        defaultEnabled: true,
        pronunciationOnly: true
    )
    static let allAIProviders: [Provider] = [
        Provider(
            id: KeylessTranslationProviders.bingId,
            label: KeylessTranslationProviders.bingLabel,
            description: "",
            defaultBaseUrl: "",
            defaultModel: "",
            apiKeyURL: "",
            isKeyless: true,
            defaultEnabled: true
        ),
        Provider(
            id: KeylessTranslationProviders.googleId,
            label: KeylessTranslationProviders.googleLabel,
            description: "",
            defaultBaseUrl: "",
            defaultModel: "",
            apiKeyURL: "",
            isKeyless: true,
            defaultEnabled: true
        )
    ] + providers + [localAIProvider, pronunciationLabProvider]
    static let defaultAIProviderOrder = allAIProviders.map(\.id)

    static let languages: [Language] = [
        Language(code: "ko", name: "Korean", nativeName: "한국어", phoneticDescription: "Korean Hangul pronunciation, e.g. こんにちは -> 콘니치와"),
        Language(code: "en", name: "English", nativeName: "English", phoneticDescription: "English romanization"),
        Language(code: "zh-CN", name: "Simplified Chinese", nativeName: "简体中文", phoneticDescription: "Chinese characters for pronunciation"),
        Language(code: "zh-TW", name: "Traditional Chinese", nativeName: "繁體中文", phoneticDescription: "Chinese characters for pronunciation"),
        Language(code: "ja", name: "Japanese", nativeName: "日本語", phoneticDescription: "Japanese Katakana pronunciation"),
        Language(code: "hi", name: "Hindi", nativeName: "हिन्दी", phoneticDescription: "Hindi Devanagari pronunciation"),
        Language(code: "es", name: "Spanish", nativeName: "Español", phoneticDescription: "Spanish phonetic spelling"),
        Language(code: "fr", name: "French", nativeName: "Français", phoneticDescription: "French phonetic spelling"),
        Language(code: "ar", name: "Arabic", nativeName: "العربية", phoneticDescription: "Arabic script pronunciation"),
        Language(code: "fa", name: "Persian", nativeName: "فارسی", phoneticDescription: "Persian script pronunciation"),
        Language(code: "de", name: "German", nativeName: "Deutsch", phoneticDescription: "German phonetic spelling"),
        Language(code: "ru", name: "Russian", nativeName: "Русский", phoneticDescription: "Russian Cyrillic pronunciation"),
        Language(code: "sv", name: "Swedish", nativeName: "Svenska", phoneticDescription: "Swedish phonetic spelling"),
        Language(code: "pt", name: "Portuguese", nativeName: "Português", phoneticDescription: "Portuguese phonetic spelling"),
        Language(code: "bn", name: "Bengali", nativeName: "বাংলা", phoneticDescription: "Bengali script pronunciation"),
        Language(code: "cs", name: "Czech", nativeName: "Čeština", phoneticDescription: "Czech phonetic spelling"),
        Language(code: "it", name: "Italian", nativeName: "Italiano", phoneticDescription: "Italian phonetic spelling"),
        Language(code: "th", name: "Thai", nativeName: "ภาษาไทย", phoneticDescription: "Thai script pronunciation"),
        Language(code: "vi", name: "Vietnamese", nativeName: "Tiếng Việt", phoneticDescription: "Vietnamese phonetic spelling"),
        Language(code: "id", name: "Indonesian", nativeName: "Bahasa Indonesia", phoneticDescription: "Indonesian phonetic spelling"),
        Language(code: "ms", name: "Malay", nativeName: "Bahasa Melayu", phoneticDescription: "Malay phonetic spelling"),
        Language(code: "tr", name: "Turkish", nativeName: "Türkçe", phoneticDescription: "Turkish phonetic spelling")
    ]

    static let typographySlots: [TypographySlot] = [
        TypographySlot(id: typoMainTitle, label: "Main Title", defaultSizePercent: 100, defaultWeight: typoWeightBold),
        TypographySlot(id: typoMainArtist, label: "Main Artist", defaultSizePercent: 100, defaultWeight: typoWeightRegular),
        TypographySlot(id: typoMainPreviewOriginal, label: "Preview Original", defaultSizePercent: 100, defaultWeight: typoWeightSemibold),
        TypographySlot(id: typoMainPreviewPronunciation, label: "Preview Pronunciation", defaultSizePercent: 100, defaultWeight: typoWeightSemibold),
        TypographySlot(id: typoMainPreviewTranslation, label: "Preview Translation", defaultSizePercent: 100, defaultWeight: typoWeightSemibold),
        TypographySlot(id: typoLyricsHeaderTitle, label: "Lyrics Header Title", defaultSizePercent: 100, defaultWeight: typoWeightBold),
        TypographySlot(id: typoLyricsHeaderArtist, label: "Lyrics Header Artist", defaultSizePercent: 100, defaultWeight: typoWeightRegular),
        TypographySlot(id: typoLyricsOriginal, label: "Lyrics Original", defaultSizePercent: 100, defaultWeight: typoWeightSemibold),
        TypographySlot(id: typoLyricsPronunciation, label: "Lyrics Pronunciation", defaultSizePercent: 100, defaultWeight: typoWeightSemibold),
        TypographySlot(id: typoLyricsTranslation, label: "Lyrics Translation", defaultSizePercent: 100, defaultWeight: typoWeightSemibold)
    ]

    static let vinylTypographySlots: [TypographySlot] = [
        TypographySlot(id: typoVinylOriginal, label: "Vinyl Original", defaultSizePercent: 70, defaultWeight: typoWeightSemibold),
        TypographySlot(id: typoVinylPronunciation, label: "Vinyl Pronunciation", defaultSizePercent: 70, defaultWeight: typoWeightSemibold),
        TypographySlot(id: typoVinylTranslation, label: "Vinyl Translation", defaultSizePercent: 70, defaultWeight: typoWeightSemibold)
    ]

    static let allTypographySlots = typographySlots + vinylTypographySlots

    static let speakerColorSlots: [SpeakerColorSlot] = [
        SpeakerColorSlot(id: speakerColorNormal, label: "Normal", defaultColor: "#ffffff"),
        SpeakerColorSlot(id: "duet1", label: "Duet 1", defaultColor: "#e4d8ff"),
        SpeakerColorSlot(id: "duet2", label: "Duet 2", defaultColor: "#d6e4ff"),
        SpeakerColorSlot(id: "duet3", label: "Duet 3", defaultColor: "#ffddf2"),
        SpeakerColorSlot(id: "duet4", label: "Duet 4", defaultColor: "#bfaeff"),
        SpeakerColorSlot(id: "duet5", label: "Duet 5", defaultColor: "#9d8cf2"),
        SpeakerColorSlot(id: "male1", label: "Male 1", defaultColor: "#a8ccff"),
        SpeakerColorSlot(id: "male2", label: "Male 2", defaultColor: "#9ae8d4"),
        SpeakerColorSlot(id: "male3", label: "Male 3", defaultColor: "#bfe8ff"),
        SpeakerColorSlot(id: "male4", label: "Male 4", defaultColor: "#7fb5e6"),
        SpeakerColorSlot(id: "male5", label: "Male 5", defaultColor: "#6cb8b8"),
        SpeakerColorSlot(id: "female1", label: "Female 1", defaultColor: "#ffb8c7"),
        SpeakerColorSlot(id: "female2", label: "Female 2", defaultColor: "#ffd6b3"),
        SpeakerColorSlot(id: "female3", label: "Female 3", defaultColor: "#f6c8ff"),
        SpeakerColorSlot(id: "female4", label: "Female 4", defaultColor: "#e6b4d4"),
        SpeakerColorSlot(id: "female5", label: "Female 5", defaultColor: "#f6e5a5")
    ]

    @Published var providerId: String { didSet { saveProviderIfNeeded() } }
    @Published var uiLang: String { didSet { set("ui_lang", uiLang) } }
    @Published var outputLang: String { didSet { saveOutputLanguageFromPublished() } }
    @Published var pronunciationNotation: String {
        didSet { set("pronunciation_notation_v1", Self.normalizePronunciationNotation(pronunciationNotation)) }
    }
    @Published var translationEnabled: Bool { didSet { saveDefaultLanguageRuleFromPublished() } }
    @Published var pronunciationEnabled: Bool { didSet { saveDefaultLanguageRuleFromPublished() } }
    @Published var bingTranslateEnabled: Bool { didSet { set("bing_translate_enabled", bingTranslateEnabled); syncLegacyKeylessProvider(KeylessTranslationProviders.bingId, enabled: bingTranslateEnabled) } }
    @Published var googleTranslateEnabled: Bool { didSet { set("google_translate_enabled", googleTranslateEnabled); syncLegacyKeylessProvider(KeylessTranslationProviders.googleId, enabled: googleTranslateEnabled) } }
    @Published var metadataTranslationEnabled: Bool { didSet { set("metadata_translation_enabled", metadataTranslationEnabled) } }
    @Published var japaneseFuriganaEnabled: Bool { didSet { set("japanese_furigana_enabled", japaneseFuriganaEnabled) } }
    @Published var culturalAnnotationsEnabled: Bool { didSet { set("cultural_annotations_enabled", culturalAnnotationsEnabled) } }
    @Published var culturalAnnotationsFontFamily: String { didSet { set("cultural_annotations_font_family", Self.normalizeCulturalFontFamily(culturalAnnotationsFontFamily)) } }
    @Published var culturalAnnotationsFontSize: Int { didSet { set("cultural_annotations_font_size", Self.clampCulturalFontSize(culturalAnnotationsFontSize)) } }
    @Published var culturalAnnotationsFontWeight: Int { didSet { set("cultural_annotations_font_weight", Self.clampCulturalFontWeight(culturalAnnotationsFontWeight)) } }
    @Published var culturalAnnotationsOpacity: Int { didSet { set("cultural_annotations_opacity", Self.clampCulturalOpacity(culturalAnnotationsOpacity)) } }
    @Published var culturalAnnotationsVinylFontFamily: String { didSet { set("cultural_annotations_vinyl_font_family", Self.normalizeCulturalFontFamily(culturalAnnotationsVinylFontFamily)) } }
    @Published var culturalAnnotationsVinylFontSize: Int { didSet { set("cultural_annotations_vinyl_font_size", Self.clampCulturalFontSize(culturalAnnotationsVinylFontSize)) } }
    @Published var culturalAnnotationsVinylFontWeight: Int { didSet { set("cultural_annotations_vinyl_font_weight", Self.clampCulturalFontWeight(culturalAnnotationsVinylFontWeight)) } }
    @Published var culturalAnnotationsVinylOpacity: Int { didSet { set("cultural_annotations_vinyl_opacity", Self.clampCulturalOpacity(culturalAnnotationsVinylOpacity)) } }
    @Published var apiKeys: String { didSet { setSecure("api_keys", apiKeys); saveAIProviderProfileFromPublished() } }
    @Published var pollinationsAccessToken: String { didSet { setSecure("pollinations_access_token", pollinationsAccessToken) } }
    @Published var baseUrl: String { didSet { set("base_url", baseUrl); saveAIProviderProfileFromPublished() } }
    @Published var model: String { didSet { set("model", model); saveAIProviderProfileFromPublished() } }
    @Published var maxTokens: Int { didSet { set("max_tokens", max(256, maxTokens)); saveAIProviderProfileFromPublished() } }
    @Published var temperature: Double { didSet { set("temperature", min(2, max(0, temperature))); saveAIProviderProfileFromPublished() } }
    @Published var previewMode: String { didSet { savePreviewModeFromPublished() } }
    @Published var previewItems: Int { didSet { set("preview_items", Self.normalizePreviewItems(previewItems)) } }
    @Published var autoInstrumentalBreakEnabled: Bool { didSet { set("auto_instrumental_break", autoInstrumentalBreakEnabled) } }
    @Published var interludeLabelsEnabled: Bool { didSet { set("interlude_labels_enabled", interludeLabelsEnabled) } }
    @Published var syncedLyricsKaraokeAnimationEnabled: Bool { didSet { set("synced_lyrics_karaoke_animation", syncedLyricsKaraokeAnimationEnabled) } }
    @Published var karaokeBounceEffectEnabled: Bool { didSet { set("karaoke_bounce_effect", karaokeBounceEffectEnabled) } }
    /// PC's karaoke motion style. Expressive is a style of the bounce, so it needs the bounce on.
    @Published var karaokeMotionStyle: String {
        didSet { set("karaoke_motion_style", Self.normalizeKaraokeMotionStyle(karaokeMotionStyle)) }
    }
    var karaokeExpressiveMotionEnabled: Bool {
        karaokeBounceEffectEnabled && Self.normalizeKaraokeMotionStyle(karaokeMotionStyle) == Self.karaokeMotionExpressive
    }
    /// Pronunciation-first: the pronunciation and the original swap rows.
    @Published var pronunciationFirstEnabled: Bool { didSet { set("pronunciation_first_enabled", pronunciationFirstEnabled) } }
    /// Pronunciation rows fill along karaoke timing while pronunciation-first is off.
    @Published var pronunciationKaraokeFillEnabled: Bool {
        didSet { set("pronunciation_karaoke_fill_enabled", pronunciationKaraokeFillEnabled) }
    }
    /// Synced pronunciation: karaoke pronunciation is requested split over the sung units, and
    /// pronunciation-first and the fill become available. Off (the default), it is plain line text.
    @Published var syncedPronunciationEnabled: Bool {
        didSet { set("synced_pronunciation_enabled", syncedPronunciationEnabled) }
    }
    @Published var karaokeDisplayGranularity: String {
        didSet {
            let normalized = Self.normalizeKaraokeDisplayGranularity(karaokeDisplayGranularity)
            set("karaoke_display_granularity_v1", normalized)
            set("karaoke_data_as_line_synced", normalized == Self.karaokeDisplayLine)
        }
    }
    var karaokeDataAsLineSynced: Bool {
        Self.normalizeKaraokeDisplayGranularity(karaokeDisplayGranularity) == Self.karaokeDisplayLine
    }
    @Published var useSyncCreatorSpeakerColors: Bool { didSet { set("use_sync_creator_speaker_colors", useSyncCreatorSpeakerColors) } }
    @Published var lyricsTextAlignment: String { didSet { set("lyrics_text_alignment", lyricsTextAlignment) } }
    @Published var keepScreenOn: Bool { didSet { set("keep_screen_on", keepScreenOn) } }
    @Published var landscapeAutoHideControls: Bool { didSet { set("landscape_auto_hide_controls", landscapeAutoHideControls) } }
    @Published var landscapeCenterNoLyrics: Bool { didSet { set("landscape_center_no_lyrics", landscapeCenterNoLyrics) } }
    @Published var titleTapAction: String { didSet { set("title_tap_action", AppearancePolicy.titleAction(titleTapAction)) } }
    @Published var landscapeOriginalLyricsEnabled: Bool { didSet { set("landscape_original_lyrics", landscapeOriginalLyricsEnabled) } }
    @Published var landscapeArtworkEnabled: Bool { didSet { set("landscape_artwork", landscapeArtworkEnabled) } }
    @Published var lyricsNotFoundNoticeEnabled: Bool { didSet { set("lyrics_not_found_notice", lyricsNotFoundNoticeEnabled) } }
    @Published var pipShowArtwork: Bool { didSet { set("pip_show_artwork", pipShowArtwork) } }
    @Published var pipOrientation: String { didSet { set("pip_orientation", Self.normalizePipOrientation(pipOrientation)) } }
    @Published var pipBackgroundMode: String { didSet { set("pip_background_mode", Self.normalizePipBackgroundMode(pipBackgroundMode)) } }
    @Published var pipLyricsTextAlignment: String { didSet { set("pip_lyrics_text_alignment", Self.normalizeLyricsAlignment(pipLyricsTextAlignment)) } }
    @Published var pipLyricsSizePercent: Int { didSet { set("pip_lyrics_size_percent", Self.clampPipLyricsSizePercent(pipLyricsSizePercent)) } }
    @Published var pipTranslationSizePercent: Int { didSet { set("pip_translation_size_percent", Self.clampPipTranslationSizePercent(pipTranslationSizePercent)) } }
    @Published var vinylCoverTapEnabled: Bool { didSet { set("vinyl_cover_tap_enabled", vinylCoverTapEnabled) } }
    @Published var vinylAlbumSizePercent: Int { didSet { set("vinyl_album_size_percent", Self.clampVinylSizePercent(vinylAlbumSizePercent)) } }
    @Published var vinylRecordSizePercent: Int { didSet { set("vinyl_record_size_percent", Self.clampVinylSizePercent(vinylRecordSizePercent)) } }
    @Published var vinylAnimationsEnabled: Bool { didSet { set("vinyl_animations_enabled", vinylAnimationsEnabled) } }
    @Published var vinylTrackChangeAnimationsEnabled: Bool { didSet { set("vinyl_track_change_animations", vinylTrackChangeAnimationsEnabled) } }
    @Published var vinylRotationSpeedPercent: Int { didSet { set("vinyl_rotation_speed_percent", VinylMotionPolicy.speedPercent(vinylRotationSpeedPercent)) } }
    @Published var simplifyTitleEnabled: Bool { didSet { set("simplify_title", simplifyTitleEnabled) } }
    @Published var vinylCenterRotationEnabled: Bool { didSet { set("vinyl_center_rotation_enabled", vinylCenterRotationEnabled) } }
    @Published var vinylLyricsEnabled: Bool { didSet { set("vinyl_lyrics_enabled", vinylLyricsEnabled) } }
    @Published var vinylTonearmStyle: String { didSet { set("vinyl_tonearm_style", Self.normalizeVinylTonearmStyle(vinylTonearmStyle)) } }
    @Published var vinylTonearmFinish: String { didSet { set("vinyl_tonearm_finish", Self.normalizeVinylTonearmFinish(vinylTonearmFinish)) } }
    @Published var vinylTonearmSizePercent: Int { didSet { set("vinyl_tonearm_size_percent", Self.clampVinylTonearmSizePercent(vinylTonearmSizePercent)) } }
    @Published var backgroundMode: String { didSet { set("background_mode", backgroundMode); bumpBackgroundRevisionIfNeeded() } }
    @Published var backgroundBrightness: Int { didSet { set("background_brightness", backgroundBrightness); bumpBackgroundRevisionIfNeeded() } }
    @Published var backgroundBlur: Int { didSet { set("background_blur", backgroundBlur); bumpBackgroundRevisionIfNeeded() } }
    @Published var backgroundNoiseEnabled: Bool { didSet { set("background_noise", backgroundNoiseEnabled); bumpBackgroundRevisionIfNeeded() } }
    @Published var backgroundReduceMotionEnabled: Bool { didSet { set("background_reduce_motion", backgroundReduceMotionEnabled); bumpBackgroundRevisionIfNeeded() } }
    @Published var backgroundSolidColor: String { didSet { set("background_solid_color", Self.normalizeHexColor(backgroundSolidColor, fallback: "#1e3a8a")); bumpBackgroundRevisionIfNeeded() } }
    @Published var backgroundVideoScale: Int { didSet { set("background_video_scale", Self.clampBackgroundVideoScale(backgroundVideoScale)); bumpBackgroundRevisionIfNeeded() } }
    @Published var backgroundVideoFallback: String { didSet { set("background_video_fallback", Self.normalizeVideoFallback(backgroundVideoFallback)); bumpBackgroundRevisionIfNeeded() } }
    @Published var backgroundVideoAspect: String { didSet { set("background_video_aspect", AppearancePolicy.videoAspect(backgroundVideoAspect)); bumpBackgroundRevisionIfNeeded() } }
    @Published var backgroundVideoEdgeToEdge: Bool { didSet { set("background_video_edge_to_edge", backgroundVideoEdgeToEdge); bumpBackgroundRevisionIfNeeded() } }
    @Published var backgroundArtworkFixed: Bool { didSet { set("background_artwork_fixed", backgroundArtworkFixed); bumpBackgroundRevisionIfNeeded() } }
    @Published var spotifyClientId: String { didSet { set("spotify_client_id", spotifyClientId) } }
    @Published var spotifyClientSecret: String { didSet { setSecure("spotify_client_secret", spotifyClientSecret) } }
    @Published var spotifyWebAPIEnabled: Bool { didSet { set("spotify_web_api_enabled", spotifyWebAPIEnabled) } }
    @Published private(set) var lyricsProviderOrder: [String] { didSet { saveLyricsProviderSettingsIfNeeded() } }
    @Published private(set) var lyricsProviderEnabled: [String: Bool] { didSet { saveLyricsProviderSettingsIfNeeded() } }
    @Published private(set) var lyricsProviderTypes: [String: [String: Bool]] { didSet { saveLyricsProviderSettingsIfNeeded() } }
    @Published private(set) var lrclibCustomEndpoint: String { didSet { set(LrclibEndpoint.settingsKey, lrclibCustomEndpoint) } }
    @Published private(set) var aiProviderOrder: [String] { didSet { saveAIProviderSettingsIfNeeded() } }
    @Published private(set) var aiProviderEnabled: [String: Bool] { didSet { saveAIProviderSettingsIfNeeded() } }
    @Published private(set) var aiProviderProfiles: [String: AIProviderProfile] { didSet { saveAIProviderSettingsIfNeeded() } }
    @Published var preferSyncDataProvider: Bool { didSet { set("lyrics_prefer_sync_data_provider", preferSyncDataProvider) } }
    @Published var preferLyricsTypeOverProviderOrder: Bool { didSet { set("lyrics_prefer_type_over_provider", preferLyricsTypeOverProviderOrder) } }
    /// Local AI settings stay on this device: the model files and memory they describe are local.
    @Published var localAITier: String { didSet { set("local_ai_tier_v1", LocalAI.Tier.stored(localAITier).rawValue) } }
    @Published var localAIProcessor: String { didSet { set("local_ai_processor_v1", LocalAI.Processor.stored(localAIProcessor).rawValue) } }
    @Published var localAIIdleMinutes: Int { didSet { set("local_ai_idle_minutes_v1", LocalAI.normalizedIdleMinutes(localAIIdleMinutes)) } }
    /// Manual light/dark choice of the settings screens; a device preference, not cloud-synced.
    @Published var settingsTheme: String { didSet { set("settings_theme", SettingsTheme.normalized(settingsTheme)) } }
    @Published private(set) var languageRulesRevision = 0
    @Published private(set) var backgroundSettingsRevision = 0
    @Published private(set) var typographyRevision = 0
    @Published private(set) var speakerColorRevision = 0

    private let defaults: UserDefaults
    private var isBootstrapping = true
    private var isApplyingRuleState = false
    private var isSwitchingAIProviderProfile = false
    private var cachedSnapshot: Snapshot?
    private var cachedRuleConfig: (raw: RuleConfigRawSignature, value: RuleConfig)?
    private var snapshotInvalidationCancellable: AnyCancellable?
    private let visualSettingsCacheLock = NSLock()
    private let ruleConfigCacheLock = NSLock()
    private var cachedTypographySettings: (raw: String?, value: TypographySettings)?
    private var cachedSpeakerColorSettings: (raw: String?, value: SpeakerColorSettings)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let provider = Self.providerById(defaults.string(forKey: "provider") ?? "gemini")
        let loadedAIProviderProfiles = Self.loadAIProviderProfiles(defaults: defaults, selectedProvider: provider)
        let selectedAIProviderProfile = loadedAIProviderProfiles[provider.id] ?? AIProviderProfile.defaults(for: provider)
        let loadedAIProviderEnabled = Self.loadAIProviderEnabled(defaults: defaults, selectedProvider: provider)
        let loadedRuleConfig = Self.loadRuleConfig(defaults: defaults)
        let loadedOutputLang = Self.storedOutputLanguage(defaults: defaults, ruleConfig: loadedRuleConfig)
        let ruleConfig = loadedRuleConfig.withTarget(loadedOutputLang)
        providerId = provider.id
        uiLang = Self.normalizedUiLanguage(defaults.string(forKey: "ui_lang") ?? Self.autoTargetLanguage())
        outputLang = loadedOutputLang
        pronunciationNotation = Self.normalizePronunciationNotation(
            defaults.string(forKey: "pronunciation_notation_v1")
        )
        translationEnabled = ruleConfig.defaultRule.translationEnabled
        pronunciationEnabled = ruleConfig.defaultRule.pronunciationEnabled
        bingTranslateEnabled = loadedAIProviderEnabled[KeylessTranslationProviders.bingId] ?? true
        googleTranslateEnabled = loadedAIProviderEnabled[KeylessTranslationProviders.googleId] ?? true
        metadataTranslationEnabled = defaults.object(forKey: "metadata_translation_enabled") as? Bool ?? false
        japaneseFuriganaEnabled = defaults.object(forKey: "japanese_furigana_enabled") as? Bool ?? false
        culturalAnnotationsEnabled = defaults.object(forKey: "cultural_annotations_enabled") as? Bool ?? false
        culturalAnnotationsFontFamily = Self.normalizeCulturalFontFamily(defaults.string(forKey: "cultural_annotations_font_family") ?? "pretendard")
        culturalAnnotationsFontSize = Self.clampCulturalFontSize(defaults.object(forKey: "cultural_annotations_font_size") as? Int ?? 14)
        culturalAnnotationsFontWeight = Self.clampCulturalFontWeight(defaults.object(forKey: "cultural_annotations_font_weight") as? Int ?? 300)
        culturalAnnotationsOpacity = Self.clampCulturalOpacity(defaults.object(forKey: "cultural_annotations_opacity") as? Int ?? 60)
        culturalAnnotationsVinylFontFamily = Self.normalizeCulturalFontFamily(defaults.string(forKey: "cultural_annotations_vinyl_font_family") ?? "pretendard")
        culturalAnnotationsVinylFontSize = Self.clampCulturalFontSize(defaults.object(forKey: "cultural_annotations_vinyl_font_size") as? Int ?? 12)
        culturalAnnotationsVinylFontWeight = Self.clampCulturalFontWeight(defaults.object(forKey: "cultural_annotations_vinyl_font_weight") as? Int ?? 300)
        culturalAnnotationsVinylOpacity = Self.clampCulturalOpacity(defaults.object(forKey: "cultural_annotations_vinyl_opacity") as? Int ?? 60)
        apiKeys = selectedAIProviderProfile.apiKeys
        pollinationsAccessToken = SecureStringStore.shared.migratedString(
            forKey: "pollinations_access_token",
            legacyDefaults: defaults
        ) ?? ""
        baseUrl = selectedAIProviderProfile.baseUrl
        model = selectedAIProviderProfile.model
        maxTokens = selectedAIProviderProfile.maxTokens
        temperature = selectedAIProviderProfile.temperature
        let loadedPreviewMode = Self.normalizePreviewMode(defaults.string(forKey: "preview_mode") ?? Self.previewOriginal)
        previewMode = loadedPreviewMode
        previewItems = Self.normalizePreviewItems(defaults.object(forKey: "preview_items") as? Int ?? Self.previewItemsForMode(loadedPreviewMode))
        autoInstrumentalBreakEnabled = defaults.object(forKey: "auto_instrumental_break") as? Bool ?? true
        interludeLabelsEnabled = defaults.object(forKey: "interlude_labels_enabled") as? Bool ?? true
        syncedLyricsKaraokeAnimationEnabled = defaults.object(forKey: "synced_lyrics_karaoke_animation") as? Bool ?? false
        karaokeBounceEffectEnabled = defaults.object(forKey: "karaoke_bounce_effect") as? Bool ?? true
        karaokeMotionStyle = Self.normalizeKaraokeMotionStyle(defaults.string(forKey: "karaoke_motion_style"))
        pronunciationFirstEnabled = defaults.object(forKey: "pronunciation_first_enabled") as? Bool ?? false
        pronunciationKaraokeFillEnabled = defaults.object(forKey: "pronunciation_karaoke_fill_enabled") as? Bool ?? false
        syncedPronunciationEnabled = defaults.object(forKey: "synced_pronunciation_enabled") as? Bool ?? false
        karaokeDisplayGranularity = Self.normalizeKaraokeDisplayGranularity(
            defaults.string(forKey: "karaoke_display_granularity_v1")
                ?? ((defaults.object(forKey: "karaoke_data_as_line_synced") as? Bool ?? false)
                    ? Self.karaokeDisplayLine
                    : Self.karaokeDisplayCharacter)
        )
        useSyncCreatorSpeakerColors = defaults.object(forKey: "use_sync_creator_speaker_colors") as? Bool ?? true
        lyricsTextAlignment = Self.normalizeLyricsAlignment(defaults.string(forKey: "lyrics_text_alignment") ?? "left")
        keepScreenOn = defaults.object(forKey: "keep_screen_on") as? Bool ?? false
        landscapeAutoHideControls = defaults.object(forKey: "landscape_auto_hide_controls") as? Bool ?? true
        landscapeCenterNoLyrics = defaults.object(forKey: "landscape_center_no_lyrics") as? Bool ?? true
        titleTapAction = AppearancePolicy.titleAction(defaults.string(forKey: "title_tap_action"))
        landscapeOriginalLyricsEnabled = defaults.object(forKey: "landscape_original_lyrics") as? Bool ?? true
        landscapeArtworkEnabled = defaults.object(forKey: "landscape_artwork") as? Bool ?? true
        lyricsNotFoundNoticeEnabled = defaults.object(forKey: "lyrics_not_found_notice") as? Bool ?? true
        pipShowArtwork = defaults.object(forKey: "pip_show_artwork") as? Bool ?? true
        pipOrientation = Self.normalizePipOrientation(defaults.string(forKey: "pip_orientation") ?? Self.pipOrientationSquare)
        pipBackgroundMode = Self.normalizePipBackgroundMode(defaults.string(forKey: "pip_background_mode") ?? Self.pipBackgroundCover)
        pipLyricsTextAlignment = Self.normalizeLyricsAlignment(defaults.string(forKey: "pip_lyrics_text_alignment") ?? "center")
        pipLyricsSizePercent = Self.clampPipLyricsSizePercent(defaults.object(forKey: "pip_lyrics_size_percent") as? Int ?? 150)
        pipTranslationSizePercent = Self.clampPipTranslationSizePercent(defaults.object(forKey: "pip_translation_size_percent") as? Int ?? 100)
        vinylCoverTapEnabled = defaults.object(forKey: "vinyl_cover_tap_enabled") as? Bool ?? true
        vinylAlbumSizePercent = Self.clampVinylSizePercent(defaults.object(forKey: "vinyl_album_size_percent") as? Int ?? 100)
        vinylRecordSizePercent = Self.clampVinylSizePercent(defaults.object(forKey: "vinyl_record_size_percent") as? Int ?? 100)
        vinylAnimationsEnabled = defaults.object(forKey: "vinyl_animations_enabled") as? Bool ?? true
        vinylTrackChangeAnimationsEnabled = defaults.object(forKey: "vinyl_track_change_animations") as? Bool ?? true
        vinylRotationSpeedPercent = VinylMotionPolicy.speedPercent(defaults.object(forKey: "vinyl_rotation_speed_percent") as? Int ?? 100)
        simplifyTitleEnabled = defaults.object(forKey: "simplify_title") as? Bool ?? false
        vinylCenterRotationEnabled = defaults.object(forKey: "vinyl_center_rotation_enabled") as? Bool ?? true
        vinylLyricsEnabled = defaults.object(forKey: "vinyl_lyrics_enabled") as? Bool ?? true
        vinylTonearmStyle = Self.normalizeVinylTonearmStyle(defaults.string(forKey: "vinyl_tonearm_style") ?? Self.vinylTonearmStyleS)
        vinylTonearmFinish = Self.normalizeVinylTonearmFinish(defaults.string(forKey: "vinyl_tonearm_finish") ?? Self.vinylTonearmFinishWhite)
        vinylTonearmSizePercent = Self.clampVinylTonearmSizePercent(defaults.object(forKey: "vinyl_tonearm_size_percent") as? Int ?? 100)
        backgroundMode = Self.normalizeBackgroundMode(defaults.string(forKey: "background_mode") ?? Self.backgroundGradient)
        backgroundBrightness = min(100, max(0, defaults.object(forKey: "background_brightness") as? Int ?? 30))
        backgroundBlur = min(100, max(0, defaults.object(forKey: "background_blur") as? Int ?? 20))
        backgroundNoiseEnabled = defaults.object(forKey: "background_noise") as? Bool ?? false
        backgroundReduceMotionEnabled = defaults.object(forKey: "background_reduce_motion") as? Bool ?? false
        backgroundSolidColor = Self.normalizeHexColor(defaults.string(forKey: "background_solid_color") ?? "#1e3a8a", fallback: "#1e3a8a")
        backgroundVideoScale = Self.clampBackgroundVideoScale(defaults.object(forKey: "background_video_scale") as? Int ?? 100)
        backgroundVideoFallback = Self.normalizeVideoFallback(defaults.string(forKey: "background_video_fallback"))
        backgroundVideoAspect = AppearancePolicy.videoAspect(defaults.string(forKey: "background_video_aspect"))
        backgroundVideoEdgeToEdge = defaults.object(forKey: "background_video_edge_to_edge") as? Bool ?? true
        backgroundArtworkFixed = defaults.object(forKey: "background_artwork_fixed") as? Bool ?? false
        spotifyClientId = defaults.string(forKey: "spotify_client_id") ?? ""
        spotifyClientSecret = SecureStringStore.shared.migratedString(
            forKey: "spotify_client_secret",
            legacyDefaults: defaults
        ) ?? ""
        spotifyWebAPIEnabled = defaults.object(forKey: "spotify_web_api_enabled") as? Bool ?? false
        lyricsProviderOrder = Self.loadLyricsProviderOrder(defaults: defaults)
        lyricsProviderEnabled = Self.loadLyricsProviderEnabled(defaults: defaults)
        lyricsProviderTypes = Self.loadLyricsProviderTypes(defaults: defaults)
        let storedLrclibEndpoint = defaults.string(forKey: LrclibEndpoint.settingsKey)
        let normalizedLrclibEndpoint = LrclibEndpoint.normalized(storedLrclibEndpoint ?? "") ?? ""
        lrclibCustomEndpoint = normalizedLrclibEndpoint
        if let storedLrclibEndpoint, storedLrclibEndpoint != normalizedLrclibEndpoint {
            defaults.set(normalizedLrclibEndpoint, forKey: LrclibEndpoint.settingsKey)
        }
        aiProviderOrder = Self.loadAIProviderOrder(defaults: defaults)
        aiProviderEnabled = loadedAIProviderEnabled
        aiProviderProfiles = loadedAIProviderProfiles
        preferSyncDataProvider = defaults.object(forKey: "lyrics_prefer_sync_data_provider") as? Bool ?? true
        preferLyricsTypeOverProviderOrder = defaults.object(forKey: "lyrics_prefer_type_over_provider") as? Bool ?? true
        localAITier = LocalAI.Tier.stored(defaults.string(forKey: "local_ai_tier_v1")).rawValue
        localAIProcessor = LocalAI.Processor.stored(defaults.string(forKey: "local_ai_processor_v1")).rawValue
        localAIIdleMinutes = LocalAI.normalizedIdleMinutes(defaults.object(forKey: "local_ai_idle_minutes_v1") as? Int)
        settingsTheme = SettingsTheme.normalized(defaults.string(forKey: "settings_theme"))
        isBootstrapping = false
        snapshotInvalidationCancellable = objectWillChange.sink { [weak self] _ in
            self?.cachedSnapshot = nil
        }
    }

    func t(_ key: String) -> String {
        AppI18n.t(uiLang, key)
    }

    func tf(_ key: String, _ arguments: CVarArg...) -> String {
        AppI18n.format(uiLang, key, arguments)
    }

    /// "Auto (Japanese)" for the automatic source-language choice, with the detected language
    /// named in the UI language.
    func autoSourceLanguageLabel(_ detectedCode: String) -> String {
        tf("label.auto_target", languageDisplayName(detectedCode))
    }

    /// The language's name in the UI language, e.g. "일본어" for "ja" in Korean; the code itself
    /// only when the system has no name for it. The name never contains parentheses because the
    /// auto label already wraps it in them ("자동(중국어 간체)", not "자동(중국어(간체))").
    func languageDisplayName(_ code: String) -> String {
        let normalized = Self.normalizeLanguageCode(code)
        switch normalized {
        case "zh-CN": return t("language.chinese_simplified")
        case "zh-TW": return t("language.chinese_traditional")
        default: break
        }
        let locale = Locale(identifier: uiLang)
        var name = locale.localizedString(forIdentifier: normalized)?.trimmed ?? ""
        if name.contains("(") || name.contains("（") {
            // Script or region variants read "Name (Variant)"; use the plain language name.
            let base = normalized.split(separator: "-").first.map(String.init) ?? normalized
            name = locale.localizedString(forLanguageCode: base)?.trimmed ?? name
        }
        name = name.replacingOccurrences(
            of: #"\s*[(（]\s*([^)）]*?)\s*[)）]"#,
            with: " $1",
            options: .regularExpression
        ).trimmed
        return name.isEmpty ? code : name
    }

    func exportCloudSettings() -> [String: Any] {
        let stored = defaults.dictionaryRepresentation()
        return Self.cloudSettingKeys.reduce(into: [String: Any]()) { result, key in
            guard let value = stored[key],
                  value is String || value is NSNumber || value is Bool else { return }
            if key == LrclibEndpoint.settingsKey {
                guard let raw = value as? String, let endpoint = LrclibEndpoint.normalized(raw) else { return }
                result[key] = endpoint
                return
            }
            result[key] = value
        }
    }

    func importCloudSettings(_ values: [String: Any]) {
        for key in Self.cloudSettingKeys {
            guard let value = values[key], !(value is NSNull),
                  value is String || value is NSNumber || value is Bool else { continue }
            if key == LrclibEndpoint.settingsKey {
                guard let raw = value as? String, let endpoint = LrclibEndpoint.normalized(raw) else { continue }
                defaults.set(endpoint, forKey: key)
                continue
            }
            defaults.set(value, forKey: key)
        }

        let loaded = AppSettings(defaults: defaults)
        isSwitchingAIProviderProfile = true
        providerId = loaded.providerId
        uiLang = loaded.uiLang
        outputLang = loaded.outputLang
        pronunciationNotation = loaded.pronunciationNotation
        translationEnabled = loaded.translationEnabled
        pronunciationEnabled = loaded.pronunciationEnabled
        bingTranslateEnabled = loaded.bingTranslateEnabled
        googleTranslateEnabled = loaded.googleTranslateEnabled
        metadataTranslationEnabled = loaded.metadataTranslationEnabled
        japaneseFuriganaEnabled = loaded.japaneseFuriganaEnabled
        culturalAnnotationsEnabled = loaded.culturalAnnotationsEnabled
        culturalAnnotationsFontFamily = loaded.culturalAnnotationsFontFamily
        culturalAnnotationsFontSize = loaded.culturalAnnotationsFontSize
        culturalAnnotationsFontWeight = loaded.culturalAnnotationsFontWeight
        culturalAnnotationsOpacity = loaded.culturalAnnotationsOpacity
        culturalAnnotationsVinylFontFamily = loaded.culturalAnnotationsVinylFontFamily
        culturalAnnotationsVinylFontSize = loaded.culturalAnnotationsVinylFontSize
        culturalAnnotationsVinylFontWeight = loaded.culturalAnnotationsVinylFontWeight
        culturalAnnotationsVinylOpacity = loaded.culturalAnnotationsVinylOpacity
        aiProviderOrder = loaded.aiProviderOrder
        aiProviderEnabled = loaded.aiProviderEnabled
        aiProviderProfiles = loaded.aiProviderProfiles
        apiKeys = loaded.apiKeys
        baseUrl = loaded.baseUrl
        model = loaded.model
        maxTokens = loaded.maxTokens
        temperature = loaded.temperature
        previewMode = loaded.previewMode
        previewItems = loaded.previewItems
        autoInstrumentalBreakEnabled = loaded.autoInstrumentalBreakEnabled
        interludeLabelsEnabled = loaded.interludeLabelsEnabled
        syncedLyricsKaraokeAnimationEnabled = loaded.syncedLyricsKaraokeAnimationEnabled
        karaokeBounceEffectEnabled = loaded.karaokeBounceEffectEnabled
        karaokeMotionStyle = loaded.karaokeMotionStyle
        karaokeDisplayGranularity = loaded.karaokeDisplayGranularity
        useSyncCreatorSpeakerColors = loaded.useSyncCreatorSpeakerColors
        lyricsTextAlignment = loaded.lyricsTextAlignment
        keepScreenOn = loaded.keepScreenOn
        landscapeAutoHideControls = loaded.landscapeAutoHideControls
        landscapeCenterNoLyrics = loaded.landscapeCenterNoLyrics
        titleTapAction = loaded.titleTapAction
        landscapeOriginalLyricsEnabled = loaded.landscapeOriginalLyricsEnabled
        landscapeArtworkEnabled = loaded.landscapeArtworkEnabled
        lyricsNotFoundNoticeEnabled = loaded.lyricsNotFoundNoticeEnabled
        pipShowArtwork = loaded.pipShowArtwork
        pipOrientation = loaded.pipOrientation
        pipBackgroundMode = loaded.pipBackgroundMode
        pipLyricsTextAlignment = loaded.pipLyricsTextAlignment
        pipLyricsSizePercent = loaded.pipLyricsSizePercent
        pipTranslationSizePercent = loaded.pipTranslationSizePercent
        vinylCoverTapEnabled = loaded.vinylCoverTapEnabled
        vinylAlbumSizePercent = loaded.vinylAlbumSizePercent
        vinylRecordSizePercent = loaded.vinylRecordSizePercent
        vinylAnimationsEnabled = loaded.vinylAnimationsEnabled
        vinylTrackChangeAnimationsEnabled = loaded.vinylTrackChangeAnimationsEnabled
        vinylRotationSpeedPercent = loaded.vinylRotationSpeedPercent
        simplifyTitleEnabled = loaded.simplifyTitleEnabled
        vinylCenterRotationEnabled = loaded.vinylCenterRotationEnabled
        vinylLyricsEnabled = loaded.vinylLyricsEnabled
        vinylTonearmStyle = loaded.vinylTonearmStyle
        vinylTonearmFinish = loaded.vinylTonearmFinish
        vinylTonearmSizePercent = loaded.vinylTonearmSizePercent
        backgroundMode = loaded.backgroundMode
        backgroundBrightness = loaded.backgroundBrightness
        backgroundBlur = loaded.backgroundBlur
        backgroundNoiseEnabled = loaded.backgroundNoiseEnabled
        backgroundReduceMotionEnabled = loaded.backgroundReduceMotionEnabled
        backgroundSolidColor = loaded.backgroundSolidColor
        backgroundVideoScale = loaded.backgroundVideoScale
        backgroundVideoFallback = loaded.backgroundVideoFallback
        backgroundVideoAspect = loaded.backgroundVideoAspect
        backgroundVideoEdgeToEdge = loaded.backgroundVideoEdgeToEdge
        backgroundArtworkFixed = loaded.backgroundArtworkFixed
        lyricsProviderOrder = loaded.lyricsProviderOrder
        lyricsProviderEnabled = loaded.lyricsProviderEnabled
        lyricsProviderTypes = loaded.lyricsProviderTypes
        lrclibCustomEndpoint = loaded.lrclibCustomEndpoint
        preferSyncDataProvider = loaded.preferSyncDataProvider
        preferLyricsTypeOverProviderOrder = loaded.preferLyricsTypeOverProviderOrder
        isSwitchingAIProviderProfile = false
        cachedTypographySettings = nil
        cachedSpeakerColorSettings = nil
        invalidateRuleConfigCache()
        cachedSnapshot = nil
        languageRulesRevision += 1
        backgroundSettingsRevision += 1
        typographyRevision += 1
        speakerColorRevision += 1
    }

    func selectedLyricsProvider(trackKey: String) -> String {
        guard !trackKey.isEmpty else { return "" }
        let id = defaults.string(forKey: "track_lyrics_provider." + trackKey) ?? ""
        return Self.lyricsProviderById(id) == nil ? "" : id
    }

    func selectLyricsProvider(_ id: String, trackKey: String) {
        guard !trackKey.isEmpty else { return }
        objectWillChange.send()
        let key = "track_lyrics_provider." + trackKey
        if Self.lyricsProviderById(id) != nil { defaults.set(id, forKey: key) }
        else { defaults.removeObject(forKey: key) }
    }

    func snapshotForTrack(_ trackKey: String) -> Snapshot {
        snapshot.selectingLyricsProvider(selectedLyricsProvider(trackKey: trackKey))
    }

    var snapshot: Snapshot {
        if let cachedSnapshot {
            return cachedSnapshot
        }
        let ruleConfig = ruleConfig().withTarget(outputLang)
        let snapshot = Snapshot(
            uiLang: uiLang,
            outputLang: outputLang,
            pronunciationNotation: Self.normalizePronunciationNotation(pronunciationNotation),
            provider: Self.providerById(providerId),
            defaultRule: ruleConfig.defaultRule,
            languageRules: ruleConfig.languageRules,
            translationEnabled: ruleConfig.defaultRule.translationEnabled,
            pronunciationEnabled: ruleConfig.defaultRule.pronunciationEnabled,
            bingTranslateEnabled: bingTranslateEnabled,
            googleTranslateEnabled: googleTranslateEnabled,
            aiProviderOrder: aiProviderOrder,
            aiProviderEnabled: aiProviderEnabled,
            aiProviderProfiles: aiProviderProfiles,
            metadataTranslationEnabled: metadataTranslationEnabled,
            japaneseFuriganaEnabled: japaneseFuriganaEnabled,
            culturalAnnotationsEnabled: culturalAnnotationsEnabled,
            culturalAnnotationsFontFamily: Self.normalizeCulturalFontFamily(culturalAnnotationsFontFamily),
            culturalAnnotationsFontSize: Self.clampCulturalFontSize(culturalAnnotationsFontSize),
            culturalAnnotationsFontWeight: Self.clampCulturalFontWeight(culturalAnnotationsFontWeight),
            culturalAnnotationsOpacity: Self.clampCulturalOpacity(culturalAnnotationsOpacity),
            culturalAnnotationsVinylFontFamily: Self.normalizeCulturalFontFamily(culturalAnnotationsVinylFontFamily),
            culturalAnnotationsVinylFontSize: Self.clampCulturalFontSize(culturalAnnotationsVinylFontSize),
            culturalAnnotationsVinylFontWeight: Self.clampCulturalFontWeight(culturalAnnotationsVinylFontWeight),
            culturalAnnotationsVinylOpacity: Self.clampCulturalOpacity(culturalAnnotationsVinylOpacity),
            apiKeys: apiKeys,
            pollinationsAccessToken: pollinationsAccessToken,
            baseUrl: baseUrl,
            model: model,
            maxTokens: maxTokens,
            temperature: temperature,
            previewMode: previewMode,
            previewItems: Self.normalizePreviewItems(previewItems),
            autoInstrumentalBreakEnabled: autoInstrumentalBreakEnabled,
            interludeLabelsEnabled: interludeLabelsEnabled,
            syncedLyricsKaraokeAnimationEnabled: syncedLyricsKaraokeAnimationEnabled,
            karaokeBounceEffectEnabled: karaokeBounceEffectEnabled,
            karaokeMotionStyle: Self.normalizeKaraokeMotionStyle(karaokeMotionStyle),
            karaokeDisplayGranularity: Self.normalizeKaraokeDisplayGranularity(karaokeDisplayGranularity),
            useSyncCreatorSpeakerColors: useSyncCreatorSpeakerColors,
            lyricsTextAlignment: lyricsTextAlignment,
            keepScreenOn: keepScreenOn,
            landscapeAutoHideControls: landscapeAutoHideControls,
            landscapeCenterNoLyrics: landscapeCenterNoLyrics,
            pipShowArtwork: pipShowArtwork,
            pipOrientation: Self.normalizePipOrientation(pipOrientation),
            pipBackgroundMode: Self.normalizePipBackgroundMode(pipBackgroundMode),
            pipLyricsTextAlignment: Self.normalizeLyricsAlignment(pipLyricsTextAlignment),
            pipLyricsSizePercent: Self.clampPipLyricsSizePercent(pipLyricsSizePercent),
            pipTranslationSizePercent: Self.clampPipTranslationSizePercent(pipTranslationSizePercent),
            backgroundMode: backgroundMode,
            backgroundBrightness: backgroundBrightness,
            backgroundBlur: backgroundBlur,
            backgroundNoiseEnabled: backgroundNoiseEnabled,
            backgroundReduceMotionEnabled: backgroundReduceMotionEnabled,
            backgroundSolidColor: backgroundSolidColor,
            backgroundVideoScale: backgroundVideoScale,
            typography: typographySettings(),
            speakerColors: speakerColorSettings(),
            spotifyClientId: spotifyClientId,
            spotifyClientSecret: spotifyClientSecret,
            spotifyWebAPIEnabled: spotifyWebAPIEnabled,
            lyricsProviderOrder: lyricsProviderOrder,
            lyricsProviderEnabled: lyricsProviderEnabled,
            lyricsProviderTypes: lyricsProviderTypes,
            lrclibCustomEndpoint: lrclibCustomEndpoint,
            preferSyncDataProvider: preferSyncDataProvider,
            preferLyricsTypeOverProviderOrder: preferLyricsTypeOverProviderOrder,
            localAITier: LocalAI.Tier.stored(localAITier).rawValue,
            localAIProcessor: LocalAI.Processor.stored(localAIProcessor).rawValue,
            localAIIdleMinutes: LocalAI.normalizedIdleMinutes(localAIIdleMinutes),
            syncedPronunciationEnabled: syncedPronunciationEnabled
        )
        cachedSnapshot = snapshot
        return snapshot
    }

    func setProvider(_ id: String) {
        let provider = Self.providerById(id)
        guard provider.id != providerId else { return }
        saveAIProviderProfileFromPublished()
        isSwitchingAIProviderProfile = true
        providerId = provider.id
        let profile = aiProviderProfiles[provider.id] ?? AIProviderProfile.defaults(for: provider)
        apiKeys = profile.apiKeys
        baseUrl = profile.baseUrl
        model = profile.model
        maxTokens = profile.maxTokens
        temperature = profile.temperature
        isSwitchingAIProviderProfile = false
    }

    func setAIProviderEnabled(_ providerId: String, enabled: Bool) {
        guard let provider = Self.aiProviderById(providerId) else { return }
        aiProviderEnabled[provider.id] = enabled
        if provider.id == KeylessTranslationProviders.bingId {
            bingTranslateEnabled = enabled
        } else if provider.id == KeylessTranslationProviders.googleId {
            googleTranslateEnabled = enabled
        }
    }

    func moveAIProvider(_ providerId: String, relativeTo targetId: String, after: Bool) {
        guard providerId != targetId,
              let sourceIndex = aiProviderOrder.firstIndex(of: providerId),
              let targetIndex = aiProviderOrder.firstIndex(of: targetId) else { return }
        aiProviderOrder.remove(at: sourceIndex)
        let adjustedTarget = sourceIndex < targetIndex ? targetIndex - 1 : targetIndex
        let insertionIndex = min(aiProviderOrder.count, max(0, adjustedTarget + (after ? 1 : 0)))
        aiProviderOrder.insert(providerId, at: insertionIndex)
    }

    func setPreviewItems(_ items: Int) {
        previewItems = Self.normalizePreviewItems(items)
    }

    func setLyricsProviderEnabled(_ providerId: String, enabled: Bool) {
        guard Self.lyricsProviderById(providerId) != nil else { return }
        lyricsProviderEnabled[providerId] = enabled
    }

    func setLyricsProviderTypeEnabled(_ providerId: String, type: String, enabled: Bool) {
        guard Self.lyricsProviderById(providerId) != nil,
              [Self.lyricsTypeKaraoke, Self.lyricsTypeSynced, Self.lyricsTypePlain].contains(type) else {
            return
        }
        var values = lyricsProviderTypes[providerId] ?? Self.defaultLyricsProviderTypes()
        values[type] = enabled
        lyricsProviderTypes[providerId] = values
    }

    @discardableResult
    func setLrclibCustomEndpoint(_ value: String) -> Bool {
        guard let normalized = LrclibEndpoint.normalized(value) else { return false }
        lrclibCustomEndpoint = normalized
        return true
    }

    /// Puts a provider before or after another one; the places of providers that are off do not count.
    func moveLyricsProvider(_ providerId: String, relativeTo targetId: String, after: Bool) {
        guard providerId != targetId, lyricsProviderOrder.contains(targetId),
              let source = lyricsProviderOrder.firstIndex(of: providerId) else { return }
        var order = lyricsProviderOrder
        order.remove(at: source)
        guard let target = order.firstIndex(of: targetId) else { return }
        order.insert(providerId, at: after ? target + 1 : target)
        lyricsProviderOrder = order
    }

    func languageRule(for sourceLang: String) -> LanguageRule {
        snapshot.ruleForSource(sourceLang)
    }

    func setLanguageRule(sourceLang: String, translationEnabled: Bool, pronunciationEnabled: Bool, targetLang: String? = nil) {
        let source = Self.normalizeSourceLanguageKey(sourceLang)
        let current = ruleConfig().withTarget(outputLang)
        let target = Self.defaultSourceLang == source
            ? Self.normalizeOutputLanguage(targetLang ?? current.defaultRule.targetLang)
            : current.defaultRule.targetLang
        let nextRule = LanguageRule(
            sourceLang: source,
            translationEnabled: translationEnabled,
            pronunciationEnabled: pronunciationEnabled,
            targetLang: target
        )
        var defaultRule = current.defaultRule
        var rules = current.languageRules
        if source == Self.defaultSourceLang {
            defaultRule = nextRule
        } else {
            rules[source] = nextRule
        }
        saveRuleConfig(defaultRule: defaultRule, rules: rules)
        defaults.set(defaultRule.translationEnabled, forKey: "translation_enabled")
        defaults.set(defaultRule.pronunciationEnabled, forKey: "pronunciation_enabled")
        defaults.set(defaultRule.targetLang, forKey: "output_lang")
        applyDefaultRuleState(defaultRule)
        languageRulesRevision += 1
    }

    func shouldPromptForFirstLanguage(_ sourceLang: String) -> Bool {
        let source = Self.normalizeSourceLanguageKey(sourceLang)
        guard source != Self.defaultSourceLang,
              !["auto", "unknown", "und"].contains(source.lowercased()) else {
            return false
        }
        let current = snapshot
        if current.languageRules[source] != nil {
            return false
        }
        if let separator = source.firstIndex(of: "-"),
           current.languageRules[String(source[..<separator])] != nil {
            return false
        }
        let prompted = Set(defaults.stringArray(forKey: Self.firstLanguagePromptedKey) ?? [])
        if prompted.contains(source.lowercased()) {
            return false
        }
        return !Self.isSameLanguage(source, current.resolveTargetLanguage(sourceLang: source))
    }

    func markFirstLanguagePrompted(_ sourceLang: String) {
        let source = Self.normalizeSourceLanguageKey(sourceLang).lowercased()
        guard source != Self.defaultSourceLang, !source.isEmpty else { return }
        var prompted = Set(defaults.stringArray(forKey: Self.firstLanguagePromptedKey) ?? [])
        if prompted.insert(source).inserted {
            defaults.set(prompted.sorted(), forKey: Self.firstLanguagePromptedKey)
        }
    }

    func resetLanguageRule(sourceLang: String) {
        let source = Self.normalizeSourceLanguageKey(sourceLang)
        guard source != Self.defaultSourceLang else { return }
        let current = ruleConfig().withTarget(outputLang)
        var rules = current.languageRules
        rules.removeValue(forKey: source)
        saveRuleConfig(defaultRule: current.defaultRule, rules: rules)
        languageRulesRevision += 1
    }

    func typographySettings() -> TypographySettings {
        visualSettingsCacheLock.lock()
        defer { visualSettingsCacheLock.unlock() }
        let raw = defaults.string(forKey: "typography_settings_v1")
        if let cachedTypographySettings,
           cachedTypographySettings.raw == raw {
            return cachedTypographySettings.value
        }
        var storedObject: [String: Any] = [:]
        if let raw,
           let data = raw.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            storedObject = object
        }
        var styles: [String: TypographyStyle] = [:]
        for slot in Self.allTypographySlots {
            if let slotObject = storedObject[slot.id] as? [String: Any] {
                styles[slot.id] = TypographyStyle(
                    sizePercent: slotObject["size"] as? Int ?? slot.defaultSizePercent,
                    weight: slotObject["weight"] as? String ?? slot.defaultWeight,
                    slot: slot
                )
            } else {
                styles[slot.id] = slot.defaultStyle
            }
        }
        let settings = TypographySettings(styles: styles)
        cachedTypographySettings = (raw, settings)
        return settings
    }

    func setTypographyStyle(slotId: String, sizePercent: Int, weight: String) {
        let slot = Self.typographySlotById(slotId)
        var styles = typographySettings().styles
        styles[slot.id] = TypographyStyle(sizePercent: sizePercent, weight: weight, slot: slot)
        saveTypographySettings(TypographySettings(styles: styles))
        typographyRevision += 1
    }

    func speakerColorSettings() -> SpeakerColorSettings {
        visualSettingsCacheLock.lock()
        defer { visualSettingsCacheLock.unlock() }
        let raw = defaults.string(forKey: "speaker_color_settings_v1")
        if let cachedSpeakerColorSettings,
           cachedSpeakerColorSettings.raw == raw {
            return cachedSpeakerColorSettings.value
        }
        var storedObject: [String: Any] = [:]
        if let raw,
           let data = raw.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            storedObject = object
        }
        var colors: [String: String] = [:]
        for slot in Self.speakerColorSlots {
            colors[slot.id] = Self.normalizeHexColor(storedObject[slot.id] as? String ?? "", fallback: slot.defaultColor)
        }
        let settings = SpeakerColorSettings(colors: colors)
        cachedSpeakerColorSettings = (raw, settings)
        return settings
    }

    func setSpeakerColor(slotId: String, color: String) {
        let slot = Self.speakerColorSlotById(slotId)
        var colors = speakerColorSettings().colors
        colors[slot.id] = Self.normalizeHexColor(color, fallback: slot.defaultColor)
        saveSpeakerColorSettings(SpeakerColorSettings(colors: colors))
        speakerColorRevision += 1
    }

    func resetSpeakerColors() {
        defaults.removeObject(forKey: "speaker_color_settings_v1")
        cachedSnapshot = nil
        speakerColorRevision += 1
    }

    var globalBackgroundSettings: BackgroundSettings {
        BackgroundSettings(
            mode: backgroundMode,
            brightness: backgroundBrightness,
            blur: backgroundBlur,
            noise: backgroundNoiseEnabled,
            reduceMotion: backgroundReduceMotionEnabled,
            solidColor: backgroundSolidColor,
            videoScale: backgroundVideoScale,
            videoFallback: backgroundVideoFallback,
            videoAspect: backgroundVideoAspect,
            videoEdgeToEdge: backgroundVideoEdgeToEdge
        )
    }

    func effectiveBackgroundSettings(trackKey: String) -> BackgroundSettings {
        trackBackgroundSettings(trackKey) ?? globalBackgroundSettings
    }

    func trackBackgroundSettings(_ trackKey: String) -> BackgroundSettings? {
        let key = trackKey.trimmed
        guard !key.isEmpty,
              let raw = defaults.string(forKey: "track_background_settings_v1"),
              let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let settingsObject = object[key] as? [String: Any] else {
            return nil
        }
        return Self.backgroundSettings(from: settingsObject, fallback: globalBackgroundSettings)
    }

    func setTrackBackgroundSettings(_ trackKey: String, _ settings: BackgroundSettings?) {
        let key = trackKey.trimmed
        guard !key.isEmpty else { return }
        var object = trackBackgroundSettingsObject()
        if let settings {
            object[key] = Self.backgroundSettingsJson(settings)
        } else {
            object.removeValue(forKey: key)
        }
        saveTrackBackgroundSettingsObject(object)
        backgroundSettingsRevision += 1
    }

    func clearTrackBackgroundSettings(_ trackKey: String) {
        setTrackBackgroundSettings(trackKey, nil)
    }

    /// Until 2.0.28 a song that Spotify plays under another id took the id its lyrics were found with, and its own
    /// background was saved under that one. The id the song keeps now gets it as well.
    func adoptTrackBackgroundSettings(from earlier: String, to trackKey: String) {
        guard !earlier.isEmpty, earlier != trackKey, trackBackgroundSettings(trackKey) == nil,
              let settings = trackBackgroundSettings(earlier) else { return }
        setTrackBackgroundSettings(trackKey, settings)
    }

    func globalSyncOffsetMs() -> Int {
        min(10_000, max(-10_000, defaults.integer(forKey: "global_sync_offset_ms")))
    }

    func setGlobalSyncOffsetMs(_ offset: Int) {
        let safeOffset = min(10_000, max(-10_000, offset))
        if safeOffset == 0 {
            defaults.removeObject(forKey: "global_sync_offset_ms")
        } else {
            defaults.set(safeOffset, forKey: "global_sync_offset_ms")
        }
    }

    func trackSyncOffsetMs(_ key: String) -> Int {
        offsetMap("track_sync_offsets_v1")[key] ?? 0
    }

    func setTrackSyncOffsetMs(_ key: String, _ offset: Int) {
        setOffset("track_sync_offsets_v1", key: key, offset: offset)
    }

    func trackVideoSyncOffsetMs(_ key: String) -> Int {
        offsetMap("track_video_sync_offsets_v1")[key] ?? 0
    }

    func setTrackVideoSyncOffsetMs(_ key: String, _ offset: Int) {
        setOffset("track_video_sync_offsets_v1", key: key, offset: offset)
    }

    func bluetoothSyncOffsetMs(_ key: String) -> Int {
        offsetMap("bluetooth_sync_offsets_v1")[key] ?? 0
    }

    func setBluetoothSyncOffsetMs(_ key: String, _ offset: Int) {
        setOffset("bluetooth_sync_offsets_v1", key: key, offset: offset)
    }

    private func offsetMap(_ prefsKey: String) -> [String: Int] {
        guard let raw = defaults.string(forKey: prefsKey),
              let data = raw.data(using: .utf8),
              let object = try? JSONDecoder().decode([String: Int].self, from: data) else {
            return [:]
        }
        return object
    }

    private func setOffset(_ prefsKey: String, key: String, offset: Int) {
        let safeKey = key.trimmed
        guard !safeKey.isEmpty else { return }
        var map = offsetMap(prefsKey)
        let safeOffset = min(10_000, max(-10_000, offset))
        if safeOffset == 0 {
            map.removeValue(forKey: safeKey)
        } else {
            map[safeKey] = safeOffset
        }
        if let data = try? JSONEncoder().encode(map), let raw = String(data: data, encoding: .utf8) {
            defaults.set(raw, forKey: prefsKey)
        }
    }

    private func saveProviderIfNeeded() {
        guard !isBootstrapping else { return }
        set("provider", Self.providerById(providerId).id)
    }

    private func savePreviewModeFromPublished() {
        guard !isBootstrapping else { return }
        let normalized = Self.normalizePreviewMode(previewMode)
        defaults.set(normalized, forKey: "preview_mode")
        let items = Self.previewItemsForMode(normalized)
        if previewItems != items {
            previewItems = items
        } else {
            defaults.set(items, forKey: "preview_items")
        }
    }

    private func saveOutputLanguageFromPublished() {
        guard !isBootstrapping, !isApplyingRuleState else { return }
        let target = Self.normalizeOutputLanguage(outputLang)
        let current = ruleConfig()
        let updated = current.withTarget(target)
        saveRuleConfig(defaultRule: updated.defaultRule, rules: updated.languageRules)
        defaults.set(target, forKey: "output_lang")
        defaults.removeObject(forKey: "pronunciation_lang")
        if outputLang != target {
            applyDefaultRuleState(updated.defaultRule)
        }
        languageRulesRevision += 1
    }

    private func saveDefaultLanguageRuleFromPublished() {
        guard !isBootstrapping, !isApplyingRuleState else { return }
        let current = ruleConfig().withTarget(outputLang)
        let defaultRule = LanguageRule(
            sourceLang: Self.defaultSourceLang,
            translationEnabled: translationEnabled,
            pronunciationEnabled: pronunciationEnabled,
            targetLang: current.defaultRule.targetLang
        )
        saveRuleConfig(defaultRule: defaultRule, rules: current.languageRules)
        defaults.set(defaultRule.translationEnabled, forKey: "translation_enabled")
        defaults.set(defaultRule.pronunciationEnabled, forKey: "pronunciation_enabled")
        languageRulesRevision += 1
    }

    private func applyDefaultRuleState(_ rule: LanguageRule) {
        isApplyingRuleState = true
        outputLang = Self.normalizeOutputLanguage(rule.targetLang)
        translationEnabled = rule.translationEnabled
        pronunciationEnabled = rule.pronunciationEnabled
        isApplyingRuleState = false
    }

    private func saveRuleConfig(defaultRule: LanguageRule, rules: [String: LanguageRule]) {
        var object: [String: Any] = ["default": Self.ruleJson(defaultRule)]
        var rulesObject: [String: Any] = [:]
        for key in rules.keys.sorted() {
            guard let rule = rules[key] else { continue }
            rulesObject[key] = Self.ruleJson(rule)
        }
        object["rules"] = rulesObject
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object),
              let raw = String(data: data, encoding: .utf8) else {
            return
        }
        defaults.set(raw, forKey: "language_rules_v2")
        invalidateRuleConfigCache()
        cachedSnapshot = nil
    }

    private func saveTypographySettings(_ typography: TypographySettings) {
        var object: [String: Any] = [:]
        for slot in Self.allTypographySlots {
            let style = typography.style(slot.id)
            object[slot.id] = [
                "size": style.sizePercent,
                "weight": style.weight
            ]
        }
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object),
              let raw = String(data: data, encoding: .utf8) else {
            return
        }
        defaults.set(raw, forKey: "typography_settings_v1")
        cachedSnapshot = nil
    }

    private func saveSpeakerColorSettings(_ settings: SpeakerColorSettings) {
        var object: [String: Any] = [:]
        for slot in Self.speakerColorSlots {
            object[slot.id] = settings.hex(slot.id)
        }
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object),
              let raw = String(data: data, encoding: .utf8) else {
            return
        }
        defaults.set(raw, forKey: "speaker_color_settings_v1")
        cachedSnapshot = nil
    }

    private func saveLyricsProviderSettingsIfNeeded() {
        guard !isBootstrapping else { return }
        let order = Self.normalizedLyricsProviderOrder(lyricsProviderOrder)
        let enabled = Self.normalizedLyricsProviderEnabled(lyricsProviderEnabled)
        let types = Self.normalizedLyricsProviderTypes(lyricsProviderTypes)
        if let data = try? JSONSerialization.data(withJSONObject: order),
           let raw = String(data: data, encoding: .utf8) {
            defaults.set(raw, forKey: "lyrics_provider_order_v1")
        }
        if let data = try? JSONSerialization.data(withJSONObject: enabled),
           let raw = String(data: data, encoding: .utf8) {
            defaults.set(raw, forKey: "lyrics_provider_enabled_v1")
        }
        if let data = try? JSONSerialization.data(withJSONObject: types),
           let raw = String(data: data, encoding: .utf8) {
            defaults.set(raw, forKey: "lyrics_provider_types_v1")
        }
        cachedSnapshot = nil
    }

    var openAIConnections: [OpenAIConnection] {
        get { aiProviderProfiles["chatgpt"]?.openAIConnections ?? [] }
        set {
            var profile = aiProviderProfiles["chatgpt"] ?? AIProviderProfile.defaults(for: Self.providerById("chatgpt"))
            profile.openAIConnections = newValue
            aiProviderProfiles["chatgpt"] = profile
        }
    }

    /// Saves the connection of one provider. Which provider writes what only one can write (Snapshot.forResearch)
    /// is a choice of its own (setProvider) and stays what it was.
    func setAIProviderProfile(_ id: String, _ profile: AIProviderProfile) {
        let provider = Self.providerById(id)
        guard provider.id == id else { return }
        guard id == providerId else {
            aiProviderProfiles[id] = storedAIProviderProfile(profile, of: provider)
            return
        }
        // The chosen provider's connection also has keys of its own in the preferences.
        if apiKeys != profile.apiKeys { apiKeys = profile.apiKeys }
        if baseUrl != profile.baseUrl { baseUrl = profile.baseUrl }
        if model != profile.model { model = profile.model }
        if maxTokens != profile.maxTokens { maxTokens = profile.maxTokens }
        if temperature != profile.temperature { temperature = profile.temperature }
    }

    private func saveAIProviderProfileFromPublished() {
        guard !isBootstrapping, !isSwitchingAIProviderProfile else { return }
        let provider = Self.providerById(providerId)
        aiProviderProfiles[provider.id] = storedAIProviderProfile(
            AIProviderProfile(apiKeys: apiKeys, baseUrl: baseUrl, model: model, maxTokens: maxTokens, temperature: temperature),
            of: provider
        )
    }

    private func storedAIProviderProfile(_ profile: AIProviderProfile, of provider: Provider) -> AIProviderProfile {
        AIProviderProfile(
            openAIConnections: aiProviderProfiles[provider.id]?.openAIConnections,
            apiKeys: profile.apiKeys,
            baseUrl: profile.baseUrl.trimmed.isEmpty ? provider.defaultBaseUrl : profile.baseUrl,
            model: profile.model,
            maxTokens: max(256, profile.maxTokens),
            temperature: min(2, max(0, profile.temperature))
        )
    }

    private func syncLegacyKeylessProvider(_ providerId: String, enabled: Bool) {
        guard !isBootstrapping, aiProviderEnabled[providerId] != enabled else { return }
        aiProviderEnabled[providerId] = enabled
    }

    private func saveAIProviderSettingsIfNeeded() {
        guard !isBootstrapping else { return }
        let order = Self.normalizedAIProviderOrder(aiProviderOrder)
        let enabled = Self.normalizedAIProviderEnabled(aiProviderEnabled)
        if let data = try? JSONEncoder().encode(order), let raw = String(data: data, encoding: .utf8) {
            defaults.set(raw, forKey: "ai_provider_order_v1")
        }
        if let data = try? JSONEncoder().encode(enabled), let raw = String(data: data, encoding: .utf8) {
            defaults.set(raw, forKey: "ai_provider_enabled_v1")
        }
        if let data = try? JSONEncoder().encode(aiProviderProfiles),
           let raw = String(data: data, encoding: .utf8),
           SecureStringStore.shared.set(raw, forKey: "ai_provider_profiles_v1") {
            defaults.removeObject(forKey: "ai_provider_profiles_v1")
        }
        cachedSnapshot = nil
    }

    private func bumpBackgroundRevisionIfNeeded() {
        guard !isBootstrapping else { return }
        backgroundSettingsRevision += 1
    }

    private func trackBackgroundSettingsObject() -> [String: Any] {
        guard let raw = defaults.string(forKey: "track_background_settings_v1"),
              let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return object
    }

    private func saveTrackBackgroundSettingsObject(_ object: [String: Any]) {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object),
              let raw = String(data: data, encoding: .utf8) else {
            return
        }
        defaults.set(raw, forKey: "track_background_settings_v1")
    }

    private func set(_ key: String, _ value: String) {
        guard !isBootstrapping else { return }
        defaults.set(value, forKey: key)
    }

    private func setSecure(_ key: String, _ value: String) {
        guard !isBootstrapping else { return }
        if SecureStringStore.shared.set(value, forKey: key) {
            defaults.removeObject(forKey: key)
        }
    }

    private func set(_ key: String, _ value: Bool) {
        guard !isBootstrapping else { return }
        defaults.set(value, forKey: key)
    }

    private func set(_ key: String, _ value: Int) {
        guard !isBootstrapping else { return }
        defaults.set(value, forKey: key)
    }

    private func set(_ key: String, _ value: Double) {
        guard !isBootstrapping else { return }
        defaults.set(value, forKey: key)
    }

    static func providerById(_ id: String) -> Provider {
        providers.first { $0.id == id.trimmed.lowercased() } ?? providers[0]
    }

    static func aiProviderById(_ id: String) -> Provider? {
        allAIProviders.first { $0.id == id.trimmed.lowercased() }
    }

    static func normalizedAIProviderOrder(_ values: [String]) -> [String] {
        let known = Set(defaultAIProviderOrder)
        var seen = Set<String>()
        var result = values.compactMap { raw -> String? in
            let value = raw.trimmed.lowercased()
            guard known.contains(value), seen.insert(value).inserted else { return nil }
            return value
        }
        result.append(contentsOf: defaultAIProviderOrder.filter { seen.insert($0).inserted })
        return result
    }

    private static func normalizedAIProviderEnabled(_ values: [String: Bool]) -> [String: Bool] {
        Dictionary(uniqueKeysWithValues: allAIProviders.map { provider in
            (provider.id, values[provider.id] ?? provider.defaultEnabled)
        })
    }

    private static func loadAIProviderOrder(defaults: UserDefaults) -> [String] {
        guard let raw = defaults.string(forKey: "ai_provider_order_v1"),
              let data = raw.data(using: .utf8),
              let values = try? JSONDecoder().decode([String].self, from: data) else {
            return defaultAIProviderOrder
        }
        return normalizedAIProviderOrder(values)
    }

    private static func loadAIProviderEnabled(defaults: UserDefaults, selectedProvider: Provider) -> [String: Bool] {
        if let raw = defaults.string(forKey: "ai_provider_enabled_v1"),
           let data = raw.data(using: .utf8),
           let values = try? JSONDecoder().decode([String: Bool].self, from: data) {
            return normalizedAIProviderEnabled(values)
        }
        var migrated = normalizedAIProviderEnabled([:])
        migrated[KeylessTranslationProviders.bingId] = defaults.object(forKey: "bing_translate_enabled") as? Bool ?? true
        migrated[KeylessTranslationProviders.googleId] = defaults.object(forKey: "google_translate_enabled") as? Bool ?? true
        let hasLegacyKey = !(SecureStringStore.shared.migratedString(
            forKey: "api_keys",
            legacyDefaults: defaults
        ) ?? "").trimmed.isEmpty
        let hasPollinationsToken = selectedProvider.id == "pollinations"
            && !(SecureStringStore.shared.migratedString(
                forKey: "pollinations_access_token",
                legacyDefaults: defaults
            ) ?? "").trimmed.isEmpty
        if hasLegacyKey || hasPollinationsToken {
            migrated[selectedProvider.id] = true
        }
        return migrated
    }

    private static func loadAIProviderProfiles(defaults: UserDefaults, selectedProvider: Provider) -> [String: AIProviderProfile] {
        var profiles: [String: AIProviderProfile] = [:]
        if let raw = SecureStringStore.shared.migratedString(
            forKey: "ai_provider_profiles_v1",
            legacyDefaults: defaults
        ),
           let data = raw.data(using: .utf8),
           let values = try? JSONDecoder().decode([String: AIProviderProfile].self, from: data) {
            profiles = values
        }
        for provider in providers {
            if let stored = profiles[provider.id] {
                profiles[provider.id] = AIProviderProfile(
                    openAIConnections: stored.openAIConnections,
                    apiKeys: stored.apiKeys,
                    baseUrl: stored.baseUrl.trimmed.isEmpty ? provider.defaultBaseUrl : stored.baseUrl,
                    // A saved Sonar name (sonar-pro, ...) no longer exists on Perplexity's Agent API.
                    model: PerplexityAgentAPI.normalizeModel(providerID: provider.id, stored.model),
                    maxTokens: max(256, stored.maxTokens),
                    temperature: min(2, max(0, stored.temperature))
                )
            } else if provider.id == selectedProvider.id {
                profiles[provider.id] = AIProviderProfile(
                    apiKeys: SecureStringStore.shared.migratedString(
                        forKey: "api_keys",
                        legacyDefaults: defaults
                    ) ?? "",
                    baseUrl: defaults.string(forKey: "base_url")?.trimmed.isEmpty == false
                        ? defaults.string(forKey: "base_url")!
                        : provider.defaultBaseUrl,
                    model: PerplexityAgentAPI.normalizeModel(
                        providerID: provider.id,
                        defaults.string(forKey: "model")?.trimmed.isEmpty == false
                            ? defaults.string(forKey: "model")!
                            : provider.defaultModel
                    ),
                    maxTokens: max(256, defaults.object(forKey: "max_tokens") as? Int ?? 16000),
                    temperature: min(2, max(0, defaults.object(forKey: "temperature") as? Double ?? 0.3))
                )
            } else {
                profiles[provider.id] = AIProviderProfile.defaults(for: provider)
            }
        }
        return profiles
    }

    static func lyricsProviderById(_ id: String) -> LyricsProvider? {
        lyricsProviders.first { $0.id == id.trimmed.lowercased() }
    }

    private static func loadLyricsProviderOrder(defaults: UserDefaults) -> [String] {
        guard let raw = defaults.string(forKey: "lyrics_provider_order_v1"),
              let data = raw.data(using: .utf8),
              let values = try? JSONSerialization.jsonObject(with: data) as? [String] else {
            return defaultLyricsProviderOrder
        }
        return normalizedLyricsProviderOrder(values)
    }

    private static func loadLyricsProviderEnabled(defaults: UserDefaults) -> [String: Bool] {
        guard let raw = defaults.string(forKey: "lyrics_provider_enabled_v1"),
              let data = raw.data(using: .utf8),
              let values = try? JSONSerialization.jsonObject(with: data) as? [String: Bool] else {
            return normalizedLyricsProviderEnabled([:])
        }
        return normalizedLyricsProviderEnabled(values)
    }

    private static func loadLyricsProviderTypes(defaults: UserDefaults) -> [String: [String: Bool]] {
        guard let raw = defaults.string(forKey: "lyrics_provider_types_v1"),
              let data = raw.data(using: .utf8),
              let values = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Bool]] else {
            return normalizedLyricsProviderTypes([:])
        }
        return normalizedLyricsProviderTypes(values)
    }

    static func normalizedLyricsProviderOrder(_ values: [String]) -> [String] {
        let known = Set(defaultLyricsProviderOrder)
        var seen = Set<String>()
        var result = values.compactMap { raw -> String? in
            let value = raw.trimmed.lowercased()
            guard known.contains(value), seen.insert(value).inserted else { return nil }
            return value
        }
        for (defaultIndex, providerId) in defaultLyricsProviderOrder.enumerated() where seen.insert(providerId).inserted {
            let previous = defaultLyricsProviderOrder[..<defaultIndex].reversed().first { result.contains($0) }
            if let previous, let insertionIndex = result.firstIndex(of: previous) {
                result.insert(providerId, at: insertionIndex + 1)
                continue
            }
            let next = defaultLyricsProviderOrder.dropFirst(defaultIndex + 1).first { result.contains($0) }
            if let next, let insertionIndex = result.firstIndex(of: next) {
                result.insert(providerId, at: insertionIndex)
            } else {
                result.append(providerId)
            }
        }
        return result
    }

    private static func normalizedLyricsProviderEnabled(_ values: [String: Bool]) -> [String: Bool] {
        Dictionary(uniqueKeysWithValues: defaultLyricsProviderOrder.map { providerId in
            let fallback = lyricsProviderById(providerId)?.defaultEnabled ?? true
            return (providerId, values[providerId] ?? fallback)
        })
    }

    private static func defaultLyricsProviderTypes() -> [String: Bool] {
        [lyricsTypeKaraoke: true, lyricsTypeSynced: true, lyricsTypePlain: true]
    }

    private static func normalizedLyricsProviderTypes(_ values: [String: [String: Bool]]) -> [String: [String: Bool]] {
        Dictionary(uniqueKeysWithValues: defaultLyricsProviderOrder.map { providerId in
            let stored = values[providerId] ?? [:]
            return (
                providerId,
                [
                    lyricsTypeKaraoke: stored[lyricsTypeKaraoke] ?? true,
                    lyricsTypeSynced: stored[lyricsTypeSynced] ?? true,
                    lyricsTypePlain: stored[lyricsTypePlain] ?? true
                ]
            )
        })
    }

    static func languageInfo(_ code: String) -> Language {
        let normalized = normalizeLanguageCode(code).lowercased()
        return languages.first { $0.code.lowercased() == normalized } ?? languages[1]
    }

    static func normalizeLanguageCode(_ lang: String?) -> String {
        let value = (lang ?? "").trimmed
        if value.isEmpty { return "" }
        let lower = value.replacingOccurrences(of: "_", with: "-").lowercased()
        switch lower {
        case "jp": return "ja"
        case "kr": return "ko"
        case "cn", "zh", "zh-hans", "zh-cn", "zh-sg": return "zh-CN"
        case "tw", "hk", "zh-hant", "zh-tw", "zh-hk": return "zh-TW"
        default:
            if let language = languages.first(where: { $0.code.lowercased() == lower }) {
                return language.code
            }
            let base = lower.split(separator: "-").first.map(String.init) ?? lower
            return languages.first(where: { $0.code.lowercased() == base })?.code ?? value
        }
    }

    static func normalizeSourceLanguageKey(_ lang: String?) -> String {
        let value = (lang ?? "").trimmed
        if value.isEmpty
            || value.caseInsensitiveCompare(defaultSourceLang) == .orderedSame
            || value == "*"
            || value.caseInsensitiveCompare("all") == .orderedSame {
            return defaultSourceLang
        }
        let normalized = normalizeLanguageCode(value)
        return normalized.isEmpty ? defaultSourceLang : normalized
    }

    static func normalizeOutputLanguage(_ lang: String?) -> String {
        let value = (lang ?? "").trimmed
        if value.isEmpty
            || value.lowercased() == "auto"
            || value.lowercased() == "ui"
            || value.lowercased() == "ui_lang"
            || value.lowercased() == "ui_language"
            || value.lowercased() == outputLangSameUI {
            return outputLangSameUI
        }
        let normalized = normalizeLanguageCode(value)
        return languages.contains { $0.code.lowercased() == normalized.lowercased() } ? normalized : outputLangSameUI
    }

    static func resolveOutputLanguage(_ outputLang: String, uiLang: String) -> String {
        let normalized = normalizeOutputLanguage(outputLang)
        if normalized == outputLangSameUI {
            let ui = normalizedUiLanguage(uiLang)
            return languages.contains { $0.code.lowercased() == ui.lowercased() } ? ui : autoTargetLanguage()
        }
        return normalizeLanguageCode(normalized)
    }

    static func normalizePronunciationNotation(_ notation: String?) -> String {
        switch (notation ?? "").trimmed.lowercased() {
        case pronunciationNotationLatin:
            return pronunciationNotationLatin
        case pronunciationNotationIPA:
            return pronunciationNotationIPA
        default:
            return pronunciationNotationTranslation
        }
    }

    static func normalizedUiLanguage(_ lang: String?) -> String {
        let normalized = normalizeLanguageCode(lang)
        if languages.contains(where: { $0.code.lowercased() == normalized.lowercased() }) {
            return normalized
        }
        let auto = autoTargetLanguage()
        return languages.contains(where: { $0.code.lowercased() == auto.lowercased() }) ? auto : "en"
    }

    static func normalizePreviewMode(_ mode: String?) -> String {
        let value = (mode ?? "").trimmed.lowercased()
        if value == previewTranslation { return previewTranslation }
        if value == previewPronunciation { return previewPronunciation }
        return previewOriginal
    }

    static func normalizeTypographyWeight(_ weight: String?, fallback: String = typoWeightSemibold) -> String {
        let value = (weight ?? "").trimmed.lowercased()
        if value == typoWeightRegular || value == typoWeightSemibold || value == typoWeightBold {
            return value
        }
        let safeFallback = fallback.trimmed.lowercased()
        if safeFallback == typoWeightRegular || safeFallback == typoWeightBold {
            return safeFallback
        }
        return typoWeightSemibold
    }

    static func typographySlotById(_ slotId: String?) -> TypographySlot {
        let normalized = (slotId ?? "").trimmed
        return allTypographySlots.first { $0.id == normalized } ?? typographySlots[0]
    }

    static func clampVinylSizePercent(_ value: Int) -> Int {
        min(140, max(70, value))
    }

    static func clampVinylTonearmSizePercent(_ value: Int) -> Int {
        min(120, max(80, value))
    }

    static func normalizeVinylTonearmStyle(_ value: String?) -> String {
        switch (value ?? "").trimmed {
        case vinylTonearmStyleStraight, vinylTonearmStyleJ, vinylTonearmStyleLinear:
            return (value ?? "").trimmed
        default:
            return vinylTonearmStyleS
        }
    }

    static func normalizeVinylTonearmFinish(_ value: String?) -> String {
        switch (value ?? "").trimmed {
        case vinylTonearmFinishSilver, vinylTonearmFinishBlack:
            return (value ?? "").trimmed
        default:
            return vinylTonearmFinishWhite
        }
    }

    static func speakerColorSlotById(_ slotId: String?) -> SpeakerColorSlot {
        let normalized = (slotId ?? "").trimmed
        return speakerColorSlots.first { $0.id == normalized } ?? speakerColorSlots[0]
    }

    static func normalizePreviewItems(_ previewItems: Int) -> Int {
        let allowed = previewItemOriginal | previewItemPronunciation | previewItemTranslation
        return previewItems & allowed
    }

    static func previewItemEnabled(_ previewItems: Int, _ item: Int) -> Bool {
        (normalizePreviewItems(previewItems) & item) == item
    }

    static func normalizeBackgroundMode(_ mode: String?) -> String {
        let value = (mode ?? "").trimmed.lowercased()
        if [backgroundGradient, backgroundBlurGradient, backgroundVideo, backgroundSolid].contains(value) {
            return value
        }
        return backgroundGradient
    }

    static func normalizeVideoFallback(_ mode: String?) -> String {
        [backgroundGradient, backgroundBlurGradient, backgroundSolid].contains(mode ?? "") ? mode! : backgroundBlurGradient
    }

    static func normalizeLyricsAlignment(_ alignment: String?) -> String {
        let value = (alignment ?? "").trimmed.lowercased()
        if value == "center" || value == "right" {
            return value
        }
        return "left"
    }

    static func normalizeKaraokeMotionStyle(_ style: String?) -> String {
        (style ?? "").trimmed.lowercased() == karaokeMotionExpressive ? karaokeMotionExpressive : karaokeMotionClassic
    }

    static func normalizeKaraokeDisplayGranularity(_ granularity: String?) -> String {
        switch (granularity ?? "").trimmed.lowercased() {
        case karaokeDisplayWord:
            return karaokeDisplayWord
        case karaokeDisplayLine:
            return karaokeDisplayLine
        default:
            return karaokeDisplayCharacter
        }
    }

    static func normalizePipOrientation(_ orientation: String?) -> String {
        let value = (orientation ?? "").trimmed.lowercased()
        if value == pipOrientationPortrait { return pipOrientationPortrait }
        if value == pipOrientationSquare { return pipOrientationSquare }
        return pipOrientationLandscape
    }

    static func normalizePipBackgroundMode(_ mode: String?) -> String {
        let value = (mode ?? "").trimmed.lowercased()
        if [pipBackgroundCover, pipBackgroundBlur, pipBackgroundGradient, pipBackgroundSolid].contains(value) {
            return value
        }
        switch value {
        case "artwork": return pipBackgroundCover
        case "blur-gradient": return pipBackgroundGradient
        default: return pipBackgroundCover
        }
    }

    static func normalizeHexColor(_ color: String, fallback: String) -> String {
        let value = color.trimmed
        guard value.range(of: #"^#?[0-9a-fA-F]{6}$"#, options: .regularExpression) != nil else {
            return fallback
        }
        return (value.hasPrefix("#") ? value : "#\(value)").lowercased()
    }

    static func isHexColor(_ color: String) -> Bool {
        color.trimmed.range(of: #"^#?[0-9a-fA-F]{6}$"#, options: .regularExpression) != nil
    }

    static func clampBackgroundVideoScale(_ value: Int) -> Int {
        min(180, max(100, value))
    }

    static func clampPipLyricsSizePercent(_ value: Int) -> Int {
        min(180, max(50, value))
    }

    static func clampPipTranslationSizePercent(_ value: Int) -> Int {
        min(250, max(50, value))
    }

    static func normalizeCulturalFontFamily(_ value: String?) -> String {
        let normalized = (value ?? "").trimmed.lowercased()
        return ["pretendard", "system", "serif", "monospace"].contains(normalized)
            ? normalized
            : "pretendard"
    }

    static func clampCulturalFontSize(_ value: Int) -> Int {
        min(28, max(10, value))
    }

    static func clampCulturalFontWeight(_ value: Int) -> Int {
        min(900, max(100, Int((Double(value) / 100).rounded()) * 100))
    }

    static func clampCulturalOpacity(_ value: Int) -> Int {
        min(100, max(20, value))
    }

    static func autoTargetLanguage() -> String {
        // The app bundle declares no localizations, so Locale.current reports English on every
        // device. The user's preferred languages keep the device language and its fallbacks.
        for identifier in Locale.preferredLanguages {
            if let code = uiLanguageCode(forPreferredLanguage: identifier) {
                return code
            }
        }
        return "en"
    }

    /// "zh-Hant-HK" → "zh-TW", "zh-Hans-CN" → "zh-CN", "pt-BR" → "pt", "ko-KR" → "ko";
    /// nil for a language the app is not translated into.
    static func uiLanguageCode(forPreferredLanguage identifier: String) -> String? {
        let subtags = identifier.trimmed.replacingOccurrences(of: "_", with: "-").lowercased()
            .split(separator: "-").map(String.init)
        guard let base = subtags.first, !base.isEmpty else { return nil }
        if base == "zh" || base == "yue" {
            let rest = Set(subtags.dropFirst())
            if rest.contains("hans") { return "zh-CN" }
            if rest.contains("hant") || !rest.isDisjoint(with: ["tw", "hk", "mo"]) { return "zh-TW" }
            // Cantonese is written in Traditional characters unless a script says otherwise.
            return base == "yue" ? "zh-TW" : "zh-CN"
        }
        return languages.first { $0.code.lowercased() == base }?.code
    }

    private static func previewItemsForMode(_ mode: String?) -> Int {
        let normalized = normalizePreviewMode(mode)
        if normalized == previewTranslation { return previewItemTranslation }
        if normalized == previewPronunciation { return previewItemPronunciation }
        return previewItemOriginal
    }

    static func isSameLanguage(_ sourceLang: String, _ targetLang: String) -> Bool {
        let source = normalizeLanguageCode(sourceLang)
        let target = normalizeLanguageCode(targetLang)
        if source.isEmpty || target.isEmpty || target.lowercased() == "auto" || target.lowercased() == outputLangSameUI {
            return false
        }
        return source.caseInsensitiveCompare(target) == .orderedSame
    }

    private static func loadRuleConfig(defaults: UserDefaults) -> RuleConfig {
        let legacyTranslation = defaults.object(forKey: "translation_enabled") as? Bool ?? false
        let legacyPronunciation = defaults.object(forKey: "pronunciation_enabled") as? Bool ?? false
        let legacyTarget = normalizeTargetRules(defaults.string(forKey: "target_lang") ?? outputLangSameUI)
        let legacyTargetRules = parseTargetRules(legacyTarget)
        let defaultTarget = firstNonEmpty(
            legacyTargetRules["default"],
            legacyTargetRules["*"],
            legacyTargetRules.isEmpty ? legacyTarget : outputLangSameUI
        )
        var defaultRule = LanguageRule(
            sourceLang: defaultSourceLang,
            translationEnabled: legacyTranslation,
            pronunciationEnabled: legacyPronunciation,
            targetLang: defaultTarget
        )
        var rules: [String: LanguageRule] = [:]
        for (rawSource, target) in legacyTargetRules {
            let source = normalizeSourceLanguageKey(rawSource)
            guard source != defaultSourceLang else { continue }
            rules[source] = LanguageRule(
                sourceLang: source,
                translationEnabled: legacyTranslation,
                pronunciationEnabled: legacyPronunciation,
                targetLang: target
            )
        }

        guard let stored = defaults.string(forKey: "language_rules_v2"),
              !stored.trimmed.isEmpty,
              let data = stored.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return RuleConfig(defaultRule: defaultRule, languageRules: rules)
        }

        if let defaultObject = object["default"] as? [String: Any] {
            defaultRule = parseRule(source: defaultSourceLang, object: defaultObject, fallback: defaultRule)
        }
        if let rulesObject = object["rules"] as? [String: Any] {
            for (key, value) in rulesObject {
                let source = normalizeSourceLanguageKey(key)
                guard source != defaultSourceLang, let ruleObject = value as? [String: Any] else { continue }
                let fallback = rules[source] ?? LanguageRule(
                    sourceLang: source,
                    translationEnabled: defaultRule.translationEnabled,
                    pronunciationEnabled: defaultRule.pronunciationEnabled,
                    targetLang: defaultRule.targetLang
                )
                rules[source] = parseRule(source: source, object: ruleObject, fallback: fallback)
            }
        }
        return RuleConfig(defaultRule: defaultRule, languageRules: rules)
    }

    private func ruleConfig() -> RuleConfig {
        ruleConfigCacheLock.lock()
        defer { ruleConfigCacheLock.unlock() }
        let raw = RuleConfigRawSignature(defaults: defaults)
        if let cachedRuleConfig, cachedRuleConfig.raw == raw {
            return cachedRuleConfig.value
        }
        let value = Self.loadRuleConfig(defaults: defaults)
        cachedRuleConfig = (raw, value)
        return value
    }

    private func invalidateRuleConfigCache() {
        ruleConfigCacheLock.lock()
        cachedRuleConfig = nil
        ruleConfigCacheLock.unlock()
    }

    private static func storedOutputLanguage(defaults: UserDefaults, ruleConfig: RuleConfig) -> String {
        if defaults.object(forKey: "output_lang") != nil {
            return normalizeOutputLanguage(defaults.string(forKey: "output_lang") ?? outputLangSameUI)
        }
        let target = ruleConfig.defaultRule.targetLang.trimmed
        if !target.isEmpty && target.lowercased() != outputLangSameUI && target.lowercased() != "auto" {
            return normalizeOutputLanguage(target)
        }
        if defaults.object(forKey: "pronunciation_lang") != nil {
            return normalizeOutputLanguage(defaults.string(forKey: "pronunciation_lang") ?? outputLangSameUI)
        }
        return outputLangSameUI
    }

    private static func parseRule(source: String, object: [String: Any], fallback: LanguageRule) -> LanguageRule {
        LanguageRule(
            sourceLang: source,
            translationEnabled: object["translation"] as? Bool ?? fallback.translationEnabled,
            pronunciationEnabled: object["pronunciation"] as? Bool ?? fallback.pronunciationEnabled,
            targetLang: object["target"] as? String ?? fallback.targetLang
        )
    }

    private static func ruleJson(_ rule: LanguageRule) -> [String: Any] {
        return [
            "translation": rule.translationEnabled,
            "pronunciation": rule.pronunciationEnabled,
            "target": normalizeOutputLanguage(rule.targetLang)
        ]
    }

    private static func normalizeTargetRules(_ raw: String?) -> String {
        let value = (raw ?? "").trimmed
        return value.isEmpty ? outputLangSameUI : value
    }

    private static func parseTargetRules(_ raw: String?) -> [String: String] {
        let value = (raw ?? "").trimmed
        guard !value.isEmpty, value.range(of: #"[=:]"#, options: .regularExpression) != nil else {
            return [:]
        }
        var rules: [String: String] = [:]
        for entry in value.components(separatedBy: CharacterSet(charactersIn: "\n;,")) {
            let item = entry.trimmed
            guard !item.isEmpty else { continue }
            let colon = item.firstIndex(of: ":")
            let equals = item.firstIndex(of: "=")
            let split: String.Index?
            if let colon, let equals {
                split = colon < equals ? colon : equals
            } else {
                split = colon ?? equals
            }
            guard let split, split > item.startIndex else { continue }
            let after = item.index(after: split)
            guard after < item.endIndex else { continue }
            let source = normalizeSourceLanguageKey(String(item[..<split]))
            let target = normalizeOutputLanguage(String(item[after...]))
            if !source.isEmpty && !target.isEmpty {
                rules[source] = target
            }
        }
        return rules
    }

    private static func firstNonEmpty(_ values: String?...) -> String {
        for value in values {
            let trimmed = (value ?? "").trimmed
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return ""
    }

    private static func backgroundSettingsJson(_ settings: BackgroundSettings) -> [String: Any] {
        let safe = BackgroundSettings(
            mode: settings.mode,
            brightness: settings.brightness,
            blur: settings.blur,
            noise: settings.noise,
            reduceMotion: settings.reduceMotion,
            solidColor: settings.solidColor,
            videoScale: settings.videoScale,
            videoFallback: settings.videoFallback,
            videoAspect: settings.videoAspect,
            videoEdgeToEdge: settings.videoEdgeToEdge
        )
        return [
            "mode": safe.mode,
            "brightness": safe.brightness,
            "blur": safe.blur,
            "noise": safe.noise,
            "reduceMotion": safe.reduceMotion,
            "solidColor": safe.solidColor,
            "videoScale": safe.videoScale,
            "videoFallback": safe.videoFallback,
            "videoAspect": safe.videoAspect,
            "videoEdgeToEdge": safe.videoEdgeToEdge
        ]
    }

    private static func backgroundSettings(from object: [String: Any], fallback: BackgroundSettings) -> BackgroundSettings {
        BackgroundSettings(
            mode: object["mode"] as? String ?? fallback.mode,
            brightness: object["brightness"] as? Int ?? fallback.brightness,
            blur: object["blur"] as? Int ?? fallback.blur,
            noise: object["noise"] as? Bool ?? fallback.noise,
            reduceMotion: object["reduceMotion"] as? Bool ?? fallback.reduceMotion,
            solidColor: object["solidColor"] as? String ?? fallback.solidColor,
            videoScale: object["videoScale"] as? Int ?? fallback.videoScale,
            videoFallback: object["videoFallback"] as? String ?? fallback.videoFallback,
            videoAspect: object["videoAspect"] as? String ?? fallback.videoAspect,
            videoEdgeToEdge: object["videoEdgeToEdge"] as? Bool ?? fallback.videoEdgeToEdge
        )
    }

    struct Snapshot: Sendable {
        var uiLang: String
        var outputLang: String
        var pronunciationNotation: String
        var provider: Provider
        var defaultRule: LanguageRule
        var languageRules: [String: LanguageRule]
        var translationEnabled: Bool
        var pronunciationEnabled: Bool
        var bingTranslateEnabled: Bool
        var googleTranslateEnabled: Bool
        var aiProviderOrder: [String]
        var aiProviderEnabled: [String: Bool]
        var aiProviderProfiles: [String: AIProviderProfile]
        var metadataTranslationEnabled: Bool
        var japaneseFuriganaEnabled: Bool
        var culturalAnnotationsEnabled: Bool
        var culturalAnnotationsFontFamily: String
        var culturalAnnotationsFontSize: Int
        var culturalAnnotationsFontWeight: Int
        var culturalAnnotationsOpacity: Int
        var culturalAnnotationsVinylFontFamily: String
        var culturalAnnotationsVinylFontSize: Int
        var culturalAnnotationsVinylFontWeight: Int
        var culturalAnnotationsVinylOpacity: Int
        var apiKeys: String
        var pollinationsAccessToken: String
        var baseUrl: String
        var model: String
        var maxTokens: Int
        var temperature: Double
        var previewMode: String
        var previewItems: Int
        var autoInstrumentalBreakEnabled: Bool
        var interludeLabelsEnabled: Bool
        var syncedLyricsKaraokeAnimationEnabled: Bool
        var karaokeBounceEffectEnabled: Bool
        var karaokeMotionStyle: String
        var karaokeExpressiveMotionEnabled: Bool {
            karaokeBounceEffectEnabled && karaokeMotionStyle == AppSettings.karaokeMotionExpressive
        }
        var karaokeDisplayGranularity: String
        var karaokeDataAsLineSynced: Bool {
            AppSettings.normalizeKaraokeDisplayGranularity(karaokeDisplayGranularity) == AppSettings.karaokeDisplayLine
        }
        var useSyncCreatorSpeakerColors: Bool
        var lyricsTextAlignment: String
        var keepScreenOn: Bool
        var landscapeAutoHideControls: Bool
        var landscapeCenterNoLyrics: Bool
        var pipShowArtwork: Bool
        var pipOrientation: String
        var pipBackgroundMode: String
        var pipLyricsTextAlignment: String
        var pipLyricsSizePercent: Int
        var pipTranslationSizePercent: Int
        var backgroundMode: String
        var backgroundBrightness: Int
        var backgroundBlur: Int
        var backgroundNoiseEnabled: Bool
        var backgroundReduceMotionEnabled: Bool
        var backgroundSolidColor: String
        var backgroundVideoScale: Int
        var typography: TypographySettings
        var speakerColors: SpeakerColorSettings
        var spotifyClientId: String
        var spotifyClientSecret: String
        var spotifyWebAPIEnabled: Bool
        var lyricsProviderOrder: [String]
        var lyricsProviderEnabled: [String: Bool]
        var lyricsProviderTypes: [String: [String: Bool]]
        var lrclibCustomEndpoint: String
        var preferSyncDataProvider: Bool
        var preferLyricsTypeOverProviderOrder: Bool
        var localAITier: String
        var localAIProcessor: String
        var localAIIdleMinutes: Int
        /// Karaoke pronunciation is requested by sung unit (AppSettings.syncedPronunciationEnabled).
        var syncedPronunciationEnabled = false

        var hasApiKey: Bool {
            if provider.id == "pollinations", !pollinationsAccessToken.trimmed.isEmpty {
                return true
            }
            return !apiKeys.trimmed.isEmpty || hasReadyOpenAIConnection
        }

        var hasModel: Bool {
            !model.trimmed.isEmpty || hasReadyOpenAIConnection
        }

        var hasKeylessTranslationProvider: Bool {
            (aiProviderEnabled[KeylessTranslationProviders.bingId] ?? false)
                || (aiProviderEnabled[KeylessTranslationProviders.googleId] ?? false)
        }

        func isAIProviderEnabled(_ providerId: String) -> Bool {
            aiProviderEnabled[providerId] ?? false
        }

        var enabledAIProviderOrder: [String] {
            AppSettings.normalizedAIProviderOrder(aiProviderOrder).filter(isAIProviderEnabled)
        }

        /// Ready AI providers that answer prompts, in the user's order. Every AI task except plain
        /// line pronunciation uses only these (pronunciation by unit, timing, research, notes...).
        var readyAIProviderSnapshots: [Snapshot] {
            enabledAIProviderOrder.compactMap { providerId in
                guard let provider = AppSettings.aiProviderById(providerId), provider.answersPrompts,
                      let snapshot = selectingAIProvider(providerId), snapshot.hasApiKey, snapshot.hasModel else {
                    return nil
                }
                return snapshot
            }
        }

        var hasReadyAIProvider: Bool {
            !readyAIProviderSnapshots.isEmpty
        }

        /// The providers asked for plain line pronunciation, in the user's order: the ready AI
        /// providers and the enabled pronunciation-only provider (Pronunciation Lab), which needs
        /// no key or model. Pronunciation by sung unit and pronunciation timing stay with the AI.
        var linePronunciationProviderIds: [String] {
            enabledAIProviderOrder.filter { providerId in
                guard let provider = AppSettings.aiProviderById(providerId) else { return false }
                if provider.pronunciationOnly { return true }
                guard provider.answersPrompts, let snapshot = selectingAIProvider(providerId) else { return false }
                return snapshot.hasApiKey && snapshot.hasModel
            }
        }

        var hasLinePronunciationProvider: Bool {
            !linePronunciationProviderIds.isEmpty
        }

        var hasEnabledAIProvider: Bool {
            enabledAIProviderOrder.contains { providerId in
                guard let provider = AppSettings.aiProviderById(providerId) else { return false }
                return provider.answersPrompts
            }
        }

        var hasAnyTranslationProvider: Bool {
            hasKeylessTranslationProvider || hasReadyAIProvider
                || (isAIProviderEnabled("deepl") && selectingAIProvider("deepl")?.hasApiKey == true)
                // Without the model it fails at once and the next provider translates.
                || isAIProviderEnabled(LocalAI.providerId)
        }

        func selectingAIProvider(_ providerId: String) -> Snapshot? {
            guard let selected = AppSettings.aiProviderById(providerId), !selected.isKeyless else { return nil }
            let profile = aiProviderProfiles[selected.id] ?? AIProviderProfile.defaults(for: selected)
            var copy = self
            copy.provider = selected
            copy.apiKeys = profile.apiKeys
            copy.baseUrl = profile.baseUrl
            copy.model = profile.model
            copy.maxTokens = profile.maxTokens
            copy.temperature = profile.temperature
            return copy
        }

        /// model as the provider knows it today. The keys of saved results hold model itself.
        var requestModel: String { provider.requestModel(model, baseUrl: baseUrl) }
        /// The app chose the model, so it may also choose how long that one thinks.
        var usesDefaultModel: Bool { provider.isDefaultModel(model, baseUrl: baseUrl) }

        /// Whether this provider can write what only one provider is asked for: research, cultural notes, the direction
        /// of motion lyrics and the timing of a pronunciation.
        var canResearch: Bool {
            !provider.translationOnly && hasApiKey && hasModel
        }

        /// The providers that can write them now: the ready ones in use, and the chosen one.
        var researchSnapshots: [Snapshot] {
            let ready = readyAIProviderSnapshots
            return !canResearch || ready.contains { $0.provider.id == provider.id } ? ready : ready + [self]
        }

        /// These settings with the provider that is asked for them: the chosen one, or else the first ready one in use.
        var forResearch: Snapshot {
            canResearch ? self : readyAIProviderSnapshots.first ?? self
        }

        var openAIConnectionSnapshots: [Snapshot] {
            guard provider.id == "chatgpt" else { return [self] }
            return [self] + (aiProviderProfiles["chatgpt"]?.openAIConnections ?? []).filter(\.enabled).map { connection in
                var copy = self
                copy.apiKeys = connection.apiKeys
                copy.baseUrl = connection.baseUrl.trimmed.isEmpty ? provider.defaultBaseUrl : connection.baseUrl
                copy.model = connection.model
                return copy
            }
        }

        private var hasReadyOpenAIConnection: Bool {
            provider.id == "chatgpt" && (aiProviderProfiles["chatgpt"]?.openAIConnections ?? []).contains(where: \.isReady)
        }

        var hasSpotifyCredentials: Bool {
            !spotifyClientId.trimmed.isEmpty && !spotifyClientSecret.trimmed.isEmpty
        }

        var hasSpotifyClientId: Bool {
            !spotifyClientId.trimmed.isEmpty
        }

        func selectingLyricsProvider(_ id: String) -> Snapshot {
            guard AppSettings.lyricsProviderById(id) != nil else { return self }
            var copy = self
            copy.lyricsProviderOrder = [id] + AppSettings.defaultLyricsProviderOrder.filter { $0 != id }
            for providerId in AppSettings.defaultLyricsProviderOrder {
                copy.lyricsProviderEnabled[providerId] = providerId == id
            }
            copy.lyricsProviderTypes[id] = [AppSettings.lyricsTypeKaraoke: true, AppSettings.lyricsTypeSynced: true, AppSettings.lyricsTypePlain: true]
            copy.preferSyncDataProvider = false
            copy.preferLyricsTypeOverProviderOrder = true
            return copy
        }

        var enabledLyricsProviderOrder: [String] {
            AppSettings.normalizedLyricsProviderOrder(lyricsProviderOrder).filter {
                lyricsProviderEnabled[$0] ?? true
            }
        }

        func isLyricsTypeEnabled(providerId: String, type: String) -> Bool {
            lyricsProviderTypes[providerId]?[type] ?? true
        }

        var lyricsProviderPolicySignature: String {
            let providers = AppSettings.normalizedLyricsProviderOrder(lyricsProviderOrder).map { providerId in
                let enabled = lyricsProviderEnabled[providerId] ?? true
                let karaoke = isLyricsTypeEnabled(providerId: providerId, type: AppSettings.lyricsTypeKaraoke)
                let synced = isLyricsTypeEnabled(providerId: providerId, type: AppSettings.lyricsTypeSynced)
                let plain = isLyricsTypeEnabled(providerId: providerId, type: AppSettings.lyricsTypePlain)
                return "\(providerId):\(enabled ? 1 : 0):\(karaoke ? 1 : 0)\(synced ? 1 : 0)\(plain ? 1 : 0)"
            }.joined(separator: ",")
            return "provider-policy-v2|\(preferSyncDataProvider ? 1 : 0)|\(preferLyricsTypeOverProviderOrder ? 1 : 0)|\(providers)|\(LrclibEndpoint.cacheIdentity(lrclibCustomEndpoint))"
        }

        var enabled: Bool {
            if japaneseFuriganaEnabled || defaultRule.enabled {
                return true
            }
            return languageRules.values.contains { $0.enabled }
        }

        var targetLanguage: String {
            resolveTargetLanguage(sourceLang: AppSettings.defaultSourceLang)
        }

        var pronunciationLanguage: String {
            AppSettings.resolveOutputLanguage(outputLang, uiLang: uiLang)
        }

        func ruleForSource(_ sourceLang: String) -> LanguageRule {
            let source = AppSettings.normalizeSourceLanguageKey(sourceLang)
            if let rule = languageRules[source] {
                return rule
            }
            if let dash = source.firstIndex(of: "-") {
                let base = String(source[..<dash])
                if let rule = languageRules[base] {
                    return rule
                }
            }
            return LanguageRule(
                sourceLang: source,
                translationEnabled: defaultRule.translationEnabled,
                pronunciationEnabled: defaultRule.pronunciationEnabled,
                targetLang: defaultRule.targetLang
            )
        }

        func resolveTargetLanguage(sourceLang: String) -> String {
            AppSettings.resolveOutputLanguage(defaultRule.targetLang, uiLang: uiLang)
        }

        func shouldSkipTranslation(sourceLang: String, resolvedTargetLang: String) -> Bool {
            ruleForSource(sourceLang).translationEnabled && AppSettings.isSameLanguage(sourceLang, resolvedTargetLang)
        }

        var cacheKey: String {
            var key = "\(provider.id)|output=\(outputLang)|resolvedOutput=\(pronunciationLanguage)|pronunciationNotation=\(pronunciationNotation)|translationTarget=\(defaultRule.targetLang)|bingTranslate=\(bingTranslateEnabled)|googleTranslate=\(googleTranslateEnabled)|default=\(defaultRule.cacheKey)|furigana=\(japaneseFuriganaEnabled)|model=\(model)|url=\(baseUrl)|tok=\(maxTokens)|temp=\(temperature)"
            for providerId in AppSettings.normalizedAIProviderOrder(aiProviderOrder) {
                if providerId == LocalAI.providerId {
                    // Disabled Local AI leaves the keys of existing caches unchanged.
                    if isAIProviderEnabled(providerId) {
                        key += "|provider=\(providerId):enabled=true:tier=\(LocalAI.Tier.stored(localAITier).rawValue)"
                    }
                    continue
                }
                // Pronunciation Lab only writes line pronunciation: translation, metadata, research
                // and notes keep the keys they had before it existed. linePronunciationCacheKey adds it.
                if AppSettings.aiProviderById(providerId)?.pronunciationOnly == true { continue }
                key += "|provider=\(providerId):enabled=\(isAIProviderEnabled(providerId))"
                if let profile = aiProviderProfiles[providerId] {
                    key += ":model=\(profile.model):url=\(profile.baseUrl):tok=\(profile.maxTokens):temp=\(profile.temperature)"
                    let encoder = JSONEncoder()
                    encoder.outputFormatting = [.sortedKeys]
                    if let data = try? encoder.encode(profile.openAIConnections ?? []) {
                        key += ":connections=" + IvLyricsUtilities.sha256(String(decoding: data, as: UTF8.self))
                    }
                }
            }
            for rule in languageRules.values.sorted(by: { $0.sourceLang < $1.sourceLang }) {
                key += "|rule=\(rule.cacheKey)"
            }
            return key
        }

        /// cacheKey, plus Pronunciation Lab when it writes the line pronunciation: when it comes
        /// before every ready AI provider. Behind one it is a fallback like any later provider, so
        /// the key stays the one from before Pronunciation Lab existed and the pronunciation an AI
        /// already wrote stays cached through the update. Moving it in front of the AI providers,
        /// or their becoming unavailable, changes the key, and so does turning it off again.
        var linePronunciationCacheKey: String {
            guard let writer = linePronunciationProviderIds.first,
                  AppSettings.aiProviderById(writer)?.pronunciationOnly == true else {
                return cacheKey
            }
            return cacheKey + "|pronunciationProvider=\(writer)"
        }

        var localAIConfiguration: LocalAI.Configuration {
            LocalAI.Configuration(
                tier: LocalAI.Tier.stored(localAITier),
                processor: LocalAI.Processor.stored(localAIProcessor),
                idleMinutes: LocalAI.normalizedIdleMinutes(localAIIdleMinutes)
            )
        }
    }

    struct LanguageRule: Hashable, Sendable {
        var sourceLang: String
        var translationEnabled: Bool
        var pronunciationEnabled: Bool
        var targetLang: String

        init(sourceLang: String, translationEnabled: Bool, pronunciationEnabled: Bool, targetLang: String) {
            self.sourceLang = AppSettings.normalizeSourceLanguageKey(sourceLang)
            self.translationEnabled = translationEnabled
            self.pronunciationEnabled = pronunciationEnabled
            self.targetLang = AppSettings.normalizeOutputLanguage(targetLang)
        }

        var enabled: Bool {
            translationEnabled || pronunciationEnabled
        }

        var cacheKey: String {
            "\(sourceLang):t=\(translationEnabled):p=\(pronunciationEnabled)"
        }
    }

    private struct RuleConfigRawSignature: Equatable {
        var languageRules: String?
        var translationEnabled: Bool?
        var pronunciationEnabled: Bool?
        var targetLang: String?

        init(defaults: UserDefaults) {
            languageRules = defaults.string(forKey: "language_rules_v2")
            translationEnabled = defaults.object(forKey: "translation_enabled") as? Bool
            pronunciationEnabled = defaults.object(forKey: "pronunciation_enabled") as? Bool
            targetLang = defaults.string(forKey: "target_lang")
        }
    }

    private struct RuleConfig {
        var defaultRule: LanguageRule
        var languageRules: [String: LanguageRule]

        func withTarget(_ targetLang: String) -> RuleConfig {
            let target = AppSettings.normalizeOutputLanguage(targetLang)
            let nextDefault = LanguageRule(
                sourceLang: defaultRule.sourceLang,
                translationEnabled: defaultRule.translationEnabled,
                pronunciationEnabled: defaultRule.pronunciationEnabled,
                targetLang: target
            )
            var nextRules: [String: LanguageRule] = [:]
            for (key, rule) in languageRules {
                nextRules[key] = LanguageRule(
                    sourceLang: rule.sourceLang,
                    translationEnabled: rule.translationEnabled,
                    pronunciationEnabled: rule.pronunciationEnabled,
                    targetLang: target
                )
            }
            return RuleConfig(defaultRule: nextDefault, languageRules: nextRules)
        }
    }

    struct BackgroundSettings: Hashable, Sendable {
        var mode: String
        var brightness: Int
        var blur: Int
        var noise: Bool
        var reduceMotion: Bool
        var solidColor: String
        var videoScale: Int
        var videoFallback: String
        var videoAspect: String
        var videoEdgeToEdge: Bool

        init(mode: String, brightness: Int, blur: Int, noise: Bool, reduceMotion: Bool, solidColor: String, videoScale: Int,
             videoFallback: String = AppSettings.backgroundBlurGradient, videoAspect: String = "fill", videoEdgeToEdge: Bool = true) {
            self.mode = AppSettings.normalizeBackgroundMode(mode)
            self.brightness = min(100, max(0, brightness))
            self.blur = min(100, max(0, blur))
            self.noise = noise
            self.reduceMotion = reduceMotion
            self.solidColor = AppSettings.normalizeHexColor(solidColor, fallback: "#1e3a8a")
            self.videoScale = AppSettings.clampBackgroundVideoScale(videoScale)
            self.videoFallback = AppSettings.normalizeVideoFallback(videoFallback)
            self.videoAspect = AppearancePolicy.videoAspect(videoAspect)
            self.videoEdgeToEdge = videoEdgeToEdge
        }
    }

    struct TypographySlot: Identifiable, Hashable, Sendable {
        var id: String
        var label: String
        var defaultSizePercent: Int
        var defaultWeight: String

        init(id: String, label: String, defaultSizePercent: Int, defaultWeight: String) {
            self.id = id
            self.label = label
            self.defaultSizePercent = min(160, max(70, defaultSizePercent))
            self.defaultWeight = AppSettings.normalizeTypographyWeight(defaultWeight)
        }

        var defaultStyle: TypographyStyle {
            TypographyStyle(sizePercent: defaultSizePercent, weight: defaultWeight, slot: self)
        }
    }

    struct TypographyStyle: Hashable, Sendable {
        var sizePercent: Int
        var weight: String

        init(sizePercent: Int, weight: String, slot: TypographySlot? = nil) {
            let fallbackSize = slot?.defaultSizePercent ?? 100
            let fallbackWeight = slot?.defaultWeight ?? AppSettings.typoWeightSemibold
            self.sizePercent = min(160, max(70, sizePercent <= 0 ? fallbackSize : sizePercent))
            self.weight = AppSettings.normalizeTypographyWeight(weight, fallback: fallbackWeight)
        }

        var scale: Double {
            Double(sizePercent) / 100.0
        }
    }

    struct TypographySettings: Hashable, Sendable {
        var styles: [String: TypographyStyle]

        init(styles: [String: TypographyStyle]) {
            var values: [String: TypographyStyle] = [:]
            for slot in AppSettings.allTypographySlots {
                if let style = styles[slot.id] {
                    values[slot.id] = TypographyStyle(sizePercent: style.sizePercent, weight: style.weight, slot: slot)
                } else {
                    values[slot.id] = slot.defaultStyle
                }
            }
            self.styles = values
        }

        static var defaults: TypographySettings {
            TypographySettings(styles: [:])
        }

        func style(_ slotId: String) -> TypographyStyle {
            let slot = AppSettings.typographySlotById(slotId)
            return styles[slot.id] ?? slot.defaultStyle
        }

        var forVinylPreview: TypographySettings {
            var values = styles
            values[AppSettings.typoMainPreviewOriginal] = style(AppSettings.typoVinylOriginal)
            values[AppSettings.typoMainPreviewPronunciation] = style(AppSettings.typoVinylPronunciation)
            values[AppSettings.typoMainPreviewTranslation] = style(AppSettings.typoVinylTranslation)
            return TypographySettings(styles: values)
        }
    }

    struct SpeakerColorSlot: Identifiable, Hashable, Sendable {
        var id: String
        var label: String
        var defaultColor: String

        init(id: String, label: String, defaultColor: String) {
            self.id = id
            self.label = label
            self.defaultColor = AppSettings.normalizeHexColor(defaultColor, fallback: "#ffffff")
        }
    }

    struct SpeakerColorSettings: Hashable, Sendable {
        var colors: [String: String]

        init(colors: [String: String]) {
            var values: [String: String] = [:]
            for slot in AppSettings.speakerColorSlots {
                values[slot.id] = AppSettings.normalizeHexColor(colors[slot.id] ?? "", fallback: slot.defaultColor)
            }
            self.colors = values
        }

        static var defaults: SpeakerColorSettings {
            SpeakerColorSettings(colors: [:])
        }

        func hex(_ slotId: String) -> String {
            let slot = AppSettings.speakerColorSlotById(slotId)
            return AppSettings.normalizeHexColor(colors[slot.id] ?? "", fallback: slot.defaultColor)
        }
    }

    struct Provider: Identifiable, Hashable, Sendable {
        var id: String
        var label: String
        var description: String
        var defaultBaseUrl: String
        /// Saved until the user chooses another model. The keys of every cached translation hold
        /// this name, so it stays when the provider retires the model.
        var defaultModel: String
        /// What the default model stands for since the provider retired it.
        var successor: String = ""
        var apiKeyURL: String
        /// Translates and does nothing else: the keyless translators, Local AI and DeepL.
        var translationOnly: Bool { !pronunciationOnly && (isKeyless || isLocal || id == "deepl") }
        var isKeyless: Bool = false
        var defaultEnabled: Bool = false
        /// Runs on this device (Local AI): no key, translation only.
        var isLocal: Bool = false
        /// Writes plain line pronunciation and does nothing else (Pronunciation Lab, keyless). It is
        /// never asked to translate, research, annotate, direct motion lyrics or split pronunciation
        /// over sung units, and it is not an AI provider that answers prompts.
        var pronunciationOnly: Bool = false
        /// A prompt-driven AI provider (API key and model) that can take every AI task. For the
        /// providers that existed before Pronunciation Lab this is exactly !translationOnly.
        var answersPrompts: Bool { !translationOnly && !pronunciationOnly }

        /// The model a request asks for. Another server may still serve one of the same name.
        func requestModel(_ saved: String, baseUrl: String) -> String {
            isDefaultModel(saved, baseUrl: baseUrl) && !successor.isEmpty ? successor : saved
        }

        func isDefaultModel(_ saved: String, baseUrl: String) -> Bool {
            var address = baseUrl.trimmed
            while address.hasSuffix("/") { address.removeLast() }
            return (address.isEmpty || address == defaultBaseUrl) && saved.trimmed == defaultModel
        }
    }

    struct AIProviderProfile: Codable, Hashable, Sendable {
        var openAIConnections: [OpenAIConnection]? = nil
        var apiKeys: String
        var baseUrl: String
        var model: String
        var maxTokens: Int
        var temperature: Double

        static func defaults(for provider: Provider) -> AIProviderProfile {
            AIProviderProfile(
                apiKeys: "",
                baseUrl: provider.defaultBaseUrl,
                model: provider.defaultModel,
                maxTokens: 16000,
                temperature: 0.3
            )
        }
    }

    struct LyricsProvider: Identifiable, Hashable, Sendable {
        var id: String
        var name: String
        var author: String
        var projectURL: String? = nil
        var defaultEnabled: Bool = true
        var supportsNativeKaraoke: Bool
        var supportsSynced: Bool
        var supportsPlain: Bool
    }

    struct Language: Identifiable, Hashable, Sendable {
        var id: String { code }
        var code: String
        var name: String
        var nativeName: String
        var phoneticDescription: String
    }
}

extension AppSettings.Snapshot {
    /// After every enabled source lacks karaoke timing, lrc.red's own text is preferred while
    /// it generates word timing. This needs its karaoke type and is never used for a source
    /// the user chose for one track, which does not mean the others were searched.
    var automaticWordSyncFallback: Bool {
        let providerId = LrcRedLyricsProvider.providerId
        return lyricsProviderEnabled[providerId] ?? true
            && isLyricsTypeEnabled(providerId: providerId, type: AppSettings.lyricsTypeKaraoke)
            && enabledLyricsProviderOrder.count > 1
    }
}
