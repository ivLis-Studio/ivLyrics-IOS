import SwiftUI

// MARK: - Sample lyrics

struct SettingsRuby: Sendable {
    let text: String
    let reading: String?
}

/// Sample lyric of the live previews: Japanese original with readings, romanization and the key of a
/// translation in the UI language.
struct SettingsSampleLine: Sendable {
    let segments: [SettingsRuby]
    let pronunciation: String
    let translationKey: String

    var original: String { segments.map(\.text).joined() }
}

enum SettingsPreviewSamples {
    static let title = "夜空のうた"
    static let artist = "ivLyrics"
    static let sky = SettingsSampleLine(
        segments: [SettingsRuby(text: "夜空", reading: "よぞら"), SettingsRuby(text: "に", reading: nil),
                   SettingsRuby(text: "光", reading: "ひか"), SettingsRuby(text: "る", reading: nil),
                   SettingsRuby(text: "星", reading: "ほし"), SettingsRuby(text: "を", reading: nil),
                   SettingsRuby(text: "見上", reading: "みあ"), SettingsRuby(text: "げた", reading: nil)],
        pronunciation: "yozora ni hikaru hoshi wo miageta",
        translationKey: "settings.preview.sample_line_0"
    )
    static let voice = SettingsSampleLine(
        segments: [SettingsRuby(text: "君", reading: "きみ"), SettingsRuby(text: "の", reading: nil),
                   SettingsRuby(text: "声", reading: "こえ"), SettingsRuby(text: "が", reading: nil),
                   SettingsRuby(text: "聞", reading: "き"), SettingsRuby(text: "こえる", reading: nil)],
        pronunciation: "kimi no koe ga kikoeru",
        translationKey: "settings.preview.sample_line_1"
    )
    static let tomorrow = SettingsSampleLine(
        segments: [SettingsRuby(text: "明日", reading: "あした"), SettingsRuby(text: "もきっと", reading: nil),
                   SettingsRuby(text: "晴", reading: "は"), SettingsRuby(text: "れるから", reading: nil)],
        pronunciation: "ashita mo kitto hareru kara",
        translationKey: "settings.preview.sample_line_2"
    )
}

/// Original line with optional furigana; falls back to wrapping plain text when it does not fit.
struct SettingsRubyLine: View {
    var line: SettingsSampleLine
    var size: CGFloat
    var weight: Font.Weight
    var color: Color
    var showsReadings: Bool
    var alignment: TextAlignment

    var body: some View {
        if showsReadings {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .lastTextBaseline, spacing: 0) {
                    ForEach(Array(line.segments.enumerated()), id: \.offset) { _, segment in
                        VStack(spacing: 0) {
                            Text(segment.reading ?? " ")
                                .font(.pretendard(max(7, size * 0.42), weight: .semibold))
                                .opacity(segment.reading == nil ? 0 : 0.82)
                            Text(segment.text)
                                .font(.pretendard(size, weight: weight))
                        }
                        .fixedSize()
                    }
                }
                plain
            }
            .foregroundStyle(color)
        } else {
            plain.foregroundStyle(color)
        }
    }

    private var plain: some View {
        Text(line.original)
            .font(.pretendard(size, weight: weight))
            .multilineTextAlignment(alignment)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Backgrounds

/// The lyrics background in miniature: album-art gradient, blurred gradient, video or a solid colour,
/// dimmed by the brightness setting.
struct SettingsPreviewBackground: View {
    @EnvironmentObject private var settings: AppSettings
    /// Shows what a song without a video gets while the background is set to video.
    var withoutVideo = false

    var body: some View {
        let blur = settings.backgroundBlur
        ZStack {
            // A blurred picture is transparent at its edges.
            Color(hex: "#1D262C")
            switch settings.backgroundMode == AppSettings.backgroundVideo && withoutVideo ? settings.backgroundVideoFallback : settings.backgroundMode {
            case AppSettings.backgroundSolid:
                Color(hex: settings.backgroundSolidColor)
            case AppSettings.backgroundBlurGradient:
                SettingsBlurredArt()
                    .blur(radius: CGFloat(blur) * 0.3)
                    .scaleEffect(1.12)
            case AppSettings.backgroundVideo:
                video
            default:
                SettingsSampleScene(sky: [Color(hex: "#A87B50"), Color(hex: "#6F6A52"), Color(hex: "#3D5D5C")], sun: Color(hex: "#F0C98A"),
                                    hill: Color(hex: "#1A242A"))
                    .scaleEffect(1.1)
                    .blur(radius: CGFloat(blur) * 0.35)
            }
            Color.black.opacity(Double(100 - min(100, max(0, settings.backgroundBrightness))) / 100 * 0.72)
            if settings.backgroundNoiseEnabled { NoiseOverlay() }
        }
        .clipped()
    }

    /// A wide video on an upright screen: whole with black above and below, cut at the sides, or pulled to its height.
    private var video: some View {
        let aspect = AppearancePolicy.videoAspect(settings.backgroundVideoAspect)
        return GeometryReader { geometry in
            SettingsSampleScene(sky: [Color(hex: "#31465A"), Color(hex: "#5A5A4E"), Color(hex: "#2C4B4C")], sun: Color(hex: "#D9D2B8"),
                                hill: Color(hex: "#182027"))
                .scaleEffect(x: 1, y: aspect == "stretch" ? 1.9 : 1)
                .scaleEffect(CGFloat(max(100, settings.backgroundVideoScale)) / 100)
                .frame(width: geometry.size.width, height: geometry.size.height * (aspect == "fit" ? 0.6 : 1))
                .clipped()
                .blur(radius: CGFloat(settings.backgroundBlur) * 0.5)
                .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .background(aspect == "fit" ? Color.black : Color.clear)
    }
}

/// A picture with edges, so that blur, zoom and fit can be seen.
private struct SettingsSampleScene: View {
    var sky: [Color]
    var sun: Color
    var hill: Color

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width, height = geometry.size.height
            ZStack {
                LinearGradient(colors: sky, startPoint: .topLeading, endPoint: .bottomTrailing)
                Circle().fill(sun)
                    .frame(width: height * 0.36, height: height * 0.36)
                    .position(x: width * 0.72, y: height * 0.36)
                Path { path in
                    path.move(to: CGPoint(x: 0, y: height))
                    path.addLine(to: CGPoint(x: 0, y: height * 0.74))
                    path.addLine(to: CGPoint(x: width * 0.34, y: height * 0.46))
                    path.addLine(to: CGPoint(x: width * 0.6, y: height * 0.78))
                    path.addLine(to: CGPoint(x: width * 0.78, y: height * 0.62))
                    path.addLine(to: CGPoint(x: width, y: height * 0.8))
                    path.addLine(to: CGPoint(x: width, y: height))
                    path.closeSubpath()
                }
                .fill(hill)
            }
        }
    }
}

struct SettingsArtGradient: View {
    var body: some View {
        LinearGradient(colors: [Color(hex: "#A87B50"), Color(hex: "#6F6A52"), Color(hex: "#3D5D5C"), Color(hex: "#1A242A")],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

struct SettingsBlurredArt: View {
    var body: some View {
        ZStack {
            Color(hex: "#152026")
            RadialGradient(colors: [Color(hex: "#B88450").opacity(0.85), Color.clear], center: UnitPoint(x: 0.25, y: 0.35), startRadius: 0, endRadius: 190)
            RadialGradient(colors: [Color(hex: "#427673").opacity(0.9), Color.clear], center: UnitPoint(x: 0.78, y: 0.7), startRadius: 0, endRadius: 190)
        }
    }
}

private struct SettingsColorfulArt: View {
    var body: some View {
        ZStack {
            Color(hex: "#182025")
            RadialGradient(colors: [Color(hex: "#A87A4C"), Color.clear], center: UnitPoint(x: 0.15, y: 0.2), startRadius: 0, endRadius: 150)
            RadialGradient(colors: [Color(hex: "#3F7671"), Color.clear], center: UnitPoint(x: 0.85, y: 0.25), startRadius: 0, endRadius: 150)
            RadialGradient(colors: [Color(hex: "#4F6488"), Color.clear], center: UnitPoint(x: 0.55, y: 0.96), startRadius: 0, endRadius: 160)
        }
    }
}

/// Small picture of a background mode for its tile.
struct SettingsBackgroundPicture: View {
    var mode: String
    var solidColor: String

    var body: some View {
        ZStack {
            switch mode {
            case AppSettings.backgroundSolid:
                Color(hex: solidColor)
            case AppSettings.backgroundBlurGradient:
                SettingsBlurredArt().blur(radius: 6).scaleEffect(1.2)
            case AppSettings.backgroundVideo:
                Color(hex: "#23262C")
                Image(systemName: "play.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(Color.white.opacity(0.9))
            default:
                SettingsArtGradient()
            }
        }
    }
}

/// Silhouette of a tonearm for its tile.
struct SettingsTonearmPicture: View {
    @Environment(\.settingsPalette) private var palette
    var style: String

    var body: some View {
        TonearmGlyph(style: style)
            .stroke(palette.text, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            .frame(width: 32, height: 32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.surface2)
    }
}

/// Tonearm silhouettes (S, straight, J, linear tracking) drawn in a 24-point box.
struct TonearmGlyph: Shape {
    var style: String

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.midX + (x - 12) * scale, y: rect.midY + (y - 12) * scale)
        }
        var path = Path()
        switch style {
        case AppSettings.vinylTonearmStyleStraight:
            path.move(to: point(18, 4))
            path.addLine(to: point(9, 18))
        case AppSettings.vinylTonearmStyleJ:
            path.move(to: point(18, 4))
            path.addLine(to: point(18, 13))
            path.addCurve(to: point(13, 19), control1: point(18, 16), control2: point(16, 18))
        case AppSettings.vinylTonearmStyleLinear:
            path.move(to: point(4, 6))
            path.addLine(to: point(20, 6))
            path.move(to: point(12, 6))
            path.addLine(to: point(12, 16))
        default:
            path.move(to: point(18, 4))
            path.addCurve(to: point(15, 15), control1: point(19.5, 8), control2: point(18.5, 12))
            path.addLine(to: point(11, 19))
        }
        return path
    }
}

// MARK: - Previews

private struct SettingsPreviewLimitKey: EnvironmentKey {
    static let defaultValue: CGFloat = .infinity
}

extension EnvironmentValues {
    /// The height a preview has at the top of a page. In the page itself it is as tall as it likes.
    var settingsPreviewLimit: CGFloat {
        get { self[SettingsPreviewLimitKey.self] }
        set { self[SettingsPreviewLimitKey.self] = newValue }
    }
}

/// Makes what a preview shows smaller where it is too tall for its place, so that nothing of it is cut off.
private struct SettingsPreviewFit: ViewModifier {
    @Environment(\.settingsPreviewLimit) private var limit
    var anchor: UnitPoint

    func body(content: Content) -> some View {
        content.visualEffect { [limit, anchor] content, geometry in
            content.scaleEffect(min(1, limit / max(1, geometry.size.height)), anchor: anchor)
        }
    }
}

private func settingsPreviewFont(_ family: String, size: CGFloat, weight: Font.Weight) -> Font {
    switch family {
    case "system": return .system(size: size, weight: weight)
    case "serif": return .system(size: size, weight: weight, design: .serif)
    case "monospace": return .system(size: size, weight: weight, design: .monospaced)
    default: return .pretendard(size, weight: weight)
    }
}

private func settingsPreviewWeight(_ value: Int) -> Font.Weight {
    switch value {
    case ..<150: return .ultraLight
    case ..<250: return .thin
    case ..<350: return .light
    case ..<450: return .regular
    case ..<550: return .medium
    case ..<650: return .semibold
    case ..<750: return .bold
    case ..<850: return .heavy
    default: return .black
    }
}

private func settingsTextAlignment(_ value: String) -> (TextAlignment, HorizontalAlignment, Alignment) {
    switch AppSettings.normalizeLyricsAlignment(value) {
    case "center": return (.center, .center, .center)
    case "right": return (.trailing, .trailing, .trailing)
    default: return (.leading, .leading, .leading)
    }
}

/// Lyrics page in miniature: header, the previous and the current line, optionally a cultural note in
/// the style of the lyrics page or of LP mode.
struct SettingsLyricsPreview: View {
    enum Annotation { case none, page, vinyl }

    @EnvironmentObject private var settings: AppSettings
    @Environment(\.settingsPreviewLimit) private var limit
    var annotation: Annotation = .none
    /// The voice whose colour is being changed; its line then shows that colour.
    var voice: String? = nil
    /// Shows the line above as sung by a voice that the creator of the sync gave a colour.
    var creatorVoice = false
    var withoutVideo = false
    /// A colour that is in none of the listener's own.
    private static let creatorColor = "#6FD6C4"

    var body: some View {
        let _ = settings.typographyRevision
        let _ = settings.speakerColorRevision
        let typography = settings.typographySettings()
        let colors = settings.speakerColorSettings()
        let (textAlignment, stackAlignment, frameAlignment) = settingsTextAlignment(settings.lyricsTextAlignment)
        let headerTitle = typography.style(AppSettings.typoLyricsHeaderTitle)
        let headerArtist = typography.style(AppSettings.typoLyricsHeaderArtist)
        ZStack {
            SettingsPreviewBackground(withoutVideo: withoutVideo)
            VStack(alignment: stackAlignment, spacing: 14) {
                // As on the lyrics page, the alignment only moves the lyrics.
                VStack(alignment: .leading, spacing: 2) {
                    Text(SettingsPreviewSamples.title)
                        .font(.pretendard(15 * headerTitle.scale, weight: headerTitle.fontWeight))
                    Text(SettingsPreviewSamples.artist)
                        .font(.pretendard(11.5 * headerArtist.scale, weight: headerArtist.fontWeight))
                        .opacity(0.7)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if annotation == .none {
                    lyricLine(SettingsPreviewSamples.voice, active: false,
                              color: Color(hex: voice == nil && creatorVoice && settings.useSyncCreatorSpeakerColors
                                           ? Self.creatorColor : colors.hex(voice ?? "female1")), typography: typography, alignment: textAlignment, stack: stackAlignment)
                }
                lyricLine(SettingsPreviewSamples.tomorrow, active: true,
                          color: Color(hex: colors.hex(AppSettings.speakerColorNormal)), typography: typography, alignment: textAlignment, stack: stackAlignment)
                if annotation != .none {
                    let vinyl = annotation == .vinyl
                    let family = vinyl ? settings.culturalAnnotationsVinylFontFamily : settings.culturalAnnotationsFontFamily
                    let size = vinyl ? settings.culturalAnnotationsVinylFontSize : settings.culturalAnnotationsFontSize
                    let weight = vinyl ? settings.culturalAnnotationsVinylFontWeight : settings.culturalAnnotationsFontWeight
                    Text(settings.t("settings.preview.sample_note"))
                        .font(settingsPreviewFont(family, size: CGFloat(size) * 0.85, weight: settingsPreviewWeight(weight)))
                        .opacity(Double(vinyl ? settings.culturalAnnotationsVinylOpacity : settings.culturalAnnotationsOpacity) / 100)
                        .multilineTextAlignment(textAlignment)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity, alignment: frameAlignment)
            .modifier(SettingsPreviewFit(anchor: textAlignment == .center ? .top : textAlignment == .trailing ? .topTrailing : .topLeading))
        }
        // Left and right mean the sides of the screen in every language.
        .environment(\.layoutDirection, .leftToRight)
        .frame(maxWidth: .infinity, minHeight: min(limit, annotation == .none ? 200 : 160))
        .environment(\.colorScheme, .dark)
        .accessibilityHidden(true)
    }

    private func lyricLine(_ line: SettingsSampleLine, active: Bool, color: Color,
                           typography: AppSettings.TypographySettings, alignment: TextAlignment,
                           stack: HorizontalAlignment) -> some View {
        let original = typography.style(AppSettings.typoLyricsOriginal)
        let pronunciation = typography.style(AppSettings.typoLyricsPronunciation)
        let translation = typography.style(AppSettings.typoLyricsTranslation)
        return VStack(alignment: stack, spacing: 1) {
            SettingsRubyLine(line: line, size: 21 * original.scale, weight: original.fontWeight, color: color,
                             showsReadings: settings.japaneseFuriganaEnabled, alignment: alignment)
            Text(line.pronunciation)
                .font(.pretendard(12.5 * pronunciation.scale, weight: pronunciation.fontWeight))
                .opacity(0.72)
            Text(settings.t(line.translationKey))
                .font(.pretendard(13.5 * translation.scale, weight: translation.fontWeight))
                .opacity(0.86)
        }
        .multilineTextAlignment(alignment)
        .fixedSize(horizontal: false, vertical: true)
        .opacity(active ? 1 : 0.45)
    }
}

/// Main player screen in miniature: artwork, title, artist, the bottom lyric lines and a progress bar.
struct SettingsMainScreenPreview: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.settingsPreviewLimit) private var limit
    /// The text whose size is being changed; it is shown even while the main screen leaves it out.
    var editing: String? = nil

    var body: some View {
        let _ = settings.typographyRevision
        let typography = settings.typographySettings()
        let items = AppSettings.normalizePreviewItems(settings.previewItems)
        let line = SettingsPreviewSamples.tomorrow
        let title = typography.style(AppSettings.typoMainTitle)
        let artist = typography.style(AppSettings.typoMainArtist)
        let original = typography.style(AppSettings.typoMainPreviewOriginal)
        let pronunciation = typography.style(AppSettings.typoMainPreviewPronunciation)
        let translation = typography.style(AppSettings.typoMainPreviewTranslation)
        ZStack {
            SettingsPreviewBackground()
            VStack(spacing: 6) {
                SettingsArtGradient()
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(SettingsPreviewSamples.title)
                    .font(.pretendard(17 * title.scale, weight: title.fontWeight))
                Text(SettingsPreviewSamples.artist)
                    .font(.pretendard(12.5 * artist.scale, weight: artist.fontWeight))
                    .opacity(0.72)
                VStack(spacing: 2) {
                    if AppSettings.previewItemEnabled(items, AppSettings.previewItemOriginal) || editing == AppSettings.typoMainPreviewOriginal {
                        SettingsRubyLine(line: line, size: 14 * original.scale, weight: original.fontWeight, color: Color.white,
                                         showsReadings: settings.japaneseFuriganaEnabled, alignment: .center)
                    }
                    if AppSettings.previewItemEnabled(items, AppSettings.previewItemPronunciation) || editing == AppSettings.typoMainPreviewPronunciation {
                        Text(line.pronunciation)
                            .font(.pretendard(11 * pronunciation.scale, weight: pronunciation.fontWeight))
                            .opacity(0.75)
                    }
                    if AppSettings.previewItemEnabled(items, AppSettings.previewItemTranslation) || editing == AppSettings.typoMainPreviewTranslation {
                        Text(settings.t(line.translationKey))
                            .font(.pretendard(11.5 * translation.scale, weight: translation.fontWeight))
                            .opacity(0.85)
                    }
                }
                .multilineTextAlignment(.center)
                .padding(.top, 6)
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.25))
                        Capsule().fill(Color.white).frame(width: geometry.size.width * 0.36)
                    }
                }
                .frame(width: 180, height: 3)
                .padding(.top, 8)
            }
            .foregroundStyle(Color.white)
            .fixedSize(horizontal: false, vertical: true)
            .padding(18)
            .modifier(SettingsPreviewFit(anchor: .top))
        }
        .frame(maxWidth: .infinity, minHeight: min(limit, 220))
        .environment(\.colorScheme, .dark)
        .accessibilityHidden(true)
    }
}

/// Picture-in-picture window on a desk: orientation, background, artwork, alignment and sizes.
struct SettingsPipPreview: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.settingsPalette) private var palette

    var body: some View {
        let orientation = AppSettings.normalizePipOrientation(settings.pipOrientation)
        let size: CGSize = orientation == AppSettings.pipOrientationLandscape
            ? CGSize(width: 220, height: 124)
            : orientation == AppSettings.pipOrientationPortrait ? CGSize(width: 104, height: 184) : CGSize(width: 156, height: 156)
        let (textAlignment, stackAlignment, frameAlignment) = settingsTextAlignment(settings.pipLyricsTextAlignment)
        let lyricsScale = CGFloat(AppSettings.clampPipLyricsSizePercent(settings.pipLyricsSizePercent)) / 100
        let translationScale = CGFloat(AppSettings.clampPipTranslationSizePercent(settings.pipTranslationSizePercent)) / 100
        let line = SettingsPreviewSamples.tomorrow
        ZStack {
            palette.surface
            ZStack(alignment: .topLeading) {
                pipBackground
                if settings.pipShowArtwork {
                    SettingsArtGradient()
                        .frame(width: 26, height: 26)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .padding(8)
                }
                VStack(alignment: stackAlignment, spacing: 2) {
                    Text(line.original)
                        .font(.pretendard(9.5 * lyricsScale, weight: .semibold))
                    Text(settings.t(line.translationKey))
                        .font(.pretendard(7.5 * lyricsScale * translationScale, weight: .medium))
                        .opacity(0.86)
                }
                .multilineTextAlignment(textAlignment)
                .foregroundStyle(Color.white)
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: frameAlignment)
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .environment(\.layoutDirection, .leftToRight)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 212)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var pipBackground: some View {
        switch AppSettings.normalizePipBackgroundMode(settings.pipBackgroundMode) {
        case AppSettings.pipBackgroundBlur:
            SettingsBlurredArt().blur(radius: 4).scaleEffect(1.15)
        case AppSettings.pipBackgroundGradient:
            SettingsColorfulArt()
        case AppSettings.pipBackgroundSolid:
            Color(hex: settings.backgroundSolidColor)
        default:
            SettingsArtGradient()
        }
    }
}

/// LP mode in miniature: record, label, tonearm and the lyric lines under the record. The record takes the room that
/// the lyrics leave.
struct SettingsVinylPreview: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.settingsPreviewLimit) private var limit
    /// A text under the record is being changed; it is shown even while LP mode leaves the lyrics out.
    var editing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let _ = settings.typographyRevision
        let typography = settings.typographySettings()
        let record = CGFloat(AppSettings.clampVinylSizePercent(settings.vinylRecordSizePercent)) / 100
        let album = CGFloat(AppSettings.clampVinylSizePercent(settings.vinylAlbumSizePercent)) / 100
        let arm = CGFloat(AppSettings.clampVinylTonearmSizePercent(settings.vinylTonearmSizePercent)) / 100
        // Folded, or with its page, the preview is gone. Behind other apps it stands still.
        let spinning = settings.vinylAnimationsEnabled && settings.vinylCenterRotationEnabled && !reduceMotion && scenePhase == .active
        let secondsPerTurn = 1.8 / max(0.25, Double(VinylMotionPolicy.speedPercent(settings.vinylRotationSpeedPercent)) / 100)
        // The largest record still fits.
        let diameter = 124 * record
        let lyrics = settings.vinylLyricsEnabled || editing
        let original = typography.style(AppSettings.typoVinylOriginal)
        let pronunciation = typography.style(AppSettings.typoVinylPronunciation)
        let translation = typography.style(AppSettings.typoVinylTranslation)
        let lines = (22 * original.scale + 15 * pronunciation.scale + 16 * translation.scale) * 1.3 + 4
        let room = min(176, max(72, limit - 32 - (lyrics ? lines + 14 : 0)))
        let line = SettingsPreviewSamples.tomorrow
        ZStack {
            SettingsBlurredArt().blur(radius: 4).scaleEffect(1.1)
            Color.black.opacity(0.3)
            VStack(spacing: 14 * room / 176) {
                ZStack(alignment: .topTrailing) {
                    TimelineView(.animation(paused: !spinning)) { context in
                        let angle = spinning
                            ? (context.date.timeIntervalSinceReferenceDate / secondsPerTurn * 360).truncatingRemainder(dividingBy: 360)
                            : 0
                        disc(diameter: diameter, album: album)
                            .rotationEffect(.degrees(angle))
                    }
                    .frame(width: 176, height: 176)
                    TonearmGlyph(style: AppSettings.normalizeVinylTonearmStyle(settings.vinylTonearmStyle))
                        .stroke(finishColor, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                        .frame(width: 92 * arm, height: 92 * arm)
                        .offset(x: 16, y: 0)
                }
                .frame(width: 220, height: 176)
                .scaleEffect(room / 176)
                .frame(width: 220 * room / 176, height: room)
                if lyrics {
                    VStack(spacing: 2) {
                        Text(line.original)
                            .font(.pretendard(22 * original.scale, weight: original.fontWeight))
                        Text(line.pronunciation)
                            .font(.pretendard(15 * pronunciation.scale, weight: pronunciation.fontWeight))
                            .opacity(0.72)
                        Text(settings.t(line.translationKey))
                            .font(.pretendard(16 * translation.scale, weight: translation.fontWeight))
                            .opacity(0.86)
                    }
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(Color.white)
                }
            }
            .padding(16)
            .modifier(SettingsPreviewFit(anchor: .top))
        }
        .environment(\.layoutDirection, .leftToRight)
        .frame(maxWidth: .infinity, minHeight: min(limit, 240))
        .environment(\.colorScheme, .dark)
        .accessibilityHidden(true)
    }

    private var finishColor: Color {
        switch AppSettings.normalizeVinylTonearmFinish(settings.vinylTonearmFinish) {
        case AppSettings.vinylTonearmFinishSilver: return Color(hex: "#B9BEC7")
        case AppSettings.vinylTonearmFinishBlack: return Color(hex: "#1D1F24")
        default: return Color(hex: "#F2F2F2")
        }
    }

    private func disc(diameter: CGFloat, album: CGFloat) -> some View {
        ZStack {
            Circle().fill(Color(hex: "#111111"))
            ForEach(1..<5, id: \.self) { ring in
                Circle()
                    .stroke(Color.white.opacity(0.06), lineWidth: 1)
                    .frame(width: diameter * (0.48 + CGFloat(ring) * 0.11), height: diameter * (0.48 + CGFloat(ring) * 0.11))
            }
            SettingsArtGradient()
                .frame(width: diameter * 0.38 * album, height: diameter * 0.38 * album)
                .clipShape(Circle())
            Circle().fill(Color(hex: "#111111")).frame(width: 6, height: 6)
        }
        .frame(width: diameter, height: diameter)
    }
}

