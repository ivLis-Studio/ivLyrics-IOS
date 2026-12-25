import SwiftUI

/// The choices of every setting that has more than two, in the order the pages show them.
@MainActor
enum SettingsOptions {
    private static func choices(_ settings: AppSettings, _ options: [(value: String, key: String)]) -> [SettingsChoice] {
        options.map { SettingsChoice(value: $0.value, title: settings.t($0.key)) }
    }

    static func notations(_ settings: AppSettings) -> [SettingsChoice] {
        choices(settings, [
            (AppSettings.pronunciationNotationTranslation, "pronunciation.notation.translation"),
            (AppSettings.pronunciationNotationLatin, "pronunciation.notation.latin"),
            (AppSettings.pronunciationNotationIPA, "pronunciation.notation.ipa")
        ])
    }

    /// The names carry their English term in brackets, which a list row has no room for.
    static func lyricsTypes(_ settings: AppSettings) -> [SettingsChoice] {
        choices(settings, [
            (AppSettings.lyricsTypeKaraoke, "lyrics.provider.type_karaoke"),
            (AppSettings.lyricsTypeSynced, "lyrics.provider.type_synced"),
            (AppSettings.lyricsTypePlain, "lyrics.provider.type_plain")
        ]).map { SettingsChoice(value: $0.value, title: shortTypeName($0.title)) }
    }

    static func shortTypeName(_ name: String) -> String {
        name.replacingOccurrences(of: #"\s*[(（][^)）]*[)）]"#, with: "", options: .regularExpression)
    }

    static let alignmentSymbols = ["left": "text.alignleft", "center": "text.aligncenter", "right": "text.alignright"]

    static func alignments(_ settings: AppSettings) -> [SettingsChoice] {
        choices(settings, [("left", "alignment.left"), ("center", "alignment.center"), ("right", "alignment.right")])
    }

    static func typographyWeights(_ settings: AppSettings) -> [SettingsChoice] {
        choices(settings, [AppSettings.typoWeightRegular, AppSettings.typoWeightSemibold, AppSettings.typoWeightBold]
            .map { ($0, "typography.weight.\($0)") })
    }

    static func backgroundModes(_ settings: AppSettings) -> [SettingsChoice] {
        choices(settings, [
            (AppSettings.backgroundGradient, "background.mode.gradient"),
            (AppSettings.backgroundBlurGradient, "background.mode.blur_gradient"),
            (AppSettings.backgroundVideo, "background.mode.video"),
            (AppSettings.backgroundSolid, "background.mode.solid")
        ])
    }

    static func videoFallbacks(_ settings: AppSettings) -> [SettingsChoice] {
        backgroundModes(settings).filter { $0.value != AppSettings.backgroundVideo }
    }

    static func videoAspects(_ settings: AppSettings) -> [SettingsChoice] {
        choices(settings, [("fit", "video_aspect.fit"), ("fill", "video_aspect.fill"), ("stretch", "video_aspect.stretch")])
    }

    static func karaokeUnits(_ settings: AppSettings) -> [SettingsChoice] {
        choices(settings, [
            (AppSettings.karaokeDisplayCharacter, "karaoke.display.character"),
            (AppSettings.karaokeDisplayWord, "karaoke.display.word"),
            (AppSettings.karaokeDisplayLine, "karaoke.display.line")
        ])
    }

    static func karaokeMotions(_ settings: AppSettings) -> [SettingsChoice] {
        choices(settings, [
            (AppSettings.karaokeMotionClassic, "karaoke.motion.classic"),
            (AppSettings.karaokeMotionExpressive, "karaoke.motion.expressive")
        ])
    }

    static func titleTaps(_ settings: AppSettings) -> [SettingsChoice] {
        choices(settings, [
            ("track", "title_action.track"), ("album", "title_action.album"),
            ("context", "title_action.context"), ("disabled", "title_action.disabled")
        ])
    }

    static let orientationSymbols = [
        AppSettings.pipOrientationLandscape: "rectangle",
        AppSettings.pipOrientationPortrait: "rectangle.portrait",
        AppSettings.pipOrientationSquare: "square"
    ]

    static func pipOrientations(_ settings: AppSettings) -> [SettingsChoice] {
        choices(settings, [
            (AppSettings.pipOrientationLandscape, "pip.orientation.landscape"),
            (AppSettings.pipOrientationPortrait, "pip.orientation.portrait"),
            (AppSettings.pipOrientationSquare, "pip.orientation.square")
        ])
    }

    static func pipBackgrounds(_ settings: AppSettings) -> [SettingsChoice] {
        choices(settings, [
            (AppSettings.pipBackgroundCover, "pip.background.cover"),
            (AppSettings.pipBackgroundBlur, "pip.background.blur"),
            (AppSettings.pipBackgroundGradient, "pip.background.gradient"),
            (AppSettings.pipBackgroundSolid, "background.mode.solid")
        ])
    }

    static func tonearms(_ settings: AppSettings) -> [SettingsChoice] {
        choices(settings, [
            (AppSettings.vinylTonearmStyleS, "vinyl.settings.tonearm_style_s"),
            (AppSettings.vinylTonearmStyleStraight, "vinyl.settings.tonearm_style_straight"),
            (AppSettings.vinylTonearmStyleJ, "vinyl.settings.tonearm_style_j"),
            (AppSettings.vinylTonearmStyleLinear, "vinyl.settings.tonearm_style_linear")
        ])
    }

    static func tonearmFinishes(_ settings: AppSettings) -> [SettingsChoice] {
        choices(settings, [
            (AppSettings.vinylTonearmFinishWhite, "vinyl.settings.tonearm_finish_white"),
            (AppSettings.vinylTonearmFinishSilver, "vinyl.settings.tonearm_finish_silver"),
            (AppSettings.vinylTonearmFinishBlack, "vinyl.settings.tonearm_finish_black")
        ])
    }

    static func culturalFonts(_ settings: AppSettings) -> [SettingsChoice] {
        choices(settings, ["pretendard", "system", "serif", "monospace"].map { ($0, "font.\($0)") })
    }
}

@MainActor
enum SettingsLanguage {
    private static var listed: (uiLang: String, languages: [SettingsChoice]) = ("", [])

    /// Every language in its own words, then in those of the app. The English name finds it too.
    static func all(_ settings: AppSettings) -> [SettingsChoice] {
        if listed.uiLang != settings.uiLang {
            listed = (settings.uiLang, AppSettings.languages.map {
                SettingsChoice(value: $0.code, title: settings.listName($0), keywords: $0.name)
            })
        }
        return listed.languages
    }

    /// Current values name the language once, in its own words.
    static func own(_ code: String) -> String { AppSettings.languageInfo(code).nativeName }

    static func output(_ settings: AppSettings) -> String {
        settings.outputLang == AppSettings.outputLangSameUI ? settings.t("language.same_as_ui") : own(settings.outputLang)
    }

    /// The language the current song is treated as; "automatic" names what was detected.
    static func songLanguage(_ settings: AppSettings, _ model: AppViewModel) -> String {
        model.selectedRuleSourceLang == "auto"
            ? settings.autoSourceLanguageLabel(model.effectiveDetectedLyricsSourceLang)
            : own(model.effectiveSelectedRuleSourceLang)
    }

    /// Translations are written in this language.
    static func target(_ settings: AppSettings, _ model: AppViewModel) -> String {
        own(settings.snapshot.resolveTargetLanguage(sourceLang: model.effectiveSelectedRuleSourceLang))
    }
}

enum SettingsOffset {
    static let steps = [-100, -50, -10, 10, 50, 100]

    static func text(_ milliseconds: Int) -> String { "\(number(milliseconds))ms" }

    static func number(_ milliseconds: Int) -> String {
        milliseconds > 0 ? "+\(milliseconds)" : (milliseconds < 0 ? "−\(-milliseconds)" : "0")
    }
}

extension AppSettings {
    /// The gist of a long description. Languages without sentence marks keep all of it.
    func firstSentence(_ key: String) -> String {
        let text = t(key)
        var previous: Character?
        for index in text.indices {
            let mark = text[index]
            if "。।۔".contains(mark) { return String(text[...index]) }
            if mark == " ", previous == "." { return String(text[..<index]) }
            previous = mark
        }
        return text
    }

    /// A stored value a control edits directly.
    func binding<Value>(_ keyPath: ReferenceWritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(get: { self[keyPath: keyPath] }, set: { self[keyPath: keyPath] = $0 })
    }

    /// Percentages and sizes are stored as whole numbers and slide as fractions.
    func slider(_ keyPath: ReferenceWritableKeyPath<AppSettings, Int>, clamp: @escaping (Int) -> Int = { $0 }) -> Binding<Double> {
        Binding(get: { Double(clamp(self[keyPath: keyPath])) }, set: { self[keyPath: keyPath] = clamp(Int($0.rounded())) })
    }
}
