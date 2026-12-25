import SwiftUI
import UIKit

// MARK: - Theme

/// The settings theme is a manual choice (no automatic option); dark stays the default.
enum SettingsTheme {
    static let dark = "dark"
    static let light = "light"

    static func normalized(_ value: String?) -> String {
        value == light ? light : dark
    }

    static func palette(_ value: String?) -> SettingsPalette {
        normalized(value) == light ? .light : .dark
    }
}

/// Colours of the settings, setup and sheets. Surfaces are told apart by lightness alone, and one
/// blue marks state and current values. The values are the same as in the Android app.
struct SettingsPalette: Sendable {
    let isDark: Bool
    let background: Color
    let surface: Color
    let surface2: Color
    let surface3: Color
    let surface4: Color
    let raise: Color
    let text: Color
    let text2: Color
    let text3: Color
    let text4: Color
    let ink: Color
    let inkText: Color
    let accent: Color
    let accentText: Color
    let accentSoft: Color
    let ok: Color
    let warn: Color
    let warnSoft: Color
    let danger: Color
    let dangerSoft: Color
    let layerOriginal: Color
    let layerPhonetic: Color
    let layerTranslation: Color

    var colorScheme: ColorScheme { isDark ? .dark : .light }

    static let dark = SettingsPalette(
        isDark: true,
        background: Color(hex: "#0E0E10"),
        surface: Color(hex: "#1B1B1F"),
        surface2: Color(hex: "#28282D"),
        surface3: Color(hex: "#323238"),
        surface4: Color(hex: "#44444B"),
        raise: Color(hex: "#4A4A52"),
        text: Color(hex: "#F2F2F4"),
        text2: Color(hex: "#BCBCC4"),
        text3: Color(hex: "#97979F"),
        text4: Color(hex: "#6A6A72"),
        ink: Color(hex: "#F2F2F4"),
        inkText: Color(hex: "#0E0E10"),
        accent: Color(hex: "#3B82F6"),
        accentText: Color(hex: "#86B4FF"),
        accentSoft: Color(hex: "#3B82F6").opacity(0.18),
        ok: Color(hex: "#4CC38A"),
        warn: Color(hex: "#E0AE4A"),
        warnSoft: Color(hex: "#E0AE4A").opacity(0.12),
        danger: Color(hex: "#FF6B63"),
        dangerSoft: Color(hex: "#FF6B63").opacity(0.12),
        layerOriginal: Color(hex: "#D4D4D8"),
        layerPhonetic: Color(hex: "#E9A23B"),
        layerTranslation: Color(hex: "#3FBF8A")
    )

    static let light = SettingsPalette(
        isDark: false,
        background: Color(hex: "#F2F3F5"),
        surface: Color(hex: "#FFFFFF"),
        surface2: Color(hex: "#F0F1F4"),
        surface3: Color(hex: "#E6E7EB"),
        surface4: Color(hex: "#D5D7DD"),
        raise: Color(hex: "#FFFFFF"),
        text: Color(hex: "#17181B"),
        text2: Color(hex: "#4B4D54"),
        text3: Color(hex: "#65686F"),
        text4: Color(hex: "#9A9DA5"),
        ink: Color(hex: "#17181B"),
        inkText: Color(hex: "#FFFFFF"),
        accent: Color(hex: "#1F6FEB"),
        accentText: Color(hex: "#1A5FD0"),
        accentSoft: Color(hex: "#1F6FEB").opacity(0.1),
        ok: Color(hex: "#1A7F37"),
        warn: Color(hex: "#9A6700"),
        warnSoft: Color(hex: "#9A6700").opacity(0.1),
        danger: Color(hex: "#CF222E"),
        dangerSoft: Color(hex: "#CF222E").opacity(0.08),
        layerOriginal: Color(hex: "#3F3F46"),
        layerPhonetic: Color(hex: "#C27612"),
        layerTranslation: Color(hex: "#15845A")
    )
}

private struct SettingsPaletteKey: EnvironmentKey {
    static let defaultValue = SettingsPalette.dark
}

extension EnvironmentValues {
    var settingsPalette: SettingsPalette {
        get { self[SettingsPaletteKey.self] }
        set { self[SettingsPaletteKey.self] = newValue }
    }
}

private struct SettingsAlwaysDarkKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The menu of the current song lies over the dark player and stays dark, with everything it opens.
    var settingsAlwaysDark: Bool {
        get { self[SettingsAlwaysDarkKey.self] }
        set { self[SettingsAlwaysDarkKey.self] = newValue }
    }
}

// MARK: - Measures

enum SettingsMetrics {
    static let pageMargin: CGFloat = 14
    static let pageWidth: CGFloat = 680
    static let groupRadius: CGFloat = 22
    /// Rows of a group stand this far apart, so the page shows through as a hairline.
    static let rowGap: CGFloat = 2
    static let rowRadius: CGFloat = 5
    static let rowInset: CGFloat = 20
    static let rowHeight: CGFloat = 60
    static let controlRadius: CGFloat = 14
    static let sheetInset: CGFloat = 24
    /// The least a finger needs. The system draws a sheet that covers part of the screen at 96 %, where 44 points
    /// would come out as 42.
    static let touch: CGFloat = 46
}

/// One short curve for rows that come and go, disclosures and steps.
enum SettingsMotion {
    static func change(_ reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .smooth(duration: 0.28)
    }
}

// MARK: - Type

/// Text roles of the settings. Every role follows Dynamic Type and the Bold Text setting.
enum SettingsTextRole {
    case pageTitle, sheetTitle, section, label, labelStrong, value, detail, button, caption

    var size: CGFloat {
        switch self {
        case .pageTitle: return 28
        case .sheetTitle: return 19
        case .section: return 14.5
        case .label, .labelStrong: return 16
        case .value: return 14
        case .detail: return 13.5
        case .button: return 15.5
        case .caption: return 12.5
        }
    }

    var weight: Font.Weight {
        switch self {
        case .pageTitle, .sheetTitle: return .bold
        case .section, .button, .labelStrong: return .semibold
        default: return .regular
        }
    }

    var style: Font.TextStyle {
        switch self {
        case .pageTitle: return .title
        case .sheetTitle: return .title3
        case .label, .labelStrong, .button: return .callout
        case .section, .value: return .subheadline
        case .detail: return .footnote
        case .caption: return .caption
        }
    }

    var uiStyle: UIFont.TextStyle {
        switch self {
        case .pageTitle: return .title1
        case .sheetTitle: return .title3
        case .label, .labelStrong, .button: return .callout
        case .section, .value: return .subheadline
        case .detail: return .footnote
        case .caption: return .caption1
        }
    }

    fileprivate static func fontName(_ weight: Font.Weight, bold: Bool) -> String {
        switch weight {
        case .bold: return "Pretendard-Bold"
        case .semibold: return bold ? "Pretendard-Bold" : "Pretendard-SemiBold"
        default: return bold ? "Pretendard-SemiBold" : "Pretendard-Regular"
        }
    }

    func font(bold: Bool = false) -> Font {
        .custom(Self.fontName(weight, bold: bold), size: size, relativeTo: style)
    }

    func uiFont(_ dynamicTypeSize: DynamicTypeSize, bold: Bool = false) -> UIFont {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(dynamicTypeSize))
        let base = UIFont(name: Self.fontName(weight, bold: bold), size: size) ?? .systemFont(ofSize: size)
        return UIFontMetrics(forTextStyle: uiStyle).scaledFont(for: base, compatibleWith: traits)
    }
}

private struct SettingsTextModifier: ViewModifier {
    @Environment(\.legibilityWeight) private var legibilityWeight
    var role: SettingsTextRole

    func body(content: Content) -> some View {
        content.font(role.font(bold: legibilityWeight == .bold))
    }
}

extension View {
    func settingsText(_ role: SettingsTextRole) -> some View {
        modifier(SettingsTextModifier(role: role))
    }
}

// MARK: - App language

extension AppSettings {
    /// Arabic and Persian read from right to left, whatever the phone's own language is.
    static func readsRightToLeft(_ uiLang: String) -> Bool {
        ["ar", "fa"].contains(uiLang)
    }

    /// "日本語 · 일본어" in a list of the Korean app, whose own language is only "한국어".
    func listName(_ language: Language) -> String {
        guard language.code != uiLang else { return language.nativeName }
        let name = uiLang == "en" ? language.name : languageDisplayName(language.code)
        // The own name comes first, also when one of the two is read from right to left.
        let mark = Self.readsRightToLeft(uiLang) ? "\u{200F}" : (Self.readsRightToLeft(language.code) ? "\u{200E}" : "")
        return mark + language.nativeName + " · " + name.prefix(1).uppercased(with: Locale(identifier: uiLang)) + name.dropFirst()
    }

    /// Steps with arrows between them, in the reading direction of the app's language.
    func sequence(_ steps: [String]) -> String {
        guard Self.readsRightToLeft(uiLang) else { return steps.joined(separator: "  →  ") }
        // Each step keeps the direction of its own words.
        return "\u{200F}" + steps.map { "\u{2068}\($0)\u{2069}" }.joined(separator: "  ←  ")
    }
}

/// Palette, reading direction and typesetting of the app's own language and theme. Every settings
/// screen, setup and every sheet starts with this.
private struct SettingsSurfaceEnvironment: ViewModifier {
    @ObservedObject var settings: AppSettings
    @Environment(\.settingsAlwaysDark) private var alwaysDark

    func body(content: Content) -> some View {
        let palette = alwaysDark ? .dark : SettingsTheme.palette(settings.settingsTheme)
        let language = Locale(identifier: settings.uiLang)
        content
            .environment(\.settingsPalette, palette)
            .environment(\.colorScheme, palette.colorScheme)
            .environment(\.locale, language)
            .environment(\.layoutDirection, AppSettings.readsRightToLeft(settings.uiLang) ? .rightToLeft : .leftToRight)
            .typesettingLanguage(language.language)
            .tint(palette.accentText)
            .preferredColorScheme(palette.colorScheme)
    }
}

extension View {
    func settingsSurface(_ settings: AppSettings) -> some View {
        modifier(SettingsSurfaceEnvironment(settings: settings))
    }
}
