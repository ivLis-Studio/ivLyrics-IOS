import Combine
import SwiftUI
import WebKit

#if os(iOS)
import UIKit
#endif

private struct LyricsSegmentationLocaleKey: EnvironmentKey {
    static let defaultValue = "auto"
}

extension View {
    /// Leaves a control out of the App Store build (see AppDistribution). The flag is fixed
    /// for the lifetime of the binary, so this never toggles view identity at runtime.
    @ViewBuilder
    func omittedFromAppStoreBuild() -> some View {
        if AppDistribution.isAppStore {
            EmptyView()
        } else {
            self
        }
    }
}

private struct CoveredPageDecorationsPausedKey: EnvironmentKey {
    static let defaultValue = false
}

private struct PlaybackAdvancingKey: EnvironmentKey {
    static let defaultValue = false
}

private struct OriginalLyricsVisibleKey: EnvironmentKey {
    static let defaultValue = true
}

private struct InterludeMotionEnabledKey: EnvironmentKey {
    static let defaultValue = true
}

private struct KaraokeExpressiveMotionKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// PC's expressive karaoke motion, chosen in Settings > Karaoke (needs the bounce on).
    var karaokeExpressiveMotion: Bool {
        get { self[KaraokeExpressiveMotionKey.self] }
        set { self[KaraokeExpressiveMotionKey.self] = newValue }
    }
    var interludeMotionEnabled: Bool {
        get { self[InterludeMotionEnabledKey.self] }
        set { self[InterludeMotionEnabledKey.self] = newValue }
    }
    var originalLyricsVisible: Bool {
        get { self[OriginalLyricsVisibleKey.self] }
        set { self[OriginalLyricsVisibleKey.self] = newValue }
    }
    var lyricsSegmentationLocale: String {
        get { self[LyricsSegmentationLocaleKey.self] }
        set { self[LyricsSegmentationLocaleKey.self] = newValue }
    }

    /// True while the portrait main page sits fully covered by the lyrics page or vinyl mode.
    /// Its time-driven decorations stop ticking; they draw the current time again in the update
    /// that starts uncovering the page.
    var coveredPageDecorationsPaused: Bool {
        get { self[CoveredPageDecorationsPausedKey.self] }
        set { self[CoveredPageDecorationsPausedKey.self] = newValue }
    }

    /// True while playback runs, when the playback clock already updates the visible page on every
    /// display frame and time-driven decorations can follow the display at little extra cost. While
    /// playback is paused a decoration tick is the page's only update and re-runs the whole page, so
    /// those decorations keep their previous cadence there.
    var playbackAdvancing: Bool {
        get { self[PlaybackAdvancingKey.self] }
        set { self[PlaybackAdvancingKey.self] = newValue }
    }
}

/// A title or artist that fades into the next one, together with the cover.
private struct FadingSongText<Content: View>: View {
    let text: String
    @ViewBuilder let content: (String) -> Content

    var body: some View {
        ZStack {
            content(text)
                .id(text)
                .transition(.opacity)
        }
        .animation(.easeInOut(duration: 0.24), value: text)
    }
}

private struct AndroidSlidingMetadataText: View {
    private static let edgeHoldSeconds = 1.05
    private static let minimumMoveSeconds = 1.8
    private static let maximumMoveSeconds = 5.6
    private static let pointsPerSecond: CGFloat = 46

    let text: String
    let typography: AppSettings.TypographySettings
    let slotId: String
    let baseSize: CGFloat
    let color: Color

    @Environment(\.coveredPageDecorationsPaused) private var coveredPageDecorationsPaused
    @Environment(\.playbackAdvancing) private var playbackAdvancing
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var animationStart = Date()

    var body: some View {
#if DEBUG && os(iOS)
        let _ = debugProbeCount(.metadataBody)
#endif
        let font = measuredFont
        let textWidth = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        let lineHeight = ceil(max(font.lineHeight, unscaledFont.lineHeight))

        GeometryReader { proxy in
            let availableWidth = max(0, proxy.size.width)
            let overflowing = textWidth > availableWidth + 0.5

            // Display rate while playback runs (the page already updates every frame); the previous
            // 1/30 s cadence while it is paused, when each tick would be the page's only update.
            TimelineView(.animation(
                minimumInterval: playbackAdvancing ? nil : 1.0 / 30.0,
                paused: !overflowing || coveredPageDecorationsPaused
            )) { timeline in
#if DEBUG && os(iOS)
                let _ = debugProbeTimeline(.marqueeTick, timeline.date)
#endif
                Text(text)
                    .font(typography.font(slotId: slotId, baseSize: baseSize))
                    .dynamicTypeSize(textSize)
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: true)
                    .offset(x: horizontalOffset(
                        at: timeline.date,
                        textWidth: textWidth,
                        availableWidth: availableWidth
                    ))
                    .frame(width: availableWidth, alignment: .leading)
            }
            .frame(width: availableWidth, height: lineHeight, alignment: .leading)
            .clipped()
        }
        .frame(height: lineHeight)
        .accessibilityLabel(Text(text))
        .onChange(of: animationKey) { _, _ in
            animationStart = Date()
        }
    }

    private var style: AppSettings.TypographyStyle {
        typography.style(slotId)
    }

    private var pointSize: CGFloat {
        typography.scaledSize(slotId: slotId, baseSize: baseSize)
    }

    /// Larger than this the title would push the controls off the page.
    private var textSize: DynamicTypeSize {
        min(dynamicTypeSize, .xxxLarge)
    }

    /// The font as SwiftUI draws it: a custom font grows with the body text style.
    private var measuredFont: UIFont {
        UIFontMetrics(forTextStyle: .body).scaledFont(
            for: unscaledFont,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(textSize))
        )
    }

    private var unscaledFont: UIFont {
        if let font = UIFont(name: fontName, size: pointSize) {
            return font
        }
        return UIFont.systemFont(ofSize: pointSize, weight: fallbackWeight)
    }

    private var fontName: String {
        switch style.weight {
        case AppSettings.typoWeightBold:
            return "Pretendard-Bold"
        case AppSettings.typoWeightSemibold:
            return "Pretendard-SemiBold"
        default:
            return "Pretendard-Regular"
        }
    }

    private var fallbackWeight: UIFont.Weight {
        switch style.weight {
        case AppSettings.typoWeightBold:
            return .bold
        case AppSettings.typoWeightSemibold:
            return .semibold
        default:
            return .regular
        }
    }

    private var animationKey: String {
        "\(text)|\(pointSize)|\(style.weight)"
    }

    private func horizontalOffset(at date: Date, textWidth: CGFloat, availableWidth: CGFloat) -> CGFloat {
        let travel = max(0, textWidth - availableWidth)
        guard travel > 0 else { return 0 }

        let moved = travel * movedFraction(at: date, travel: travel)
        // 0 shows the end this layout starts from. A title that reads the other way begins at its far end.
        let beginsAtFarEnd = LyricsTextShaping.startsRightToLeft(text) != (layoutDirection == .rightToLeft)
        return beginsAtFarEnd ? moved - travel : -moved
    }

    private func movedFraction(at date: Date, travel: CGFloat) -> CGFloat {
        let moveSeconds = min(
            Self.maximumMoveSeconds,
            max(Self.minimumMoveSeconds, Double(travel / Self.pointsPerSecond))
        )
        let cycleSeconds = (Self.edgeHoldSeconds + moveSeconds) * 2
        var elapsed = date.timeIntervalSince(animationStart).truncatingRemainder(dividingBy: cycleSeconds)
        if elapsed < 0 {
            elapsed += cycleSeconds
        }
        if elapsed < Self.edgeHoldSeconds {
            return 0
        }
        elapsed -= Self.edgeHoldSeconds
        if elapsed < moveSeconds {
            return smoothStep(elapsed / moveSeconds)
        }
        elapsed -= moveSeconds
        if elapsed < Self.edgeHoldSeconds {
            return 1
        }
        elapsed -= Self.edgeHoldSeconds
        return 1 - smoothStep(elapsed / moveSeconds)
    }

    private func smoothStep(_ value: Double) -> CGFloat {
        let progress = max(0, min(1, value))
        return CGFloat(progress * progress * (3 - 2 * progress))
    }
}

@main
struct IvLyricsIOSApp: App {
#if os(iOS)
    /// Motion lyrics holds a phone in landscape while it is open (MotionLyricsOrientation).
    @UIApplicationDelegateAdaptor(IvLyricsAppDelegate.self) private var appDelegate
#endif

    init() {
        IvLyricsFontLoader.registerPretendard()
    }

    var body: some Scene {
        WindowGroup {
#if DEBUG
            if DebugSettingsUIHarness.enabled { DebugSettingsUIRoot() }
            else { ProductionAppRoot() }
#else
            ProductionAppRoot()
#endif
        }
    }
}

private struct ProductionAppRoot: View {
    @StateObject private var settings = AppSettings.shared
    @StateObject private var viewModel = AppViewModel(settings: .shared)

    init() { LocalAIController.shared.start() }

    var body: some View {
            VerticalBarHost {
                ContentView()
            }
            .environmentObject(settings)
            .environmentObject(viewModel)
            .environmentObject(viewModel.playbackClock)
            .onOpenURL { url in
                viewModel.handleOpenURL(url)
            }
    }
}

/// Sheets over the player. Only one is on screen at a time.
private enum PlayerSheet: Identifiable, Equatable {
    case track, researchConsent, research, update, lyricsSearch
    case firstLanguage(FirstLanguagePrompt)

    var id: String {
        switch self {
        case .track: return "track"
        case .researchConsent: return "research-consent"
        case .research: return "research"
        case .update: return "update"
        case .lyricsSearch: return "lyrics-search"
        case .firstLanguage(let prompt): return "first-language-\(prompt.id)"
        }
    }

    static func == (lhs: PlayerSheet, rhs: PlayerSheet) -> Bool { lhs.id == rhs.id }
}

struct ContentView: View {
    private static let lyricsMetaTipShownKey = "lyrics_meta_menu_tip_shown"
    /// Never advances. The covered main page observes it instead of the live clock.
    private static let coveredPagePlaybackClock = PlaybackClock()
    /// Longer than the covering transitions (lyrics page 0.33s, vinyl 0.36-0.42s).
    private static let coveredPageFreezeDelay: TimeInterval = 0.6

    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @State private var showingSettings = false
    @State private var showingLogs = false
    @State private var landscapeControlsVisible = true
    @State private var landscapeAutoHideToken = UUID()
    @State private var lyricsPageVisible = false
    @State private var lyricsPageDragOffset: CGFloat = 0
    @State private var lyricsPageAnimationHeight: CGFloat = 1
    @State private var showingLyricsMetaMenu = false
    @State private var lyricsMetaMenuTab: LyricsMetaMenuTab = .language
    @State private var lyricsMetaTipVisible = false
    @State private var lyricsMetaTipToken = UUID()
    @State private var inAppBrowserDragOffset: CGFloat = 0
    @State private var vinylModeVisible = false
    @State private var motionModeVisible = false
    @StateObject private var motionCamera = MotionBackdropCamera()
    @State private var mainPageFrozen = false
    @State private var mainPageCoverToken = UUID()
    /// iPhone Duo: the settings button lives in the system vertical bar (VerticalBar.swift).
    @State private var settingsInVerticalBar = false
    /// The sheet on screen. It stays until it is closed, even if something else asks for one meanwhile.
    @State private var sheet: PlayerSheet?
    /// Settings or setup, until they have left the screen: a sheet presented before that would be dropped.
    @State private var coverOnScreen = false
    /// Opens once the sheet or the settings that asked for it are gone.
    @State private var pendingMode: LyricsPlayerMode?

    var body: some View {
        GeometryReader { geometry in
            let isLandscape = geometry.size.width > geometry.size.height
            rootContent(
                isLandscape: isLandscape,
                size: geometry.size,
                safeAreaInsets: geometry.safeAreaInsets
            )
            .environment(\.lyricsSegmentationLocale, model.effectiveSelectedRuleSourceLang)
            .environment(\.karaokeExpressiveMotion, settings.karaokeExpressiveMotionEnabled)
            .environment(\.playbackAdvancing, model.currentTrack?.playing == true)
            .statusBarHidden(isLandscape)
            .persistentSystemOverlays(isLandscape ? .hidden : .automatic)
            // Landscape hides the status bar and keeps its own auto-hiding command bar.
            .verticalBarSettingsItem(
                title: settings.t("settings.title"),
                allowed: !isLandscape,
                hidden: verticalBarSettingsCovered,
                placed: $settingsInVerticalBar
            ) {
                showingSettings = true
            }
            .contentShape(Rectangle())
            .onTapGesture {
                showLandscapeControlsTemporarily(isLandscape: isLandscape)
            }
            .font(.pretendard(16))
            .onAppear {
                lyricsPageAnimationHeight = max(1, geometry.size.height)
                applyKeepScreenOn(settings.keepScreenOn)
                updateLandscapeAutoHide(isLandscape: isLandscape)
                if liveLifecycleEnabled {
                    model.maybeShowInitialSetup()
                    model.maybeStartAutomaticUpdateCheck()
                    model.resumeSpotifyLiveIfAuthorized()
                }
                applyDebugPresentationOverrides()
            }
            .onDisappear {
                landscapeAutoHideToken = UUID()
            }
            .onChange(of: settings.keepScreenOn) { _, enabled in
                applyKeepScreenOn(enabled)
            }
            .onChange(of: mainPageCovered(isLandscape: isLandscape)) { _, covered in
                updateMainPageFreeze(covered: covered)
            }
            .onChange(of: geometry.size.height) { _, height in
                lyricsPageAnimationHeight = max(1, height)
            }
            .onChange(of: scenePhase) { _, phase in
                guard liveLifecycleEnabled else { return }
                switch phase {
                case .active:
                    model.appDidBecomeActive()
                case .background:
                    model.appDidEnterBackground()
                case .inactive:
                    model.appWillResignActive()
                @unknown default:
                    break
                }
            }
            .onChange(of: settings.landscapeAutoHideControls) { _, _ in
                updateLandscapeAutoHide(isLandscape: isLandscape)
            }
            .onChange(of: isLandscape) { _, landscape in
                if landscape {
                    showLyricsPage(false)
                    showingLyricsMetaMenu = false
                    dismissLyricsMetaTip()
                }
                updateLandscapeAutoHide(isLandscape: landscape)
            }
            .onChange(of: showingSettings) { _, _ in
                updateLandscapeAutoHide(isLandscape: isLandscape)
            }
            .onChange(of: showingLogs) { _, _ in
                updateLandscapeAutoHide(isLandscape: isLandscape)
            }
            .onChange(of: model.tmiPresented) { _, _ in
                updateLandscapeAutoHide(isLandscape: isLandscape)
            }
            .onChange(of: model.researchTokenConsentPresented) { _, _ in
                updateLandscapeAutoHide(isLandscape: isLandscape)
            }
            .onChange(of: showingLyricsMetaMenu) { _, _ in
                if showingLyricsMetaMenu {
                    dismissLyricsMetaTip()
                }
                updateLandscapeAutoHide(isLandscape: isLandscape)
            }
            .onChange(of: model.inAppBrowserURL) { _, _ in
                inAppBrowserDragOffset = 0
                updateLandscapeAutoHide(isLandscape: isLandscape)
            }
            .onChange(of: model.currentTrack?.hasUsableMetadata == true) { _, available in
                if !available && vinylModeVisible {
                    withAnimation(.easeOut(duration: 0.26)) {
                        vinylModeVisible = false
                    }
                }
                if !available && motionModeVisible {
                    withAnimation(.easeOut(duration: 0.26)) {
                        motionModeVisible = false
                    }
                }
            }
            .fullScreenCover(isPresented: $showingSettings, onDismiss: coverClosed) {
                SettingsView(close: { showingSettings = false }, openAfterClosing: { pendingMode = $0 })
                    .environmentObject(settings)
                    .environmentObject(model)
                    .environmentObject(model.playbackClock)
            }
            .fullScreenCover(isPresented: $model.initialSetupPresented, onDismiss: coverClosed) {
                InitialSetupView()
                    .environmentObject(settings)
                    .environmentObject(model)
            }
            .onChange(of: showingSettings || model.initialSetupPresented, initial: true) { _, covered in
                if covered { coverOnScreen = true }
            }
            .onChange(of: requestedSheets, initial: true) { _, requested in
                if sheet.map(requested.contains) != true { sheet = requested.first }
            }
            .onChange(of: sheet) { old, new in
                // Pulled down by hand while it was still asked for.
                if let old, new == nil, requestedSheets.contains(old) { close(old) }
            }
            .sheet(item: $sheet, onDismiss: openPendingMode) { sheet in
                Group {
                    switch sheet {
                    case .track: LyricsTrackSheet(tab: $lyricsMetaMenuTab, openMode: openMode, close: { showingLyricsMetaMenu = false })
                    case .researchConsent: ResearchConsentSheet()
                    case .research: ResearchSheet()
                    case .firstLanguage(let prompt): FirstLanguagePromptSheetView(prompt: prompt)
                    case .update: UpdateSheet()
                    case .lyricsSearch: LyricsSearchSheet()
                    }
                }
                .environmentObject(settings)
                .environmentObject(model)
            }
        }
    }

    // MARK: Sheets and what they open

    /// Everything that asks for a sheet right now, the most pressing first. While the settings are open they
    /// show the update and the sign-in themselves, and the rest waits.
    private var requestedSheets: [PlayerSheet] {
        guard !coverOnScreen, !showingSettings, !model.initialSetupPresented else { return [] }
        var sheets: [PlayerSheet] = []
        if model.researchTokenConsentPresented { sheets.append(.researchConsent) }
        if let prompt = model.firstLanguagePrompt { sheets.append(.firstLanguage(prompt)) }
        if model.tmiPresented { sheets.append(.research) }
        if showingLyricsMetaMenu { sheets.append(.track) }
        if model.lyricsSearchPresented { sheets.append(.lyricsSearch) }
        if model.updateDialogPresented { sheets.append(.update) }
        return sheets
    }

    private func close(_ sheet: PlayerSheet) {
        switch sheet {
        case .track: showingLyricsMetaMenu = false
        case .researchConsent: if model.researchTokenConsentPresented { model.dismissResearchTokenConsent() }
        case .research: model.tmiPresented = false
        case .firstLanguage(let prompt): model.dismissFirstLanguagePrompt(prompt: prompt)
        case .update: model.updateDialogPresented = false
        case .lyricsSearch: model.lyricsSearchPresented = false
        }
    }

    private func coverClosed() {
        coverOnScreen = false
        openPendingMode()
    }

    /// From the menu of the current song. Motion lyrics may turn the phone, so the sheet leaves first.
    private func openMode(_ mode: LyricsPlayerMode) {
        switch mode {
        case .pictureInPicture:
            openSystemLyricsPictureInPicture()
            showingLyricsMetaMenu = false
        case .vinyl:
            presentVinylMode()
        case .motion:
            pendingMode = .motion
            showingLyricsMetaMenu = false
        }
    }

    private func openPendingMode() {
        guard let mode = pendingMode else { return }
        pendingMode = nil
        switch mode {
        case .pictureInPicture: openSystemLyricsPictureInPicture()
        case .vinyl: presentVinylMode()
        case .motion: presentMotionMode()
        }
    }

    private var liveLifecycleEnabled: Bool {
#if DEBUG
        return !DebugSettingsUIHarness.enabled
#else
        return true
#endif
    }

    /// The overlays that cover the page's own settings button also take the vertical bar's.
    /// The lyrics page is not one of them: its header button gives way to the bar's.
    private var verticalBarSettingsCovered: Bool {
        vinylModeVisible
            || motionModeVisible
            || showingLogs
            || model.inAppBrowserURL != nil
    }

    private func rootContent(isLandscape: Bool, size: CGSize, safeAreaInsets: EdgeInsets) -> some View {
        ZStack {
            LyricsPictureInPictureHostView(controller: model.pictureInPictureController)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(false)
            PictureInPicturePinchTrigger(
                isEnabled: { canOpenPictureInPictureFromPinch },
                onTrigger: openSystemLyricsPictureInPicture
            )
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            PlayerBackgroundView(isLandscape: isLandscape)
                .modifier(MotionBackdropFollower(
                    camera: motionCamera,
                    screenCenter: MotionBackdropFollower.screenCenter(size: size, safeArea: safeAreaInsets)
                ))
            primaryContent(
                isLandscape: isLandscape,
                size: size,
                safeAreaInsets: safeAreaInsets
            )
            // The portrait main page stays mounted (artwork, marquee and preview state) while the
            // lyrics page or vinyl mode covers it, but stops repainting on every display frame.
            // The live clock and its time-driven decorations return in the same update that
            // starts uncovering it.
            .environmentObject(
                mainPageFrozen && mainPageCovered(isLandscape: isLandscape)
                    ? Self.coveredPagePlaybackClock
                    : model.playbackClock
            )
            .environment(
                \.coveredPageDecorationsPaused,
                mainPageFrozen && mainPageCovered(isLandscape: isLandscape)
            )
            .opacity(playerModeVisible ? 0 : 1)
            .scaleEffect(playerModeVisible ? 0.985 : 1)
            .allowsHitTesting(!playerModeVisible)
            .accessibilityHidden(playerModeVisible)
            .animation(
                settings.vinylAnimationsEnabled && !accessibilityReduceMotion
                    ? .timingCurve(0.22, 0.74, 0.28, 1, duration: 0.36)
                    : nil,
                value: vinylModeVisible
            )
            .animation(accessibilityReduceMotion ? nil : .easeOut(duration: 0.26), value: motionModeVisible)
            if vinylModeVisible {
                VinylPlayerModeView(isPresented: $vinylModeVisible)
                    .transition(
                        settings.vinylAnimationsEnabled && !accessibilityReduceMotion
                            ? .opacity.combined(with: .scale(scale: 0.975))
                            : .identity
                    )
                    .zIndex(4)
            }
            if motionModeVisible {
                MotionLyricsModeView(isPresented: $motionModeVisible, camera: motionCamera)
                    .transition(.opacity)
                    .zIndex(4)
            }
            overlayContent(
                isLandscape: isLandscape,
                size: size,
                safeAreaInsets: safeAreaInsets
            )
#if DEBUG
            if ProcessInfo.processInfo.environment["IVLYRICS_DEBUG_KARAOKE_PREVIEW"] == "1" {
                KaraokeDebugPreview()
                    .zIndex(100)
            }
            if ProcessInfo.processInfo.environment["IVLYRICS_DEBUG_MOTION_PREVIEW"] == "1" {
                LyricsMotionDebugPreview()
                    .zIndex(100)
            }
            if ProcessInfo.processInfo.environment["IVLYRICS_DEBUG_EFFECT_PREVIEW"] == "1" {
                KaraokeEffectsDebugPreview()
                    .zIndex(100)
            }
            if ProcessInfo.processInfo.environment["IVLYRICS_DEBUG_PIP_LAYOUT"] == "1" {
                PictureInPictureLayoutDebugPreview(controller: model.pictureInPictureController)
                    .zIndex(100)
            }
            if ProcessInfo.processInfo.environment["IVLYRICS_DEBUG_MAIN_PREVIEW"] == "1" {
                MainLyricPreviewSlideDebugPreview()
                    .zIndex(100)
            }
#endif
        }
    }

    @ViewBuilder
    private func primaryContent(isLandscape: Bool, size: CGSize, safeAreaInsets: EdgeInsets) -> some View {
        Group {
            if isLandscape {
                landscapeContent(size: size)
            } else {
                portraitContent(safeAreaInsets: safeAreaInsets)
            }
        }
        .mask(alignment: .top) {
            Rectangle()
                .frame(height: mainPageRevealHeight(
                    isLandscape: isLandscape,
                    screenHeight: size.height,
                    safeAreaTop: safeAreaInsets.top
                ))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private func mainPageRevealHeight(
        isLandscape: Bool,
        screenHeight: CGFloat,
        safeAreaTop: CGFloat
    ) -> CGFloat {
        guard !isLandscape, lyricsPageVisible else { return screenHeight }
        return min(screenHeight, max(0, lyricsPageDragOffset - safeAreaTop))
    }

    /// Portrait only: the landscape pane shows the lyric list itself, and holding it would turn
    /// the vinyl dismissal into a catch-up scroll.
    private func mainPageCovered(isLandscape: Bool) -> Bool {
        // Motion lyrics hides the whole player, in either orientation.
        if motionModeVisible { return true }
        guard !isLandscape else { return false }
        return vinylModeVisible || (lyricsPageVisible && lyricsPageDragOffset == 0)
    }

    private func updateMainPageFreeze(covered: Bool) {
        let token = UUID()
        mainPageCoverToken = token
        guard covered else {
            mainPageFrozen = false
            return
        }
        // The covering transition still shows the page; hold it only once fully covered.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.coveredPageFreezeDelay) {
            guard mainPageCoverToken == token else { return }
            mainPageFrozen = true
        }
    }

    @ViewBuilder
    private func overlayContent(isLandscape: Bool, size: CGSize, safeAreaInsets: EdgeInsets) -> some View {
        if !isLandscape && lyricsPageVisible {
            LyricsPageOverlay(
                visible: $lyricsPageVisible,
                dragOffset: $lyricsPageDragOffset,
                showingMetaMenu: $showingLyricsMetaMenu,
                selectedMetaMenuTab: $lyricsMetaMenuTab,
                metaTipVisible: $lyricsMetaTipVisible,
                openSettings: { showingSettings = true },
                settingsInVerticalBar: settingsInVerticalBar,
                screenHeight: size.height,
                safeAreaTop: safeAreaInsets.top,
                safeAreaBottom: safeAreaInsets.bottom
            )
            .zIndex(5)
        }
        // The settings show the sign-in page themselves; loading it here too would load it twice.
        if let browserURL = model.inAppBrowserURL, !showingSettings {
            InAppBrowserOverlay(
                visible: inAppBrowserVisibleBinding,
                dragOffset: $inAppBrowserDragOffset,
                url: browserURL,
                screenHeight: size.height,
                onCreatorAuthRedirect: { model.handleCreatorAuthRedirect($0) }
            )
            .transition(.move(edge: .bottom))
            .zIndex(10)
        }
        if showingLogs {
            LogsView(visible: $showingLogs)
                .transition(.opacity)
                .zIndex(11)
        }
        if !model.toastMessage.trimmed.isEmpty {
            ToastBanner(
                message: model.toastMessage,
                bottomPadding: isLandscape ? 24 : (lyricsPageVisible ? 24 : 86)
            )
            .transition(.opacity.combined(with: .move(edge: .bottom)))
            .zIndex(20)
        }
    }

    private var inAppBrowserVisibleBinding: Binding<Bool> {
        Binding(
            get: { model.inAppBrowserURL != nil },
            set: { visible in
                if !visible {
                    closeInAppBrowser()
                }
            }
        )
    }

    private func portraitContent(safeAreaInsets: EdgeInsets) -> some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let fullHeight = height + safeAreaInsets.top + safeAreaInsets.bottom
            let horizontalPadding: CGFloat = 24
            let contentWidth = max(0, width - horizontalPadding * 2)
            let artworkSize = max(180, min(contentWidth, fullHeight * 0.45))
            let typography = settings.typographySettings()
            let artworkMetadataSpacing = min(30, max(18, height * 0.034))
            let metadataControlsSpacing = min(38, max(28, height * 0.045))

            VStack(spacing: 0) {
                // With the button in the vertical bar, its row would only push the page down.
                if !settingsInVerticalBar {
                    ZStack(alignment: .topTrailing) {
                        Color.clear
                        if model.offersLyricsSearch {
                            Button {
                                model.presentLyricsSearch()
                            } label: {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 17, weight: .semibold))
                                    .frame(width: 44, height: 44)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.white)
                            .accessibilityLabel(settings.t("lyrics_search.title"))
                            .accessibilityIdentifier("main.lyrics-search-button")
                            .padding(.top, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Button {
                            showingSettings = true
                        } label: {
                            AndroidMoreIcon()
                                .frame(width: 18, height: 18)
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white)
                        .accessibilityLabel(settings.t("settings.title"))
                        .padding(.top, 8)
                    }
                    .frame(height: 56)
                }

                Spacer(minLength: 0)
                    .frame(maxHeight: 20)

                ArtworkView(size: artworkSize, cornerRadius: 24, onTap: presentVinylModeFromArtwork)
                    .padding(.bottom, 8)

                Color.clear
                    .frame(height: artworkMetadataSpacing)

                VStack(alignment: .leading, spacing: 7) {
                    FadingSongText(text: model.titleText.trimmed.isEmpty ? "ivLyrics" : model.titleText) { title in
                        AndroidSlidingMetadataText(
                            text: title,
                            typography: typography,
                            slotId: AppSettings.typoMainTitle,
                            baseSize: 28,
                            color: .white
                        )
                    }
                    FadingSongText(text: model.artistText.trimmed.isEmpty
                        ? settings.t("status.waiting_spotify")
                        : model.artistText) { artist in
                        AndroidSlidingMetadataText(
                            text: artist,
                            typography: typography,
                            slotId: AppSettings.typoMainArtist,
                            baseSize: 18,
                            color: .white.opacity(190.0 / 255.0)
                        )
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture {
                    model.handleTitleTap()
                }
                .onLongPressGesture {
                    performMainMetaHaptic()
                    lyricsMetaMenuTab = .language
                    showingLyricsMetaMenu = true
                }

                PortraitPlayerProgressSection(metadataControlsSpacing: metadataControlsSpacing)

                androidTransportControls
                    .frame(maxWidth: .infinity, minHeight: 76, maxHeight: 76)
                    .padding(.top, 8)

                Spacer(minLength: 12)

                if model.offersLyricsSearch && model.currentTrack?.hasUsableMetadata != true {
                    LyricsSearchEntryCard()
                } else {
                    MainLyricPreviewPanel(chromeless: true)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            showLyricsPage(true)
                        }
                }
            }
            .frame(width: contentWidth, height: max(0, height))
            .padding(.horizontal, horizontalPadding)
            .foregroundStyle(.white)
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 18)
                .onEnded { value in
                    if value.translation.height < -56 {
                        showLyricsPage(true)
                    }
                }
        )
    }

    private var androidTransportControls: some View {
        HStack(spacing: 30) {
            Button {
                model.skipToPreviousTrack()
            } label: {
                Color.clear
            }
            .buttonStyle(AndroidTransportButtonStyle(kind: .previous, size: 62))
            .accessibilityLabel(settings.t("button.prev_track"))

            Button {
                model.togglePlayback()
            } label: {
                Color.clear
            }
            .buttonStyle(AndroidTransportButtonStyle(
                kind: .playPause,
                primary: true,
                playing: model.currentTrack?.playing == true,
                size: 72
            ))
            .accessibilityLabel(settings.t("debug.play_pause"))

            Button {
                model.skipToNextTrack()
            } label: {
                Color.clear
            }
            .buttonStyle(AndroidTransportButtonStyle(kind: .next, size: 62))
            .accessibilityLabel(settings.t("button.next_track"))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white.opacity(238.0 / 255.0))
        // Playback runs from left to right in every language, like the drawn timeline and button symbols.
        .environment(\.layoutDirection, .leftToRight)
    }

    private func performMainMetaHaptic() {
#if os(iOS)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
#endif
    }

    private func applyDebugPresentationOverrides() {
#if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if environment["IVLYRICS_DEBUG_LYRICS_LOADING"] == "1" {
            model.applyDebugLyricsLoadingState()
        }
        if DebugKaraokeFixture.isEnabled {
            model.applyDebugKaraokeFixture()
        }
        if environment["IVLYRICS_DEBUG_SHOW_VINYL"] == "1" {
            DispatchQueue.main.async {
                presentVinylMode()
            }
        }
        if environment["IVLYRICS_DEBUG_SHOW_MOTION"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                presentMotionMode()
            }
        }
        // Uncover the main page after a delay to verify it resumes the live clock immediately.
        if let rawDelay = environment["IVLYRICS_DEBUG_REVEAL_MAIN_AFTER_S"], let delay = Double(rawDelay) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
#if os(iOS)
                DebugFrameProbe.shared.recordEvent("revealMain")
#endif
                if motionModeVisible {
                    withAnimation(.easeOut(duration: 0.26)) {
                        motionModeVisible = false
                    }
                } else if vinylModeVisible {
                    withAnimation(.timingCurve(0.22, 0.74, 0.28, 1, duration: 0.36)) {
                        vinylModeVisible = false
                    }
                } else if lyricsPageVisible {
                    lyricsPageDragOffset = 240
                }
            }
        }
        // Scripted playback changes for headless runs (vinyl play/pause and track sequences,
        // decoration cadence while playback is paused).
        if let raw = environment["IVLYRICS_DEBUG_FIXTURE_PAUSE_AFTER_S"], let delay = Double(raw) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
#if os(iOS)
                DebugFrameProbe.shared.recordEvent("debugPause")
#endif
                model.pausePlayback()
            }
        }
        if let raw = environment["IVLYRICS_DEBUG_FIXTURE_PLAY_AFTER_S"], let delay = Double(raw) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
#if os(iOS)
                DebugFrameProbe.shared.recordEvent("debugPlay")
#endif
                if model.currentTrack?.playing == false {
                    model.togglePlayback()
                }
            }
        }
        if let raw = environment["IVLYRICS_DEBUG_FIXTURE_NEXT_TRACK_AFTER_S"], let delay = Double(raw) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
#if os(iOS)
                DebugFrameProbe.shared.recordEvent("debugNextTrack")
#endif
                model.debugAdvanceFixtureTrack()
            }
        }
#if os(iOS)
        DebugFrameProbe.shared.scheduleFromEnvironment()
#endif
        if let rawDragOffset = environment["IVLYRICS_DEBUG_LYRICS_DRAG_OFFSET"],
           let debugDragOffset = Double(rawDragOffset) {
            DispatchQueue.main.async {
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    lyricsPageVisible = true
                    lyricsPageDragOffset = min(
                        lyricsPageAnimationHeight,
                        max(0, CGFloat(debugDragOffset))
                    )
                }
            }
        } else if environment["IVLYRICS_DEBUG_SHOW_LYRICS"] == "1" {
            DispatchQueue.main.async {
                showLyricsPage(true)
            }
        }
        if environment["IVLYRICS_DEBUG_SHOW_META_MENU"] == "1" {
            if let rawTab = environment["IVLYRICS_DEBUG_META_TAB"],
               let tab = LyricsMetaMenuTab(rawValue: rawTab) {
                lyricsMetaMenuTab = tab
            }
            DispatchQueue.main.async {
                showLyricsPage(true)
                showingLyricsMetaMenu = true
            }
        }
        if environment["IVLYRICS_DEBUG_SHOW_SETTINGS"] == "1" {
            DispatchQueue.main.async {
                showingSettings = true
            }
        }
        if environment["IVLYRICS_DEBUG_SHOW_LOGS"] == "1" {
            DispatchQueue.main.async {
                showingLogs = true
            }
        }
        if environment["IVLYRICS_DEBUG_SHOW_TMI"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                model.showTmiForCurrentTrack(bypassCache: false)
            }
        }
        if environment["IVLYRICS_DEBUG_SHOW_UPDATE"] == "1" {
            DispatchQueue.main.async {
                model.updateDialogPresented = true
            }
        }
        if environment["IVLYRICS_DEBUG_SHOW_FIRST_LANGUAGE"] == "1" {
            DispatchQueue.main.async {
                model.applyDebugFirstLanguagePrompt()
            }
        }
        if environment["IVLYRICS_DEBUG_SHOW_ONBOARDING"] == "1" {
            DispatchQueue.main.async {
                model.initialSetupPresented = true
            }
        }
        if environment["IVLYRICS_DEBUG_START_PIP"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                openSystemLyricsPictureInPicture()
            }
        }
#endif
    }

    private func landscapeContent(size: CGSize) -> some View {
        let controlsShown = shouldShowLandscapeControls
        let centerPlayer = shouldCenterLandscapePlayer
        let horizontalPadding: CGFloat = 22
        let spacing: CGFloat = centerPlayer ? 0 : 18
        let availableWidth = max(320, size.width - horizontalPadding * 2 - spacing)
        let playerWidth = centerPlayer
            ? min(size.width - horizontalPadding * 2, size.width > 900 ? 720 : 560)
            : availableWidth * 0.44
        let lyricsWidth = availableWidth - playerWidth

        return HStack(spacing: spacing) {
            LandscapePlayerPane(
                controlsVisible: controlsShown,
                centered: centerPlayer,
                containerSize: size,
                onOpenVinyl: presentVinylModeFromArtwork
            )
            .frame(width: playerWidth, height: max(1, size.height - 32))

            if !centerPlayer {
                LandscapeLyricsPane()
                    .frame(width: max(280, lyricsWidth), height: max(1, size.height - 32))
                    .transition(.opacity.animation(.easeInOut(duration: 0.18)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, 16)
        .overlay(alignment: .topTrailing) {
            Group {
                if controlsShown {
                    LandscapeCommandBar(
                        showingSettings: $showingSettings
                    )
                    .transition(.opacity)
                } else {
                    // Keep the settings corner from passing taps to the lyric rows
                    // underneath while the controls are auto-hidden; a tap here
                    // brings the controls back instead of seeking the lyrics.
                    Color.clear
                        .frame(
                            width: LandscapeCommandBar.hitTargetSize,
                            height: LandscapeCommandBar.hitTargetSize
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            showLandscapeControlsTemporarily(isLandscape: true)
                        }
                        .accessibilityHidden(true)
                }
            }
            .padding(.top, 16)
            .padding(.trailing, 22)
        }
        .animation(.easeInOut(duration: controlsShown ? 0.18 : 0.26), value: controlsShown)
    }

    private var shouldShowLandscapeControls: Bool {
        !settings.landscapeAutoHideControls
            || showingSettings
            || showingLogs
            || landscapeControlsVisible
    }

    private var shouldCenterLandscapePlayer: Bool {
        settings.landscapeCenterNoLyrics
            && model.status != .loading
            && model.lyricsResult.lines.isEmpty
    }

    private func showLandscapeControlsTemporarily(isLandscape: Bool) {
        guard isLandscape, settings.landscapeAutoHideControls else {
            landscapeControlsVisible = true
            return
        }
        withAnimation(.easeInOut(duration: 0.18)) {
            landscapeControlsVisible = true
        }
        scheduleLandscapeControlsAutoHide(isLandscape: isLandscape)
    }

    private func presentVinylModeFromArtwork() {
        guard settings.vinylCoverTapEnabled else { return }
        presentVinylMode()
    }

    private func presentVinylMode() {
        guard model.currentTrack?.hasUsableMetadata == true else {
            model.showSavedToast(settings.t("status.waiting_current_track"))
            return
        }
        showLyricsPage(false)
        showingLyricsMetaMenu = false
        dismissLyricsMetaTip()
        withAnimation(settings.vinylAnimationsEnabled && !accessibilityReduceMotion
            ? .timingCurve(0.18, 0.80, 0.22, 1, duration: 0.42)
            : nil) {
            vinylModeVisible = true
        }
    }

    /// Vinyl mode or motion lyrics is shown in place of the player.
    private var playerModeVisible: Bool {
        vinylModeVisible || motionModeVisible
    }

    private func presentMotionMode() {
        guard model.currentTrack?.hasUsableMetadata == true else {
            model.showSavedToast(settings.t("status.waiting_current_track"))
            return
        }
        guard MotionLyricsSong.canPlay(model.lyricsResult) else {
            model.showSavedToast(settings.t("motion.unavailable"))
            return
        }
        showLyricsPage(false)
        showingLyricsMetaMenu = false
        dismissLyricsMetaTip()
        vinylModeVisible = false
        withAnimation(accessibilityReduceMotion ? nil : .easeOut(duration: 0.26)) {
            motionModeVisible = true
        }
    }

    private func updateLandscapeAutoHide(isLandscape: Bool) {
        landscapeAutoHideToken = UUID()
        landscapeControlsVisible = true
        guard isLandscape,
              settings.landscapeAutoHideControls,
              !showingSettings,
              !showingLogs else {
            return
        }
        scheduleLandscapeControlsAutoHide(isLandscape: isLandscape)
    }

    private func scheduleLandscapeControlsAutoHide(isLandscape: Bool) {
        guard isLandscape,
              settings.landscapeAutoHideControls,
              !showingSettings,
              !showingLogs else {
            return
        }
        let token = UUID()
        landscapeAutoHideToken = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) {
            guard landscapeAutoHideToken == token,
                  settings.landscapeAutoHideControls,
                  !showingSettings,
                  !showingLogs else {
                return
            }
            withAnimation(.easeInOut(duration: 0.26)) {
                landscapeControlsVisible = false
            }
        }
    }

    private func showLyricsPage(_ show: Bool) {
        if show {
            guard !lyricsPageVisible else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                lyricsPageDragOffset = lyricsPageAnimationHeight
                lyricsPageVisible = true
            }
            DispatchQueue.main.async {
                guard lyricsPageVisible else { return }
                withAnimation(.easeOut(duration: 0.33)) {
                    lyricsPageDragOffset = 0
                }
            }
            scheduleLyricsMetaTip()
        } else {
            guard lyricsPageVisible else { return }
            dismissLyricsMetaTip()
            withAnimation(.easeOut(duration: 0.28)) {
                lyricsPageDragOffset = lyricsPageAnimationHeight
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
                guard lyricsPageDragOffset >= lyricsPageAnimationHeight * 0.9 else { return }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    lyricsPageVisible = false
                    lyricsPageDragOffset = 0
                }
            }
        }
    }

    private func scheduleLyricsMetaTip() {
        guard !UserDefaults.standard.bool(forKey: Self.lyricsMetaTipShownKey) else { return }
        let token = UUID()
        lyricsMetaTipToken = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
            guard lyricsMetaTipToken == token,
                  lyricsPageVisible,
                  !showingLyricsMetaMenu else { return }
            UserDefaults.standard.set(true, forKey: Self.lyricsMetaTipShownKey)
            withAnimation(.easeOut(duration: 0.18)) {
                lyricsMetaTipVisible = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5.2) {
                guard lyricsMetaTipToken == token else { return }
                withAnimation(.easeOut(duration: 0.18)) {
                    lyricsMetaTipVisible = false
                }
            }
        }
    }

    private func dismissLyricsMetaTip() {
        lyricsMetaTipToken = UUID()
        withAnimation(.easeOut(duration: 0.18)) {
            lyricsMetaTipVisible = false
        }
    }

    private func closeInAppBrowser() {
        inAppBrowserDragOffset = 0
        withAnimation(.easeOut(duration: 0.26)) {
            model.closeInAppBrowser()
        }
    }

    private func openSystemLyricsPictureInPicture() {
        showingLyricsMetaMenu = false
        #if targetEnvironment(simulator)
        model.showSavedToast(settings.t("pip.simulator_unavailable"))
        #else
        if !model.startLyricsPictureInPicture() {
            model.showSavedToast(settings.t("pip.unavailable"))
        }
        #endif
    }

    /// A pinch-in opens PiP from the player itself, not over setup, settings or another mode.
    private var canOpenPictureInPictureFromPinch: Bool {
        model.currentTrack != nil
            && !model.pictureInPictureController.isEngaged
            && !vinylModeVisible
            && !motionModeVisible
            && !showingSettings
            && !showingLogs
            && !model.initialSetupPresented
            && model.inAppBrowserURL == nil
            && model.firstLanguagePrompt == nil
            && !model.researchTokenConsentPresented
            && !model.updateDialogPresented
            && !model.tmiPresented
    }

    private func applyKeepScreenOn(_ enabled: Bool) {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = enabled
        #endif
    }
}

private struct PortraitPlayerProgressSection: View {
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.coveredPageDecorationsPaused) private var coveredPagePaused
    @State private var dragPositionMs: Int64?
    var metadataControlsSpacing: CGFloat

    var body: some View {
        PlaybackProgressReader(clock: coveredPagePaused ? .frozen : model.playbackProgress) {
            let shownMs = dragPositionMs ?? model.nowPositionMs
            PlayerProgressBar(
                positionMs: model.nowPositionMs,
                durationMs: model.durationMs,
                height: 24,
                dragPositionMs: $dragPositionMs,
                onSeek: model.seek(toPlaybackPositionMs:)
            )
            .padding(.horizontal, 2)
            .padding(.top, metadataControlsSpacing)

            HStack(spacing: 0) {
                Text(androidPlayerTime(shownMs))
                    .foregroundStyle(.white.opacity(204.0 / 255.0))
                Spacer()
                Text("-" + androidPlayerTime(max(0, model.durationMs - shownMs)))
                    .foregroundStyle(.white.opacity(174.0 / 255.0))
            }
            .font(.pretendard(12))
            .environment(\.layoutDirection, .leftToRight)
        }
    }
}

/// Re-renders its content whenever the playback position can move a progress bar or change a
/// time label (PlaybackProgressClock), and reports its width as the widest track it may hold.
/// The content stays a group, so its views keep the enclosing stack's spacing.
private struct PlaybackProgressReader<Content: View>: View {
    @ObservedObject var clock: PlaybackProgressClock
    @Environment(\.displayScale) private var displayScale
    @State private var trackID = UUID()
    @ViewBuilder var content: () -> Content

    var body: some View {
        Group {
            content()
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            clock.setTrackPixelWidth(width * displayScale, for: trackID)
        }
        .onDisappear {
            clock.setTrackPixelWidth(nil, for: trackID)
        }
    }
}

/// Re-renders its content whenever LyricsDisplayClock publishes: the lyric state derived from the
/// playback position changed, or a lyric travel frame is due.
private struct LyricsDisplayReader<Content: View>: View {
    @ObservedObject var clock: LyricsDisplayClock
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
    }
}

/// Re-renders its content on every frame of the playback clock while `clock` is the live one.
/// PlaybackClock.never stops it without changing the view's identity, so the content keeps its
/// state (karaoke preparation, layout caches) when it starts or stops following.
private struct PlaybackClockFollower<Content: View>: View {
    @ObservedObject var clock: PlaybackClock
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
    }
}

private func androidPlayerTime(_ milliseconds: Int64) -> String {
    let total = max(0, Int(milliseconds / 1000))
    let minutes = Int32(truncatingIfNeeded: total / 60)
    let seconds = total % 60
    if seconds < 10 {
        return "\(minutes):0\(seconds)"
    }
    return "\(minutes):\(seconds)"
}

private struct AndroidMoreIcon: View {
    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 24
            let radius = 1.65 * scale
            for x in [5.0, 12.0, 19.0] {
                let center = CGPoint(x: x * scale, y: 12 * scale)
                let dot = CGRect(
                    x: center.x - radius,
                    y: center.y - radius,
                    width: radius * 2,
                    height: radius * 2
                )
                context.fill(Path(ellipseIn: dot), with: .color(.white))
            }
        }
    }
}

private enum AndroidTransportButtonKind {
    case previous
    case playPause
    case next
}

private struct AndroidTransportButtonStyle: ButtonStyle {
    var kind: AndroidTransportButtonKind
    var primary = false
    var playing = false
    var size: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        AndroidTransportButtonFace(
            kind: kind,
            primary: primary,
            playing: playing,
            pressed: configuration.isPressed
        )
        .frame(width: size, height: size)
        .contentShape(Circle())
    }
}

private struct AndroidTransportButtonFace: View {
    var kind: AndroidTransportButtonKind
    var primary: Bool
    var playing: Bool
    var pressed: Bool

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)

            if primary {
                let fill = pressed
                    ? Color(red: 226.0 / 255.0, green: 226.0 / 255.0, blue: 232.0 / 255.0)
                    : Color(red: 246.0 / 255.0, green: 246.0 / 255.0, blue: 250.0 / 255.0)
                let radius = side * 0.48
                context.fill(
                    Path(ellipseIn: CGRect(
                        x: center.x - radius,
                        y: center.y - radius,
                        width: radius * 2,
                        height: radius * 2
                    )),
                    with: .color(fill)
                )
            } else if pressed {
                let radius = side * 0.42
                context.fill(
                    Path(ellipseIn: CGRect(
                        x: center.x - radius,
                        y: center.y - radius,
                        width: radius * 2,
                        height: radius * 2
                    )),
                    with: .color(.white.opacity(28.0 / 255.0))
                )
            }

            let iconColor = primary
                ? Color(red: 14.0 / 255.0, green: 15.0 / 255.0, blue: 20.0 / 255.0)
                : Color.white.opacity(pressed ? 1 : 232.0 / 255.0)

            switch kind {
            case .playPause:
                if playing {
                    drawPause(in: &context, center: center, side: side, color: iconColor)
                } else {
                    drawPlay(in: &context, center: center, side: side, color: iconColor)
                }
            case .previous:
                drawSkip(in: &context, center: center, side: side, next: false, color: iconColor)
            case .next:
                drawSkip(in: &context, center: center, side: side, next: true, color: iconColor)
            }
        }
    }

    private func drawPlay(
        in context: inout GraphicsContext,
        center: CGPoint,
        side: CGFloat,
        color: Color
    ) {
        let width = side * 0.26
        let height = side * 0.34
        let left = center.x - width * 0.32 - side * 0.005
        var path = Path()
        path.move(to: CGPoint(x: left, y: center.y - height / 2))
        path.addLine(to: CGPoint(x: left, y: center.y + height / 2))
        path.addLine(to: CGPoint(x: left + width, y: center.y))
        path.closeSubpath()
        context.fill(path, with: .color(color))
    }

    private func drawPause(
        in context: inout GraphicsContext,
        center: CGPoint,
        side: CGFloat,
        color: Color
    ) {
        let barWidth = side * 0.088
        let height = side * 0.34
        let gap = side * 0.105
        let cornerRadius = barWidth * 0.42
        let left = center.x - gap / 2 - barWidth
        let y = center.y - height / 2
        for x in [left, center.x + gap / 2] {
            let rect = CGRect(x: x, y: y, width: barWidth, height: height)
            context.fill(
                RoundedRectangle(cornerRadius: cornerRadius).path(in: rect),
                with: .color(color)
            )
        }
    }

    private func drawSkip(
        in context: inout GraphicsContext,
        center: CGPoint,
        side: CGFloat,
        next: Bool,
        color: Color
    ) {
        let triangleWidth = side * 0.30
        let triangleHeight = side * 0.44
        let gap = side * 0.045
        let barWidth = max(2.5, side * 0.065)
        let totalWidth = triangleWidth + gap + barWidth
        let left = center.x - totalWidth / 2
        let top = center.y - triangleHeight / 2
        let bottom = center.y + triangleHeight / 2
        let barX = next ? left + triangleWidth + gap : left
        let triangleLeft = next ? left : left + barWidth + gap
        let triangleRight = triangleLeft + triangleWidth

        var triangle = Path()
        if next {
            triangle.move(to: CGPoint(x: triangleLeft, y: top))
            triangle.addLine(to: CGPoint(x: triangleRight, y: center.y))
            triangle.addLine(to: CGPoint(x: triangleLeft, y: bottom))
        } else {
            triangle.move(to: CGPoint(x: triangleRight, y: top))
            triangle.addLine(to: CGPoint(x: triangleLeft, y: center.y))
            triangle.addLine(to: CGPoint(x: triangleRight, y: bottom))
        }
        triangle.closeSubpath()
        context.fill(triangle, with: .color(color))

        let bar = CGRect(x: barX, y: top, width: barWidth, height: triangleHeight)
        context.fill(
            RoundedRectangle(cornerRadius: barWidth * 0.24).path(in: bar),
            with: .color(color)
        )
    }
}

struct PlayerBackgroundView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    var isLandscape = false

    var body: some View {
        let background = effectiveBackground
        Group {
            if backgroundShouldAnimate(background) {
                TimelineView(.animation(minimumInterval: backgroundFrameInterval(background))) { context in
                    backgroundContent(background: background, date: context.date)
                }
            } else {
                backgroundContent(background: background, date: nil)
            }
        }
    }

    /// The background drifts far slower than the display refreshes, so painting it on every
    /// frame redraws a large blur for sub-pixel moves. The blurred artwork moves at most
    /// about 1.2 pt/s (13-inch iPad), 0.1 pt per frame at 12 fps; the gradient blobs at most
    /// about 20 pt/s, 0.7 pt of a very soft edge per frame at 30 fps.
    private func backgroundFrameInterval(_ background: AppSettings.BackgroundSettings) -> TimeInterval {
        background.mode == AppSettings.backgroundGradient && model.currentTrack?.artworkURL != nil
            ? 1.0 / 12.0
            : 1.0 / 30.0
    }

    @ViewBuilder
    private func backgroundContent(background: AppSettings.BackgroundSettings, date: Date?) -> some View {
        ZStack {
            if background.mode == AppSettings.backgroundVideo {
                let fallback = videoFallback(background)
                backgroundFallback(background: fallback, date: date)
                if let info = model.youtubeInfo {
                    YouTubeBackdropSection(info: info, background: background, isLandscape: isLandscape)
                }
            } else {
                backgroundFallback(background: background, date: date)
            }
            if background.noise {
                NoiseOverlay()
                    .opacity(0.18)
                    .ignoresSafeArea()
            }
        }
        .allowsHitTesting(false)
    }

    private func videoFallback(_ background: AppSettings.BackgroundSettings) -> AppSettings.BackgroundSettings {
        var fallback = background
        fallback.mode = background.videoFallback
        return fallback
    }

    @ViewBuilder
    private func backgroundFallback(background: AppSettings.BackgroundSettings, date: Date?) -> some View {
        let artworkURL = background.mode == AppSettings.backgroundGradient ? model.currentTrack?.artworkURL : nil
        ZStack {
            ZStack {
                if let artworkURL {
                    ZStack {
                        MovingArtworkBlurLayer(
                            url: artworkURL,
                            blur: background.blur,
                            opacity: 1,
                            scale: background.reduceMotion ? 1 : 1.08,
                            date: date,
                            reduceMotion: background.reduceMotion
                        )
                        .ignoresSafeArea()
                        AndroidArtworkDimmingGradient(brightness: background.brightness)
                            .ignoresSafeArea()
                    }
                    .transition(.opacity)
                } else {
                    backgroundBase(background: background, date: date)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.52), value: artworkURL == nil)
            if background.mode != AppSettings.backgroundGradient {
                Color.black.opacity(0.24).ignoresSafeArea()
            }
        }
    }

    @ViewBuilder
    private func backgroundBase(background: AppSettings.BackgroundSettings, date: Date?) -> some View {
        switch background.mode {
        case AppSettings.backgroundSolid:
            Color(hex: background.solidColor).ignoresSafeArea()
        default:
            AnimatedGradientBackgroundLayer(background: background, date: date)
            .ignoresSafeArea()
        }
    }

    private var effectiveBackground: AppSettings.BackgroundSettings {
        _ = settings.backgroundSettingsRevision
        var background = AppearancePolicy.artworkFixed(settings.effectiveBackgroundSettings(trackKey: model.currentTrackKey),
                                                       fixed: settings.backgroundArtworkFixed)
        // Reduce Motion in the system settings holds the background still, like the app's own option.
        if accessibilityReduceMotion { background.reduceMotion = true }
        return background
    }
}

private struct YouTubeBackdropSection: View {
    /// The web player is synced every 0.5 s, and at once after a jump of more than 1.2 s
    /// (YouTubeBackdropView.updateUIView). Sampling the playback position ten times a second
    /// keeps both without updating the web view on every display frame.
    private static let positionSampleInterval: TimeInterval = 0.1
    private static let sampleEpoch = Date(timeIntervalSinceReferenceDate: 0)

    @EnvironmentObject private var model: AppViewModel
    var info: YouTubeVideoInfo
    var background: AppSettings.BackgroundSettings
    var isLandscape: Bool
    @State private var videoVisible = false

    var body: some View {
        ZStack {
            // Black where the video does not reach. A video that covers the screen has no need of
            // it, and fades in over the artwork as before.
            if AppearancePolicy.videoLeavesScreenUncovered(
                aspect: background.videoAspect, edgeToEdge: background.videoEdgeToEdge, landscape: isLandscape
            ) {
                Color.black
                    .opacity(videoVisible ? 1 : 0)
                    .animation(.easeInOut(duration: videoVisible ? 0.28 : 0.18), value: videoVisible)
                    .ignoresSafeArea()
            }
            videoLayer
                // The decorative video and dimming always cover the home indicator area.
                // Keep landscape top/side insets when edge-to-edge is disabled.
                .ignoresSafeArea(.container, edges: background.videoEdgeToEdge || !isLandscape ? .all : .bottom)
        }
    }

    private var videoLayer: some View {
        ZStack {
            if let selection = model.currentYouTubePlayerSelection {
                TimelineView(.periodic(from: Self.sampleEpoch, by: Self.positionSampleInterval)) { _ in
                    YouTubeBackdropView(
                        info: info,
                        playerSeconds: model.youtubePlayerSeconds,
                        playing: model.currentTrack?.playing ?? false,
                        firstLyricSeconds: model.youtubeFirstLyricSeconds,
                        offsetSeconds: model.youtubeOffsetSeconds,
                        hasCaptionStartTime: info.hasCaptionStartTime,
                        captionStartTimeSeconds: info.captionStartTimeSeconds,
                        autoMatchedUnknownCaptionStart: info.isAutoMatchedUnknownCaptionStart,
                        brightness: background.brightness,
                        blur: background.blur,
                        videoScale: background.videoScale,
                        videoAspect: background.videoAspect,
                        videoVisible: $videoVisible,
                        selection: selection,
                        onPlayerMounted: model.registerYouTubePlayer,
                        onPlayerEvent: model.receiveYouTubePlayerEvent
                    )
                }
                .blur(radius: youtubeBackgroundBlurRadius(background.blur))
            }
            Color.black.opacity(videoVisible ? AppearancePolicy.videoDimOpacity(background.brightness) : 0)
        }
    }
}

private func backgroundShouldAnimate(_ background: AppSettings.BackgroundSettings) -> Bool {
    guard !background.reduceMotion else { return false }
    return background.mode == AppSettings.backgroundGradient || background.mode == AppSettings.backgroundBlurGradient
}

private struct AnimatedGradientBackgroundLayer: View {
    private static let blobColors = [
        Color(red: 0.28, green: 0.25, blue: 0.49),
        Color(red: 0.57, green: 0.33, blue: 0.51),
        Color(red: 0.24, green: 0.37, blue: 0.51),
        Color(red: 0.25, green: 0.45, blue: 0.40),
        Color(red: 0.50, green: 0.23, blue: 0.33),
        Color(red: 0.18, green: 0.30, blue: 0.48)
    ]
    private static let radii: [CGFloat] = [0.80, 0.70, 0.55, 0.75, 0.50, 0.90]

    var background: AppSettings.BackgroundSettings
    var date: Date?

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                Color(red: 0.08, green: 0.10, blue: 0.14)
                ForEach(0..<Self.blobColors.count, id: \.self) { index in
                    blob(index: index, size: size)
                }
                LinearGradient(
                    colors: [
                        Color(red: 0.02, green: 0.03, blue: 0.07).opacity(0.45),
                        Color(red: 0.07, green: 0.05, blue: 0.13).opacity(0.42),
                        Color(red: 0.03, green: 0.04, blue: 0.08).opacity(0.52)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
    }

    private func blob(index: Int, size: CGSize) -> some View {
        let radius = max(size.width, size.height) * Self.radii[index] * (0.6 + CGFloat(min(100, max(0, background.blur))) * 0.02)
        let center = blobCenter(index: index, size: size)
        let alpha = max(0.16, 0.35 - Double(index) * 0.025)
        return Circle()
            .fill(
                RadialGradient(
                    colors: [
                        Self.blobColors[index].opacity(alpha),
                        Self.blobColors[index].opacity(alpha * 0.45),
                        .clear
                    ],
                    center: .center,
                    startRadius: 0,
                    endRadius: radius
                )
            )
            .frame(width: radius * 2, height: radius * 2)
            .position(center)
    }

    private func blobCenter(index: Int, size: CGSize) -> CGPoint {
        let seconds = date?.timeIntervalSinceReferenceDate ?? 0
        let speed = 0.010 + Double(index) * 0.0027
        let phaseX = 0.83 * Double(index) + 0.71
        let phaseY = 0.61 * Double(index) + 1.37
        let x = animatedBackgroundValue(seconds: seconds, speed: speed, phase: phaseX, min: -0.18, max: 1.18, reduceMotion: background.reduceMotion)
        let y = animatedBackgroundValue(seconds: seconds, speed: speed * 1.21, phase: phaseY, min: -0.18, max: 1.18, reduceMotion: background.reduceMotion)
        return CGPoint(x: size.width * x, y: size.height * y)
    }
}

private struct MovingArtworkBlurLayer: View {
    var url: URL
    var blur: Int
    var opacity: Double
    var scale: CGFloat = 1.34
    var date: Date?
    var reduceMotion: Bool

    var body: some View {
        GeometryReader { proxy in
            let transform = artworkTransform(size: proxy.size)
            CoverImage(url: url, contentMode: .fill, fadeSeconds: 0.52)
                .frame(width: proxy.size.width, height: proxy.size.height)
                .scaleEffect(transform.scale)
                .offset(transform.offset)
                .blur(radius: CGFloat(min(100, max(0, blur))) * 0.72)
                .opacity(opacity)
                .clipped()
        }
    }

    private func artworkTransform(size: CGSize) -> (scale: CGFloat, offset: CGSize) {
        let effectiveScale: CGFloat = reduceMotion ? max(1, scale * 0.92) : scale
        guard !reduceMotion else {
            return (effectiveScale, .zero)
        }
        let seconds = date?.timeIntervalSinceReferenceDate ?? 0
        let maxX = max(0, (effectiveScale - 1) * size.width * 0.38)
        let maxY = max(0, (effectiveScale - 1) * size.height * 0.38)
        let x = maxX * (0.72 * CGFloat(sin(seconds * 0.034 + 0.71)) + 0.28 * CGFloat(sin(seconds * 0.016 + 1.93)))
        let y = maxY * (0.70 * CGFloat(sin(seconds * 0.030 + 1.37)) + 0.30 * CGFloat(sin(seconds * 0.014 + 0.29)))
        return (effectiveScale, CGSize(width: x, height: y))
    }
}

private struct AndroidArtworkDimmingGradient: View {
    var brightness: Int

    var body: some View {
        let dim = max(0, min(255, Int((214.0 - Double(brightness) * 1.28).rounded())))
        LinearGradient(
            stops: [
                .init(color: Color(red: 6.0 / 255.0, green: 8.0 / 255.0, blue: 18.0 / 255.0).opacity(Double(max(50, dim - 52)) / 255.0), location: 0),
                .init(color: Color(red: 18.0 / 255.0, green: 13.0 / 255.0, blue: 34.0 / 255.0).opacity(Double(max(68, dim - 24)) / 255.0), location: 0.52),
                .init(color: Color(red: 7.0 / 255.0, green: 9.0 / 255.0, blue: 20.0 / 255.0).opacity(Double(max(86, dim)) / 255.0), location: 1)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

private func animatedBackgroundValue(seconds: Double, speed: Double, phase: Double, min: CGFloat, max: CGFloat, reduceMotion: Bool) -> CGFloat {
    if reduceMotion {
        return (min + max) * 0.5
    }
    let wave = (sin(seconds * speed + phase) + 1.0) * 0.5
    return min + (max - min) * CGFloat(wave)
}

private func youtubeBackgroundBlurRadius(_ blur: Int) -> CGFloat {
    let effectiveBlur = min(200, max(0, blur * 2))
    return effectiveBlur <= 0 ? 0 : min(36, CGFloat(effectiveBlur) * 0.16)
}

private struct ToastBanner: View {
    let message: String
    let bottomPadding: CGFloat

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            Text(message)
                .font(.pretendard(14, weight: .semibold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.12)))
                .shadow(color: .black.opacity(0.28), radius: 12, y: 6)
                .padding(.horizontal, 18)
                .padding(.bottom, bottomPadding)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }
}

struct NoiseOverlay: View {
    var body: some View {
        Canvas { context, size in
            var generator = SeededRandomNumberGenerator(seed: UInt64(size.width.rounded()) << 32 ^ UInt64(size.height.rounded()) ^ 0x9e3779b97f4a7c15)
            let count = min(1400, max(280, Int(size.width * size.height / 620)))
            for _ in 0..<count {
                let x = Double.random(in: 0...Double(max(1, size.width)), using: &generator)
                let y = Double.random(in: 0...Double(max(1, size.height)), using: &generator)
                let alpha = Double.random(in: 0.05...0.20, using: &generator)
                let rect = CGRect(x: x, y: y, width: 1, height: 1)
                context.fill(Path(rect), with: .color(.white.opacity(alpha)))
            }
        }
        .blendMode(.overlay)
        .allowsHitTesting(false)
    }
}

struct SeededRandomNumberGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed == 0 ? 0x123456789abcdef : seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var value = state
        value = (value ^ (value >> 30)) &* 0xbf58476d1ce4e5b9
        value = (value ^ (value >> 27)) &* 0x94d049bb133111eb
        return value ^ (value >> 31)
    }
}

private struct LyricsPageOverlay: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @Binding var visible: Bool
    @Binding var dragOffset: CGFloat
    @Binding var showingMetaMenu: Bool
    @Binding var selectedMetaMenuTab: LyricsMetaMenuTab
    @Binding var metaTipVisible: Bool
    var openSettings: () -> Void
    var settingsInVerticalBar: Bool
    var screenHeight: CGFloat
    var safeAreaTop: CGFloat
    var safeAreaBottom: CGFloat
    // Any touch on the page shows the pronunciation-first toggle for a few seconds.
    @GestureState private var pageTouched = false
    @State private var pronunciationToggleReveal = 0

    var body: some View {
        ZStack {
            Color.black
                .opacity(0.10)
                .ignoresSafeArea()
            Color(red: 6.0 / 255.0, green: 7.0 / 255.0, blue: 12.0 / 255.0)
                .opacity(54.0 / 255.0)
                .ignoresSafeArea()
            VStack(spacing: 0) {
                header
                    .padding(.top, headerTopPadding)
                    .padding(.horizontal, 24)
                    .contentShape(Rectangle())
                    .gesture(dismissDragGesture)

                LyricsTimelineScrollView(
                    topPadding: 16,
                    bottomPadding: safeAreaBottom + 28,
                    horizontalPadding: 24,
                    centerAnchorY: 0.42
                )
                // In a row of its own the status pushed the line being sung down when it came and back up when it went.
                .overlay(alignment: .top) {
                    LyricsGenerationStatusView()
                        .padding(.top, 8)
                        .padding(.horizontal, 24)
                }
            }
            LyricsProviderAttribution()
                .padding(.horizontal, 24)
                .padding(.bottom, safeAreaBottom + 12)
            PronunciationFirstToggle(revealRevision: pronunciationToggleReveal)
                .padding(.leading, 14)
                .padding(.bottom, safeAreaBottom + 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .updating($pageTouched) { _, touched, _ in touched = true }
        )
        .onChange(of: pageTouched) { _, touched in
            if touched { pronunciationToggleReveal &+= 1 }
        }
        .clipShape(RoundedRectangle(cornerRadius: dragOffset > 1 ? 28 : 0, style: .continuous))
        .offset(y: dragOffset)
        .ignoresSafeArea()
    }

    private var headerTopPadding: CGFloat {
        let collapse = min(1, max(0, dragOffset) / 120)
        let expanded = safeAreaTop + 10
        let compact: CGFloat = 22
        return expanded + (compact - expanded) * collapse
    }

    private var header: some View {
        let _ = settings.typographyRevision
        let typography = settings.typographySettings()
        return VStack(spacing: 0) {
            ZStack(alignment: .top) {
                Button {
                    dismiss()
                } label: {
                    Capsule()
                        .fill(.white.opacity(0.32))
                        .frame(width: 42, height: 3)
                        .frame(maxWidth: .infinity)
                        .frame(height: 24, alignment: .top)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.titleText.trimmed.isEmpty ? "ivLyrics" : model.titleText)
                            .font(typography.font(slotId: AppSettings.typoLyricsHeaderTitle, baseSize: 19))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .accessibilityIdentifier("lyrics.title")
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(model.artistText.trimmed.isEmpty ? " " : model.artistText)
                                .font(typography.font(slotId: AppSettings.typoLyricsHeaderArtist, baseSize: 14))
                                .foregroundStyle(.white.opacity(0.74))
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .layoutPriority(1)
                            Spacer(minLength: 8)
                            if model.status == .loading {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(.white)
                            }
                            LyricsMetaStrip(inline: true) {
                                openMetaMenu(.language)
                            }
                            .fixedSize(horizontal: true, vertical: false)
                            .layoutPriority(2)
                        }
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        model.handleTitleTap()
                    }
                    .onLongPressGesture {
                        openMetaMenu(.language)
                    }
                    if !settingsInVerticalBar {
                        Button(action: openSettings) {
                            AndroidMoreIcon()
                                .frame(width: 18, height: 18)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(settings.t("settings.title"))
                        .accessibilityIdentifier("lyrics.settings")
                        .layoutPriority(3)
                    }
                }
                .frame(minHeight: 54)
                .padding(.top, 12)
            }
            .frame(minHeight: 66)

            if metaTipVisible && !showingMetaMenu {
                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        metaTipVisible = false
                    }
                } label: {
                    Text(settings.t("lyrics.menu_tip"))
                        .font(.pretendard(12, weight: .semibold))
                        .lineSpacing(2)
                        .multilineTextAlignment(.leading)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 10)
                        .frame(maxWidth: 278, alignment: .leading)
                        .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .padding(.top, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
    }

    private var dismissDragGesture: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .onChanged { value in
                dragOffset = min(screenHeight, max(0, value.translation.height))
            }
            .onEnded { value in
                let shouldClose = dragOffset > screenHeight * 0.30
                    || (value.predictedEndTranslation.height > 160 && dragOffset > 42)
                if shouldClose {
                    dismiss()
                } else {
                    withAnimation(.easeOut(duration: 0.21)) {
                        dragOffset = 0
                    }
                }
            }
    }

    private func dismiss() {
        withAnimation(.easeOut(duration: 0.28)) {
            dragOffset = screenHeight
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
            guard dragOffset >= screenHeight * 0.9 else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                visible = false
                dragOffset = 0
            }
        }
    }

    private func openMetaMenu(_ tab: LyricsMetaMenuTab) {
        selectedMetaMenuTab = tab
        metaTipVisible = false
        withAnimation(.easeOut(duration: 0.18)) {
            showingMetaMenu = true
        }
    }
}

private struct InAppBrowserOverlay: View {
    @Environment(\.colorScheme) private var colorScheme
    @Binding var visible: Bool
    @Binding var dragOffset: CGFloat
    var url: URL
    var screenHeight: CGFloat
    var onCreatorAuthRedirect: (URL) -> Bool
    @State private var loading = true

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.22)
                .ignoresSafeArea()
            VStack(spacing: 0) {
                InAppBrowserWebView(
                    initialURL: url,
                    colorScheme: colorScheme,
                    loading: $loading,
                    onCreatorAuthRedirect: onCreatorAuthRedirect
                )
                .background(browserBackground)
                .overlay {
                    if loading {
                        InAppBrowserLoadingView()
                            .transition(.opacity)
                    }
                }
            }
            .background(browserBackground)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(alignment: .top) {
                handle
            }
            .padding(.top, sheetTopMargin)
            .offset(y: dragOffset)
            .animation(.easeOut(duration: 0.21), value: dragOffset)
        }
        .ignoresSafeArea(edges: .bottom)
    }

    private var handle: some View {
        Button {
            dismiss()
        } label: {
            Capsule()
                .fill(handleColor)
                .frame(width: 42, height: 3)
                .padding(.top, 12)
                .padding(.bottom, 19)
                .frame(width: 110, height: 34)
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .gesture(dismissDragGesture)
    }

    private var dismissDragGesture: some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                dragOffset = max(0, value.translation.height)
            }
            .onEnded { value in
                let shouldClose = dragOffset > screenHeight * 0.24
                    || (value.predictedEndTranslation.height > 150 && dragOffset > 36)
                if shouldClose {
                    dismiss()
                } else {
                    withAnimation(.easeOut(duration: 0.21)) {
                        dragOffset = 0
                    }
                }
            }
    }

    private var browserBackground: Color {
        colorScheme == .dark
            ? Color(red: 0.055, green: 0.067, blue: 0.086)
            : Color(red: 0.984, green: 0.984, blue: 0.988)
    }

    private var handleColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.34)
            : Color.black.opacity(0.30)
    }

    private var sheetTopMargin: CGFloat {
        18
    }

    private func dismiss() {
        dragOffset = 0
        withAnimation(.easeOut(duration: 0.26)) {
            visible = false
        }
    }
}

struct InAppBrowserLoadingView: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var pulse = false

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                skeleton(width: 118, height: 16, radius: 8, strong: true)
                Spacer()
                skeleton(width: 40, height: 34, radius: 17)
                skeleton(width: 76, height: 34, radius: 17)
            }
            .frame(height: 44)

            VStack(spacing: 16) {
                HStack(spacing: 16) {
                    skeleton(width: 78, height: 78, radius: 39, strong: true)
                    VStack(alignment: .leading, spacing: 10) {
                        skeleton(width: 142, height: 24, radius: 10, strong: true)
                        skeleton(width: 190, height: 14, radius: 7)
                        skeleton(width: 98, height: 14, radius: 7)
                    }
                    Spacer()
                }
                HStack(spacing: 10) {
                    skeleton(width: nil, height: 54, radius: 14)
                    skeleton(width: nil, height: 54, radius: 14)
                }
            }
            .padding(20)
            .background(surfaceColor, in: RoundedRectangle(cornerRadius: 22, style: .continuous))

            HStack(spacing: 8) {
                skeleton(width: 92, height: 34, radius: 17, strong: true)
                skeleton(width: 82, height: 34, radius: 17)
                Spacer()
            }

            ForEach(0..<4, id: \.self) { index in
                HStack(spacing: 12) {
                    skeleton(width: 44, height: 44, radius: 14)
                    VStack(alignment: .leading, spacing: 9) {
                        skeleton(width: index % 2 == 0 ? 184 : 138, height: 17, radius: 8, strong: true)
                        skeleton(width: index % 3 == 0 ? 126 : 162, height: 13, radius: 7)
                    }
                    Spacer()
                    skeleton(width: 34, height: 34, radius: 17)
                }
                .padding(14)
                .background(surfaceColor, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.top, 28)
        .padding(.bottom, 18)
        .background(backgroundColor)
        .opacity(pulse ? 1 : 0.58)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.86).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }

    private func skeleton(width: CGFloat?, height: CGFloat, radius: CGFloat, strong: Bool = false) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(strong ? skeletonStrongColor : skeletonColor)
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil)
    }

    private var backgroundColor: Color {
        colorScheme == .dark
            ? Color(red: 0.055, green: 0.067, blue: 0.086)
            : Color(red: 0.984, green: 0.984, blue: 0.988)
    }

    private var surfaceColor: Color {
        colorScheme == .dark
            ? Color(red: 0.098, green: 0.110, blue: 0.133)
            : .white
    }

    private var skeletonColor: Color {
        colorScheme == .dark
            ? Color(red: 0.176, green: 0.192, blue: 0.227)
            : Color(red: 0.925, green: 0.933, blue: 0.945)
    }

    private var skeletonStrongColor: Color {
        colorScheme == .dark
            ? Color(red: 0.227, green: 0.247, blue: 0.282)
            : Color(red: 0.878, green: 0.890, blue: 0.910)
    }
}

#if os(iOS)
struct InAppBrowserWebView: UIViewRepresentable {
    var initialURL: URL
    var colorScheme: ColorScheme
    @Binding var loading: Bool
    var onCreatorAuthRedirect: (URL) -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(
            initialURL: initialURL,
            colorScheme: colorScheme,
            loading: $loading,
            onCreatorAuthRedirect: onCreatorAuthRedirect
        )
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.backgroundColor = browserUIColor
        webView.scrollView.backgroundColor = browserUIColor
        webView.allowsBackForwardNavigationGestures = true
        webView.load(URLRequest(url: initialURL))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.colorScheme = colorScheme
        context.coordinator.onCreatorAuthRedirect = onCreatorAuthRedirect
        if context.coordinator.initialURL != initialURL {
            context.coordinator.initialURL = initialURL
            webView.load(URLRequest(url: initialURL))
        }
        webView.backgroundColor = browserUIColor
        webView.scrollView.backgroundColor = browserUIColor
    }

    private var browserUIColor: UIColor {
        colorScheme == .dark
            ? UIColor(red: 14 / 255, green: 17 / 255, blue: 22 / 255, alpha: 1)
            : UIColor(red: 251 / 255, green: 251 / 255, blue: 252 / 255, alpha: 1)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var initialURL: URL
        var colorScheme: ColorScheme
        @Binding var loading: Bool
        var onCreatorAuthRedirect: (URL) -> Bool

        init(
            initialURL: URL,
            colorScheme: ColorScheme,
            loading: Binding<Bool>,
            onCreatorAuthRedirect: @escaping (URL) -> Bool
        ) {
            self.initialURL = initialURL
            self.colorScheme = colorScheme
            self.onCreatorAuthRedirect = onCreatorAuthRedirect
            _loading = loading
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            loading = true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            injectProfileChrome(into: webView, url: webView.url)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                self.loading = false
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            loading = false
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            loading = false
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard navigationAction.targetFrame?.isMainFrame != false,
                  let url = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }
            if onCreatorAuthRedirect(url) {
                loading = false
                decisionHandler(.cancel)
                return
            }
            if shouldOpenExternally(url) {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
        }

        private func shouldOpenExternally(_ url: URL) -> Bool {
            let scheme = url.scheme?.lowercased() ?? ""
            if url.absoluteString.hasPrefix("about:") || url.absoluteString.hasPrefix("data:") {
                return false
            }
            guard scheme == "http" || scheme == "https" else {
                return false
            }
            if normalizedBrowserURL(url) == normalizedBrowserURL(initialURL) {
                return false
            }
            if sameLyricsProfileNavigation(url, initialURL) {
                return false
            }
            if isCreatorLoginWebURL(initialURL), isCreatorLoginWebURL(url) {
                return false
            }
            return true
        }

        private func isCreatorLoginWebURL(_ url: URL) -> Bool {
            let scheme = url.scheme?.lowercased() ?? ""
            guard scheme == "https" else { return false }
            let host = url.host?.lowercased() ?? ""
            return host == "discord.com"
                || host.hasSuffix(".discord.com")
                || host == "discordapp.com"
                || host.hasSuffix(".discordapp.com")
                || host == "ivl.is"
                || host == "lyrics.ivl.is"
                || host == "lyrics.api.ivl.is"
        }

        private func injectProfileChrome(into webView: WKWebView, url: URL?) {
            guard let url, isLyricsProfileURL(url) else { return }
            let theme = colorScheme == .dark ? "dark" : "light"
            let css = """
            .login-btn,.credit[href*="github.com/ivLis-Studio/ivLyrics"],.theme-toggle,.topbar .handle,.topbar .handle .dot{display:none!important;}
            html,body,.page,.shell,.profile,.tracks,.track,*{-webkit-user-select:none!important;user-select:none!important;-webkit-touch-callout:none!important;}
            img,a{-webkit-user-drag:none!important;user-drag:none!important;}
            .page{padding-bottom:28px!important;}
            """
            let js = """
            (function(){
            var theme=\(Self.jsString(theme));
            try{localStorage.setItem('ivlyrics_profile_theme',theme);}catch(error){}
            document.documentElement.dataset.theme=theme;
            document.documentElement.style.colorScheme=theme;
            var id='ivlyrics-ios-profile-style';
            var old=document.getElementById(id);
            if(old){old.remove();}
            var style=document.createElement('style');
            style.id=id;
            style.textContent=\(Self.jsString(css));
            (document.head||document.documentElement).appendChild(style);
            var block=function(event){event.preventDefault();return false;};
            document.addEventListener('contextmenu',block,true);
            document.addEventListener('selectstart',block,true);
            document.addEventListener('dragstart',block,true);
            document.oncontextmenu=function(){return false;};
            })();
            """
            webView.evaluateJavaScript(js, completionHandler: nil)
        }

        private func isLyricsProfileURL(_ url: URL) -> Bool {
            (url.host?.lowercased() == "lyrics.ivl.is") && url.path.hasPrefix("/@")
        }

        private func sameLyricsProfileNavigation(_ nextURL: URL, _ initialURL: URL) -> Bool {
            let nextPath = lyricsProfilePath(nextURL)
            let initialPath = lyricsProfilePath(initialURL)
            return !nextPath.isEmpty && nextPath == initialPath
        }

        private func lyricsProfilePath(_ url: URL) -> String {
            let scheme = url.scheme?.lowercased() ?? ""
            guard (scheme == "http" || scheme == "https"),
                  url.host?.lowercased() == "lyrics.ivl.is" else {
                return ""
            }
            var path = url.path
            while path.hasSuffix("/") && path.count > 1 {
                path.removeLast()
            }
            guard path.hasPrefix("/@"), path.dropFirst(2).contains("/") == false else {
                return ""
            }
            return path
        }

        private func normalizedBrowserURL(_ url: URL) -> String {
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            components?.fragment = nil
            var value = (components?.url ?? url).absoluteString
            while value.hasSuffix("/") {
                value.removeLast()
            }
            return value
        }

        private static func jsString(_ value: String) -> String {
            guard let data = try? JSONSerialization.data(withJSONObject: [value]),
                  let encoded = String(data: data, encoding: .utf8) else {
                return "\"\""
            }
            return String(encoded.dropFirst().dropLast())
        }
    }
}
#else
struct InAppBrowserWebView: View {
    var initialURL: URL
    var colorScheme: ColorScheme
    @Binding var loading: Bool
    var onCreatorAuthRedirect: (URL) -> Bool

    var body: some View {
        Text(initialURL.absoluteString)
            .onAppear { loading = false }
    }
}
#endif

private struct AndroidLandscapePlayerLayout: Layout {
    var tablet: Bool
    var contentSpacing: CGFloat = 10
    /// How far the buttons may reach into the space kept clear below them.
    var reach: CGFloat = 12
    /// What the upper part gains while the buttons are hidden. The cover does not pay for it.
    var hiddenGap: CGFloat = 0

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        CGSize(width: proposal.width ?? 0, height: proposal.height ?? 0)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        guard subviews.count >= 2 else { return }
        let controlsSize = subviews[1].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
        // The cover gives way in a low window. The buttons under it were cut off by the edge of the screen.
        let room = max(0, bounds.height + reach + hiddenGap - controlsSize.height - contentSpacing)
        let heroSize = subviews[0].sizeThatFits(ProposedViewSize(width: bounds.width, height: room))
        let remaining = max(0, bounds.height - heroSize.height - controlsSize.height - contentSpacing)
        let topWeight: CGFloat = tablet ? 0.42 : 0.38
        let bottomWeight: CGFloat = tablet ? 0.26 : 0.24
        let topSpace = remaining * topWeight / max(0.01, topWeight + bottomWeight)
        let centerX = bounds.midX

        subviews[0].place(
            at: CGPoint(x: centerX, y: bounds.minY + topSpace),
            anchor: .top,
            proposal: ProposedViewSize(width: bounds.width, height: heroSize.height)
        )
        subviews[1].place(
            at: CGPoint(x: centerX, y: bounds.minY + topSpace + heroSize.height + contentSpacing),
            anchor: .top,
            proposal: ProposedViewSize(width: bounds.width, height: controlsSize.height)
        )
    }
}

private struct LandscapePlayerPane: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    var controlsVisible: Bool
    var centered: Bool
    var containerSize: CGSize
    var onOpenVinyl: () -> Void

    var body: some View {
        let _ = settings.typographyRevision
        let typography = settings.typographySettings()
        AndroidLandscapePlayerLayout(tablet: containerSize.width > 900, hiddenGap: metadataSpacing(controlsVisible) - metadataSpacing(true)) {
            VStack(spacing: metadataSpacing(controlsVisible)) {
                if settings.landscapeArtworkEnabled {
                    LandscapeArtworkView(size: artworkSize, onTap: onOpenVinyl)
                        .scaleEffect(controlsVisible ? 1 : 1.08)
                }
                VStack(spacing: 4) {
                    FadingSongText(text: model.titleText.trimmed.isEmpty ? settings.t("label.no_current_track") : model.titleText) { title in
                        Text(title)
                            .font(typography.font(slotId: AppSettings.typoMainTitle, baseSize: 23))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    FadingSongText(text: model.artistText.trimmed.isEmpty ? " " : model.artistText) { artist in
                        Text(artist)
                            .font(typography.font(slotId: AppSettings.typoMainArtist, baseSize: 15))
                            .foregroundStyle(.white.opacity(0.82))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
                .contentShape(Rectangle())
                .onTapGesture { model.handleTitleTap() }
            }
            .offset(y: controlsVisible ? 0 : hiddenHeroOffset)

            LandscapeTransportControls()
                .opacity(controlsVisible ? 1 : 0)
                .allowsHitTesting(controlsVisible)
                .accessibilityHidden(!controlsVisible)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
        .animation(.easeInOut(duration: controlsVisible ? 0.18 : 0.26), value: controlsVisible)
        .accessibilityElement(children: .contain)
    }

    private var artworkSize: CGFloat {
        let tablet = containerSize.width > 900
        let heightFraction: CGFloat = tablet ? 0.53 : 0.45
        let widthFraction: CGFloat = centered ? (tablet ? 0.28 : 0.30) : (tablet ? 0.28 : 0.23)
        let rawSize = min(containerSize.height * heightFraction, containerSize.width * widthFraction)
        let minimum: CGFloat = tablet ? 190 : 132
        return max(minimum, rawSize)
    }

    private func metadataSpacing(_ controlsVisible: Bool) -> CGFloat {
        if containerSize.width > 900 {
            return controlsVisible ? 24 : 34
        }
        return controlsVisible ? 12 : 24
    }

    private var hiddenHeroOffset: CGFloat {
        containerSize.width > 900 ? 54 : 66
    }
}

private struct LandscapeArtworkView: View {
    @EnvironmentObject private var model: AppViewModel
    var size: CGFloat
    var onTap: () -> Void

    var body: some View {
        ZStack {
            CoverPlaceholder(size: size, cornerRadius: 20)
            CoverImage(url: model.currentTrack?.artworkURL)
                .clipShape(RoundedRectangle(cornerRadius: 20))
        }
        .frame(maxWidth: size, maxHeight: size)
        .aspectRatio(1, contentMode: .fit)
        .clipped()
        .artworkSwipeActions(size: size, onTap: onTap)
    }
}

private struct LandscapeTransportControls: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.coveredPageDecorationsPaused) private var coveredPagePaused
    @State private var dragPositionMs: Int64?

    var body: some View {
        PlaybackProgressReader(clock: coveredPagePaused ? .frozen : model.playbackProgress) {
            controls
        }
    }

    private var controls: some View {
        let shownMs = dragPositionMs ?? model.nowPositionMs
        return VStack(spacing: 5) {
            PlayerProgressBar(
                positionMs: model.nowPositionMs,
                durationMs: model.durationMs,
                height: 22,
                dragPositionMs: $dragPositionMs,
                onSeek: model.seek(toPlaybackPositionMs:)
            )

            HStack {
                Text(timeText(shownMs))
                Spacer()
                Text("-" + timeText(max(0, model.durationMs - shownMs)))
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.white.opacity(0.74))

            HStack(spacing: 13) {
                Button { model.skipToPreviousTrack() } label: {
                    Color.clear
                }
                .buttonStyle(AndroidTransportButtonStyle(kind: .previous, size: 54))
                .accessibilityLabel(settings.t("button.prev_track"))
                Button { model.togglePlayback() } label: {
                    Color.clear
                }
                .buttonStyle(AndroidTransportButtonStyle(
                    kind: .playPause,
                    primary: true,
                    playing: model.currentTrack?.playing == true,
                    size: 62
                ))
                .accessibilityLabel(settings.t("debug.play_pause"))
                Button { model.skipToNextTrack() } label: {
                    Color.clear
                }
                .buttonStyle(AndroidTransportButtonStyle(kind: .next, size: 54))
                .accessibilityLabel(settings.t("button.next_track"))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.top, 2)
        .environment(\.layoutDirection, .leftToRight)
    }

    private func timeText(_ ms: Int64) -> String {
        androidPlayerTime(ms)
    }
}

private struct PlayerProgressBar: View {
    var positionMs: Int64
    var durationMs: Int64
    var height: CGFloat = 28
    /// Where the finger is while it drags. The times beside the bar follow it as well.
    @Binding var dragPositionMs: Int64?
    var onSeek: (Int64) -> Void

    private enum Drag { case undecided, seeking, leaving }
    @State private var drag = Drag.undecided
    @GestureState private var touched = false

    private static let touchHeight: CGFloat = 44
    private let trackStroke: CGFloat = 3.6
    private let thumbRadius: CGFloat = 5.0

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            let track = trackRange(width: width)
            Canvas { context, size in
                let centerY = size.height * 0.5
                let endX = track.start + (track.end - track.start) * CGFloat(progress)
                var basePath = Path()
                basePath.move(to: CGPoint(x: track.start, y: centerY))
                basePath.addLine(to: CGPoint(x: track.end, y: centerY))
                context.stroke(
                    basePath,
                    with: .color(.white.opacity(66.0 / 255.0)),
                    style: StrokeStyle(lineWidth: trackStroke, lineCap: .round)
                )

                var progressPath = Path()
                progressPath.move(to: CGPoint(x: track.start, y: centerY))
                progressPath.addLine(to: CGPoint(x: endX, y: centerY))
                context.stroke(
                    progressPath,
                    with: .color(.white.opacity(217.0 / 255.0)),
                    style: StrokeStyle(lineWidth: trackStroke, lineCap: .round)
                )

                let thumb = dragPositionMs == nil ? thumbRadius : thumbRadius * 1.6
                var thumbPath = Path()
                thumbPath.addEllipse(in: CGRect(
                    x: endX - thumb,
                    y: centerY - thumb,
                    width: thumb * 2,
                    height: thumb * 2
                ))
                context.fill(thumbPath, with: .color(.white.opacity(242.0 / 255.0)))
            }
            // Taller than the bar looks, for the finger: it reaches into the space above and the times below.
            .contentShape(Rectangle().inset(by: min(0, height - Self.touchHeight) / 2))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($touched) { _, touched, _ in touched = true }
                    .onChanged { value in
                        guard canSeek else { return }
                        let moved = value.translation
                        if drag == .undecided, max(abs(moved.width), abs(moved.height)) > 10 {
                            // A swipe up from here opens the lyrics and must not move the song.
                            drag = abs(moved.height) > abs(moved.width) ? .leaving : .seeking
                        }
                        dragPositionMs = drag == .leaving ? nil : position(for: value.location.x, width: width)
                    }
                    .onEnded { value in
                        guard canSeek, drag != .leaving else { return }
                        onSeek(position(for: value.location.x, width: width))
                    }
            )
            // Also when the system takes the touch away, which ends no gesture.
            .onChange(of: touched) { _, touched in
                guard !touched else { return }
                drag = .undecided
                dragPositionMs = nil
            }
        }
        .frame(height: height)
        .opacity(canSeek ? 1 : 0.58)
        .focusable(canSeek)
        .onKeyPress(keys: [.leftArrow, .rightArrow, .return], phases: [.down, .repeat]) { press in
            handleKeyPress(press)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityValue("\(timeText(displayPositionMs)) / \(timeText(durationMs))")
        .accessibilityAdjustableAction { direction in
            guard canSeek else { return }
            switch direction {
            case .increment:
                seekBy(5_000)
            case .decrement:
                seekBy(-5_000)
            default:
                break
            }
        }
    }

    private var canSeek: Bool {
        durationMs > 0
    }

    private var displayPositionMs: Int64 {
        clamp(dragPositionMs ?? positionMs)
    }

    private var progress: Double {
        guard durationMs > 0 else { return 0 }
        return max(0, min(1, Double(displayPositionMs) / Double(durationMs)))
    }

    private func handleKeyPress(_ press: KeyPress) -> KeyPress.Result {
        guard canSeek else { return .ignored }
        switch press.key {
        case .leftArrow:
            seekBy(press.modifiers.contains(.shift) ? -30_000 : -5_000)
            return .handled
        case .rightArrow:
            seekBy(press.modifiers.contains(.shift) ? 30_000 : 5_000)
            return .handled
        case .return:
            onSeek(displayPositionMs)
            return .handled
        default:
            return .ignored
        }
    }

    private func seekBy(_ deltaMs: Int64) {
        onSeek(clamp(displayPositionMs + deltaMs))
    }

    private func position(for x: CGFloat, width: CGFloat) -> Int64 {
        let track = trackRange(width: max(1, width))
        let fraction = track.end <= track.start ? 0 : max(0, min(1, (x - track.start) / (track.end - track.start)))
        return clamp(Int64((Double(durationMs) * Double(fraction)).rounded()))
    }

    private func trackRange(width: CGFloat) -> (start: CGFloat, end: CGFloat) {
        let horizontalInset = thumbRadius + max(1, trackStroke * 0.25)
        let start = min(horizontalInset, width * 0.5)
        let end = max(start, width - horizontalInset)
        return (start, end)
    }

    private func clamp(_ value: Int64) -> Int64 {
        if durationMs > 0 {
            return max(0, min(durationMs, value))
        }
        return max(0, value)
    }

    private func timeText(_ ms: Int64) -> String {
        androidPlayerTime(ms)
    }
}

private struct LandscapeCommandBar: View {
    static let hitTargetSize: CGFloat = 44

    @EnvironmentObject private var settings: AppSettings
    @Binding var showingSettings: Bool

    var body: some View {
        Button {
            showingSettings = true
        } label: {
            AndroidMoreIcon()
                .frame(width: 18, height: 18)
                .frame(width: Self.hitTargetSize, height: Self.hitTargetSize)
                // The plain-style label only hit-tests the 18 pt icon it draws, so taps
                // beside it fell through to the lyric rows; claim the whole 44 pt frame.
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .accessibilityLabel(settings.t("settings.title"))
        .accessibilityIdentifier("player.settings.landscape")
    }
}

/// Pronunciation-first toggle on the lyrics page. Like the vocal control of the Spotify module on
/// Android, it appears on touch while the song has a pronunciation and fades after idle seconds.
private struct PronunciationFirstToggle: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    var revealRevision: Int
    @State private var shown = false
    @State private var hideTask: Task<Void, Never>?

    private static let accent = Color(red: 30.0 / 255.0, green: 215.0 / 255.0, blue: 96.0 / 255.0)

    var body: some View {
        let enabled = settings.pronunciationFirstEnabled
        let available = model.pronunciationFirstAvailable
        Button {
            model.setPronunciationFirst(!enabled)
            reveal()
        } label: {
            PronunciationFirstIcon()
                .stroke(enabled ? Self.accent : Color.white, style: StrokeStyle(lineWidth: 1.9, lineCap: .round, lineJoin: .round))
                .frame(width: 22, height: 22)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color.white.opacity(0.05)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .opacity(available && shown ? 1 : 0)
        .allowsHitTesting(available && shown)
        .accessibilityHidden(!available)
        .accessibilityLabel(settings.t(enabled ? "pronunciation_first.state_on" : "pronunciation_first.state_off"))
        .animation(.easeOut(duration: 0.18), value: shown)
        .onChange(of: revealRevision) { _, _ in reveal() }
        .onChange(of: available) { _, nowAvailable in
            if nowAvailable { reveal() }
        }
        .onAppear {
            if available { reveal() }
        }
        .onDisappear { hideTask?.cancel() }
    }

    private func reveal() {
        guard model.pronunciationFirstAvailable else { return }
        shown = true
        hideTask?.cancel()
        hideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            shown = false
        }
    }
}

/// Two lyric rows trading places: three text lines and a vertical double arrow.
private struct PronunciationFirstIcon: Shape {
    func path(in rect: CGRect) -> Path {
        let scaleX = rect.width / 24
        let scaleY = rect.height / 24
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * scaleX, y: rect.minY + y * scaleY)
        }
        var path = Path()
        let segments: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (3, 7, 13, 7), (3, 12, 9, 12), (3, 17, 13, 17),
            (18, 4, 18, 20), (15, 7, 18, 4), (18, 4, 21, 7), (15, 17, 18, 20), (18, 20, 21, 17)
        ]
        for (x1, y1, x2, y2) in segments {
            path.move(to: point(x1, y1))
            path.addLine(to: point(x2, y2))
        }
        return path
    }
}

private struct LandscapeLyricsPane: View {
    @EnvironmentObject private var model: AppViewModel
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        LyricsTimelineScrollView(
            topPadding: 6,
            bottomPadding: 6,
            trailingPadding: 8,
            centerEmptyContent: true
        )
        .environment(\.originalLyricsVisible, settings.landscapeOriginalLyricsEnabled)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            LyricsProviderAttribution(includesSyncContributors: true)
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
        }
        .overlay(alignment: .topTrailing) {
            LyricsGenerationStatusView()
                .padding(.top, 8)
                .padding(.horizontal, 12)
        }
        .overlay {
            if model.offersLyricsSearch && model.currentTrack?.hasUsableMetadata != true {
                LyricsSearchEntryCard()
                    .frame(maxWidth: 420)
                    .padding(.horizontal, 16)
            }
        }
    }
}

/// What is still being added to the lyrics, over their upper edge.
private struct LyricsGenerationStatusView: View {
    @EnvironmentObject private var model: AppViewModel

    var body: some View {
        let status = model.lyricsGenerationStatus
        ZStack {
            if let status {
                LyricsGenerationLoadingPill(text: status.text, failed: status.failed)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.16), value: status == nil)
    }
}

private struct LyricsGenerationLoadingPill: View {
    let text: String
    var failed = false

    var body: some View {
        HStack(spacing: 8) {
            if failed {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityHidden(true)
            } else {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
            }
            Text(text)
                .font(.pretendard(12, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(failed ? Color(red: 1, green: 213.0 / 255.0, blue: 215.0 / 255.0) : .white.opacity(0.84))
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(
            failed
                ? Color(red: 112.0 / 255.0, green: 26.0 / 255.0, blue: 34.0 / 255.0).opacity(0.84)
                : Color(red: 42.0 / 255.0, green: 44.0 / 255.0, blue: 52.0 / 255.0).opacity(0.85),
            in: Capsule()
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .allowsHitTesting(false)
    }
}

struct ArtworkView: View {
    @EnvironmentObject private var model: AppViewModel
    var size: CGFloat = 88
    var cornerRadius: CGFloat = 8
    var onTap: (() -> Void)? = nil

    var body: some View {
        ZStack {
            CoverPlaceholder(size: size, cornerRadius: cornerRadius)
            CoverImage(url: model.currentTrack?.artworkURL)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
        }
        .frame(width: size, height: size)
        .clipped()
        .artworkSwipeActions(size: size, onTap: onTap)
    }
}

private struct ArtworkSwipeActionsModifier: ViewModifier {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @State private var swipeOffset: CGFloat = 0
    @State private var isDragging = false
    @State private var suppressTapUntil = Date.distantPast

    var size: CGFloat
    var onTap: (() -> Void)?

    func body(content: Content) -> some View {
        let maxOffset = max(26, size * 0.12)
        content
            .offset(x: swipeOffset)
            .rotationEffect(.degrees(Double(swipeOffset / max(maxOffset, 1)) * 1.6))
            .animation(.easeOut(duration: 0.15), value: swipeOffset)
            .onLongPressGesture {
                suppressTapUntil = Date().addingTimeInterval(0.45)
                performLongPressHaptic()
                model.showTmiForCurrentTrack(bypassCache: false)
            }
            .onTapGesture {
                guard Date() >= suppressTapUntil else { return }
                onTap?()
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 16)
                    .onChanged { value in
                        let dx = value.translation.width
                        let dy = value.translation.height
                        guard isDragging || (abs(dx) > 16 && abs(dx) > abs(dy) * 1.15) else {
                            return
                        }
                        isDragging = true
                        swipeOffset = max(-maxOffset, min(maxOffset, dx * 0.16))
                    }
                    .onEnded { value in
                        defer { settle() }
                        guard isDragging else { return }
                        let dx = value.translation.width
                        let predictedDx = value.predictedEndTranslation.width
                        let quickSwipe = abs(predictedDx - dx) > max(70, size * 0.22)
                        let shouldSwitch = abs(dx) > size * 0.18 || quickSwipe
                        guard shouldSwitch else { return }
                        if dx < 0 {
                            model.skipToNextTrack()
                        } else {
                            model.skipToPreviousTrack()
                        }
                    }
            )
            .accessibilityHint(onTap == nil || !settings.vinylCoverTapEnabled
                ? settings.t("vinyl.tmi_hint")
                : settings.t("vinyl.open_hint") + ". " + settings.t("vinyl.tmi_hint"))
    }

    private func settle() {
        isDragging = false
        swipeOffset = 0
    }

    private func performLongPressHaptic() {
#if os(iOS)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
#endif
    }
}

private extension View {
    func artworkSwipeActions(size: CGFloat, onTap: (() -> Void)? = nil) -> some View {
        modifier(ArtworkSwipeActionsModifier(size: size, onTap: onTap))
    }
}

struct MainLyricPreviewPanel: View {
    private static let emptyLyricsPreviewVisibleSeconds: TimeInterval = 3

    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.coveredPageDecorationsPaused) private var coveredPagePaused
    var chromeless = false
    var typographyOverride: AppSettings.TypographySettings? = nil
    var showsCulturalAnnotations = false
    var animationsEnabled = true
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @State private var interludeTransition = InterludeTransition()
    @State private var emptyLyricsPreviewKey = ""
    @State private var hiddenEmptyLyricsPreviewKey = ""
    @State private var emptyLyricsPreviewToken = UUID()

    /// The rows to show follow LyricsDisplayClock; the text and interlude rows themselves (karaoke,
    /// the long-line slide, the interlude entry) follow the playback clock. A covered page follows
    /// neither.
    var body: some View {
        LyricsDisplayReader(clock: coveredPagePaused ? .frozen : model.lyricsDisplay) {
            panel
        }
    }

    @ViewBuilder
    private var panel: some View {
#if DEBUG && os(iOS)
        let _ = debugProbeCount(.previewBody)
#endif
        let previewItems = AppSettings.normalizePreviewItems(settings.previewItems)
        Group {
            if previewItems != AppSettings.previewItemNone {
                let rows = previewRows(previewItems: previewItems)
                if !rows.isEmpty {
                    VStack(spacing: 4) {
                        ForEach(rows) { row in
                            let followsClock = !coveredPagePaused && (row.type == .text || row.type == .interlude)
                            PlaybackClockFollower(clock: followsClock ? model.playbackClock : .never) {
                                MainLyricPreviewRowView(
                                    row: row,
                                    positionMs: model.adjustedPositionMs,
                                    continuousPositionMs: model.adjustedContinuousPositionMs,
                                    typographyOverride: typographyOverride
                                )
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: reservedContentHeight, alignment: .center)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .foregroundStyle(.white)
                    .background(.black.opacity(chromeless ? 0 : 0.22), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(chromeless ? 0 : 0.08)))
                }
            }
        }
        .environment(\.interludeMotionEnabled, smoothInterludeMotion)
        .overlay {
            if let outgoing = interludeTransition.outgoing {
                InterludeExitOverlay(startedAt: outgoing.startedAt) {
                    MainLyricPreviewRowView(row: .interlude(interludeLabel(outgoing.segment.kind)), positionMs: model.adjustedPositionMs, typographyOverride: typographyOverride)
                }
            }
        }
        .task(id: interludeTransition.outgoing) {
            guard let outgoing = interludeTransition.outgoing else { return }
            try? await Task.sleep(for: .seconds(InterludeTransition.exitSeconds))
            guard !Task.isCancelled, interludeTransition.outgoing == outgoing else { return }
            interludeTransition.outgoing = nil
        }
        .onChange(of: previewInterlude, initial: true) { _, next in updateInterlude(next) }
        .onChange(of: model.currentTrackKey) { _, _ in updateInterlude(previewInterlude) }
        .onChange(of: model.lyricsResult.lines) { _, _ in interludeTransition = InterludeTransition(); updateInterlude(previewInterlude) }
        .onChange(of: smoothInterludeMotion) { _, _ in updateInterlude(previewInterlude) }
        .onAppear {
            updateEmptyLyricsPreviewTimer(for: emptyLyricsPreviewCandidateKey)
        }
        .onChange(of: emptyLyricsPreviewCandidateKey) { _, key in
            updateEmptyLyricsPreviewTimer(for: key)
        }
        .onDisappear {
            resetEmptyLyricsPreviewTimer()
            interludeTransition = InterludeTransition()
        }
    }

    private var smoothInterludeMotion: Bool {
        animationsEnabled && settings.syncedLyricsKaraokeAnimationEnabled && !accessibilityReduceMotion
    }

    private var previewInterlude: InterludeTransition.Segment? {
        guard settings.previewItems != AppSettings.previewItemNone,
              LyricsTimelineDisplayBuilder.activeLineIndices(context: model.timelineContext, positionMs: model.adjustedPositionMs).isEmpty,
              let item = LyricsTimelineDisplayBuilder.previewItem(context: model.timelineContext, positionMs: model.adjustedPositionMs,
                  trackDurationMs: model.lyricsDurationMs, autoInstrumentalBreakEnabled: settings.autoInstrumentalBreakEnabled),
              case .interlude(let info) = item else { return nil }
        return .init(id: item.id, startMs: info.startTimeMs, endMs: info.endTimeMs, kind: info.kind, automatic: info.automatic)
    }

    private func updateInterlude(_ next: InterludeTransition.Segment?) {
        interludeTransition.update(next: next, positionMs: model.adjustedPositionMs, now: Date().timeIntervalSinceReferenceDate,
                                  scope: model.currentTrackKey, enabled: smoothInterludeMotion && settings.previewItems != AppSettings.previewItemNone)
    }

    private var reservedContentHeight: CGFloat {
        let typography = typographyOverride ?? settings.typographySettings()
        let primarySize = typography.scaledSize(slotId: AppSettings.typoMainPreviewOriginal, baseSize: 17)
        let pronunciationSize = typography.scaledSize(slotId: AppSettings.typoMainPreviewPronunciation, baseSize: 14.5)
        let translationSize = typography.scaledSize(slotId: AppSettings.typoMainPreviewTranslation, baseSize: 14.5)
        let primaryRow = primarySize * 1.22 + max(7, primarySize * 0.46 * 0.82)
        let secondaryRow = max(pronunciationSize, translationSize) * 1.18
        let culturalRow = showsCulturalAnnotations && settings.culturalAnnotationsEnabled
            ? 4 + CGFloat(AppSettings.clampCulturalFontSize(settings.culturalAnnotationsVinylFontSize)) * 1.4
            : 0
        return primaryRow + 2 * (4 + secondaryRow) + culturalRow
    }

    private func previewRows(previewItems: Int) -> [MainLyricPreviewRow] {
        if model.lyricsResult.lines.isEmpty {
            return emptyPreviewRows()
        }
        let activeIndices = LyricsTimelineDisplayBuilder.activeLineIndices(
            context: model.timelineContext,
            positionMs: model.adjustedPositionMs
        )
        if !activeIndices.isEmpty {
            return activeIndices.flatMap { index in
                previewRows(for: model.lyricsResult.lines[index], lineIndex: index, previewItems: previewItems)
            }
        }
        guard let entry = LyricsTimelineDisplayBuilder.previewItem(
            context: model.timelineContext,
            positionMs: model.adjustedPositionMs,
            trackDurationMs: model.lyricsDurationMs,
            autoInstrumentalBreakEnabled: settings.autoInstrumentalBreakEnabled
        ) else {
            return [MainLyricPreviewRow(text: settings.t("status.lyrics_waiting"), primary: true)]
        }

        switch entry {
        case .interlude(let info):
            var row = MainLyricPreviewRow.interlude(interludeLabel(info.kind))
            row.lineStartTimeMs = info.startTimeMs
            row.lineEndTimeMs = info.endTimeMs
            return [row]
        case .line(let lineIndex, let line, _):
            return previewRows(for: line, lineIndex: lineIndex, previewItems: previewItems)
        }
    }

    private func emptyPreviewRows() -> [MainLyricPreviewRow] {
        let detail = model.lyricsResult.detail.trimmed
        if model.status == .loading || model.showsLyricsLoadingPlaceholder {
            return [.loading(model.lyricsLoadingText)]
        }
        guard settings.lyricsNotFoundNoticeEnabled else { return [] }
        if hiddenEmptyLyricsPreviewKey == buildEmptyLyricsPreviewKey(detail: detail) {
            return []
        }
        return [MainLyricPreviewRow(text: detail.isEmpty ? settings.t("status.lyrics_waiting") : detail, primary: true)]
    }

    private func previewRows(for line: LyricsLine, lineIndex: Int, previewItems: Int) -> [MainLyricPreviewRow] {
        var rows: [MainLyricPreviewRow] = []
        let original = originalPreviewText(line)
        let culturalAnnotations = showsCulturalAnnotations && settings.culturalAnnotationsEnabled
            ? model.culturalAnnotations(
                forLine: lineIndex,
                text: original.text
            )
            : []
        if AppSettings.previewItemEnabled(previewItems, AppSettings.previewItemOriginal) {
            addPreviewRow(&rows, text: original.text, rubyText: original.rubyText, syllables: original.syllables, kind: original.kind, speaker: line.speaker, slotId: AppSettings.typoMainPreviewOriginal)
        }
        if AppSettings.previewItemEnabled(previewItems, AppSettings.previewItemPronunciation) {
            addSupplementPreviewRow(
                &rows,
                text: line.pronunciationText,
                generatingText: model.aiPronunciationLoadingText,
                fallback: original,
                speaker: line.speaker,
                generating: model.lyricsSupplementPronunciationLoading,
                slotId: AppSettings.typoMainPreviewPronunciation
            )
        }
        if AppSettings.previewItemEnabled(previewItems, AppSettings.previewItemTranslation) {
            addSupplementPreviewRow(
                &rows,
                text: line.translationText,
                generatingText: model.aiTranslationLoadingText,
                fallback: original,
                speaker: line.speaker,
                generating: model.translationLoading(line: lineIndex),
                slotId: AppSettings.typoMainPreviewTranslation
            )
        }
        if rows.isEmpty {
            addPreviewRow(&rows, text: original.text, rubyText: original.rubyText, syllables: original.syllables, kind: original.kind, speaker: line.speaker, slotId: AppSettings.typoMainPreviewOriginal)
        }
        if !culturalAnnotations.isEmpty,
           let originalIndex = rows.firstIndex(where: { $0.slotId == AppSettings.typoMainPreviewOriginal }) {
            rows[originalIndex].text = CulturalAnnotation.annotateText(
                rows[originalIndex].text,
                annotations: culturalAnnotations
            )
            rows[originalIndex].syllables = CulturalAnnotation.annotateSyllables(
                text: original.text,
                syllables: rows[originalIndex].syllables,
                annotations: culturalAnnotations
            )
            rows[originalIndex].rubyText = ""
        }
        for (index, annotation) in culturalAnnotations.enumerated() {
            rows.append(MainLyricPreviewRow(
                text: "\(index + 1). \(annotation.note)",
                primary: false,
                type: .cultural
            ))
        }
        return rows.map { row in
            var syncedRow = row
            syncedRow.sourceLineIndex = lineIndex
            syncedRow.lineStartTimeMs = line.startTimeMs
            syncedRow.lineEndTimeMs = line.endTimeMs
            return syncedRow
        }
    }

    private func addSupplementPreviewRow(
        _ rows: inout [MainLyricPreviewRow],
        text: String,
        generatingText: String,
        fallback: MainLyricPreviewText,
        speaker: String,
        generating: Bool,
        slotId: String
    ) {
        var value = text.trimmed
        var rubyText = ""
        var syllables: [LyricsLine.Syllable] = []
        var kind = "vocal"
        if value.isEmpty {
            if generating {
                value = generatingText
            } else {
                value = fallback.text
                rubyText = fallback.rubyText
                syllables = fallback.syllables
                kind = fallback.kind
            }
        }
        if samePreviewTextAlreadyShown(rows, value) {
            return
        }
        addPreviewRow(&rows, text: value, rubyText: rubyText, syllables: syllables, kind: kind, speaker: speaker, slotId: slotId)
    }

    private func addPreviewRow(
        _ rows: inout [MainLyricPreviewRow],
        text: String,
        rubyText: String,
        syllables: [LyricsLine.Syllable],
        kind: String,
        speaker: String,
        slotId: String
    ) {
        let value = text.trimmed
        guard !value.isEmpty else { return }
        rows.append(MainLyricPreviewRow(
            text: value,
            rubyText: rubyText,
            primary: rows.isEmpty,
            syllables: syllables,
            kind: kind,
            speaker: speaker,
            slotId: slotId
        ))
    }

    private func samePreviewTextAlreadyShown(_ rows: [MainLyricPreviewRow], _ text: String) -> Bool {
        let value = text.trimmed
        return rows.contains { $0.text == value }
    }

    private func originalPreviewText(_ line: LyricsLine) -> MainLyricPreviewText {
        if !hasMultiplePreviewVocalParts(line), !line.text.trimmed.isEmpty {
            let text = line.text.trimmed
            return MainLyricPreviewText(
                text: text,
                rubyText: previewLineRubyText(line),
                syllables: previewKaraokeSyllables(for: text, syllables: line.syllables),
                kind: line.kind
            )
        }

        var textParts: [String] = []
        var rubyParts: [String] = []
        var syllables: [LyricsLine.Syllable] = []
        var syllablesUsable = true
        for part in line.vocalParts {
            let partText = part.text.trimmed
            guard !partText.isEmpty else { continue }
            if !textParts.isEmpty {
                syllables.append(spaceSyllable(previous: syllables, nextPart: part))
            }
            textParts.append(partText)
            rubyParts.append(previewPartRubyText(part, fallbackText: partText))
            let partSyllables = previewKaraokeSyllables(for: partText, syllables: part.syllables)
            if partSyllables.isEmpty {
                syllablesUsable = false
            }
            syllables.append(contentsOf: partSyllables)
        }
        if textParts.isEmpty {
            return MainLyricPreviewText(text: "♪", rubyText: "", syllables: [], kind: line.kind)
        }
        return MainLyricPreviewText(
            text: textParts.joined(separator: " "),
            rubyText: rubyParts.joined(separator: " "),
            syllables: syllablesUsable ? syllables : [],
            kind: line.kind
        )
    }

    private func previewLineRubyText(_ line: LyricsLine) -> String {
        settings.japaneseFuriganaEnabled ? line.furiganaText.trimmed : ""
    }

    private func previewPartRubyText(_ part: LyricsLine.VocalPart, fallbackText: String) -> String {
        guard settings.japaneseFuriganaEnabled else { return fallbackText }
        let rubyText = part.furiganaText.trimmed
        return rubyText.isEmpty ? fallbackText : rubyText
    }

    private func previewKaraokeSyllables(for text: String, syllables: [LyricsLine.Syllable]) -> [LyricsLine.Syllable] {
        let value = text.trimmed
        guard !value.isEmpty, !syllables.isEmpty else { return [] }
        var usable: [LyricsLine.Syllable] = []
        usable.reserveCapacity(syllables.count)
        var combined = ""
        combined.reserveCapacity(text.utf8.count)
        for syllable in syllables where !syllable.text.isEmpty {
            usable.append(syllable)
            combined.append(contentsOf: syllable.text)
        }
        guard combined.trimmed == value else { return [] }
        return trimPreviewSyllables(usable)
    }

    private func trimPreviewSyllables(_ syllables: [LyricsLine.Syllable]) -> [LyricsLine.Syllable] {
        var start = 0
        var end = syllables.count - 1
        while start <= end, isWhitespaceSyllable(syllables[start]) {
            start += 1
        }
        while end >= start, isWhitespaceSyllable(syllables[end]) {
            end -= 1
        }
        guard start <= end else { return [] }
        return Array(syllables[start...end])
    }

    private func isWhitespaceSyllable(_ syllable: LyricsLine.Syllable) -> Bool {
        syllable.text.isEmpty || syllable.text.unicodeScalars.allSatisfy { CharacterSet.whitespacesAndNewlines.contains($0) }
    }

    private func spaceSyllable(previous: [LyricsLine.Syllable], nextPart: LyricsLine.VocalPart) -> LyricsLine.Syllable {
        let start = previous.last?.endTimeMs ?? nextPart.startTimeMs
        let end = max(start, nextPart.startTimeMs)
        return LyricsLine.Syllable(text: " ", startTimeMs: start, endTimeMs: end)
    }

    private func hasMultiplePreviewVocalParts(_ line: LyricsLine) -> Bool {
        var count = 0
        for part in line.vocalParts where !part.text.trimmed.isEmpty {
            count += 1
            if count > 1 {
                return true
            }
        }
        return false
    }

    private func interludeLabel(_ kind: String) -> String {
        guard settings.interludeLabelsEnabled else { return "" }
        switch kind {
        case "prelude": return settings.t("interlude.prelude")
        case "postlude": return settings.t("interlude.postlude")
        default: return settings.t("interlude.break")
        }
    }

    private var emptyLyricsPreviewCandidateKey: String {
        let previewItems = AppSettings.normalizePreviewItems(settings.previewItems)
        guard previewItems != AppSettings.previewItemNone,
              model.lyricsResult.lines.isEmpty else {
            return ""
        }
        let detail = model.lyricsResult.detail.trimmed
        guard model.status != .loading, !model.showsLyricsLoadingPlaceholder else {
            return ""
        }
        return buildEmptyLyricsPreviewKey(detail: detail)
    }

    private func buildEmptyLyricsPreviewKey(detail: String) -> String {
        "\(model.currentTrackKey)\n\(detail.trimmed)"
    }

    private func updateEmptyLyricsPreviewTimer(for key: String) {
        guard !key.isEmpty else {
            resetEmptyLyricsPreviewTimer()
            return
        }
        guard key != emptyLyricsPreviewKey else { return }
        emptyLyricsPreviewKey = key
        hiddenEmptyLyricsPreviewKey = ""
        scheduleEmptyLyricsPreviewClear(for: key)
    }

    private func scheduleEmptyLyricsPreviewClear(for key: String) {
        let token = UUID()
        emptyLyricsPreviewToken = token
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.emptyLyricsPreviewVisibleSeconds) {
            guard emptyLyricsPreviewToken == token,
                  emptyLyricsPreviewCandidateKey == key else {
                return
            }
            hiddenEmptyLyricsPreviewKey = key
        }
    }

    private func resetEmptyLyricsPreviewTimer() {
        if emptyLyricsPreviewKey.isEmpty,
           hiddenEmptyLyricsPreviewKey.isEmpty {
            return
        }
        emptyLyricsPreviewToken = UUID()
        emptyLyricsPreviewKey = ""
        hiddenEmptyLyricsPreviewKey = ""
    }
}

private struct MainLyricPreviewText {
    var text: String
    var rubyText: String
    var syllables: [LyricsLine.Syllable]
    var kind: String
}

private enum MainLyricPreviewRowType: String {
    case text
    case interlude
    case loading
    case cultural
}

private struct MainLyricPreviewRow: Identifiable {
    var text: String
    var rubyText: String = ""
    var primary: Bool
    var syllables: [LyricsLine.Syllable] = []
    var kind: String = "vocal"
    var speaker: String = ""
    var type: MainLyricPreviewRowType = .text
    var slotId: String = AppSettings.typoMainPreviewOriginal
    var lineStartTimeMs: Int64 = 0
    var lineEndTimeMs: Int64 = 0
    var sourceLineIndex: Int = -1

    var id: String {
        "\(sourceLineIndex)-\(type.rawValue)-\(slotId)-\(primary)-\(text)-\(rubyText)-\(syllables.count)"
    }

    var effectRowSeed: Int {
        var seed: Int32 = 17
        for value in [text, rubyText, kind.trimmed.lowercased()] {
            seed = seed &* 31 &+ javaStringHash(value)
        }
        return seed == Int32.min ? Int(seed) : Int(Swift.abs(seed))
    }

    static func interlude(_ text: String) -> MainLyricPreviewRow {
        MainLyricPreviewRow(text: text, primary: true, type: .interlude)
    }

    static func loading(_ text: String) -> MainLyricPreviewRow {
        MainLyricPreviewRow(text: text, primary: true, type: .loading)
    }
}

private func javaStringHash(_ value: String) -> Int32 {
    value.utf16.reduce(into: Int32(0)) { hash, codeUnit in
        hash = hash &* 31 &+ Int32(codeUnit)
    }
}

private struct MainLyricPreviewContentWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct MainLyricPreviewSlideLayout: Layout {
    private static let startHold: CGFloat = 0.30
    private static let moveDuration: CGFloat = 0.40
    private static let edgeFadeWidth: CGFloat = 28

    var lineProgress: CGFloat
    var startsRightToLeft = false

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let contentSize = subview.sizeThatFits(.unspecified)
        let proposedWidth = proposal.width ?? contentSize.width
        let width = proposedWidth.isFinite ? max(0, proposedWidth) : contentSize.width
        return CGSize(width: width, height: contentSize.height)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        guard let subview = subviews.first else { return }
        let contentSize = subview.sizeThatFits(.unspecified)
        let x: CGFloat
        if contentSize.width <= bounds.width {
            x = bounds.minX + (bounds.width - contentSize.width) * 0.5
        } else {
            let fadeWidth = min(Self.edgeFadeWidth, bounds.width * 0.28)
            let startX = bounds.minX + fadeWidth
            let endX = bounds.maxX - fadeWidth - contentSize.width
            // SwiftUI mirrors these positions in a right-to-left app. A line that reads the other way than the app
            // begins at its far end.
            let beginsAtFarEnd = startsRightToLeft != (subviews.layoutDirection == .rightToLeft)
            x = startX + (endX - startX) * (beginsAtFarEnd ? 1 - slideProgress : slideProgress)
        }
        subview.place(
            at: CGPoint(x: x, y: bounds.midY - contentSize.height * 0.5),
            anchor: .topLeading,
            proposal: ProposedViewSize(contentSize)
        )
    }

    private var slideProgress: CGFloat {
        let progress = min(1, max(0, lineProgress))
        if progress <= Self.startHold { return 0 }
        if progress >= Self.startHold + Self.moveDuration { return 1 }
        return (progress - Self.startHold) / Self.moveDuration
    }
}

private struct MainLyricPreviewRowView: View {
    @EnvironmentObject private var settings: AppSettings
    var row: MainLyricPreviewRow
    var positionMs: Int64
    var continuousPositionMs: Double? = nil
    var typographyOverride: AppSettings.TypographySettings? = nil
    @State private var contentWidth: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(\.interludeMotionEnabled) private var interludeMotionEnabled

    var body: some View {
        switch row.type {
        case .interlude:
            HStack(spacing: 10) {
                MainLyricPreviewInterludeIcon()
                if !row.text.trimmed.isEmpty {
                    Text(row.text)
                        .font(typography.font(slotId: row.slotId, baseSize: 17))
                        .foregroundStyle(.white.opacity(0.88))
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .opacity(InterludeTransition.entryOpacity(positionMs: continuousPositionMs ?? Double(positionMs), startMs: row.lineStartTimeMs,
                                                      enabled: interludeMotionEnabled && !accessibilityReduceMotion))
        case .loading:
            MainLyricPreviewLoadingSkeleton()
            .frame(maxWidth: .infinity, alignment: .center)
        case .cultural:
            Text(row.text)
                .font(vinylCulturalAnnotationFont)
                .foregroundStyle(.white.opacity(Double(settings.culturalAnnotationsVinylOpacity) / 100))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .center)
        case .text:
            // Settings are read once per evaluation: this row renders on every display frame while
            // it follows the playback clock, and each read looks the stored JSON up in UserDefaults.
            let typography = self.typography
            MainLyricPreviewSlideLayout(lineProgress: lineProgress, startsRightToLeft: LyricsTextShaping.startsRightToLeft(row.text)) {
                previewTextView(typography: typography)
                    .font(typography.font(slotId: row.slotId, baseSize: row.primary ? 17 : 14.5))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .background {
                        GeometryReader { geometry in
                            Color.clear.preference(
                                key: MainLyricPreviewContentWidthKey.self,
                                value: geometry.size.width
                            )
                        }
                    }
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .clipped()
            .mask(slideMask)
            .onPreferenceChange(MainLyricPreviewContentWidthKey.self) { width in
                contentWidth = width
            }
        }
    }

    private var typography: AppSettings.TypographySettings {
        _ = settings.typographyRevision
        return typographyOverride ?? settings.typographySettings()
    }

    private var vinylCulturalAnnotationFont: Font {
        let size = CGFloat(AppSettings.clampCulturalFontSize(settings.culturalAnnotationsVinylFontSize))
        let weight: Font.Weight
        switch AppSettings.clampCulturalFontWeight(settings.culturalAnnotationsVinylFontWeight) {
        case 100: weight = .ultraLight
        case 200: weight = .thin
        case 300: weight = .light
        case 400: weight = .regular
        case 500: weight = .medium
        case 600: weight = .semibold
        case 700: weight = .bold
        case 800: weight = .heavy
        default: weight = .black
        }
        switch AppSettings.normalizeCulturalFontFamily(settings.culturalAnnotationsVinylFontFamily) {
        case "system": return .system(size: size, weight: weight)
        case "serif": return .system(size: size, weight: weight, design: .serif)
        case "monospace": return .system(size: size, weight: weight, design: .monospaced)
        default: return .custom("Pretendard", size: size).weight(weight)
        }
    }

    private var lineProgress: CGFloat {
        let duration = row.lineEndTimeMs - row.lineStartTimeMs
        guard duration > 0 else { return 0 }
        return min(1, max(0, CGFloat(positionMs - row.lineStartTimeMs) / CGFloat(duration)))
    }

    private var slideMask: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            if contentWidth > width + 0.5 {
                let fadeStop = min(28, width * 0.28) / width
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .white, location: fadeStop),
                        .init(color: .white, location: max(fadeStop, 1 - fadeStop)),
                        .init(color: .clear, location: 1)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            } else {
                Rectangle().fill(.white)
            }
        }
    }

    @ViewBuilder
    private func previewTextView(typography: AppSettings.TypographySettings) -> some View {
        if shouldRenderTimedKaraoke || shouldRenderRuby {
            let speakerColors = self.speakerColors
            SyllableKaraokeText(
                text: row.text,
                rubyText: settings.japaneseFuriganaEnabled ? row.rubyText : "",
                syllables: shouldRenderTimedKaraoke ? row.syllables : [],
                displayGranularity: settings.karaokeDisplayGranularity,
                startTimeMs: row.syllables.first?.startTimeMs ?? 0,
                endTimeMs: row.syllables.last?.endTimeMs ?? 0,
                positionMs: positionMs,
                continuousPositionMs: continuousPositionMs,
                active: true,
                activeColor: LyricSpeakerPalette.activeColor(speaker: row.speaker, settings: speakerColors),
                alignment: .center,
                kind: row.kind,
                speakerColors: speakerColors,
                useCreatorSpeakerColors: settings.useSyncCreatorSpeakerColors,
                bounceEnabled: settings.karaokeBounceEffectEnabled,
                bounceTextSize: typography.scaledSize(slotId: row.slotId, baseSize: row.primary ? 17 : 14.5),
                effectRowSeed: row.effectRowSeed,
                singleLine: true
            )
        } else {
            Text(row.text)
                .foregroundStyle(row.primary ? .white.opacity(0.96) : .white.opacity(0.78))
                .multilineTextAlignment(.center)
        }
    }

    private var shouldRenderTimedKaraoke: Bool {
        !settings.karaokeDataAsLineSynced && row.syllables.contains { $0.endTimeMs > $0.startTimeMs }
    }

    private var shouldRenderRuby: Bool {
        settings.japaneseFuriganaEnabled && row.rubyText.contains("<ruby>")
    }

    private var speakerColors: AppSettings.SpeakerColorSettings {
        _ = settings.speakerColorRevision
        return settings.speakerColorSettings()
    }
}

private struct MainLyricPreviewInterludeIcon: View {
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(\.interludeMotionEnabled) private var interludeMotionEnabled
    @Environment(\.coveredPageDecorationsPaused) private var coveredPageDecorationsPaused
    @Environment(\.playbackAdvancing) private var playbackAdvancing

    var body: some View {
        // Display rate while playback runs; the previous 1/60 s cadence while it is paused.
        TimelineView(.animation(
            minimumInterval: playbackAdvancing ? nil : 1.0 / 60.0,
            paused: coveredPageDecorationsPaused || accessibilityReduceMotion || !interludeMotionEnabled || !playbackAdvancing
        )) { timeline in
#if DEBUG && os(iOS)
            let _ = debugProbeTimeline(.previewInterludeTick, timeline.date)
#endif
            let nowMs = timeline.date.timeIntervalSinceReferenceDate * 1_000
            HStack(spacing: 4) {
                ForEach(0..<4, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(.white.opacity(0.62))
                        .frame(width: 4, height: accessibilityReduceMotion || !interludeMotionEnabled
                            ? 11 : interludeBarHeight(index: index, nowMs: nowMs, minimum: 7, maximum: 19))
                }
            }
        }
        .frame(height: 22, alignment: .center)
    }
}

private struct MainLyricPreviewLoadingSkeleton: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.coveredPageDecorationsPaused) private var coveredPageDecorationsPaused
    @Environment(\.playbackAdvancing) private var playbackAdvancing

    var body: some View {
        // Display rate while playback runs; the previous 1/30 s cadence while it is paused.
        TimelineView(.animation(
            minimumInterval: playbackAdvancing ? nil : 1.0 / 30.0,
            paused: coveredPageDecorationsPaused
        )) { timeline in
#if DEBUG && os(iOS)
            let _ = debugProbeTimeline(.previewSkeletonTick, timeline.date)
#endif
            let nowMs = timeline.date.timeIntervalSinceReferenceDate * 1_000
            VStack(spacing: 6.6) {
                ForEach(Array([0.54, 0.78, 0.42].enumerated()), id: \.offset) { index, widthFactor in
                    KaraokeLoadingRail(
                        widthFactor: widthFactor,
                        height: 4.2,
                        baseOpacity: index == 1 ? 76.0 / 255.0 : 46.0 / 255.0,
                        shimmerOpacity: 0.72,
                        phase: shimmerPhase(nowMs: nowMs, index: index, periodMs: 1_280, staggerMs: 145)
                    )
                }
            }
            .frame(width: 210)
        }
        .frame(height: 26)
        .accessibilityLabel(settings.t("status.lyrics_loading"))
    }
}

private struct LyricsLoadingSkeleton: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.playbackAdvancing) private var playbackAdvancing
    private let widths: [CGFloat] = [0.62, 0.86, 0.74, 0.92, 0.56]

    var body: some View {
        // Display rate while playback runs; the previous 1/30 s cadence while it is paused.
        TimelineView(.animation(minimumInterval: playbackAdvancing ? nil : 1.0 / 30.0)) { timeline in
#if DEBUG && os(iOS)
            let _ = debugProbeTimeline(.lyricsSkeletonTick, timeline.date)
#endif
            let nowMs = timeline.date.timeIntervalSinceReferenceDate * 1_000
            VStack(alignment: .leading, spacing: 20) {
                ForEach(Array(widths.enumerated()), id: \.offset) { index, widthFactor in
                    let active = index == 2
                    KaraokeLoadingRail(
                        widthFactor: widthFactor,
                        height: active ? 25 : 16,
                        baseOpacity: active ? 82.0 / 255.0 : 36.0 / 255.0,
                        shimmerOpacity: active ? 118.0 / 255.0 : 78.0 / 255.0,
                        phase: shimmerPhase(nowMs: nowMs, index: index, periodMs: 1_350, staggerMs: 130),
                        centered: false
                    )
                    .frame(height: active ? 25 : 16)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityLabel(settings.t("status.lyrics_loading"))
    }
}

private struct KaraokeLoadingRail: View {
    var widthFactor: CGFloat
    var height: CGFloat
    var baseOpacity: Double
    var shimmerOpacity: Double
    var phase: CGFloat
    var centered = true

    var body: some View {
        GeometryReader { geometry in
            let availableWidth = max(1, geometry.size.width)
            let rowWidth = max(42, availableWidth * widthFactor)
            let shimmerWidth = max(28, rowWidth * 0.36)
            let shimmerX = -shimmerWidth + (rowWidth + shimmerWidth * 2) * phase
            let rowX = centered ? max(0, (availableWidth - rowWidth) * 0.5) : 0
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: height * 0.45)
                    .fill(.white.opacity(baseOpacity))
                LinearGradient(
                    colors: [.clear, .white.opacity(shimmerOpacity), .clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: shimmerWidth)
                .offset(x: shimmerX)
            }
            .frame(width: rowWidth, height: height)
            .clipShape(RoundedRectangle(cornerRadius: height * 0.45))
            .offset(x: rowX)
        }
    }
}

private func shimmerPhase(nowMs: Double, index: Int, periodMs: Double, staggerMs: Double) -> CGFloat {
    CGFloat((nowMs + Double(index) * staggerMs).truncatingRemainder(dividingBy: periodMs) / periodMs)
}

private func interludeBarHeight(index: Int, nowMs: Double, minimum: CGFloat, maximum: CGFloat) -> CGFloat {
    let phase = positiveSine(nowMs + Double(index) * 145, periodMs: 980)
    return minimum + (maximum - minimum) * (0.18 + phase * 0.82)
}

private func positiveSine(_ timeMs: Double, periodMs: Double) -> CGFloat {
    CGFloat((sin(timeMs.truncatingRemainder(dividingBy: periodMs) / periodMs * .pi * 2) + 1) * 0.5)
}

private struct LyricsMetaStrip: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    var inline = false
    var onOpenMenu: () -> Void = {}

    @ViewBuilder
    var body: some View {
        if inline {
            if hasContributors {
                LyricsContributorCredit(contributors: model.lyricsResult.contributors)
                    .contentShape(Rectangle())
                    .onLongPressGesture {
                        onOpenMenu()
                    }
            }
        } else if hasContent {
            VStack(alignment: .leading, spacing: 5) {
                if !sourceStatusText.isEmpty {
                    Text(sourceStatusText)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.64))
                        .lineLimit(2)
                }
                if hasContributors {
                    LyricsContributorCredit(contributors: model.lyricsResult.contributors)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.black.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.05)))
            .contentShape(Rectangle())
            .onLongPressGesture {
                onOpenMenu()
            }
        }
    }

    private var hasContent: Bool {
        !sourceStatusText.isEmpty || hasContributors
    }

    private var sourceStatusText: String {
        let provider = model.lyricsResult.providerLabel.trimmed
        let detail = model.lyricsResult.detail.trimmed
        if provider.isEmpty {
            return model.status == .idle && model.currentTrack == nil && model.lyricsResult.lines.isEmpty ? "" : detail
        }
        return detail.isEmpty ? provider : "\(provider) / \(detail)"
    }

    private var hasContributors: Bool {
        !model.lyricsResult.contributors.isEmpty
    }
}

private struct LyricsContributorCredit: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    var contributors: [LyricsResult.SyncContributor]
    var subdued = false
    var interactive = true

    var body: some View {
        let parts = syncCreditFormatParts
        HStack(spacing: 0) {
            Text(parts.prefix)
                .foregroundStyle(.white.opacity(labelOpacity))
            ForEach(Array(visibleContributors.enumerated()), id: \.offset) { index, contributor in
                if index > 0 {
                    Text(", ")
                        .foregroundStyle(.white.opacity(labelOpacity))
                }
                contributorNameView(contributor)
            }
            if remainingContributorCount > 0 {
                Text(" +\(remainingContributorCount)")
                    .foregroundStyle(.white.opacity(nameOpacity))
            }
            Text(parts.suffix)
                .foregroundStyle(.white.opacity(labelOpacity))
        }
        .font(.caption2)
        .lineLimit(1)
    }

    private var visibleContributors: [LyricsResult.SyncContributor] {
        Array(contributors.prefix(3))
    }

    private var remainingContributorCount: Int {
        max(0, contributors.count - visibleContributors.count)
    }

    private var labelOpacity: Double {
        subdued ? 0.12 : 0.45
    }

    private var nameOpacity: Double {
        subdued ? 0.20 : 0.56
    }

    private var linkedNameOpacity: Double {
        subdued ? 0.20 : 0.76
    }

    private var syncCreditFormatParts: (prefix: String, suffix: String) {
        let format = settings.t("lyrics.credit_sync_by_format")
        guard let range = format.range(of: "%s") else {
            return (format.isEmpty ? "" : format + " ", "")
        }
        return (String(format[..<range.lowerBound]), String(format[range.upperBound...]))
    }

    @ViewBuilder
    private func contributorNameView(_ contributor: LyricsResult.SyncContributor) -> some View {
        HStack(spacing: 4) {
            if interactive,
               !contributor.identityHidden,
               contributor.profileAvailable,
               !contributor.userHash.trimmed.isEmpty {
                Button {
                    Task {
                        await model.openSyncContributorProfile(contributor)
                    }
                } label: {
                    CreatorContributorNameText(
                        name: contributorDisplayName(contributor),
                        presentation: model.creatorSupportPresentation(for: contributor),
                        fallbackOpacity: linkedNameOpacity,
                        supporterOpacity: subdued ? 0.45 : 1
                    )
                }
                .buttonStyle(.plain)
            } else {
                CreatorContributorNameText(
                    name: contributorDisplayName(contributor),
                    presentation: model.creatorSupportPresentation(for: contributor),
                    fallbackOpacity: nameOpacity,
                    supporterOpacity: subdued ? 0.45 : 1
                )
            }
        }
    }

    private func contributorDisplayName(_ contributor: LyricsResult.SyncContributor) -> String {
        contributor.identityHidden ? settings.t("lyrics.credit_anonymous") : contributor.name
    }
}

private struct CreatorContributorNameText: View {
    let name: String
    let presentation: CreatorSupportPresentation?
    let fallbackOpacity: Double
    let supporterOpacity: Double

    @ViewBuilder
    var body: some View {
        if let presentation, presentation.usesGradient {
            let points = gradientPoints(angle: presentation.gradientAngle)
            Text(name)
                .foregroundStyle(LinearGradient(
                    colors: [
                        Color(hex: presentation.gradientStartColor),
                        Color(hex: presentation.gradientEndColor)
                    ],
                    startPoint: points.start,
                    endPoint: points.end
                ))
                .opacity(supporterOpacity)
        } else if let presentation, presentation.hasDecoration {
            Text(name)
                .foregroundStyle(Color(hex: presentation.solidColor))
                .opacity(supporterOpacity)
        } else {
            Text(name)
                .foregroundStyle(.white.opacity(fallbackOpacity))
        }
    }

    private func gradientPoints(angle: Int) -> (start: UnitPoint, end: UnitPoint) {
        let radians = Double(angle) * .pi / 180
        let directionX = sin(radians)
        let directionY = -cos(radians)
        return (
            UnitPoint(x: 0.5 - directionX / 2, y: 0.5 - directionY / 2),
            UnitPoint(x: 0.5 + directionX / 2, y: 0.5 + directionY / 2)
        )
    }
}

private struct EnumeratedRandomAccessCollection<Base: RandomAccessCollection>: RandomAccessCollection {
    typealias Index = Base.Index
    typealias Element = (offset: Int, element: Base.Element)

    private let base: Base

    init(_ base: Base) {
        self.base = base
    }

    var startIndex: Index { base.startIndex }
    var endIndex: Index { base.endIndex }
    var count: Int { base.count }

    subscript(position: Index) -> Element {
        (
            offset: base.distance(from: base.startIndex, to: position),
            element: base[position]
        )
    }

    func index(after index: Index) -> Index {
        base.index(after: index)
    }

    func index(before index: Index) -> Index {
        base.index(before: index)
    }

    func index(_ index: Index, offsetBy distance: Int) -> Index {
        base.index(index, offsetBy: distance)
    }

    func distance(from start: Index, to end: Index) -> Int {
        base.distance(from: start, to: end)
    }
}

struct LyricsTimelineView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @State private var animatedCenterIndex: Double?
    /// Owned by LyricsTimelineScrollView; nil where the list does not scroll.
    var travelCascade: LyricsTravelCascade? = nil
    var onInterludeFrame: ((String, CGRect) -> Void)? = nil

    /// The list follows LyricsDisplayClock; rows that paint continuously follow the playback clock.
    var body: some View {
        LyricsDisplayReader(clock: model.lyricsDisplay) {
            timeline
        }
    }

    @ViewBuilder
    private var timeline: some View {
#if DEBUG && os(iOS)
        let _ = debugProbeCount(.timelineBody)
#endif
        let position = model.adjustedPositionMs
        let frameUptime = model.playbackFrameUptime
        let timelineContext = model.timelineContext
        let displaySnapshot = LyricsTimelineDisplayBuilder.displaySnapshot(
            context: timelineContext,
            positionMs: position,
            trackDurationMs: model.lyricsDurationMs,
            autoInstrumentalBreakEnabled: settings.autoInstrumentalBreakEnabled
        )
        let items = displaySnapshot.items
        let activeItemID = LyricsTimelineDisplayBuilder.previewItem(
            context: timelineContext,
            positionMs: position,
            trackDurationMs: model.lyricsDurationMs,
            autoInstrumentalBreakEnabled: settings.autoInstrumentalBreakEnabled
        )?.id
        let activeDisplayIndex = displaySnapshot.firstIndex(id: activeItemID)
            ?? max(0, displaySnapshot.firstIndex(lineIndex: model.activeLineIndex) ?? 0)
        let anticipatedItemID = settings.syncedLyricsKaraokeAnimationEnabled && !accessibilityReduceMotion
            ? LyricsTimelineDisplayBuilder.previewItem(
                context: timelineContext,
                positionMs: position + 300,
                trackDurationMs: model.lyricsDurationMs,
                autoInstrumentalBreakEnabled: settings.autoInstrumentalBreakEnabled
            )?.id
            : nil
        let anticipatedDisplayIndex = displaySnapshot.firstIndex(id: anticipatedItemID)
        // PC starts moving up to one row 300 ms before the next line. Never
        // skip an intermediate row when several short lines share that window.
        let targetDisplayIndex = anticipatedDisplayIndex.flatMap { index in
            index == activeDisplayIndex + 1 ? index : nil
        } ?? activeDisplayIndex
        let visualCenterIndex = animatedCenterIndex ?? Double(targetDisplayIndex)
        LazyVStack(spacing: 12) {
            if model.lyricsResult.lines.isEmpty {
                if model.status == .loading {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack(spacing: 9) {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                            Text(model.lyricsLoadingText)
                                .font(.pretendard(13, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.78))
                                .lineLimit(2)
                        }
                        LyricsLoadingSkeleton()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                } else if settings.lyricsNotFoundNoticeEnabled {
                    Text(model.lyricsResult.detail)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.white.opacity(0.76))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 8))
                }
            } else {
                let _ = settings.typographyRevision
                let _ = settings.speakerColorRevision
                let typography = settings.typographySettings()
                let speakerColors = settings.speakerColorSettings()
                let pronunciationFill = model.pronunciationFill
                ForEach(EnumeratedRandomAccessCollection(items), id: \.element.id) { displayIndex, item in
                    let itemActive = item.id == activeItemID
                    // Colors stop changing past maximumEffectiveDistance, so farther rows keep
                    // equal inputs and skip re-rendering when the center moves.
                    let displayDistance = min(
                        LyricSpeakerPalette.maximumEffectiveDistance,
                        abs(Double(displayIndex) - visualCenterIndex)
                    )
                    Group {
                        switch item {
                        case .line(let index, let line, _):
                            let visualState = LyricsTimelineDisplayBuilder.playbackVisualState(
                                context: timelineContext,
                                lineIndex: index,
                                positionMs: position,
                                trackDurationMs: model.lyricsDurationMs,
                                autoInstrumentalBreakEnabled: settings.autoInstrumentalBreakEnabled
                            )
                            let lineFill = pronunciationFill.lineFill(line)
                            let followsClock = LyricsTimelineDisplayBuilder.lineFollowsPlaybackClock(
                                line: line,
                                visualState: visualState,
                                syncedLyricsKaraokeAnimation: settings.syncedLyricsKaraokeAnimationEnabled,
                                pronunciationFill: lineFill
                            )
                            PlaybackClockFollower(clock: followsClock ? model.playbackClock : .never) {
                                lineRow(
                                    index: index,
                                    line: line,
                                    context: timelineContext,
                                    activeItemID: activeItemID,
                                    displayDistance: displayDistance,
                                    typography: typography,
                                    speakerColors: speakerColors,
                                    pronunciationFill: pronunciationFill
                                )
                            }
                        case .interlude(let info):
                            // The entry fade reads the clock (LyricsInterludeView).
                            let entering = settings.syncedLyricsKaraokeAnimationEnabled
                                && InterludeTransition.entryOpacity(positionMs: Double(position),
                                                                    startMs: info.startTimeMs, enabled: true) < 1
                            PlaybackClockFollower(clock: entering ? model.playbackClock : .never) {
                                LyricsInterludeView(
                                    info: info,
                                    active: itemActive,
                                    displayDistance: displayDistance,
                                    showLabel: settings.interludeLabelsEnabled,
                                    alignment: settings.lyricsTextAlignment
                                )
                            }
                            .onGeometryChange(for: CGRect.self) { proxy in
                                proxy.frame(in: .named("lyrics-interlude-viewport"))
                            } action: { frame in onInterludeFrame?(item.id, frame) }
                        }
                    }
                    .id(item.id)
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .named(LyricsTravelCascade.coordinateSpace))
                    } action: { frame in
                        travelCascade?.rowFrames[item.id] = frame
                    }
                    .offset(y: cascadeOffset(itemID: item.id, displayIndex: displayIndex,
                                             anchorIndex: targetDisplayIndex, at: frameUptime))
                }
            }
        }
        .coordinateSpace(.named(LyricsTravelCascade.coordinateSpace))
        .onAppear {
            animatedCenterIndex = Double(targetDisplayIndex)
        }
        .onChange(of: targetDisplayIndex) { _, nextIndex in
            let next = Double(nextIndex)
            guard let current = animatedCenterIndex, abs(next - current) <= 3.2 else {
                animatedCenterIndex = next
                return
            }
            withAnimation(
                accessibilityReduceMotion
                    ? nil
                    : LyricsMotion.centering(
                        duration: LyricsMotion.centeringDuration(
                            items: items,
                            targetIndex: nextIndex
                        )
                    )
            ) {
                animatedCenterIndex = next
            }
        }
    }

    private func cascadeOffset(itemID: String, displayIndex: Int, anchorIndex: Int, at uptime: TimeInterval) -> CGFloat {
        guard let travelCascade else { return 0 }
        let offset = travelCascade.offset(itemID: itemID, at: uptime)
#if DEBUG && os(iOS)
        if offset != 0 {
            DebugFrameProbe.shared.recordOffset(relativeIndex: displayIndex - anchorIndex, offset: Double(offset))
        }
#endif
        return offset
    }

    /// A line row with its playback-derived state read when it renders: on every frame while
    /// the row follows the clock, and whenever the list re-renders.
    private func lineRow(
        index: Int,
        line: LyricsLine,
        context: LyricsTimelineContext,
        activeItemID: String?,
        displayDistance: Double,
        typography: AppSettings.TypographySettings,
        speakerColors: AppSettings.SpeakerColorSettings,
        pronunciationFill: PronunciationFirst.Fill
    ) -> some View {
        let visualState = LyricsTimelineDisplayBuilder.playbackVisualState(
            context: context,
            lineIndex: index,
            positionMs: model.adjustedPositionMs,
            trackDurationMs: model.lyricsDurationMs,
            autoInstrumentalBreakEnabled: settings.autoInstrumentalBreakEnabled
        )
        let lineActive = visualState.highlighted
            || (activeItemID == nil && index == model.activeLineIndex)
        let originalText = model.displayText(for: line)
        return LyricsLineView(
            lineIndex: index,
            line: line,
            originalText: originalText,
            culturalAnnotations: settings.culturalAnnotationsEnabled
                ? model.culturalAnnotations(
                    forLine: index,
                    text: originalText
                )
                : [],
            active: lineActive,
            animationActive: visualState.animating,
            completedColorOpacity: visualState.completedColorOpacity,
            displayDistance: displayDistance,
            progress: lineActive ? model.progress(for: line) : 0,
            positionMs: visualState.renderPositionMs,
            continuousPositionMs: visualState.animating ? model.adjustedContinuousPositionMs : nil,
            alignment: settings.lyricsTextAlignment,
            pronunciationLoading: model.lyricsSupplementPronunciationLoading,
            translationLoading: model.translationLoading(line: index),
            translatedVoices: model.translatedVoices?[index],
            typography: typography,
            speakerColors: speakerColors,
            pronunciationFill: pronunciationFill.lineFill(line),
            onSeek: { model.seek(toLyricsTimeMs: $0) }
        )
        .equatable()
    }
}

private struct LyricsProviderAttribution: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    var includesSyncContributors = false

    private static let visibleProviderIds: Set<String> = ["lrclib", "open-lyrics", "lyricsplus", "unison"]

    @ViewBuilder
    var body: some View {
        if !providerName.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(settings.t("section.lyrics_providers"))
                    .font(.pretendard(9, weight: .bold))
                    .tracking(1.1)
                    .textCase(.uppercase)
                    .foregroundStyle(.white.opacity(0.12))
                Text(providerName)
                    .font(.pretendard(11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.20))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                if includesSyncContributors, !model.baseLyricsResult.contributors.isEmpty {
                    Text("•")
                        .font(.pretendard(9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.12))
                    LyricsContributorCredit(
                        contributors: model.baseLyricsResult.contributors,
                        subdued: true,
                        interactive: false
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, 26)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .allowsHitTesting(false)
            .accessibilityElement(children: .combine)
        }
    }

    private var providerName: String {
        guard model.status == .loaded,
              !model.baseLyricsResult.lines.isEmpty else {
            return ""
        }
        let providerId = model.baseLyricsResult.providerId.trimmed.lowercased()
        if Self.visibleProviderIds.contains(providerId) {
            return providerId
        }

        let providerTokens = model.baseLyricsResult.providerLabel
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
        let legacyProviderIds = Set(providerTokens.filter(Self.visibleProviderIds.contains))
        return legacyProviderIds.count == 1 ? legacyProviderIds.first ?? "" : ""
    }
}

/// Geometry is sampled without publishing changes on every scroll/display frame.
private final class InterludeFrameStore {
    var id = ""
    var frame = CGRect.zero
}

private struct InterludeExitOverlay<Content: View>: View {
    let startedAt: TimeInterval
    @ViewBuilder var content: () -> Content

    var body: some View {
        TimelineView(.animation) { timeline in
            let appearance = InterludeTransition.exitAppearance(elapsed: timeline.date.timeIntervalSinceReferenceDate - startedAt)
            content()
                .opacity(appearance.opacity)
                .scaleEffect(appearance.scale)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct LyricsTimelineScrollView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @State private var autoScrollPaused = false
    @State private var lastScrolledTargetID: String?
    @State private var autoScrollResumeTask: Task<Void, Never>?
    @State private var travelCascade = LyricsTravelCascade()
    @State private var interludeFrameStore = InterludeFrameStore()
    @State private var interludeTransition = InterludeTransition()
    @State private var outgoingInterludeFrame = CGRect.zero

    var topPadding: CGFloat = 0
    var bottomPadding: CGFloat = 0
    var horizontalPadding: CGFloat = 0
    var trailingPadding: CGFloat = 0
    var centerAnchorY: CGFloat = 0.5
    var centerEmptyContent = false

    private static let manualScrollHoldSeconds: TimeInterval = 4.0

    /// The scroll target and interlude state follow LyricsDisplayClock.
    var body: some View {
        LyricsDisplayReader(clock: model.lyricsDisplay) {
            scrollContent
        }
    }

    @ViewBuilder
    private var scrollContent: some View {
#if DEBUG && os(iOS)
        let _ = debugProbeCount(.scrollBody)
#endif
        let targetID = activeTargetID
        GeometryReader { geometry in
            if shouldCenterEmptyContent {
                LyricsTimelineView()
                    .padding(.top, topPadding)
                    .padding(.bottom, bottomPadding)
                    .padding(.leading, horizontalPadding)
                    .padding(.trailing, max(horizontalPadding, trailingPadding))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: geometry.size.width)
                    .position(
                        x: geometry.size.width * 0.5,
                        y: geometry.size.height * min(1, max(0, centerAnchorY))
                    )
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            if hasScrollableLyrics {
                                Color.clear
                                    .frame(height: topEdgeInset(for: geometry.size.height))
                            }
                            LyricsTimelineView(travelCascade: travelCascade, onInterludeFrame: { id, frame in
                                interludeFrameStore.id = id
                                interludeFrameStore.frame = frame
                            })
                                .padding(.top, topPadding)
                                .padding(.bottom, bottomPadding)
                                .padding(.leading, horizontalPadding)
                                .padding(.trailing, max(horizontalPadding, trailingPadding))
                            if hasScrollableLyrics {
                                Color.clear
                                    .frame(height: bottomEdgeInset(for: geometry.size.height))
                            }
                        }
                    }
                    .mask {
                        if hasScrollableLyrics {
                            LyricsTimelineEdgeFadeMask(height: geometry.size.height)
                        } else {
                            Rectangle().fill(.white)
                        }
                    }
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 8)
                            .onChanged { _ in
                                pauseAutoScroll()
                            }
                            .onEnded { _ in
                                pauseAutoScroll()
                            }
                    )
                    .onAppear {
                        scrollToTarget(targetID, proxy: proxy, animated: false, force: true)
                    }
                    .onChange(of: targetID) { _, nextID in
                        if nextID == nil {
                            lastScrolledTargetID = nil
                        }
                        guard !autoScrollPaused else { return }
                        scrollToTarget(nextID, proxy: proxy, animated: true)
                    }
                    .onChange(of: autoScrollPaused) { _, paused in
                        guard !paused else { return }
                        scrollToTarget(activeTargetID, proxy: proxy, animated: true, force: true)
                    }
                    .onChange(of: model.lyricsFocusRequestRevision) { _, _ in
                        autoScrollResumeTask?.cancel()
                        autoScrollResumeTask = nil
                        autoScrollPaused = false
                        scrollToTarget(activeTargetID, proxy: proxy, animated: true, force: true)
                    }
                    .onChange(of: model.lyricsSupplementLayoutRevision) { _, _ in
                        guard !autoScrollPaused else { return }
                        scrollToTarget(activeTargetID, proxy: proxy, animated: false, force: true)
                    }
                    .onDisappear {
                        autoScrollResumeTask?.cancel()
                        autoScrollResumeTask = nil
                    }
                }
            }
        }
        .coordinateSpace(name: "lyrics-interlude-viewport")
        .overlay(alignment: .topLeading) {
            if let outgoing = interludeTransition.outgoing, !outgoingInterludeFrame.isEmpty {
                InterludeExitOverlay(startedAt: outgoing.startedAt) {
                    LyricsInterludeView(
                        info: .init(startTimeMs: outgoing.segment.startMs, endTimeMs: outgoing.segment.endMs, kind: outgoing.segment.kind, automatic: outgoing.segment.automatic),
                        active: true, displayDistance: 0, showLabel: settings.interludeLabelsEnabled, alignment: settings.lyricsTextAlignment,
                        isExitOverlay: true
                    )
                }
                .frame(width: outgoingInterludeFrame.width, height: outgoingInterludeFrame.height)
                .position(x: outgoingInterludeFrame.midX, y: outgoingInterludeFrame.midY)
            }
        }
        .clipped()
        .task(id: interludeTransition.outgoing) {
            guard let outgoing = interludeTransition.outgoing else { return }
            try? await Task.sleep(for: .seconds(InterludeTransition.exitSeconds))
            guard !Task.isCancelled, interludeTransition.outgoing == outgoing else { return }
            interludeTransition.outgoing = nil
        }
        .onChange(of: activeInterlude, initial: true) { _, next in updateInterlude(next) }
        .onChange(of: model.currentTrackKey) { _, _ in updateInterlude(activeInterlude) }
        .onChange(of: model.lyricsResult.lines) { _, _ in interludeTransition = InterludeTransition(); updateInterlude(activeInterlude) }
        .onChange(of: smoothInterludeMotion) { _, _ in updateInterlude(activeInterlude) }
        .onDisappear { interludeTransition = InterludeTransition() }
    }

    private var smoothInterludeMotion: Bool {
        settings.syncedLyricsKaraokeAnimationEnabled && !accessibilityReduceMotion
    }

    private var activeInterlude: InterludeTransition.Segment? {
        guard let item = LyricsTimelineDisplayBuilder.previewItem(context: model.timelineContext, positionMs: model.adjustedPositionMs,
                  trackDurationMs: model.lyricsDurationMs, autoInstrumentalBreakEnabled: settings.autoInstrumentalBreakEnabled),
              case .interlude(let info) = item else { return nil }
        return .init(id: item.id, startMs: info.startTimeMs, endMs: info.endTimeMs, kind: info.kind, automatic: info.automatic)
    }

    private func updateInterlude(_ next: InterludeTransition.Segment?) {
        let previous = interludeTransition.active
        let frame = interludeFrameStore.frame
        let frameID = interludeFrameStore.id
        interludeTransition.update(next: next, positionMs: model.adjustedPositionMs, now: Date().timeIntervalSinceReferenceDate,
                                  scope: model.currentTrackKey, enabled: smoothInterludeMotion)
        if let outgoing = interludeTransition.outgoing, outgoing.segment == previous {
            outgoingInterludeFrame = frameID == outgoing.segment.id ? frame : .zero
        }
    }

    private var hasScrollableLyrics: Bool {
        !model.lyricsResult.lines.isEmpty
    }

    private var shouldCenterEmptyContent: Bool {
        !hasScrollableLyrics && (centerEmptyContent || model.status == .loading)
    }

    private var activeTargetID: String? {
        let currentTargetID = LyricsTimelineDisplayBuilder.scrollTargetID(
            context: model.timelineContext,
            positionMs: model.adjustedPositionMs,
            trackDurationMs: model.lyricsDurationMs,
            autoInstrumentalBreakEnabled: settings.autoInstrumentalBreakEnabled,
            vocalPartAnchorsEnabled: !settings.karaokeDataAsLineSynced
        )
        guard !accessibilityReduceMotion,
              settings.syncedLyricsKaraokeAnimationEnabled,
              let currentItem = LyricsTimelineDisplayBuilder.previewItem(
                context: model.timelineContext,
                positionMs: model.adjustedPositionMs,
                trackDurationMs: model.lyricsDurationMs,
                autoInstrumentalBreakEnabled: settings.autoInstrumentalBreakEnabled
              ),
              let advancedItem = LyricsTimelineDisplayBuilder.previewItem(
                context: model.timelineContext,
                positionMs: model.adjustedPositionMs + 300,
                trackDurationMs: model.lyricsDurationMs,
                autoInstrumentalBreakEnabled: settings.autoInstrumentalBreakEnabled
              ),
              currentItem.id != advancedItem.id else {
            return currentTargetID
        }
        let displaySnapshot = LyricsTimelineDisplayBuilder.displaySnapshot(
            context: model.timelineContext,
            positionMs: model.adjustedPositionMs,
            trackDurationMs: model.lyricsDurationMs,
            autoInstrumentalBreakEnabled: settings.autoInstrumentalBreakEnabled
        )
        guard let currentIndex = displaySnapshot.firstIndex(id: currentItem.id),
              let advancedIndex = displaySnapshot.firstIndex(id: advancedItem.id),
              advancedIndex == currentIndex + 1 else {
            return currentTargetID
        }
        // Pre-center at most one row so very short lyrics cannot skip an
        // intermediate line inside the look-ahead window.
        return advancedItem.id
    }

    private func topEdgeInset(for height: CGFloat) -> CGFloat {
        max(24, height * min(1, max(0, centerAnchorY)))
    }

    private func bottomEdgeInset(for height: CGFloat) -> CGFloat {
        max(24, height * (1 - min(1, max(0, centerAnchorY))))
    }

    private func pauseAutoScroll() {
        autoScrollPaused = true
        autoScrollResumeTask?.cancel()
        autoScrollResumeTask = Task { @MainActor in
            try? await Task.sleep(
                nanoseconds: UInt64(Self.manualScrollHoldSeconds * 1_000_000_000)
            )
            guard !Task.isCancelled else { return }
            autoScrollResumeTask = nil
            autoScrollPaused = false
        }
    }

    private func scrollToTarget(_ targetID: String?, proxy: ScrollViewProxy, animated: Bool, force: Bool = false) {
        guard let targetID else { return }
        guard force || lastScrolledTargetID != targetID else { return }
        let previousTargetID = lastScrolledTargetID
        lastScrolledTargetID = targetID
#if DEBUG && os(iOS)
        DebugFrameProbe.shared.recordEvent("travel", ["target": targetID, "animated": animated, "force": force])
#endif
        let anchorY = min(1, max(0, centerAnchorY))
        let action = {
            proxy.scrollTo(
                targetID,
                anchor: UnitPoint(x: 0.5, y: anchorY)
            )
        }
        guard animated && !accessibilityReduceMotion else {
            action()
            return
        }
        let displaySnapshot = LyricsTimelineDisplayBuilder.displaySnapshot(
            context: model.timelineContext,
            positionMs: model.adjustedPositionMs,
            trackDurationMs: model.lyricsDurationMs,
            autoInstrumentalBreakEnabled: settings.autoInstrumentalBreakEnabled
        )
        let targetIndex = displaySnapshot.firstIndex(id: targetID)
        let windowMs = targetIndex.flatMap {
            LyricsTravelMotion.windowMs(items: displaySnapshot.items, targetIndex: $0)
        }
        // A line that is replaced within 80ms moves without travel, like the PC renderer.
        guard !LyricsTravelMotion.skipsMotion(windowMs: windowMs) else {
            action()
            return
        }
        let timing = LyricsTravelMotion.timing(windowMs: windowMs)
        // Only a one-row advance cascades. Seeks, jumps, focus requests and manual-scroll
        // returns (force) move every row together on the scroll alone.
        if !force, let previousTargetID, let targetIndex,
           displaySnapshot.firstIndex(id: previousTargetID) == targetIndex - 1,
           let distance = travelCascade.anchorDistance(from: previousTargetID, to: targetID, anchorY: anchorY),
           distance > 0.5 {
            let startUptime = model.playbackFrameUptime
            travelCascade.begin(
                startUptime: startUptime,
                distance: distance,
                timing: timing,
                rowsBelow: displaySnapshot.items.dropFirst(targetIndex + 1).prefix(32).map(\.id)
            )
            model.keepLyricsFramesUpdating(until: startUptime + timing.totalMs / 1_000)
        }
        // ScrollView honors SwiftUI's built-in springs (not CustomAnimation) for scrollTo.
        // bounce 0 is the same critically damped curve (omega = k / duration); a retargeted
        // scroll keeps its velocity.
        withAnimation(.spring(duration: LyricsTravelMotion.springResponseSeconds(timing), bounce: 0), action)
    }
}

extension LyricsTravelMotion {
    /// Time from this row's travel to the next row's (the same window LyricsMotion uses).
    static func windowMs(items: [LyricsTimelineDisplayItem], targetIndex: Int) -> Double? {
        guard items.indices.contains(targetIndex) else { return nil }
        let targetStart = items[targetIndex].startTimeMs
        guard let nextStart = items.dropFirst(targetIndex + 1)
            .lazy
            .map(\.startTimeMs)
            .first(where: { $0 > targetStart }) else {
            return nil
        }
        return Double(nextStart - targetStart)
    }
}

/// The lyric scroll carries every row on the travel spring. A row below the anchor adds
/// distance * (p(t) - p(t - delay)), so it replays the anchor's travel 'delay' later and ends at
/// exactly zero offset; overlapping travels add up. Plain reference type: rows read it while
/// the playback clock repaints them, so it never invalidates a view by itself.
final class LyricsTravelCascade {
    static let coordinateSpace = "ivlyrics-lyrics-travel"

    private struct Travel {
        var startUptime: TimeInterval
        var distance: Double
        var durationMs: Double
        var endMs: Double
        var delays: [String: Double]
    }

    private var travels: [Travel] = []
    /// Row layout frames in the scroll content; scrolling and cascade offsets do not change them.
    var rowFrames: [String: CGRect] = [:]

    /// Content-offset change of scrollTo(_:anchor:) from one row to the next.
    func anchorDistance(from previousID: String, to targetID: String, anchorY: CGFloat) -> Double? {
        guard let from = rowFrames[previousID], let to = rowFrames[targetID] else { return nil }
        return Double((to.minY + to.height * anchorY) - (from.minY + from.height * anchorY))
    }

    func begin(startUptime: TimeInterval, distance: Double, timing: LyricsTravelMotion.Timing, rowsBelow: [String]) {
        travels.removeAll { (startUptime - $0.startUptime) * 1_000 >= $0.endMs }
        var delays: [String: Double] = [:]
        for (offset, id) in rowsBelow.enumerated() {
            delays[id] = LyricsTravelMotion.delayMs(rowsBelowAnchor: offset + 1, timing: timing)
        }
        travels.append(Travel(startUptime: startUptime, distance: distance, durationMs: timing.durationMs,
                              endMs: timing.totalMs, delays: delays))
    }

    func offset(itemID: String, at uptime: TimeInterval) -> CGFloat {
        guard !travels.isEmpty else { return 0 }
        var total = 0.0
        for travel in travels {
            guard let delay = travel.delays[itemID], delay > 0 else { continue }
            let elapsed = (uptime - travel.startUptime) * 1_000
            guard elapsed > 0, elapsed < travel.durationMs + delay else { continue }
            total += travel.distance * (LyricsTravelMotion.progress(elapsed / travel.durationMs)
                - LyricsTravelMotion.progress((elapsed - delay) / travel.durationMs))
        }
        return CGFloat(total)
    }
}

private enum LyricsMotion {
    static let defaultCenteringDuration = 0.30
    private static let defaultCenteringBudget = 0.412
    private static let minimumCenteringBudget = 0.08
    private static let settleReserveSeconds = 0.024

    // Keep the mobile hand-off on the same symmetric S-curve and adaptive
    // short-line duration as PC.
    static func centering(duration: Double = defaultCenteringDuration) -> Animation {
        .timingCurve(0.42, 0, 0.58, 1, duration: duration)
    }

    static func centeringDuration(
        items: [LyricsTimelineDisplayItem],
        targetIndex: Int
    ) -> Double {
        guard items.indices.contains(targetIndex) else {
            return defaultCenteringDuration
        }
        let targetStart = items[targetIndex].startTimeMs
        guard let nextStart = items.dropFirst(targetIndex + 1)
            .lazy
            .map(\.startTimeMs)
            .first(where: { $0 > targetStart }) else {
            return defaultCenteringDuration
        }
        let available = max(
            minimumCenteringBudget,
            Double(nextStart - targetStart) / 1_000 - settleReserveSeconds
        )
        let timingScale = min(1, available / defaultCenteringBudget)
        return max(0.001, defaultCenteringDuration * timingScale)
    }
}

private struct LyricsTimelineEdgeFadeMask: View {
    var height: CGFloat

    var body: some View {
        let topFadeHeight = min(height * 0.28, 150)
        let bottomFadeHeight = min(34, height * 0.12)
        let centerHeight = max(0, height - topFadeHeight - bottomFadeHeight)
        VStack(spacing: 0) {
            LinearGradient(
                colors: [.clear, .black],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: max(0, topFadeHeight))

            Rectangle()
                .fill(.black)
                .frame(height: centerHeight)

            LinearGradient(
                colors: [.black, .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: max(0, bottomFadeHeight))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

enum LyricsTimelineDisplayItem: Identifiable {
    case line(index: Int, line: LyricsLine, id: String)
    case interlude(InterludeInfo)

    var id: String {
        switch self {
        case .line(_, _, let id):
            return id
        case .interlude(let info):
            return "interlude-\(info.kind)-\(info.startTimeMs)-\(info.endTimeMs)"
        }
    }

    var startTimeMs: Int64 {
        switch self {
        case .line(_, let line, _):
            return line.startTimeMs
        case .interlude(let info):
            return info.startTimeMs
        }
    }
}

struct InterludeInfo {
    var startTimeMs: Int64
    var endTimeMs: Int64
    var kind: String
    var automatic: Bool
}

/// Item membership and first-occurrence indices share the same interval cache.
/// Duplicate IDs retain firstIndex semantics instead of replacing earlier rows.
final class LyricsTimelineDisplaySnapshot {
    let items: [LyricsTimelineDisplayItem]
    private let indicesByID: [String: Int]
    private let indicesByLine: [Int: Int]

    init(items: [LyricsTimelineDisplayItem]) {
        self.items = items
        var ids: [String: Int] = [:]
        var lines: [Int: Int] = [:]
        ids.reserveCapacity(items.count)
        lines.reserveCapacity(items.count)
        for (index, item) in items.enumerated() {
            let id = item.id
            if ids[id] == nil { ids[id] = index }
            if case .line(let sourceIndex, _, _) = item, lines[sourceIndex] == nil {
                lines[sourceIndex] = index
            }
        }
        indicesByID = ids
        indicesByLine = lines
    }

    func firstIndex(id: String?) -> Int? { id.flatMap { indicesByID[$0] } }
    func firstIndex(lineIndex: Int) -> Int? { indicesByLine[lineIndex] }
}

struct LyricsTimelineContext {
    let lines: [LyricsLine]
    let lineIDs: [String]
    let isMarker: [Bool]
    let markerIndices: [Int]
    let firstUntimedLineIndex: Int?
    let firstRenderableLineIndex: Int?
    let nonMarkerLineCount: Int
    let lastLyricEndTimes: [Int64]?
    let markerInterludeInfos: [InterludeInfo?]
    let baseItems: [LyricsTimelineDisplayItem]
    let baseSnapshot: LyricsTimelineDisplaySnapshot
    let itemQueries: TimelineIntervalCache<LyricsTimelineDisplaySnapshot>
    let previewQueries: TimelineIntervalCache<LyricsTimelineDisplayItem?>
    let activeLineQueries: TimelineIntervalCache<[Int]>
    let precedingLyricEndTimes: [Int64]

    var cachesLyricEndTimes: Bool { lastLyricEndTimes != nil }

    init(lines: [LyricsLine], cacheLyricEndTimes: Bool = true) {
        self.lines = lines
        let lineIDs = lines.enumerated().map {
            LyricsTimelineDisplayBuilder.lineID(index: $0.offset, line: $0.element)
        }
        self.lineIDs = lineIDs
        var isMarker: [Bool] = []
        isMarker.reserveCapacity(lines.count)
        var markerIndices: [Int] = []
        var firstUntimedLineIndex: Int?
        var firstRenderableLineIndex: Int?
        var nonMarkerLineCount = 0
        for index in lines.indices {
            let line = lines[index]
            let marker = LyricsTimelineDisplayBuilder.isInterludeMarkerText(
                LyricsTimelineDisplayBuilder.candidateText(line)
            )
            isMarker.append(marker)
            if marker {
                markerIndices.append(index)
            } else {
                nonMarkerLineCount += 1
                if line.isTimed {
                    if firstRenderableLineIndex == nil {
                        firstRenderableLineIndex = index
                    }
                } else if firstUntimedLineIndex == nil {
                    firstUntimedLineIndex = index
                }
            }
        }
        self.isMarker = isMarker
        self.markerIndices = markerIndices
        self.firstUntimedLineIndex = firstUntimedLineIndex
        self.firstRenderableLineIndex = firstRenderableLineIndex
        self.nonMarkerLineCount = nonMarkerLineCount
        lastLyricEndTimes = cacheLyricEndTimes
            ? lines.map(LyricsTimelineDisplayBuilder.lastLyricEndTime)
            : nil
        var precedingEnd: Int64 = -1
        precedingLyricEndTimes = lines.indices.map { index in
            if !isMarker[index] {
                precedingEnd = max(precedingEnd, LyricsTimelineDisplayBuilder.lastLyricEndTime(lines[index]))
            }
            return precedingEnd
        }
        let markerInterludeInfos = LyricsTimelineDisplayBuilder.markerInterludeInfos(
            lines: lines,
            isMarker: isMarker,
            markerIndices: markerIndices
        )
        self.markerInterludeInfos = markerInterludeInfos
        var baseItems: [LyricsTimelineDisplayItem] = []
        let capacity = nonMarkerLineCount
        baseItems.reserveCapacity(capacity == Int.max ? capacity : capacity + 1)
        for index in lines.indices where !isMarker[index] || markerInterludeInfos[index] == nil {
            baseItems.append(.line(index: index, line: lines[index], id: lineIDs[index]))
        }
        if baseItems.isEmpty, let first = lines.first {
            baseItems.append(.line(index: 0, line: first, id: lineIDs[0]))
        }
        self.baseItems = baseItems
        baseSnapshot = LyricsTimelineDisplaySnapshot(items: baseItems)
        let boundaries = LyricsTimelineDisplayBuilder.queryBoundaries(
            lines: lines, markers: markerInterludeInfos, lyricEndTimes: lastLyricEndTimes
        )
        itemQueries = TimelineIntervalCache(boundaries: boundaries)
        previewQueries = TimelineIntervalCache(boundaries: boundaries)
        activeLineQueries = TimelineIntervalCache(boundaries: boundaries)
    }
}

struct LyricsLinePlaybackVisualState {
    static let inactive = LyricsLinePlaybackVisualState(
        highlighted: false,
        animating: false,
        completedColorOpacity: 0,
        renderPositionMs: 0
    )

    var highlighted: Bool
    var animating: Bool
    var completedColorOpacity: CGFloat
    var renderPositionMs: Int64
}

enum LyricsTimelineDisplayBuilder {
    private static let interludeMinDurationMs: Int64 = 500
    private static let trailingInterludeDelayMs: Int64 = 3_500
    private static let vocalPartCenterThreshold = 4
    private static let displayWhitespace = CharacterSet.whitespacesAndNewlines
    private static let karaokeReleaseWindowMs: Int64 = 820
    private static let karaokeCompletionPositionOffsetMs: Int64 = 900
    private static let completedColorFadeMs: Int64 = 520

    // A scroll anchor is one line; the set of singing rows can contain several.
    // Keep the original source order and individual end times in compact previews.
    static func activeLineIndices(context: LyricsTimelineContext, positionMs: Int64) -> [Int] {
        context.activeLineQueries.value(position: positionMs, duration: 0, automaticInterludes: false) {
            context.lines.indices.filter { index in
                let line = context.lines[index]
                let end = context.lastLyricEndTimes?[index] ?? lastLyricEndTime(line)
                return !context.isMarker[index] && line.isTimed
                    && positionMs >= line.startTimeMs && positionMs < max(line.endTimeMs, end)
            }
        }
    }

    static func lineID(index: Int, line: LyricsLine) -> String {
        "line-\(index)-\(line.id)"
    }

    static func vocalPartTargetID(lineIndex: Int, line: LyricsLine, partIndex: Int) -> String {
        "\(lineID(index: lineIndex, line: line))-part-\(partIndex)"
    }

    static func orderedVocalParts(_ parts: [LyricsLine.VocalPart]) -> [LyricsLine.VocalPart] {
        var sawNonLead = false
        for part in parts {
            if part.role == "lead" {
                if !sawNonLead { continue }

                var result: [LyricsLine.VocalPart] = []
                result.reserveCapacity(parts.count)
                for part in parts where part.role == "lead" {
                    result.append(part)
                }
                for part in parts where part.role != "lead" {
                    result.append(part)
                }
                return result
            }
            sawNonLead = true
        }

        return parts
    }

    static func vocalPartDisplayText(_ part: LyricsLine.VocalPart) -> String {
        for scalar in part.text.unicodeScalars where !displayWhitespace.contains(scalar) {
            return part.text
        }
        var text = ""
        for syllable in part.syllables {
            text.append(syllable.text)
        }
        return text
    }

    static func displayableVocalParts(_ parts: [LyricsLine.VocalPart]) -> [LyricsLine.VocalPart] {
        for part in parts where vocalPartDisplayText(part).trimmed.isEmpty {
            return parts.filter { !vocalPartDisplayText($0).trimmed.isEmpty }
        }
        return parts
    }

    static func shouldUseVocalPartSupplements(_ line: LyricsLine) -> Bool {
        let parts = orderedVocalParts(line.vocalParts)
        return shouldUseVocalPartSupplements(orderedParts: parts)
    }

    static func shouldUseVocalPartSupplements(orderedParts parts: [LyricsLine.VocalPart]) -> Bool {
        return hasVocalPartSupplements(parts) || displayableVocalPartCount(parts) > 1
    }

    static func supplementPlaceholderText(_ line: LyricsLine) -> String {
        let text = line.text.trimmed
        if !text.isEmpty { return text }
        let orderedParts = orderedVocalParts(line.vocalParts)
        if orderedParts.isEmpty { return " " }
        var parts: [String] = []
        parts.reserveCapacity(orderedParts.count)
        for part in orderedParts {
            let value = supplementPlaceholderText(part).trimmed
            if !value.isEmpty { parts.append(value) }
        }
        return parts.isEmpty ? " " : parts.joined(separator: " ")
    }

    static func supplementPlaceholderText(_ part: LyricsLine.VocalPart) -> String {
        let text = vocalPartDisplayText(part).trimmed
        return text.isEmpty ? " " : text
    }

    static func items(
        lines: [LyricsLine],
        positionMs: Int64,
        trackDurationMs: Int64,
        autoInstrumentalBreakEnabled: Bool
    ) -> [LyricsTimelineDisplayItem] {
        items(
            context: LyricsTimelineContext(
                lines: lines,
                cacheLyricEndTimes: autoInstrumentalBreakEnabled
            ),
            positionMs: positionMs,
            trackDurationMs: trackDurationMs,
            autoInstrumentalBreakEnabled: autoInstrumentalBreakEnabled
        )
    }

    static func items(
        context: LyricsTimelineContext,
        positionMs: Int64,
        trackDurationMs: Int64,
        autoInstrumentalBreakEnabled: Bool
    ) -> [LyricsTimelineDisplayItem] {
        displaySnapshot(context: context, positionMs: positionMs, trackDurationMs: trackDurationMs,
                        autoInstrumentalBreakEnabled: autoInstrumentalBreakEnabled).items
    }

    static func displaySnapshot(
        context: LyricsTimelineContext,
        positionMs: Int64,
        trackDurationMs: Int64,
        autoInstrumentalBreakEnabled: Bool
    ) -> LyricsTimelineDisplaySnapshot {
        context.itemQueries.value(position: positionMs, duration: trackDurationMs,
                                  automaticInterludes: autoInstrumentalBreakEnabled) {
            guard !context.lines.isEmpty else { return context.baseSnapshot }
            guard hasActiveInterlude(context: context, positionMs: positionMs, trackDurationMs: trackDurationMs,
                                    autoInstrumentalBreakEnabled: autoInstrumentalBreakEnabled) else {
                return context.baseSnapshot
            }
            return LyricsTimelineDisplaySnapshot(items: uncachedItems(
                context: context, positionMs: positionMs, trackDurationMs: trackDurationMs,
                autoInstrumentalBreakEnabled: autoInstrumentalBreakEnabled))
        }
    }

    fileprivate static func uncachedItems(
        context: LyricsTimelineContext,
        positionMs: Int64,
        trackDurationMs: Int64,
        autoInstrumentalBreakEnabled: Bool
    ) -> [LyricsTimelineDisplayItem] {
        let lines = context.lines
        guard !lines.isEmpty else { return [] }
        guard hasActiveInterlude(
            context: context,
            positionMs: positionMs,
            trackDurationMs: trackDurationMs,
            autoInstrumentalBreakEnabled: autoInstrumentalBreakEnabled
        ) else {
            return context.baseItems
        }
        var result: [LyricsTimelineDisplayItem] = []
        let count = lines.count
        let capacity = context.nonMarkerLineCount
        result.reserveCapacity(capacity == Int.max ? capacity : capacity + 1)
        for index in lines.indices {
            let line = lines[index]
            let marker = markerInterludeInfo(context: context, line: line, index: index, count: count)
            if let marker,
               contains(marker, positionMs),
               !hasOverlap(result, marker) {
                result.append(.interlude(marker))
            } else if marker == nil {
                result.append(.line(index: index, line: line, id: context.lineIDs[index]))
            }

            if let trailing = trailingInterludeInfo(
                context: context,
                line: line,
                index: index,
                count: count,
                positionMs: positionMs,
                trackDurationMs: trackDurationMs,
                autoInstrumentalBreakEnabled: autoInstrumentalBreakEnabled
            ), !hasOverlap(result, trailing) {
                result.append(.interlude(trailing))
            }
        }
        if result.isEmpty, let first = lines.first {
            result.append(.line(index: 0, line: first, id: context.lineIDs[0]))
        }
        return result
    }

    static func previewItem(
        lines: [LyricsLine],
        positionMs: Int64,
        trackDurationMs: Int64,
        autoInstrumentalBreakEnabled: Bool
    ) -> LyricsTimelineDisplayItem? {
        previewItem(
            context: LyricsTimelineContext(
                lines: lines,
                cacheLyricEndTimes: autoInstrumentalBreakEnabled
            ),
            positionMs: positionMs,
            trackDurationMs: trackDurationMs,
            autoInstrumentalBreakEnabled: autoInstrumentalBreakEnabled
        )
    }

    static func previewItem(
        context: LyricsTimelineContext,
        positionMs: Int64,
        trackDurationMs: Int64,
        autoInstrumentalBreakEnabled: Bool
    ) -> LyricsTimelineDisplayItem? {
        context.previewQueries.value(position: positionMs, duration: trackDurationMs,
                                     automaticInterludes: autoInstrumentalBreakEnabled) {
            uncachedPreviewItem(context: context, positionMs: positionMs, trackDurationMs: trackDurationMs,
                                autoInstrumentalBreakEnabled: autoInstrumentalBreakEnabled)
        }
    }

    fileprivate static func uncachedPreviewItem(
        context: LyricsTimelineContext,
        positionMs: Int64,
        trackDurationMs: Int64,
        autoInstrumentalBreakEnabled: Bool
    ) -> LyricsTimelineDisplayItem? {
        let lines = context.lines
        guard !lines.isEmpty else { return nil }
        let count = lines.count
        for index in context.markerIndices {
            let line = lines[index]
            if let marker = markerInterludeInfo(context: context, line: line, index: index, count: count),
               contains(marker, positionMs) {
                return .interlude(marker)
            }
        }

        if let index = context.firstUntimedLineIndex {
            return .line(index: index, line: lines[index], id: context.lineIDs[index])
        }

        var fallbackIndex = -1
        for index in lines.indices {
            let line = lines[index]
            guard line.isTimed, !context.isMarker[index] else { continue }
            if positionMs >= line.startTimeMs {
                // Anchor to the latest start. A previous line can remain
                // highlighted while its timed content finishes, but it must not
                // block the following line from becoming the center row.
                fallbackIndex = index
            }
        }

        if let prelude = previewPreludeInfo(context: context, positionMs: positionMs) {
            return .interlude(prelude)
        }

        if let trailing = previewTrailingInterludeInfo(
            context: context,
            positionMs: positionMs,
            trackDurationMs: trackDurationMs,
            autoInstrumentalBreakEnabled: autoInstrumentalBreakEnabled
        ) {
            return .interlude(trailing)
        }

        guard fallbackIndex >= 0 else { return nil }
        return .line(index: fallbackIndex, line: lines[fallbackIndex], id: context.lineIDs[fallbackIndex])
    }

    static func playbackVisualState(
        context: LyricsTimelineContext,
        lineIndex: Int,
        positionMs: Int64,
        trackDurationMs: Int64,
        autoInstrumentalBreakEnabled: Bool
    ) -> LyricsLinePlaybackVisualState {
        guard context.lines.indices.contains(lineIndex),
              !context.isMarker[lineIndex] else {
            return .inactive
        }
        let line = context.lines[lineIndex]
        guard line.isTimed, positionMs >= line.startTimeMs else {
            return .inactive
        }
        let cachedEnd = context.lastLyricEndTimes?[lineIndex] ?? lastLyricEndTime(line)
        let contentEndTimeMs = max(line.endTimeMs, cachedEnd, line.startTimeMs)
        let nextStartTimeMs = nextRenderableLineStartAfter(context: context, index: lineIndex)
        var holdEndTimeMs = nextStartTimeMs > line.startTimeMs
            ? max(contentEndTimeMs, nextStartTimeMs)
            : contentEndTimeMs
        if let trailing = trailingInterludeInfo(
            context: context,
            line: line,
            index: lineIndex,
            count: context.lines.count,
            positionMs: positionMs,
            trackDurationMs: trackDurationMs,
            autoInstrumentalBreakEnabled: autoInstrumentalBreakEnabled
        ), contains(trailing, positionMs) {
            holdEndTimeMs = min(holdEndTimeMs, trailing.startTimeMs)
        }
        let highlighted = positionMs < holdEndTimeMs
        let animating = positionMs < contentEndTimeMs + karaokeReleaseWindowMs
        let completedColorOpacity: CGFloat
        if highlighted {
            completedColorOpacity = 1
        } else {
            completedColorOpacity = 1 - min(
                1,
                max(0, CGFloat(positionMs - holdEndTimeMs) / CGFloat(completedColorFadeMs))
            )
        }
        let renderPositionMs = animating
            ? positionMs
            : contentEndTimeMs + karaokeCompletionPositionOffsetMs
        return LyricsLinePlaybackVisualState(
            highlighted: highlighted,
            animating: animating,
            completedColorOpacity: completedColorOpacity,
            renderPositionMs: renderPositionMs
        )
    }

    static func scrollTargetID(
        lines: [LyricsLine],
        positionMs: Int64,
        trackDurationMs: Int64,
        autoInstrumentalBreakEnabled: Bool,
        vocalPartAnchorsEnabled: Bool
    ) -> String? {
        scrollTargetID(
            context: LyricsTimelineContext(
                lines: lines,
                cacheLyricEndTimes: autoInstrumentalBreakEnabled
            ),
            positionMs: positionMs,
            trackDurationMs: trackDurationMs,
            autoInstrumentalBreakEnabled: autoInstrumentalBreakEnabled,
            vocalPartAnchorsEnabled: vocalPartAnchorsEnabled
        )
    }

    static func scrollTargetID(
        context: LyricsTimelineContext,
        positionMs: Int64,
        trackDurationMs: Int64,
        autoInstrumentalBreakEnabled: Bool,
        vocalPartAnchorsEnabled: Bool
    ) -> String? {
        guard let item = previewItem(
            context: context,
            positionMs: positionMs,
            trackDurationMs: trackDurationMs,
            autoInstrumentalBreakEnabled: autoInstrumentalBreakEnabled
        ) else {
            return nil
        }

        if case .line(let index, let line, _) = item,
           vocalPartAnchorsEnabled,
           let partTargetID = activeVocalPartTargetID(lineIndex: index, line: line, positionMs: positionMs) {
            return partTargetID
        }
        return item.id
    }

    private static func activeVocalPartTargetID(lineIndex: Int, line: LyricsLine, positionMs: Int64) -> String? {
        let parts = orderedVocalParts(line.vocalParts)
        guard hasTimedKaraokeData(line),
              displayableVocalPartCount(parts) >= vocalPartCenterThreshold else {
            return nil
        }

        var firstActiveIndex = -1
        var lastActiveIndex = -1
        for (index, part) in parts.enumerated() {
            let startTimeMs = part.startTimeMs > 0 ? part.startTimeMs : line.startTimeMs
            let endTimeMs = part.endTimeMs > startTimeMs ? part.endTimeMs : max(startTimeMs, line.endTimeMs)
            if positionMs >= startTimeMs, positionMs <= endTimeMs {
                if firstActiveIndex < 0 {
                    firstActiveIndex = index
                }
                lastActiveIndex = index
            }
        }

        guard firstActiveIndex >= 0, lastActiveIndex >= 0 else { return nil }
        let targetPartIndex = (firstActiveIndex + lastActiveIndex + 1) / 2
        return vocalPartTargetID(lineIndex: lineIndex, line: line, partIndex: targetPartIndex)
    }

    private static func displayableVocalPartCount(_ parts: [LyricsLine.VocalPart]) -> Int {
        parts.reduce(0) { count, part in
            vocalPartDisplayText(part).trimmed.isEmpty ? count : count + 1
        }
    }

    private static func hasVocalPartSupplements(_ parts: [LyricsLine.VocalPart]) -> Bool {
        parts.contains { part in
            !part.pronunciationText.trimmed.isEmpty || !part.translationText.trimmed.isEmpty
        }
    }

    private static func hasTimedKaraokeData(_ line: LyricsLine) -> Bool {
        hasTimedSyllables(line.syllables) || line.vocalParts.contains { hasTimedSyllables($0.syllables) }
    }

    private static func hasTimedSyllables(_ syllables: [LyricsLine.Syllable]) -> Bool {
        syllables.contains { $0.endTimeMs > $0.startTimeMs }
    }

    private static func markerInterludeInfo(context: LyricsTimelineContext, line _: LyricsLine, index: Int, count _: Int) -> InterludeInfo? {
        context.markerInterludeInfos[index]
    }

    fileprivate static func markerInterludeInfos(
        lines: [LyricsLine],
        isMarker: [Bool],
        markerIndices: [Int]
    ) -> [InterludeInfo?] {
        var result = Array<InterludeInfo?>(repeating: nil, count: lines.count)
        let count = lines.count
        for index in markerIndices {
            let line = lines[index]
            guard line.isTimed else { continue }
            var nextStart: Int64 = 0
            if index + 1 < count {
                for nextIndex in (index + 1)..<count {
                    let candidate = lines[nextIndex]
                    guard candidate.isTimed else { continue }
                    if isMarker[nextIndex] { continue }
                    nextStart = candidate.startTimeMs
                    break
                }
            }
            let end = max(line.endTimeMs, nextStart)
            let minimumDurationMs: Int64 = InstrumentalBreakMarker.isMusicNoteMarkerText(candidateText(line))
                ? 0
                : interludeMinDurationMs
            guard end - line.startTimeMs > minimumDurationMs else { continue }
            result[index] = InterludeInfo(
                startTimeMs: line.startTimeMs,
                endTimeMs: end,
                kind: instrumentalKind(index: index, count: count),
                automatic: false
            )
        }
        return result
    }

    private static func hasActiveInterlude(
        context: LyricsTimelineContext,
        positionMs: Int64,
        trackDurationMs: Int64,
        autoInstrumentalBreakEnabled: Bool
    ) -> Bool {
        for index in context.markerIndices {
            if let info = context.markerInterludeInfos[index], contains(info, positionMs) {
                return true
            }
        }
        guard autoInstrumentalBreakEnabled else { return false }
        let lines = context.lines
        let count = lines.count
        for index in lines.indices {
            if trailingInterludeInfo(
                context: context,
                line: lines[index],
                index: index,
                count: count,
                positionMs: positionMs,
                trackDurationMs: trackDurationMs,
                autoInstrumentalBreakEnabled: true
            ) != nil {
                return true
            }
        }
        return false
    }

    private static func trailingInterludeInfo(
        context: LyricsTimelineContext,
        line: LyricsLine,
        index: Int,
        count: Int,
        positionMs: Int64,
        trackDurationMs: Int64,
        autoInstrumentalBreakEnabled: Bool
    ) -> InterludeInfo? {
        guard autoInstrumentalBreakEnabled,
              line.isTimed,
              !context.isMarker[index],
              !hasRenderableInterludeMarkerBeforeNextRenderableLine(context: context, index: index, count: count) else {
            return nil
        }
        let lyricEnd = context.precedingLyricEndTimes[index]
        guard lyricEnd >= 0 else { return nil }
        let start = lyricEnd + trailingInterludeDelayMs
        let nextStart = nextRenderableLineStartAfter(context: context, index: index)
        let end = nextStart > start ? nextStart : (index >= max(0, count - 1) ? trackDurationMs : 0)
        guard end - start > interludeMinDurationMs else { return nil }
        let info = InterludeInfo(startTimeMs: start, endTimeMs: end, kind: nextStart > 0 ? "break" : "postlude", automatic: true)
        return contains(info, positionMs) ? info : nil
    }

    private static func previewPreludeInfo(context: LyricsTimelineContext, positionMs: Int64) -> InterludeInfo? {
        guard let firstIndex = firstRenderableLineIndex(context: context) else { return nil }
        let firstLine = context.lines[firstIndex]
        guard firstLine.isTimed, positionMs < firstLine.startTimeMs else { return nil }
        let info = InterludeInfo(startTimeMs: 0, endTimeMs: firstLine.startTimeMs, kind: "prelude", automatic: false)
        guard info.endTimeMs - info.startTimeMs > interludeMinDurationMs else { return nil }
        return info
    }

    private static func previewTrailingInterludeInfo(
        context: LyricsTimelineContext,
        positionMs: Int64,
        trackDurationMs: Int64,
        autoInstrumentalBreakEnabled: Bool
    ) -> InterludeInfo? {
        guard autoInstrumentalBreakEnabled else { return nil }
        let lines = context.lines
        let count = lines.count
        for index in lines.indices {
            let line = lines[index]
            guard line.isTimed, !context.isMarker[index] else { continue }
            let lyricEnd = context.precedingLyricEndTimes[index]
            guard lyricEnd >= 0 else { continue }
            let start = lyricEnd + trailingInterludeDelayMs
            let nextStart = nextRenderableLineStartAfter(context: context, index: index)
            let end = nextStart > start ? nextStart : (index >= max(0, count - 1) ? trackDurationMs : 0)
            guard end - start > interludeMinDurationMs else { continue }
            let info = InterludeInfo(startTimeMs: start, endTimeMs: end, kind: nextStart > 0 ? "break" : "postlude", automatic: true)
            if contains(info, positionMs) {
                return info
            }
        }
        return nil
    }

    private static func firstRenderableLineIndex(context: LyricsTimelineContext) -> Int? {
        context.firstRenderableLineIndex
    }

    private static func nextRenderableLineStartAfter(context: LyricsTimelineContext, index: Int) -> Int64 {
        for nextIndex in (index + 1)..<context.lines.count {
            let candidate = context.lines[nextIndex]
            guard candidate.isTimed else { continue }
            if context.isMarker[nextIndex] { continue }
            return candidate.startTimeMs
        }
        return 0
    }

    private static func hasRenderableInterludeMarkerBeforeNextRenderableLine(context: LyricsTimelineContext, index: Int, count: Int) -> Bool {
        for nextIndex in (index + 1)..<context.lines.count {
            let candidate = context.lines[nextIndex]
            guard candidate.isTimed else { continue }
            if !context.isMarker[nextIndex] { return false }
            if markerInterludeInfo(context: context, line: candidate, index: nextIndex, count: count) != nil {
                return true
            }
        }
        return false
    }

    fileprivate static func lastLyricEndTime(_ line: LyricsLine) -> Int64 {
        var lastEnd = maxSyllableEnd(line.syllables, fallbackLineEndMs: line.endTimeMs)
        for part in line.vocalParts {
            lastEnd = max(lastEnd, maxSyllableEnd(part.syllables, fallbackLineEndMs: line.endTimeMs))
        }
        if lastEnd >= 0 { return lastEnd }
        return line.endTimeMs > line.startTimeMs ? line.endTimeMs : -1
    }

    fileprivate static func queryBoundaries(
        lines: [LyricsLine], markers: [InterludeInfo?], lyricEndTimes: [Int64]?
    ) -> [Int64] {
        // Structural items change only at starts, marker edges and automatic-break
        // starts. The cache key also splits at the current track duration.
        var boundaries: [Int64] = [0]
        for index in lines.indices {
            boundaries.append(lines[index].startTimeMs)
            if let marker = markers[index] {
                boundaries.append(marker.startTimeMs)
                boundaries.append(marker.endTimeMs)
            }
            let end = lyricEndTimes?[index] ?? lastLyricEndTime(lines[index])
            boundaries.append(max(lines[index].endTimeMs, end))
            let (breakStart, overflow) = end.addingReportingOverflow(trailingInterludeDelayMs)
            if end >= 0, !overflow { boundaries.append(breakStart) }
        }
        return boundaries
    }

    private static func maxSyllableEnd(_ syllables: [LyricsLine.Syllable], fallbackLineEndMs: Int64) -> Int64 {
        var lastEnd: Int64 = -1
        for syllable in syllables {
            let end = syllable.endTimeMs > syllable.startTimeMs ? syllable.endTimeMs : fallbackLineEndMs
            if end >= syllable.startTimeMs {
                lastEnd = max(lastEnd, end)
            }
        }
        return lastEnd
    }

    private static func instrumentalKind(index: Int, count: Int) -> String {
        if index == 0 { return "prelude" }
        if index == max(0, count - 1) { return "postlude" }
        return "break"
    }

    static func candidateText(_ line: LyricsLine) -> String {
        if !line.text.trimmed.isEmpty { return line.text }
        return line.vocalParts.map(\.text).joined()
    }

    static func isInterludeMarkerText(_ text: String) -> Bool {
        InstrumentalBreakMarker.isMarkerText(text)
    }

    private static func contains(_ info: InterludeInfo, _ positionMs: Int64) -> Bool {
        positionMs >= info.startTimeMs && positionMs < info.endTimeMs
    }

    private static func hasOverlap(_ items: [LyricsTimelineDisplayItem], _ info: InterludeInfo) -> Bool {
        items.contains { item in
            guard case .interlude(let existing) = item else { return false }
            return existing.startTimeMs < info.endTimeMs && info.startTimeMs < existing.endTimeMs
        }
    }
}

struct LyricsInterludeView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.playbackAdvancing) private var playbackAdvancing
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    var info: InterludeInfo
    var active: Bool
    var displayDistance: Double
    var showLabel: Bool
    var alignment: String
    var isExitOverlay = false

    var body: some View {
        HStack(spacing: 10) {
            if alignment == "right" { Spacer(minLength: 0) }
            interludeBars
            if showLabel {
                Text(label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(interludeColor)
            }
            if alignment != "right" { Spacer(minLength: 0) }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .opacity(InterludeTransition.entryOpacity(positionMs: model.adjustedContinuousPositionMs, startMs: info.startTimeMs,
            enabled: !isExitOverlay && settings.syncedLyricsKaraokeAnimationEnabled && !accessibilityReduceMotion))
        .accessibilityLabel(label)
        .contentShape(Rectangle())
        .onTapGesture {
            seek(to: info.startTimeMs)
        }
    }

    private var interludeBars: some View {
        // Display rate while playback runs; the previous 1/60 s cadence while it is paused.
        TimelineView(.animation(minimumInterval: playbackAdvancing ? nil : 1.0 / 60.0,
                                paused: !active || !playbackAdvancing || accessibilityReduceMotion || !settings.syncedLyricsKaraokeAnimationEnabled)) { timeline in
#if DEBUG && os(iOS)
            let _ = debugProbeTimeline(.interludeBarsTick, timeline.date)
#endif
            let nowMs = timeline.date.timeIntervalSinceReferenceDate * 1_000
            HStack(spacing: 3.8) {
                ForEach(0..<4, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 2.25)
                        .fill(interludeColor)
                        .frame(
                            width: 3.2,
                            height: active && !accessibilityReduceMotion && settings.syncedLyricsKaraokeAnimationEnabled
                                ? interludeBarHeight(index: index, nowMs: nowMs, minimum: 7, maximum: 23)
                                : 11
                        )
                }
            }
        }
        .frame(height: 23, alignment: .center)
    }

    private var label: String {
        switch info.kind {
        case "prelude": return settings.t("interlude.prelude")
        case "postlude": return settings.t("interlude.postlude")
        default: return settings.t("interlude.break")
        }
    }

    private func seek(to positionMs: Int64) {
        model.seek(toLyricsTimeMs: positionMs)
    }

    private var interludeColor: Color {
        if active {
            return Color(red: 245 / 255, green: 247 / 255, blue: 252 / 255)
        }
        let alpha = max(52.0, (150.0 - min(2.6, max(0, displayDistance)) * 34.0).rounded())
        return Color(red: 212 / 255, green: 218 / 255, blue: 230 / 255).opacity(alpha / 255.0)
    }
}

struct LyricsLineView: View, Equatable {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.originalLyricsVisible) private var originalLyricsVisible
    var lineIndex: Int
    var line: LyricsLine
    var originalText: String
    var culturalAnnotations: [CulturalAnnotation] = []
    var active: Bool
    var animationActive: Bool
    var completedColorOpacity: CGFloat
    var displayDistance: Double
    var progress: Double
    var positionMs: Int64
    /// Set only while the row follows the clock (see SyllableKaraokeText.continuousPositionMs).
    var continuousPositionMs: Double? = nil
    var alignment: String
    var pronunciationLoading: Bool
    var translationLoading: Bool
    /// The voices that get a translation, in display order. Nil when all of them do.
    var translatedVoices: Set<Int>? = nil
    var typography: AppSettings.TypographySettings
    var speakerColors: AppSettings.SpeakerColorSettings
    /// Timed pronunciation units when the pronunciation fill is on.
    var pronunciationFill: PronunciationFirst.LineFill = .empty
    var onSeek: (Int64) -> Void

    static func == (lhs: LyricsLineView, rhs: LyricsLineView) -> Bool {
        // onSeek is intentionally excluded because the parent provides a stable seek contract.
        lhs.lineIndex == rhs.lineIndex
            && lhs.line == rhs.line
            && lhs.originalText == rhs.originalText
            && lhs.culturalAnnotations == rhs.culturalAnnotations
            && lhs.active == rhs.active
            && lhs.animationActive == rhs.animationActive
            && lhs.completedColorOpacity == rhs.completedColorOpacity
            && lhs.displayDistance == rhs.displayDistance
            && lhs.progress == rhs.progress
            && lhs.positionMs == rhs.positionMs
            && lhs.continuousPositionMs == rhs.continuousPositionMs
            && lhs.alignment == rhs.alignment
            && lhs.pronunciationLoading == rhs.pronunciationLoading
            && lhs.translationLoading == rhs.translationLoading
            && lhs.translatedVoices == rhs.translatedVoices
            && lhs.typography == rhs.typography
            && lhs.speakerColors == rhs.speakerColors
            && lhs.pronunciationFill == rhs.pronunciationFill
    }

    var body: some View {
#if DEBUG && os(iOS)
        let _ = debugProbeCount(.lineBody)
#endif
        let orderedVocalParts = LyricsTimelineDisplayBuilder.orderedVocalParts(line.vocalParts)
        let displayVocalParts = LyricsTimelineDisplayBuilder.displayableVocalParts(orderedVocalParts)
        let linePronunciationText = distinctPronunciation(line.pronunciationText, original: originalText)
        let useVocalPartSupplements = LyricsTimelineDisplayBuilder.shouldUseVocalPartSupplements(
            orderedParts: orderedVocalParts
        )
        VStack(alignment: stackAlignment, spacing: 4) {
            originalLyricsView(
                displayVocalParts: displayVocalParts,
                useVocalPartSupplements: useVocalPartSupplements
            )
                .font(typography.font(slotId: AppSettings.typoLyricsOriginal, baseSize: 25))
            if !useVocalPartSupplements, !linePronunciationText.isEmpty {
                if let units = PronunciationFirst.Fill.matching(pronunciationFill.line, pronunciation: linePronunciationText) {
                    pronunciationFillText(
                        units,
                        startTimeMs: line.startTimeMs,
                        endTimeMs: line.endTimeMs,
                        animating: animationActive,
                        baseSize: 14,
                        activeColor: lineActiveColor.opacity(212.0 / 255.0),
                        inactiveColor: lineSupplementInactiveColor
                    )
                } else {
                    fadingSupplementText(
                        linePronunciationText,
                        slotId: AppSettings.typoLyricsPronunciation,
                        baseSize: 14,
                        activeColor: lineActiveColor.opacity(212.0 / 255.0),
                        inactiveColor: lineSupplementInactiveColor
                    )
                }
            } else if !useVocalPartSupplements, pronunciationLoading {
                supplementReserveText(LyricsTimelineDisplayBuilder.supplementPlaceholderText(line), slotId: AppSettings.typoLyricsPronunciation, baseSize: 14)
            }
            if !useVocalPartSupplements, !line.translationText.trimmed.isEmpty {
                fadingSupplementText(
                    line.translationText,
                    slotId: AppSettings.typoLyricsTranslation,
                    baseSize: 14,
                    activeColor: lineActiveColor.opacity(184.0 / 255.0),
                    inactiveColor: lineSupplementInactiveColor
                )
            } else if !useVocalPartSupplements, translationLoading {
                supplementReserveText(LyricsTimelineDisplayBuilder.supplementPlaceholderText(line), slotId: AppSettings.typoLyricsTranslation, baseSize: 14)
            }
            ForEach(Array(culturalAnnotations.enumerated()), id: \.element.id) { index, annotation in
                Text("\(index + 1). \(annotation.note)")
                    .font(culturalAnnotationFont)
                    .foregroundStyle(.white.opacity(Double(settings.culturalAnnotationsOpacity) / 100))
                    .multilineTextAlignment(textAlignment)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: frameAlignment)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .onTapGesture {
            seekToLine()
        }
    }

    private var textAlignment: TextAlignment {
        alignment == "center" ? .center : (alignment == "right" ? .trailing : .leading)
    }

    private var stackAlignment: HorizontalAlignment {
        alignment == "center" ? .center : (alignment == "right" ? .trailing : .leading)
    }

    private var frameAlignment: Alignment {
        alignment == "center" ? .center : (alignment == "right" ? .trailing : .leading)
    }

    private func seekToLine() {
        guard line.isTimed else { return }
        onSeek(line.startTimeMs)
    }

    @ViewBuilder
    private func originalLyricsView(
        displayVocalParts: [LyricsLine.VocalPart],
        useVocalPartSupplements: Bool
    ) -> some View {
        if !displayVocalParts.isEmpty {
            VStack(alignment: stackAlignment, spacing: 0) {
                ForEach(displayVocalParts.indices, id: \.self) { index in
                    let part = displayVocalParts[index]
                    let partActive = active && positionMs >= part.startTimeMs
                    let partAnimating = animationActive
                        && positionMs >= part.startTimeMs
                        && positionMs < max(part.endTimeMs, part.startTimeMs) + 820
                    VStack(alignment: stackAlignment, spacing: 2) {
                        if originalLyricsVisible {
                        SyllableKaraokeText(
                            text: LyricsTimelineDisplayBuilder.vocalPartDisplayText(part),
                            rubyText: settings.japaneseFuriganaEnabled ? part.furiganaText : "",
                            syllables: shouldRenderTimedKaraoke ? part.syllables : [],
                            displayGranularity: settings.karaokeDisplayGranularity,
                            culturalAnnotations: culturalAnnotations,
                            startTimeMs: part.startTimeMs,
                            endTimeMs: part.endTimeMs,
                            positionMs: positionMs,
                            continuousPositionMs: continuousPositionMs,
                            active: partAnimating,
                            completedColorOpacity: completedColorOpacity,
                            activeColor: vocalPartActiveColor(part),
                            alignment: textAlignment,
                            kind: part.kind,
                            speakerColors: speakerColors,
                            useCreatorSpeakerColors: settings.useSyncCreatorSpeakerColors,
                            speakerColorDistance: displayDistance + (partActive ? 0 : 0.45),
                            inactiveColor: vocalPartInactiveColor(part, active: partActive),
                            bounceEnabled: settings.karaokeBounceEffectEnabled,
                            bounceTextSize: typography.scaledSize(slotId: AppSettings.typoLyricsOriginal, baseSize: active ? 25 : 21),
                            effectRowSeed: index
                        )
                        .id(LyricsTimelineDisplayBuilder.vocalPartTargetID(lineIndex: lineIndex, line: line, partIndex: index))
                        }
                        if useVocalPartSupplements {
                            vocalPartSupplements(
                                part,
                                active: partActive,
                                animating: partAnimating,
                                translationLoading: translationLoading && translatedVoices?.contains(index) != false
                            )
                        }
                    }
                    .padding(.top, vocalPartTopSpacing(index: index, parts: displayVocalParts))
                }
            }
        } else if originalLyricsVisible, shouldRenderTimedKaraoke {
            SyllableKaraokeText(
                text: originalText.isEmpty ? " " : originalText,
                rubyText: settings.japaneseFuriganaEnabled ? line.furiganaText : "",
                syllables: line.syllables,
                displayGranularity: settings.karaokeDisplayGranularity,
                culturalAnnotations: culturalAnnotations,
                startTimeMs: line.startTimeMs,
                endTimeMs: line.endTimeMs,
                positionMs: positionMs,
                continuousPositionMs: continuousPositionMs,
                active: animationActive,
                completedColorOpacity: completedColorOpacity,
                activeColor: lineActiveColor,
                alignment: textAlignment,
                kind: line.kind,
                speakerColors: speakerColors,
                useCreatorSpeakerColors: settings.useSyncCreatorSpeakerColors,
                speakerColorDistance: displayDistance,
                inactiveColor: inactiveOriginalColor,
                bounceEnabled: settings.karaokeBounceEffectEnabled,
                bounceTextSize: typography.scaledSize(slotId: AppSettings.typoLyricsOriginal, baseSize: active ? 25 : 21)
            )
        } else if originalLyricsVisible, settings.syncedLyricsKaraokeAnimationEnabled {
            SyllableKaraokeText(
                text: originalText.isEmpty ? " " : originalText,
                rubyText: settings.japaneseFuriganaEnabled ? line.furiganaText : "",
                syllables: [],
                displayGranularity: settings.karaokeDisplayGranularity,
                culturalAnnotations: culturalAnnotations,
                startTimeMs: line.startTimeMs,
                endTimeMs: line.endTimeMs,
                positionMs: positionMs,
                continuousPositionMs: continuousPositionMs,
                active: animationActive,
                completedColorOpacity: completedColorOpacity,
                activeColor: lineActiveColor,
                alignment: textAlignment,
                kind: line.kind,
                speakerColors: speakerColors,
                useCreatorSpeakerColors: settings.useSyncCreatorSpeakerColors,
                speakerColorDistance: displayDistance,
                inactiveColor: inactiveOriginalColor,
                bounceEnabled: settings.karaokeBounceEffectEnabled,
                bounceTextSize: typography.scaledSize(slotId: AppSettings.typoLyricsOriginal, baseSize: active ? 25 : 21),
                syntheticTimingEnabled: true
            )
        } else if originalLyricsVisible {
            SyllableKaraokeText(
                text: originalText.isEmpty ? " " : originalText,
                rubyText: settings.japaneseFuriganaEnabled ? line.furiganaText : "",
                syllables: [],
                displayGranularity: settings.karaokeDisplayGranularity,
                culturalAnnotations: culturalAnnotations,
                startTimeMs: line.startTimeMs,
                endTimeMs: line.endTimeMs,
                positionMs: positionMs,
                continuousPositionMs: continuousPositionMs,
                active: animationActive,
                completedColorOpacity: completedColorOpacity,
                activeColor: lineActiveColor,
                alignment: textAlignment,
                kind: line.kind,
                speakerColors: speakerColors,
                useCreatorSpeakerColors: settings.useSyncCreatorSpeakerColors,
                speakerColorDistance: displayDistance,
                inactiveColor: inactiveOriginalColor
            )
        }
    }

    private func vocalPartTopSpacing(index: Int, parts: [LyricsLine.VocalPart]) -> CGFloat {
        guard index > 0, parts.indices.contains(index) else { return 0 }
        if settings.japaneseFuriganaEnabled, parts[index].furiganaText.contains("<ruby>") {
            return 8
        }
        return 4
    }

    @ViewBuilder
    private func vocalPartSupplements(
        _ part: LyricsLine.VocalPart,
        active: Bool,
        animating: Bool,
        translationLoading: Bool
    ) -> some View {
        let speakerColor = vocalPartActiveColor(part)
        let inactiveColor = vocalPartSupplementInactiveColor(part, active: active)
        let pronunciationText = distinctPronunciation(
            part.pronunciationText,
            original: LyricsTimelineDisplayBuilder.vocalPartDisplayText(part)
        )
        if let units = PronunciationFirst.Fill.matching(pronunciationFill.part(part), pronunciation: pronunciationText) {
            pronunciationFillText(
                units,
                startTimeMs: part.startTimeMs,
                endTimeMs: part.endTimeMs,
                animating: animating,
                baseSize: active ? 14 : 12.5,
                activeColor: speakerColor.opacity(212.0 / 255.0),
                inactiveColor: inactiveColor
            )
        } else if !pronunciationText.isEmpty {
            fadingSupplementText(
                pronunciationText,
                slotId: AppSettings.typoLyricsPronunciation,
                baseSize: active ? 14 : 12.5,
                activeColor: speakerColor.opacity(212.0 / 255.0),
                inactiveColor: inactiveColor
            )
        } else if pronunciationLoading {
            supplementReserveText(LyricsTimelineDisplayBuilder.supplementPlaceholderText(part), slotId: AppSettings.typoLyricsPronunciation, baseSize: active ? 14 : 12.5)
        }
        if !part.translationText.trimmed.isEmpty {
            fadingSupplementText(
                part.translationText,
                slotId: AppSettings.typoLyricsTranslation,
                baseSize: active ? 14 : 12.5,
                activeColor: speakerColor.opacity(184.0 / 255.0),
                inactiveColor: inactiveColor
            )
        } else if translationLoading {
            supplementReserveText(LyricsTimelineDisplayBuilder.supplementPlaceholderText(part), slotId: AppSettings.typoLyricsTranslation, baseSize: active ? 14 : 12.5)
        }
    }

    /// Read on every display frame while the row follows the clock; the comparison behind it
    /// (NFKC and regular expressions over both strings) is kept per string pair.
    private func distinctPronunciation(_ value: String, original: String) -> String {
        LyricsPronunciationDisplay.distinct(value, original: original)
    }

    private func fadingSupplementText(
        _ text: String,
        slotId: String,
        baseSize: CGFloat,
        activeColor: Color,
        inactiveColor: Color
    ) -> some View {
        let font = typography.font(slotId: slotId, baseSize: baseSize)
        return Text(text)
            .font(font)
            .foregroundStyle(inactiveColor)
            .overlay {
                Text(text)
                    .font(font)
                    .foregroundStyle(activeColor)
                    .opacity(completedColorOpacity)
            }
            .multilineTextAlignment(textAlignment)
    }

    private func supplementReserveText(_ text: String, slotId: String, baseSize: CGFloat) -> some View {
        Text(text)
            .font(typography.font(slotId: slotId, baseSize: baseSize))
            .foregroundStyle(.clear)
            .multilineTextAlignment(textAlignment)
            .accessibilityHidden(true)
    }

    /// A pronunciation row that fills along its timed units like the karaoke row above it, in
    /// the pronunciation row's typography and colors, with no bounce or other karaoke effect.
    private func pronunciationFillText(
        _ units: [LyricsLine.Syllable],
        startTimeMs: Int64,
        endTimeMs: Int64,
        animating: Bool,
        baseSize: CGFloat,
        activeColor: Color,
        inactiveColor: Color
    ) -> some View {
        SyllableKaraokeText(
            text: units.map(\.text).joined(),
            syllables: units,
            displayGranularity: settings.karaokeDisplayGranularity,
            startTimeMs: startTimeMs,
            endTimeMs: endTimeMs,
            positionMs: positionMs,
            continuousPositionMs: continuousPositionMs,
            active: animating,
            completedColorOpacity: completedColorOpacity,
            activeColor: activeColor,
            alignment: textAlignment,
            kind: "vocal",
            speakerColors: speakerColors,
            useCreatorSpeakerColors: false,
            speakerColorDistance: displayDistance,
            inactiveColor: inactiveColor,
            bounceEnabled: false,
            bounceTextSize: typography.scaledSize(slotId: AppSettings.typoLyricsPronunciation, baseSize: baseSize)
        )
        .font(typography.font(slotId: AppSettings.typoLyricsPronunciation, baseSize: baseSize))
    }

    private var shouldRenderTimedKaraoke: Bool {
        !settings.karaokeDataAsLineSynced && hasTimedSyllables(line.syllables)
            || !settings.karaokeDataAsLineSynced && line.vocalParts.contains { hasTimedSyllables($0.syllables) }
    }

    private func hasTimedSyllables(_ syllables: [LyricsLine.Syllable]) -> Bool {
        syllables.contains { $0.endTimeMs > $0.startTimeMs }
    }

    private var culturalAnnotationFont: Font {
        let size = CGFloat(AppSettings.clampCulturalFontSize(settings.culturalAnnotationsFontSize))
        let weight = culturalAnnotationFontWeight
        switch AppSettings.normalizeCulturalFontFamily(settings.culturalAnnotationsFontFamily) {
        case "system":
            return .system(size: size, weight: weight)
        case "serif":
            return .system(size: size, weight: weight, design: .serif)
        case "monospace":
            return .system(size: size, weight: weight, design: .monospaced)
        default:
            return .custom("Pretendard-Regular", size: size).weight(weight)
        }
    }

    private var culturalAnnotationFontWeight: Font.Weight {
        switch AppSettings.clampCulturalFontWeight(settings.culturalAnnotationsFontWeight) {
        case ...200: return .ultraLight
        case 300: return .light
        case 400: return .regular
        case 500: return .medium
        case 600: return .semibold
        case 700: return .bold
        case 800: return .heavy
        default: return .black
        }
    }

    private var lineActiveColor: Color {
        LyricSpeakerPalette.activeColor(
            speaker: line.speaker,
            speakerColor: line.speakerColor,
            speakerFallback: line.speakerFallback,
            settings: speakerColors,
            useCreatorColors: settings.useSyncCreatorSpeakerColors
        )
    }

    private func vocalPartActiveColor(_ part: LyricsLine.VocalPart) -> Color {
        LyricSpeakerPalette.activeColor(
            speaker: part.speaker,
            speakerColor: part.speakerColor,
            speakerFallback: part.speakerFallback,
            settings: speakerColors,
            useCreatorColors: settings.useSyncCreatorSpeakerColors
        )
    }

    private func vocalPartInactiveColor(_ part: LyricsLine.VocalPart, active: Bool) -> Color {
        LyricSpeakerPalette.inactiveColor(
            speaker: part.speaker,
            speakerColor: part.speakerColor,
            speakerFallback: part.speakerFallback,
            settings: speakerColors,
            useCreatorColors: settings.useSyncCreatorSpeakerColors,
            distance: displayDistance + (active ? 0 : 0.45)
        )
    }

    private var lineSupplementInactiveColor: Color {
        LyricSpeakerPalette.supplementInactiveColor(
            speaker: line.speaker,
            speakerColor: line.speakerColor,
            speakerFallback: line.speakerFallback,
            settings: speakerColors,
            useCreatorColors: settings.useSyncCreatorSpeakerColors,
            distance: displayDistance
        )
    }

    private func vocalPartSupplementInactiveColor(_ part: LyricsLine.VocalPart, active: Bool) -> Color {
        LyricSpeakerPalette.supplementInactiveColor(
            speaker: part.speaker,
            speakerColor: part.speakerColor,
            speakerFallback: part.speakerFallback,
            settings: speakerColors,
            useCreatorColors: settings.useSyncCreatorSpeakerColors,
            distance: displayDistance + (active ? 0 : 0.45)
        )
    }

    private var inactiveOriginalColor: Color {
        LyricSpeakerPalette.inactiveColor(
            speaker: line.speaker,
            speakerColor: line.speakerColor,
            speakerFallback: line.speakerFallback,
            settings: speakerColors,
            useCreatorColors: settings.useSyncCreatorSpeakerColors,
            distance: displayDistance
        )
    }
}

struct SyllableKaraokeText: View {
    /// Line and inline-style kinds that keep moving while their row is active (the same list as
    /// PictureInPictureLyricsTimeline.continuousEffectKinds). One constant instead of a set literal
    /// rebuilt on every evaluation of a karaoke row.
    private static let continuousEffectKinds: Set<String> = [
        "effect", "adlib", "pulse", "bounce", "sway", "float", "pop", "glitch",
        "wave", "sparkle", "echo", "whisper", "glow", "blur", "flicker"
    ]
    @State private var preparationCache = KaraokeRenderPreparationCache()
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(\.lyricsSegmentationLocale) private var lyricsSegmentationLocale
    @Environment(\.karaokeExpressiveMotion) private var karaokeExpressiveMotion
    @Environment(\.layoutDirection) private var layoutDirection
    var text: String
    var rubyText: String = ""
    var syllables: [LyricsLine.Syllable]
    var displayGranularity: String = AppSettings.karaokeDisplayCharacter
    var culturalAnnotations: [CulturalAnnotation] = []
    var startTimeMs: Int64
    var endTimeMs: Int64
    var positionMs: Int64
    /// Unrounded position for the frame being painted. Discrete glyph states (pending, active,
    /// done) still come from positionMs; the fill edge and bounce follow this value so they
    /// advance on every display frame. nil (PiP, previews) paints from positionMs.
    var continuousPositionMs: Double? = nil
    var active: Bool
    var completedColorOpacity: CGFloat = 1
    var activeColor: Color
    var alignment: TextAlignment
    var kind: String = "vocal"
    var speakerColors: AppSettings.SpeakerColorSettings = .defaults
    var useCreatorSpeakerColors: Bool = true
    var speakerColorDistance: Double = 0
    var inactiveOpacity: Double = 0.46
    var inactiveColor: Color? = nil
    var bounceEnabled: Bool = false
    var bounceTextSize: CGFloat = 22
    var syntheticTimingEnabled: Bool = false
    var effectRowSeed: Int = 0
    var singleLine: Bool = false
    var sharedPreparationCache: KaraokeRenderPreparationCache? = nil

    var body: some View {
        let displayKind = normalizedKind
        TimelineView(.animation(paused: accessibilityReduceMotion || !requiresContinuousEffect(displayKind))) { timeline in
            karaokeBody(
                nowMs: accessibilityReduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate * 1_000,
                displayKind: displayKind
            )
        }
    }

    @ViewBuilder
    private func karaokeBody(nowMs: Double, displayKind: String) -> some View {
#if DEBUG && os(iOS)
        let _ = debugProbeCount(.karaokeBody)
#endif
        let segments = karaokeSegments
        Group {
            if segments.isEmpty {
                Text(CulturalAnnotation.annotateText(
                    text.isEmpty ? " " : text,
                    annotations: culturalAnnotations
                ))
                    .foregroundStyle(fallbackColor)
                    .multilineTextAlignment(alignment)
                    .modifier(LyricGlyphEffectModifier(kind: displayKind, active: active, nowMs: nowMs, textSize: bounceTextSize, segmentIndex: 0, rowSeed: effectRowSeed, color: activeColor))
                    .modifier(LyricLineMotionModifier(kind: displayKind, active: active, nowMs: nowMs, textSize: bounceTextSize, rowSeed: effectRowSeed))
            } else if LyricsTextShaping.requiresContinuousShaping(text) {
                Text(continuouslyShapedText(segments, activeLayer: false))
                    .overlay {
                        Text(continuouslyShapedText(segments, activeLayer: true))
                            .opacity(completedColorOpacity)
                    }
                    .multilineTextAlignment(alignment)
                    .lineLimit(singleLine ? 1 : nil)
                    .fixedSize(horizontal: singleLine, vertical: false)
                    .modifier(LyricGlyphEffectModifier(kind: displayKind, active: active, nowMs: nowMs, textSize: bounceTextSize, segmentIndex: 0, rowSeed: effectRowSeed, color: activeColor))
                    .modifier(LyricLineMotionModifier(kind: displayKind, active: active, nowMs: nowMs, textSize: bounceTextSize, rowSeed: effectRowSeed))
                    .accessibilityLabel(text)
            } else {
                KaraokeSegmentFlowLayout(alignment: flowAlignment, wraps: !singleLine) {
                    ForEach(segments) { segment in
                        KaraokeSyllableSegmentView(
                            segment: segment,
                            kind: segment.kind,
                            active: active,
                            nowMs: nowMs,
                            textSize: bounceTextSize,
                            rowSeed: effectRowSeed
                        )
                    }
                }
                // SwiftUI mirrors layouts while the app runs right to left, which writes these units backwards.
                .environment(\.layoutDirection, .leftToRight)
                .modifier(LyricLineMotionModifier(kind: hasInlineEffects ? "vocal" : displayKind, active: active, nowMs: nowMs, textSize: bounceTextSize, rowSeed: effectRowSeed))
                .accessibilityLabel(text)
            }
        }
    }

    /// The units keep their order from left to right, so the side the app starts on is applied here.
    private var flowAlignment: TextAlignment {
        guard layoutDirection == .rightToLeft, alignment != .center else { return alignment }
        return alignment == .leading ? .trailing : .leading
    }

    private func continuouslyShapedText(
        _ segments: [KaraokeSyllableSegment],
        activeLayer: Bool
    ) -> AttributedString {
        var result = AttributedString()
        for segment in segments {
            var run = AttributedString(segment.text)
            run.foregroundColor = activeLayer && segment.fill > 0
                ? segment.activeColor
                : segment.baseColor
            result.append(run)
        }
        return result
    }

    private var karaokeSegments: [KaraokeSyllableSegment] {
        let prepared = preparedKaraoke
        let annotations = prepared.annotations
        let fillTimings = prepared.fillTimings
        let displaySyllables = prepared.display
        var timedSegments: [KaraokeSyllableSegment] = []
        timedSegments.reserveCapacity(displaySyllables.count)
        // Derived once per evaluation instead of once per unit: each derivation trims and
        // lowercases a setting string, and the active row evaluates on every display frame.
        let expressive = expressiveMotionActive
        let wordGranularity = isWordDisplayGranularity
        let baseKind = normalizedKind
        let pendingPose = expressive
            ? KaraokeExpressiveMotion.pendingPose(active: active, positionMs: paintPositionMs,
                                                  lineStartMs: Double(startTimeMs), lineEndMs: Double(endTimeMs))
            : 0
        for (index, syllable) in displaySyllables.enumerated() {
            let fillTiming = fillTimings.indices.contains(index)
                ? fillTimings[index]
                : KaraokeSyllableTimingNormalizer.FillTiming(
                    startTimeMs: syllable.startTimeMs,
                    endTimeMs: syllable.endTimeMs
            )
            guard !syllable.text.isEmpty else { continue }
            let metadata = prepared.displayMetadata[index]
            let bounce = karaokeMotion(at: index, prepared: prepared, pendingPose: pendingPose,
                                       expressive: expressive)
            timedSegments.append(KaraokeSyllableSegment(
                id: index,
                text: syllable.text,
                rubyText: metadata.rubyText,
                fill: fillFraction(
                    startTimeMs: fillTiming.startTimeMs,
                    endTimeMs: fillTiming.endTimeMs,
                    wordGranularity: wordGranularity
                ),
                baseColor: segmentBaseColor(for: syllable),
                activeColor: segmentActiveColor(for: syllable),
                kind: segmentKind(for: syllable, baseKind: baseKind),
                bounceOffsetY: bounce.offsetY,
                bounceScale: bounce.scale,
                glow: bounce.glow,
                completedColorOpacity: completedColorOpacity,
                isWhitespace: metadata.isWhitespace
            ))
        }
#if DEBUG && os(iOS)
        if DebugFrameProbe.shared.recording, !timedSegments.isEmpty {
            DebugFrameProbe.shared.recordFill(
                singleLine: singleLine, active: active, lineStart: startTimeMs, lineEnd: endTimeMs,
                position: paintPositionMs,
                fill: timedSegments.reduce(0) { $0 + Double($1.fill) },
                bounce: timedSegments.map { Double($0.bounceOffsetY) }.min() ?? 0
            )
        }
#endif
        if !timedSegments.isEmpty {
            return timedSegments
        }
        return addingCulturalMarkers(to: untimedRubySegments(annotations: annotations))
    }

    private func untimedRubySegments(annotations: [FuriganaRepository.RubyAnnotation]) -> [KaraokeSyllableSegment] {
        guard !annotations.isEmpty else { return [] }
        let characters = text.map(String.init)
        guard !characters.isEmpty else { return [] }
        let color = active ? activeColor : baseColor
        var result: [KaraokeSyllableSegment] = []
        var cursor = 0
        var nextID = 0

        func append(_ value: String, ruby: String = "") {
            guard !value.isEmpty else { return }
            result.append(KaraokeSyllableSegment(
                id: nextID,
                text: value,
                rubyText: ruby,
                fill: 0,
                baseColor: color,
                activeColor: activeColor,
                kind: normalizedKind,
                bounceOffsetY: 0,
                bounceScale: 1,
                completedColorOpacity: completedColorOpacity,
                isWhitespace: value.unicodeScalars.allSatisfy { CharacterSet.whitespacesAndNewlines.contains($0) }
            ))
            nextID += 1
        }

        for annotation in annotations.sorted(by: { $0.start < $1.start }) {
            let start = max(cursor, min(characters.count, annotation.start))
            let end = max(start, min(characters.count, annotation.end))
            if cursor < start {
                for character in characters[cursor..<start] {
                    append(character)
                }
            }
            if start < end {
                append(characters[start..<end].joined(), ruby: annotation.reading)
                cursor = end
            }
        }
        if cursor < characters.count {
            for character in characters[cursor...] {
                append(character)
            }
        }
        return result
    }

    private func addingCulturalMarkers(
        to segments: [KaraokeSyllableSegment]
    ) -> [KaraokeSyllableSegment] {
        let markers = CulturalAnnotation.markerInsertions(
            in: text,
            annotations: culturalAnnotations
        )
        guard !markers.isEmpty, !segments.isEmpty else { return segments }
        var markerIndex = 0
        var sourceOffset = 0
        return segments.map { sourceSegment in
            var segment = sourceSegment
            let endOffset = sourceOffset + sourceSegment.text.count
            var localMarkers: [CulturalAnnotation.MarkerInsertion] = []
            while markerIndex < markers.count, markers[markerIndex].offset <= endOffset {
                let marker = markers[markerIndex]
                markerIndex += 1
                if marker.offset > sourceOffset {
                    localMarkers.append(marker)
                }
            }
            for marker in localMarkers.reversed() {
                let index = segment.text.index(
                    segment.text.startIndex,
                    offsetBy: marker.offset - sourceOffset
                )
                segment.text.insert(contentsOf: "[\(marker.number)]", at: index)
            }
            sourceOffset = endOffset
            return segment
        }
    }

    private var rubyAnnotations: [FuriganaRepository.RubyAnnotation] {
        FuriganaRepository.rubyAnnotations(text: text, markup: rubyText)
    }

    private var effectiveSyllables: [LyricsLine.Syllable] {
        if isLineDisplayGranularity {
            guard hasInlineStyles else { return [] }
            return syllables.filter { !$0.text.isEmpty }.map {
                $0.copying(startTimeMs: 0, endTimeMs: 0)
            }
        }
        let timed: [LyricsLine.Syllable]
        if syllables.contains(where: { $0.text.isEmpty }) {
            timed = syllables.filter { !$0.text.isEmpty }
        } else {
            timed = syllables
        }
        if !timed.isEmpty {
            return isWordDisplayGranularity
                ? KaraokeSyllableTimingNormalizer.groupedForWordDisplay(timed, locale: lyricsSegmentationLocale)
                : KaraokeSyllableTimingNormalizer.expandTimedChunks(timed)
        }
        guard syntheticTimingEnabled, endTimeMs > startTimeMs else { return [] }
        let characters = text.map(String.init)
        guard !characters.isEmpty else { return [] }
        let duration = endTimeMs - startTimeMs
        let synthetic = characters.enumerated().map { index, character in
            let start = startTimeMs + Int64((Double(duration) * Double(index) / Double(characters.count)).rounded())
            let end = startTimeMs + Int64((Double(duration) * Double(index + 1) / Double(characters.count)).rounded())
            return LyricsLine.Syllable(text: character, startTimeMs: start, endTimeMs: max(start, end))
        }
        return isWordDisplayGranularity
            ? KaraokeSyllableTimingNormalizer.groupedForWordDisplay(synthetic, locale: lyricsSegmentationLocale)
            : KaraokeSyllableTimingNormalizer.expandTimedChunks(synthetic)
    }

    private var fallbackColor: Color {
        active ? activeColor : baseColor
    }

    private var baseColor: Color {
        inactiveColor ?? activeColor.opacity(inactiveOpacity)
    }

    private var normalizedKind: String {
        let value = kind.trimmed.lowercased()
        return value.isEmpty ? "vocal" : value
    }

    private var hasInlineStyles: Bool {
        syllables.contains { $0.inlineStyle == true }
    }

    private var hasInlineEffects: Bool {
        syllables.contains {
            $0.inlineStyle == true
                && Self.continuousEffectKinds.contains(($0.styleKind ?? "").trimmed.lowercased())
        }
    }

    private func segmentKind(for syllable: LyricsLine.Syllable, baseKind: String) -> String {
        guard syllable.inlineStyle == true else { return baseKind }
        let value = (syllable.styleKind ?? "").trimmed.lowercased()
        return value.isEmpty ? baseKind : value
    }

    private func segmentActiveColor(for syllable: LyricsLine.Syllable) -> Color {
        guard syllable.inlineStyle == true,
              !(syllable.styleSpeaker ?? "").trimmed.isEmpty else {
            return activeColor
        }
        return LyricSpeakerPalette.activeColor(
            speaker: syllable.styleSpeaker ?? "",
            speakerColor: syllable.styleSpeakerColor ?? "",
            speakerFallback: syllable.styleSpeakerFallback ?? "",
            settings: speakerColors,
            useCreatorColors: useCreatorSpeakerColors
        )
    }

    private func segmentBaseColor(for syllable: LyricsLine.Syllable) -> Color {
        guard syllable.inlineStyle == true,
              !(syllable.styleSpeaker ?? "").trimmed.isEmpty else {
            return baseColor
        }
        return LyricSpeakerPalette.inactiveColor(
            speaker: syllable.styleSpeaker ?? "",
            speakerColor: syllable.styleSpeakerColor ?? "",
            speakerFallback: syllable.styleSpeakerFallback ?? "",
            settings: speakerColors,
            useCreatorColors: useCreatorSpeakerColors,
            distance: speakerColorDistance
        )
    }

    private var normalizedDisplayGranularity: String {
        AppSettings.normalizeKaraokeDisplayGranularity(displayGranularity)
    }

    private var isWordDisplayGranularity: Bool {
        normalizedDisplayGranularity == AppSettings.karaokeDisplayWord
    }

    private var isLineDisplayGranularity: Bool {
        normalizedDisplayGranularity == AppSettings.karaokeDisplayLine
    }

    private func requiresContinuousEffect(_ displayKind: String) -> Bool {
        // Inactive rows never animate, so they skip the text and unit scans below.
        guard active else { return false }
        let continuousKinds = Self.continuousEffectKinds
        if continuousKinds.contains(displayKind) { return true }
        return !LyricsTextShaping.requiresContinuousShaping(text) && syllables.contains {
            $0.inlineStyle == true && continuousKinds.contains(($0.styleKind ?? "").trimmed.lowercased())
        }
    }

    private func fillFraction(startTimeMs: Int64, endTimeMs: Int64, wordGranularity: Bool) -> CGFloat {
        // Retain the completed paint while the parent line moves and fades away.
        // Previously `active == false` reset every segment to its inactive color
        // in one frame at the line boundary.
        if endTimeMs > startTimeMs, positionMs >= endTimeMs {
            return 1
        }
        if wordGranularity {
            return positionMs >= startTimeMs ? 1 : 0
        }
        if positionMs >= endTimeMs {
            return 1
        }
        if positionMs <= startTimeMs || endTimeMs <= startTimeMs {
            return 0
        }
        return min(1, max(0, CGFloat(paintPositionMs - Double(startTimeMs)) / CGFloat(endTimeMs - startTimeMs)))
    }

    private var paintPositionMs: Double {
        continuousPositionMs ?? Double(positionMs)
    }

    private var preparedKaraoke: KaraokeRenderPreparationCache.Value {
        let key = KaraokeRenderPreparationCache.Key(
            text: text, ruby: rubyText, syllables: syllables, granularity: normalizedDisplayGranularity,
            locale: lyricsSegmentationLocale, annotations: culturalAnnotations,
            start: startTimeMs, end: endTimeMs, synthetic: syntheticTimingEnabled
        )
        return (sharedPreparationCache ?? preparationCache).value(for: key) {
            let source = effectiveSyllables
            let timings = isWordDisplayGranularity
                ? source.map { KaraokeSyllableTimingNormalizer.FillTiming(startTimeMs: $0.startTimeMs, endTimeMs: $0.endTimeMs) }
                : KaraokeSyllableTimingNormalizer.latinWordFillTimings(source)
            let sourceUnits = (syllables.isEmpty ? source : syllables).map {
                KaraokeMotionProfile.Unit(text: $0.text, startMs: Double($0.startTimeMs), endMs: Double($0.endTimeMs))
            }
            let displayUnits = source.enumerated().map { index, syllable in
                KaraokeMotionProfile.Unit(text: syllable.text, startMs: Double(timings[index].startTimeMs), endMs: Double(timings[index].endTimeMs))
            }
            // Expressive units are prepared with the row; the setting only decides whether they are read.
            let expressiveUnits = isLineDisplayGranularity ? [] : KaraokeExpressiveMotion.units(
                for: source.enumerated().map { index, syllable in
                    KaraokeExpressiveMotion.Segment(text: syllable.text, startMs: Double(timings[index].startTimeMs),
                                                    endMs: Double(timings[index].endTimeMs))
                },
                wordGranularity: isWordDisplayGranularity
            )
            return KaraokeRenderPreparationCache.Value(
                source: source,
                display: CulturalAnnotation.annotateSyllables(text: text, syllables: source, annotations: culturalAnnotations),
                fillTimings: timings, annotations: rubyAnnotations,
                motionProfiles: KaraokeMotionProfile.prepare(source: sourceUnits, display: displayUnits),
                expressiveUnits: expressiveUnits
            )
        }
    }

    private var expressiveMotionActive: Bool {
        bounceEnabled && karaokeExpressiveMotion && !accessibilityReduceMotion && !isLineDisplayGranularity
    }

    private func karaokeMotion(
        at index: Int,
        prepared: KaraokeRenderPreparationCache.Value,
        pendingPose: Double,
        expressive: Bool
    ) -> KaraokeBounceMetrics {
        guard expressive else {
            return karaokeBounce(profile: prepared.motionProfiles.indices.contains(index)
                ? prepared.motionProfiles[index] : nil)
        }
        guard prepared.expressiveUnits.indices.contains(index), let unit = prepared.expressiveUnits[index] else {
            return .idle
        }
        let values = KaraokeExpressiveMotion.values(unit, positionMs: paintPositionMs, pendingPose: pendingPose)
        guard values != .idle else { return .idle }
        return KaraokeBounceMetrics(offsetY: CGFloat(values.offsetEm) * bounceTextSize, scale: CGFloat(values.scale),
                                    glow: CGFloat(values.glow))
    }

    private func karaokeBounce(profile: KaraokeMotionProfile?) -> KaraokeBounceMetrics {
        guard bounceEnabled, !accessibilityReduceMotion, let profile else { return .idle }
        let values = profile.values(positionMs: paintPositionMs, textSize: Double(bounceTextSize))
        return KaraokeBounceMetrics(offsetY: CGFloat(values.offsetY), scale: CGFloat(values.scale))
    }

}

/// One preparation per unchanged row. Position, focus, color and font changes do not
/// invalidate timing/text work; those remain render inputs so user settings stay live.
final class KaraokeRenderPreparationCache {
    struct Key: Equatable {
        var text: String
        var ruby: String
        var syllables: [LyricsLine.Syllable]
        var granularity: String
        var locale: String
        var annotations: [CulturalAnnotation]
        var start: Int64
        var end: Int64
        var synthetic: Bool
    }
    struct Value {
        var source: [LyricsLine.Syllable]
        var display: [LyricsLine.Syllable]
        var fillTimings: [KaraokeSyllableTimingNormalizer.FillTiming]
        var annotations: [FuriganaRepository.RubyAnnotation]
        var motionProfiles: [KaraokeMotionProfile?]
        var expressiveUnits: [KaraokeExpressiveMotion.Unit?]
        var displayMetadata: [DisplayMetadata]

        init(
            source: [LyricsLine.Syllable],
            display: [LyricsLine.Syllable],
            fillTimings: [KaraokeSyllableTimingNormalizer.FillTiming],
            annotations: [FuriganaRepository.RubyAnnotation],
            motionProfiles: [KaraokeMotionProfile?],
            expressiveUnits: [KaraokeExpressiveMotion.Unit?] = []
        ) {
            self.source = source
            self.display = display
            self.fillTimings = fillTimings
            self.annotations = annotations
            self.motionProfiles = motionProfiles
            self.expressiveUnits = expressiveUnits
            // Ruby overlap and whitespace depend on prepared text, not playback.
            // Preserve source offsets before cultural markers enlarge display text.
            var sourceOffset = 0
            self.displayMetadata = display.enumerated().map { index, syllable in
                let sourceLength = source.indices.contains(index)
                    ? source[index].text.count
                    : syllable.text.count
                defer { sourceOffset += sourceLength }
                return DisplayMetadata(
                    rubyText: syllable.text.isEmpty ? "" : Self.rubyReading(
                        start: sourceOffset, length: sourceLength, annotations: annotations
                    ),
                    isWhitespace: syllable.text.unicodeScalars.allSatisfy {
                        CharacterSet.whitespacesAndNewlines.contains($0)
                    }
                )
            }
        }

        private static func rubyReading(
            start: Int,
            length: Int,
            annotations: [FuriganaRepository.RubyAnnotation]
        ) -> String {
            guard length > 0 else { return "" }
            let end = start + length
            return annotations.compactMap { annotation in
                guard annotation.start < end, annotation.end > start else { return nil }
                let value = annotation.reading(overlapStart: start, overlapEnd: end)
                return value.isEmpty ? nil : value
            }.joined(separator: " ")
        }
    }
    struct DisplayMetadata {
        var rubyText: String
        var isWhitespace: Bool
    }
    private var key: Key?
    private var prepared: Value?

    func value(for next: Key, prepare: () -> Value) -> Value {
        if key == next, let prepared { return prepared }
#if DEBUG && os(iOS)
        MainActor.assumeIsolated { debugProbeCount(.preparationMiss) }
#endif
        let value = prepare()
        key = next
        prepared = value
        return value
    }
}

/// A PiP frame gets a fresh SwiftUI root. Keep expensive text/timing preparation
/// outside that root while retaining independent caches for simultaneous voices.
final class KaraokeRenderPreparationStore {
    private var rows = BoundedLRUCache<String, KaraokeRenderPreparationCache>(capacity: 32)

    func cache(for slot: String) -> KaraokeRenderPreparationCache {
        if let cached = rows.value(forKey: slot) { return cached }
        let cache = KaraokeRenderPreparationCache()
        rows.insert(cache, forKey: slot)
        return cache
    }

    func removeAll() { rows.removeAll() }
}

private struct KaraokeBounceMetrics {
    static let idle = KaraokeBounceMetrics(offsetY: 0, scale: 1)

    var offsetY: CGFloat
    var scale: CGFloat
    var glow: CGFloat = 0
}

private struct KaraokeSyllableSegment: Identifiable {
    var id: Int
    var text: String
    var rubyText: String = ""
    var fill: CGFloat
    var baseColor: Color
    var activeColor: Color
    var kind: String
    var bounceOffsetY: CGFloat
    var bounceScale: CGFloat
    var glow: CGFloat = 0
    var completedColorOpacity: CGFloat
    var isWhitespace: Bool
}

private struct KaraokeWhitespaceLayoutKey: LayoutValueKey {
    static let defaultValue = false
}

private struct KaraokeSyllableSegmentView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var segment: KaraokeSyllableSegment
    var kind: String
    var active: Bool
    var nowMs: Double
    var textSize: CGFloat
    var rowSeed: Int

    var body: some View {
#if DEBUG && os(iOS)
        let _ = debugProbeCount(.glyphBody)
#endif
        VStack(spacing: 0) {
            if !segment.rubyText.isEmpty {
                Text(segment.rubyText)
                    .font(.system(size: max(9, textSize * 0.42), weight: .semibold))
                    .minimumScaleFactor(dynamicTypeSize.isAccessibilitySize ? 0.85 : 1)
                    .foregroundStyle(segment.baseColor.opacity(0.84))
                    .overlay {
                        if segment.fill > 0 {
                            Text(segment.rubyText)
                                .font(.system(size: max(9, textSize * 0.42), weight: .semibold))
                                .foregroundStyle(segment.activeColor.opacity(0.84 * segment.completedColorOpacity))
                        }
                    }
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            Text(segment.text)
                .foregroundStyle(segment.baseColor)
                .overlay(alignment: .leading) {
                    if segment.fill > 0 {
                        Text(segment.text)
                            .foregroundStyle(segment.activeColor)
                            .opacity(segment.completedColorOpacity)
                            .mask(KaraokeFillMask(fill: segment.fill))
                            .allowsHitTesting(false)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
        }
        .fixedSize(horizontal: true, vertical: false)
            .scaleEffect(segment.bounceScale, anchor: .bottom)
            .offset(y: segment.bounceOffsetY)
            .modifier(KaraokeExpressiveGlowModifier(glow: segment.glow, color: segment.activeColor, radius: textSize * 0.12))
            .modifier(LyricGlyphEffectModifier(kind: kind, active: active, nowMs: nowMs, textSize: textSize, segmentIndex: segment.id, rowSeed: rowSeed, color: segment.activeColor))
            .layoutValue(key: KaraokeWhitespaceLayoutKey.self, value: segment.isWhitespace)
    }
}

/// Expressive motion glows in the active color while a unit swells, like PC's 0.24em text shadow.
private struct KaraokeExpressiveGlowModifier: ViewModifier {
    var glow: CGFloat
    var color: Color
    var radius: CGFloat

    @ViewBuilder
    func body(content: Content) -> some View {
        if glow > 0.005 {
            content.shadow(color: color.opacity(Double(min(1, glow))), radius: radius)
        } else {
            content
        }
    }
}

private struct LyricLineMotionModifier: ViewModifier {
    var kind: String
    var active: Bool
    var nowMs: Double
    var textSize: CGFloat
    var rowSeed: Int = 0

    func body(content: Content) -> some View {
        let motion = motionValues
        content
            .offset(x: motion.x, y: motion.y)
            .rotationEffect(.degrees(motion.rotation))
            .scaleEffect(motion.scale)
    }

    private var motionValues: (x: CGFloat, y: CGFloat, rotation: Double, scale: CGFloat) {
        guard active else { return (0, 0, 0, 1) }
        let effectNowMs = nowMs + Double(rowSeed) * 73
        switch kind {
        case "effect":
            let step = Int(effectNowMs / 45) % 4
            let x: [CGFloat] = [0, -0.5, 0.45, -0.25]
            let y: [CGFloat] = [0, 0.25, -0.25, -0.35]
            return (x[step], y[step], 0, 1)
        case "adlib":
            return (0, CGFloat(KaraokeEffectTiming.adlibOffset(timeMs: effectNowMs)) * textSize, 0, 1)
        case "pulse":
            return (0, 0, 0, 1 + positiveSine(effectNowMs, periodMs: 940) * 0.025)
        case "bounce":
            return (0, CGFloat(KaraokeEffectTiming.bounceOffset(timeMs: effectNowMs)) * textSize, 0, 1)
        case "sway":
            let wave = signedSine(effectNowMs, periodMs: 1_350)
            return (wave * textSize * 0.0245, 0, Double(wave * 0.84), 1)
        case "float":
            return (0, -positiveSine(effectNowMs, periodMs: 1_650) * textSize * 0.09, Double(signedSine(effectNowMs, periodMs: 1_650) * 0.45), 1)
        case "pop":
            return (0, 0, 0, CGFloat(KaraokeEffectTiming.popScale(timeMs: effectNowMs)))
        case "glitch":
            let step = Int(effectNowMs / 35) % 32
            if step == 5 || step == 19 { return (textSize * 0.035, -textSize * 0.01, 0, 1) }
            if step == 6 || step == 20 { return (-textSize * 0.035, textSize * 0.01, 0, 1) }
            return (0, 0, 0, 1)
        default:
            return (0, 0, 0, 1)
        }
    }

    private func signedSine(_ valueMs: Double, periodMs: Double) -> CGFloat {
        CGFloat(sin(valueMs.truncatingRemainder(dividingBy: periodMs) / periodMs * .pi * 2))
    }
}

private struct LyricGlyphEffectModifier: ViewModifier {
    var kind: String
    var active: Bool
    var nowMs: Double
    var textSize: CGFloat
    var segmentIndex: Int
    var rowSeed: Int = 0
    var color: Color

    func body(content: Content) -> some View {
        let effect = effectValues
        content
            .opacity(effect.opacity)
            .shadow(
                color: effect.shadowColor,
                radius: effect.shadowRadius,
                x: effect.shadowX,
                y: effect.shadowY
            )
            .offset(y: effect.waveOffset)
    }

    private var effectValues: (
        opacity: Double,
        shadowColor: Color,
        shadowRadius: CGFloat,
        shadowX: CGFloat,
        shadowY: CGFloat,
        waveOffset: CGFloat
    ) {
        guard active else { return (1, .clear, 0, 0, 0, 0) }
        let waveOffset: CGFloat
        if kind == "wave" {
            let phaseTime = nowMs + Double(rowSeed) * 95 + Double(segmentIndex) * 62
            waveOffset = CGFloat(KaraokeEffectTiming.waveOffset(timeMs: phaseTime)) * textSize
        } else {
            waveOffset = 0
        }

        switch kind {
        case "sparkle":
            let glow = positiveSine(nowMs, periodMs: 1_180)
            return (1, color.opacity(Double(70 + glow * 90) / 255), textSize * (0.07 + glow * 0.18), 0, 0, waveOffset)
        case "echo":
            return (1, color.opacity(78.0 / 255.0), textSize * 0.12, textSize * 0.06, textSize * 0.035, waveOffset)
        case "whisper":
            let amount = positiveSine(nowMs, periodMs: 1_450)
            return (0.76 + Double(1 - amount) * 0.12, .clear, 0, 0, 0, waveOffset)
        case "glow":
            let glow = 0.55 + positiveSine(nowMs, periodMs: 2_800) * 0.30
            return (1, color.opacity(105.0 / 255.0), textSize * (0.14 + glow * 0.14), 0, 0, waveOffset)
        case "blur":
            let blur = 0.30 + positiveSine(nowMs, periodMs: 1_500) * 0.35
            let opacity = 0.90 + Double(1 - blur) * 0.08
            return (opacity, color.opacity(70.0 / 255.0), textSize * blur * 0.055, 0, 0, waveOffset)
        case "flicker":
            let phase = nowMs.truncatingRemainder(dividingBy: 1_220) / 1_220
            let opacity = ((phase > 0.12 && phase < 0.15) || (phase > 0.52 && phase < 0.56)) ? 0.78 : 1
            return (opacity, .clear, 0, 0, 0, waveOffset)
        case "glitch":
            return (1, Color(red: 111 / 255, green: 211 / 255, blue: 1).opacity(78.0 / 255.0), 0, textSize * 0.04, 0, waveOffset)
        default:
            return (1, .clear, 0, 0, 0, waveOffset)
        }
    }
}

private struct KaraokeFillMask: View {
    var fill: CGFloat

    var body: some View {
        GeometryReader { geometry in
            let width = max(0, geometry.size.width)
            let height = max(0, geometry.size.height)
            let safeFill = min(1, max(0, fill))
            let fillWidth = width * safeFill
            let softWidth = min(7, max(0, width * 0.30))
            let solidWidth = safeFill >= 0.995 ? width : max(0, fillWidth - softWidth * 0.42)
            let softEnd = safeFill >= 0.995 ? width : min(width, fillWidth + softWidth)
            HStack(spacing: 0) {
                Rectangle()
                    .fill(.white)
                    .frame(width: solidWidth, height: height)
                if safeFill < 0.995, softEnd > solidWidth {
                    LinearGradient(
                        stops: [
                            .init(color: .white, location: 0),
                            .init(color: .white, location: 0.34),
                            .init(color: .white.opacity(0), location: 1)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: softEnd - solidWidth, height: height)
                }
            }
            .frame(width: width, height: height, alignment: .leading)
        }
    }
}

private struct KaraokeSegmentFlowLayout: Layout {
    var alignment: TextAlignment
    var rowSpacing: CGFloat = 0
    var wraps: Bool = true

    struct Cache {
        var sizes: [CGSize]
        var whitespace: [Bool]
        var rows: [KaraokeSegmentLayoutRow] = []
        var rowWidth: CGFloat?
        var rowSpacing: CGFloat = 0
    }

    func makeCache(subviews: Subviews) -> Cache {
#if DEBUG && os(iOS)
        MainActor.assumeIsolated { debugProbeCount(.flowLayoutMake) }
#endif
        return Cache(sizes: subviews.map { $0.sizeThatFits(.unspecified) },
              whitespace: subviews.map { $0[KaraokeWhitespaceLayoutKey.self] })
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
#if DEBUG && os(iOS)
        MainActor.assumeIsolated { debugProbeCount(.flowLayoutUpdate) }
#endif
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let whitespace = subviews.map { $0[KaraokeWhitespaceLayoutKey.self] }
        // Fill/motion changes leave intrinsic sizes intact. Fonts, ruby, content and
        // Dynamic Type still invalidate the measured layout when their sizes change.
        if sizes != cache.sizes || whitespace != cache.whitespace {
            cache = Cache(sizes: sizes, whitespace: whitespace)
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let maxWidth = wraps
            ? max(1, proposal.width ?? CGFloat.greatestFiniteMagnitude)
            : CGFloat.greatestFiniteMagnitude
        let rows = cachedRows(cache: &cache, maxWidth: maxWidth)
        let contentWidth = rows.map(\.width).max() ?? 0
        let contentHeight = rows.last.map { $0.y + $0.height } ?? 0
        return CGSize(width: wraps ? (proposal.width ?? contentWidth) : contentWidth, height: contentHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let maxWidth = wraps ? max(1, bounds.width) : CGFloat.greatestFiniteMagnitude
        let rows = cachedRows(cache: &cache, maxWidth: maxWidth)
        for row in rows {
            var x = bounds.minX + horizontalOffset(rowWidth: row.width, containerWidth: bounds.width)
            for index in row.indices {
                let size = cache.sizes[index]
                subviews[index].place(
                    at: CGPoint(x: x, y: bounds.minY + row.y + max(0, row.height - size.height)),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(size)
                )
                x += size.width
            }
        }
    }

    private func cachedRows(cache: inout Cache, maxWidth: CGFloat) -> [KaraokeSegmentLayoutRow] {
        if cache.rowWidth == maxWidth, cache.rowSpacing == rowSpacing { return cache.rows }
        var rows: [KaraokeSegmentLayoutRow] = []
        var currentIndices: [Int] = []
        var currentWidth: CGFloat = 0
        var currentHeight: CGFloat = 0
        var y: CGFloat = 0

        func flushRow() {
            guard !currentIndices.isEmpty else { return }
            rows.append(KaraokeSegmentLayoutRow(indices: currentIndices, width: currentWidth, height: currentHeight, y: y))
            y += currentHeight + rowSpacing
            currentIndices = []
            currentWidth = 0
            currentHeight = 0
        }

        let units = makeWrapUnits(whitespace: cache.whitespace)
        for unit in units {
            let sizes = unit.map { cache.sizes[$0] }
            let separatorCount = unit.prefix { cache.whitespace[$0] }.count
            let phraseIndices = Array(unit.dropFirst(separatorCount))
            let separatorWidth = sizes.prefix(separatorCount).reduce(0) { $0 + $1.width }
            let phraseWidth = sizes.dropFirst(separatorCount).reduce(0) { $0 + $1.width }
            if phraseWidth <= maxWidth {
                let spacingWidth = currentIndices.isEmpty ? 0 : separatorWidth
                if !currentIndices.isEmpty, currentWidth + spacingWidth + phraseWidth > maxWidth {
                    flushRow()
                }
                if !currentIndices.isEmpty {
                    currentIndices.append(contentsOf: unit.prefix(separatorCount))
                    currentWidth += separatorWidth
                }
                currentIndices.append(contentsOf: phraseIndices)
                currentWidth += phraseWidth
                currentHeight = max(currentHeight, sizes.map(\.height).max() ?? 0)
                continue
            }
            // Only an oversized single phrase falls back to its constituent glyph/syllable segments.
            for index in phraseIndices {
                let size = cache.sizes[index]
                if !currentIndices.isEmpty, currentWidth + size.width > maxWidth {
                    flushRow()
                }
                currentIndices.append(index)
                currentWidth += size.width
                currentHeight = max(currentHeight, size.height)
            }
        }
        flushRow()
        cache.rows = rows
        cache.rowWidth = maxWidth
        cache.rowSpacing = rowSpacing
        return rows
    }

    private func makeWrapUnits(whitespace: [Bool]) -> [[Int]] {
        var units: [[Int]] = []
        var current: [Int] = []
        for index in whitespace.indices {
            if whitespace[index] {
                if current.contains(where: { !whitespace[$0] }) {
                    units.append(current)
                    current = []
                }
                current.append(index)
            } else {
                current.append(index)
            }
        }
        if current.contains(where: { !whitespace[$0] }) {
            units.append(current)
        }
        return units
    }

    private func horizontalOffset(rowWidth: CGFloat, containerWidth: CGFloat) -> CGFloat {
        switch alignment {
        case .center:
            return max(0, (containerWidth - rowWidth) * 0.5)
        case .trailing:
            return max(0, containerWidth - rowWidth)
        default:
            return 0
        }
    }
}

private struct KaraokeSegmentLayoutRow {
    var indices: [Int]
    var width: CGFloat
    var height: CGFloat
    var y: CGFloat
}

#if DEBUG
private struct MainLyricPreviewSlideDebugPreview: View {
    private let durationMs: Int64 = 10_000

    var body: some View {
        let positionMs = debugPositionMs
        VStack(spacing: 28) {
            Text("Main preview \(positionMs / 100) %")
                .font(.pretendard(15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.62))
            VStack(spacing: 4) {
                ForEach(rows) { row in
                    MainLyricPreviewRowView(row: row, positionMs: positionMs)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 12)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.035, green: 0.04, blue: 0.06))
        .ignoresSafeArea()
    }

    private var debugPositionMs: Int64 {
        let rawValue = ProcessInfo.processInfo.environment["IVLYRICS_DEBUG_MAIN_PREVIEW_POSITION_MS"] ?? "5000"
        return min(durationMs, max(0, Int64(rawValue) ?? 5_000))
    }

    private var rows: [MainLyricPreviewRow] {
        let original = "This deliberately long main lyric preview stays on one line and moves with its synchronized duration"
        return [
            MainLyricPreviewRow(
                text: original,
                primary: true,
                syllables: debugSyllables(original),
                slotId: AppSettings.typoMainPreviewOriginal,
                lineStartTimeMs: 0,
                lineEndTimeMs: durationMs
            ),
            MainLyricPreviewRow(
                text: "번역 가사 역시 줄바꿈 없이 같은 싱크 진행률에 맞춰 부드럽게 가로로 이동합니다",
                primary: false,
                slotId: AppSettings.typoMainPreviewTranslation,
                lineStartTimeMs: 0,
                lineEndTimeMs: durationMs
            ),
            MainLyricPreviewRow(
                text: "Short centered lyric",
                primary: false,
                slotId: AppSettings.typoMainPreviewPronunciation,
                lineStartTimeMs: 0,
                lineEndTimeMs: durationMs
            )
        ]
    }

    private func debugSyllables(_ text: String) -> [LyricsLine.Syllable] {
        let parts = text.split(separator: " ", omittingEmptySubsequences: false)
        return parts.enumerated().map { index, part in
            let value = index + 1 < parts.count ? String(part) + " " : String(part)
            let start = durationMs * Int64(index) / Int64(parts.count)
            let end = durationMs * Int64(index + 1) / Int64(parts.count)
            return LyricsLine.Syllable(text: value, startTimeMs: start, endTimeMs: end)
        }
    }
}

private struct PictureInPictureLayoutDebugPreview: View {
    let controller: LyricsPictureInPictureController

    var body: some View {
        let environment = ProcessInfo.processInfo.environment
        let orientation = AppSettings.normalizePipOrientation(
            environment["IVLYRICS_DEBUG_PIP_ORIENTATION"] ?? AppSettings.pipOrientationLandscape
        )
        let showArtwork = environment["IVLYRICS_DEBUG_PIP_ARTWORK"] != "0"
        let backgroundMode = AppSettings.normalizePipBackgroundMode(
            environment["IVLYRICS_DEBUG_PIP_BACKGROUND"] ?? AppSettings.pipBackgroundCover
        )
        // Redraw periodically so a frame reflects the track state once it arrives.
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            Image(uiImage: controller.debugFrameImage(orientation: orientation, showArtwork: showArtwork, backgroundMode: backgroundMode))
                .resizable()
                .interpolation(.none)
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.black)
                .ignoresSafeArea()
        }
    }
}

private struct KaraokeEffectsDebugPreview: View {
    private let kinds = [
        "effect", "adlib", "pulse",
        "bounce", "sway", "float",
        "pop", "glitch", "wave",
        "sparkle", "echo", "whisper",
        "glow", "blur", "flicker"
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Android lyric effects")
                .font(.pretendard(16, weight: .semibold))
                .foregroundStyle(.white.opacity(0.64))
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3),
                spacing: 12
            ) {
                ForEach(Array(kinds.enumerated()), id: \.offset) { index, kind in
                    SyllableKaraokeText(
                        text: kind,
                        syllables: [],
                        startTimeMs: 0,
                        endTimeMs: 10_000,
                        positionMs: 5_000,
                        active: true,
                        activeColor: effectColor(index),
                        alignment: .center,
                        kind: kind,
                        bounceTextSize: 18,
                        effectRowSeed: index
                    )
                    .font(.pretendard(18, weight: .bold))
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 6))
                }
            }
            HStack(spacing: 10) {
                ForEach(0..<3, id: \.self) { index in
                    SyllableKaraokeText(
                        text: "V\(index + 1)",
                        syllables: [],
                        startTimeMs: 0,
                        endTimeMs: 10_000,
                        positionMs: 5_000,
                        active: true,
                        activeColor: effectColor(index),
                        alignment: .center,
                        kind: "wave",
                        bounceTextSize: 18,
                        effectRowSeed: index
                    )
                    .font(.pretendard(18, weight: .bold))
                    .frame(maxWidth: .infinity, minHeight: 42)
                    .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 6))
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .background(Color(red: 0.035, green: 0.04, blue: 0.06))
        .ignoresSafeArea()
    }

    private func effectColor(_ index: Int) -> Color {
        let colors: [Color] = [
            .white,
            Color(red: 0.58, green: 0.86, blue: 1),
            Color(red: 1, green: 0.62, blue: 0.78)
        ]
        return colors[index % colors.count]
    }
}

private struct LyricsMotionDebugPreview: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 38) {
            Text("Interlude motion")
                .font(.pretendard(15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.62))
            LyricsInterludeView(
                info: InterludeInfo(startTimeMs: 0, endTimeMs: 12_000, kind: "break", automatic: true),
                active: true,
                displayDistance: 0,
                showLabel: true,
                alignment: "left"
            )
            Text("Stable lyric below")
                .font(.pretendard(28, weight: .bold))
                .foregroundStyle(.white)

            Text("Main preview loading")
                .font(.pretendard(15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.62))
            MainLyricPreviewLoadingSkeleton()
                .frame(maxWidth: .infinity)

            Text("Full lyrics loading")
                .font(.pretendard(15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.62))
            LyricsLoadingSkeleton()
                .frame(maxWidth: .infinity)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .background(Color(red: 0.04, green: 0.045, blue: 0.065))
        .ignoresSafeArea()
    }
}

private struct KaraokeDebugPreview: View {
    @EnvironmentObject private var settings: AppSettings
    private var arabicPreviewEnabled: Bool {
        ProcessInfo.processInfo.environment["IVLYRICS_DEBUG_KARAOKE_ARABIC"] == "1"
    }
    private var longText: String {
        arabicPreviewEnabled ? "تايهة و توهتك في القصة ويايا" : "Someone to die for you and more"
    }
    private var rangeStyledLine: LyricsLine {
        let baseLine = LyricsLine(startTimeMs: 0, endTimeMs: 6_000, text: "ABCDEF")
        return SyncDataApplier.applyWithDiagnostics(
            baseLyrics: [baseLine],
            syncBody: [
                "version": 5,
                "lines": [[
                    "start": 0,
                    "end": 5,
                    "chars": [0.0, 1.0, 2.0, 3.0, 4.0, 5.0],
                    "granularity": "character",
                    "kind": "vocal",
                    "styleRanges": [[
                        "start": 2,
                        "end": 3,
                        "kind": "wave",
                        "speaker": "FEMALE 1"
                    ]]
                ]]
            ],
            track: nil
        ).lines.first ?? baseLine
    }

    var body: some View {
        let _ = settings.typographyRevision
        let _ = settings.speakerColorRevision
        let typography = settings.typographySettings()
        let speakerColors = settings.speakerColorSettings()
        VStack(alignment: .leading, spacing: 44) {
            Text("Synthetic line sync at 50%")
                .font(.pretendard(15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.62))
            SyllableKaraokeText(
                text: longText,
                syllables: [],
                startTimeMs: 0,
                endTimeMs: 10_000,
                positionMs: 5_000,
                active: true,
                activeColor: .white,
                alignment: arabicPreviewEnabled ? .trailing : .leading,
                bounceEnabled: false,
                bounceTextSize: 38,
                syntheticTimingEnabled: true
            )
            .font(.pretendard(38, weight: .bold))
            .frame(width: 320, alignment: arabicPreviewEnabled ? .trailing : .leading)

            Text("C–D use range wave and speaker color")
                .font(.pretendard(15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.62))
            SyllableKaraokeText(
                text: "ABCDEF",
                syllables: rangeStyledLine.syllables,
                startTimeMs: 0,
                endTimeMs: 6_000,
                positionMs: 2_100,
                active: true,
                activeColor: Color(red: 0.48, green: 0.80, blue: 0.78),
                alignment: .leading,
                speakerColors: speakerColors,
                useCreatorSpeakerColors: settings.useSyncCreatorSpeakerColors,
                bounceEnabled: true,
                bounceTextSize: 52
            )
            .font(.pretendard(52, weight: .bold))

            Text("Lead and creator-colored background keep separate timing/colors")
                .font(.pretendard(15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.62))
            LyricsLineView(
                lineIndex: 0,
                line: multiVocalLine,
                originalText: multiVocalLine.text,
                active: true,
                animationActive: true,
                completedColorOpacity: 1,
                displayDistance: 0,
                progress: 0.52,
                positionMs: 2_100,
                alignment: "left",
                pronunciationLoading: false,
                translationLoading: false,
                typography: typography,
                speakerColors: speakerColors,
                onSeek: { _ in }
            )
            .equatable()
            .frame(width: 330)

            Text("System PiP keeps the same vocal stack")
                .font(.pretendard(15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.62))
            PictureInPictureKaraokeContent(
                line: multiVocalLine,
                positionMs: 2_100,
                alignment: .leading,
                frameAlignment: .leading,
                fontSize: 32,
                speakerColors: speakerColors,
                useCreatorSpeakerColors: settings.useSyncCreatorSpeakerColors,
                karaokeDisplayGranularity: AppSettings.karaokeDisplayCharacter,
                syncedLyricsKaraokeAnimationEnabled: true,
                bounceEnabled: true
            )
            .frame(width: 330, height: 100, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .padding(36)
        .background(Color(red: 0.04, green: 0.045, blue: 0.065))
        .ignoresSafeArea()
    }

    private var multiVocalLine: LyricsLine {
        let baseLine = LyricsLine(
            startTimeMs: 0,
            endTimeMs: 3_600,
            text: "LEADDUET"
        )
        let syncBody: [String: Any] = [
            "version": 2,
            "lines": [[
                "start": 0,
                "end": 7,
                "chars": [0.0, 0.4, 0.8, 1.2, 1.6, 2.0, 2.4, 2.8],
                "speaker": "MALE 1",
                "kind": "vocal",
                "parallel": [
                    "parts": [
                        [
                            "id": "lead",
                            "role": "lead",
                            "speaker": "MALE 1",
                            "kind": "vocal",
                            "ranges": [["start": 0, "end": 3]],
                            "chars": [0.0, 0.4, 0.8, 1.2]
                        ],
                        [
                            "id": "background",
                            "role": "background",
                            "speaker": "FEMALE CUSTOM",
                            "speaker-color": "#ff4fa3",
                            "speaker-fallback": "female-1",
                            "kind": "vocal",
                            "ranges": [["start": 4, "end": 7]],
                            "chars": [1.2, 1.8, 2.4, 3.0]
                        ]
                    ]
                ]
            ]]
        ]
        if let parsed = SyncDataApplier.applyWithDiagnostics(
            baseLyrics: [baseLine],
            syncBody: syncBody,
            track: nil
        ).lines.first,
           parsed.vocalParts.count == 2 {
            return parsed
        }

        let lead = LyricsLine.VocalPart(
            id: "lead",
            role: "lead",
            speaker: "MALE 1",
            kind: "vocal",
            text: "LEAD",
            syllables: timedSyllables("LEAD", startTimeMs: 0, stepMs: 800)
        )
        let background = LyricsLine.VocalPart(
            id: "background",
            role: "background",
            speaker: "FEMALE CUSTOM",
            speakerColor: "#ff4fa3",
            speakerFallback: "female-1",
            kind: "vocal",
            text: "DUET",
            syllables: timedSyllables("DUET", startTimeMs: 1_200, stepMs: 600)
        )
        return LyricsLine(
            startTimeMs: 0,
            endTimeMs: 3_600,
            text: "LEADDUET",
            speaker: "MALE 1",
            vocalParts: [background, lead]
        )
    }

    private func timedSyllables(_ text: String, startTimeMs: Int64, stepMs: Int64) -> [LyricsLine.Syllable] {
        text.enumerated().map { index, character in
            let start = startTimeMs + Int64(index) * stepMs
            return LyricsLine.Syllable(text: String(character), startTimeMs: start, endTimeMs: start + stepMs)
        }
    }
}
#endif

enum LyricSpeakerPalette {
    /// Every distance-based lyric color is constant beyond this distance: inactive text clamps
    /// at 2.6 (also after a vocal part's +0.45), supplements at 2.8, interlude bars at 2.6.
    static let maximumEffectiveDistance = 2.8

    private struct ResolutionCacheKey: Hashable {
        var speaker: String
        var speakerColor: String
        var speakerFallback: String
        var settings: AppSettings.SpeakerColorSettings
        var useCreatorColors: Bool
    }

    private struct SpeakerResolution {
        var resolvedColor: Color?
        var activeColor: Color
        var inactiveAlpha: Double
    }

    private final class ResolutionCache: @unchecked Sendable {
        private static let limit = 128
        private let lock = NSLock()
        private var values: [ResolutionCacheKey: SpeakerResolution] = [:]

        func value(
            for key: ResolutionCacheKey,
            create: () -> SpeakerResolution
        ) -> SpeakerResolution {
            lock.lock()
            if let value = values[key] {
                lock.unlock()
                return value
            }
            lock.unlock()

            let value = create()
            lock.lock()
            defer { lock.unlock() }
            if let existing = values[key] {
                return existing
            }
            if values.count >= Self.limit {
                values.removeAll(keepingCapacity: true)
            }
            values[key] = value
            return value
        }
    }

    private static let resolutionCache = ResolutionCache()

    static func activeColor(speaker: String, settings: AppSettings.SpeakerColorSettings) -> Color {
        activeColor(
            speaker: speaker,
            speakerColor: "",
            speakerFallback: "",
            settings: settings,
            useCreatorColors: true
        )
    }

    static func activeColor(
        speaker: String,
        speakerColor: String,
        speakerFallback: String,
        settings: AppSettings.SpeakerColorSettings,
        useCreatorColors: Bool
    ) -> Color {
        speakerResolution(
            speaker: speaker,
            speakerColor: speakerColor,
            speakerFallback: speakerFallback,
            settings: settings,
            useCreatorColors: useCreatorColors
        ).activeColor
    }

    static func inactiveColor(
        speaker: String,
        speakerColor: String,
        speakerFallback: String,
        settings: AppSettings.SpeakerColorSettings,
        useCreatorColors: Bool,
        distance: Double
    ) -> Color {
        let resolution = speakerResolution(
            speaker: speaker,
            speakerColor: speakerColor,
            speakerFallback: speakerFallback,
            settings: settings,
            useCreatorColors: useCreatorColors
        )
        let baseAlpha = max(54.0, min(190.0, 185.0 - min(2.6, max(0, distance)) * 46.0))
        guard let color = resolution.resolvedColor else {
            return Color(red: 174 / 255, green: 181 / 255, blue: 195 / 255).opacity(baseAlpha / 255.0)
        }
        let distanceFactor = baseAlpha / 185.0
        let alpha = max(40.0, min(150.0, (255.0 * resolution.inactiveAlpha * distanceFactor).rounded()))
        return color.opacity(alpha / 255.0)
    }

    static func supplementInactiveColor(
        speaker: String,
        speakerColor: String,
        speakerFallback: String,
        settings: AppSettings.SpeakerColorSettings,
        useCreatorColors: Bool,
        distance: Double
    ) -> Color {
        let alpha = max(34.0, (105.0 - min(2.8, max(0, distance)) * 24.0).rounded()) / 255.0
        guard let color = speakerResolution(
            speaker: speaker,
            speakerColor: speakerColor,
            speakerFallback: speakerFallback,
            settings: settings,
            useCreatorColors: useCreatorColors
        ).resolvedColor else {
            return Color(red: 210 / 255, green: 216 / 255, blue: 226 / 255).opacity(alpha)
        }
        return color.opacity(alpha)
    }

    private static func speakerResolution(
        speaker: String,
        speakerColor: String,
        speakerFallback: String,
        settings: AppSettings.SpeakerColorSettings,
        useCreatorColors: Bool
    ) -> SpeakerResolution {
        let cacheKey = ResolutionCacheKey(
            speaker: speaker,
            speakerColor: speakerColor,
            speakerFallback: speakerFallback,
            settings: settings,
            useCreatorColors: useCreatorColors
        )
        return resolutionCache.value(for: cacheKey) {
            let key = normalizeSpeakerKey(speaker)
            let fallbackKey = fallbackCustomSpeakerKey(key, speakerFallback: speakerFallback)
            let resolvedColor: Color?
            if isCustomSpeakerKey(key), useCreatorColors, AppSettings.isHexColor(speakerColor) {
                resolvedColor = Color(hex: AppSettings.normalizeHexColor(speakerColor, fallback: "#ffffff"))
            } else {
                resolvedColor = speakerActiveColor(key: fallbackKey, settings: settings)
            }
            return SpeakerResolution(
                resolvedColor: resolvedColor,
                activeColor: resolvedColor ?? Color(hex: settings.hex(AppSettings.speakerColorNormal)),
                inactiveAlpha: speakerInactiveAlpha(fallbackKey)
            )
        }
    }

    private static func speakerActiveColor(key: String, settings: AppSettings.SpeakerColorSettings) -> Color? {
        switch key {
        case "speaker-b", "b":
            return Color(red: 139 / 255.0, green: 211 / 255.0, blue: 255 / 255.0)
        case "speaker-c", "c":
            return Color(red: 255 / 255.0, green: 209 / 255.0, blue: 102 / 255.0)
        case "speaker-d", "d":
            return Color(red: 196 / 255.0, green: 167 / 255.0, blue: 255 / 255.0)
        case "speaker-sfx", "sfx":
            return Color(red: 244 / 255.0, green: 166 / 255.0, blue: 200 / 255.0)
        default:
            if let color = numberedColor(key: key, prefix: "male", settings: settings) { return color }
            if let color = numberedColor(key: key, prefix: "female", settings: settings) { return color }
            if let color = numberedColor(key: key, prefix: "duet", settings: settings) { return color }
            return nil
        }
    }

    private static func isCustomSpeakerKey(_ key: String) -> Bool {
        switch key {
        case "custom", "speaker-custom", "male-custom", "speaker-male-custom",
             "female-custom", "speaker-female-custom", "duet-custom", "speaker-duet-custom":
            return true
        default:
            return false
        }
    }

    private static func fallbackCustomSpeakerKey(_ key: String, speakerFallback: String) -> String {
        switch key {
        case "custom", "speaker-custom":
            let fallback = normalizeSpeakerKey(speakerFallback)
            return ["male-1", "female-1", "duet-1"].contains(fallback) ? fallback : "male-1"
        case "male-custom", "speaker-male-custom":
            return "male-1"
        case "female-custom", "speaker-female-custom":
            return "female-1"
        case "duet-custom", "speaker-duet-custom":
            return "duet-1"
        default:
            return key
        }
    }

    private static func speakerInactiveAlpha(_ key: String) -> Double {
        switch key {
        case "speaker-b", "b", "speaker-sfx", "sfx":
            return 0.46
        case "speaker-c", "c", "speaker-d", "d":
            return 0.48
        default:
            for prefix in ["male", "female", "duet"] {
                if let index = speakerIndex(key: key, prefix: prefix) {
                    return index == 0 ? 0.52 : 0.50
                }
            }
            return 0.50
        }
    }

    private static func numberedColor(key: String, prefix: String, settings: AppSettings.SpeakerColorSettings) -> Color? {
        guard let index = speakerIndex(key: key, prefix: prefix), (0..<5).contains(index) else {
            return nil
        }
        return Color(hex: settings.hex("\(prefix)\(index + 1)"))
    }

    private static func speakerIndex(key: String, prefix: String) -> Int? {
        if key == prefix || key == "speaker-\(prefix)" {
            return 0
        }
        let candidates = [
            key.replacingOccurrences(of: "speaker-\(prefix)-", with: ""),
            key.replacingOccurrences(of: "speaker-\(prefix)", with: ""),
            key.replacingOccurrences(of: "\(prefix)-", with: ""),
            key.replacingOccurrences(of: prefix, with: "")
        ]
        for candidate in candidates where candidate != key {
            if candidate.isEmpty { return 0 }
            if let number = Int(candidate), number > 0 { return number - 1 }
        }
        return nil
    }

    private static func normalizeSpeakerKey(_ speaker: String) -> String {
        speaker
            .trimmed
            .lowercased()
            .replacingOccurrences(of: #"[_\s]+"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }
}

extension AppSettings.TypographySettings {
    func font(slotId: String, baseSize: CGFloat) -> Font {
        let style = style(slotId)
        return .pretendard(scaledSize(baseSize: baseSize, style: style), weight: style.fontWeight)
    }

    func font(slotId: String, baseSize: CGFloat, multiplier: Double) -> Font {
        let style = style(slotId)
        return .pretendard(scaledSize(baseSize: baseSize, style: style, multiplier: multiplier), weight: style.fontWeight)
    }

    func scaledSize(slotId: String, baseSize: CGFloat, multiplier: Double = 1) -> CGFloat {
        scaledSize(baseSize: baseSize, style: style(slotId), multiplier: multiplier)
    }

    private func scaledSize(baseSize: CGFloat, style: AppSettings.TypographyStyle, multiplier: Double = 1) -> CGFloat {
        let safeMultiplier = min(1.8, max(0.5, multiplier))
        return CGFloat(max(8, Double(baseSize) * style.scale * safeMultiplier))
    }
}

extension AppSettings.TypographyStyle {
    var fontWeight: Font.Weight {
        switch weight {
        case AppSettings.typoWeightBold:
            return .bold
        case AppSettings.typoWeightRegular:
            return .regular
        default:
            return .semibold
        }
    }
}

extension Color {
    init(hex: String) {
        let value = hex.trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var number: UInt64 = 0
        Scanner(string: value).scanHexInt64(&number)
        let red = Double((number >> 16) & 0xff) / 255.0
        let green = Double((number >> 8) & 0xff) / 255.0
        let blue = Double(number & 0xff) / 255.0
        self.init(red: red, green: green, blue: blue)
    }

    var hexRGB: String? {
        #if os(iOS)
        let uiColor = UIColor(self)
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard uiColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else {
            return nil
        }
        return String(
            format: "#%02x%02x%02x",
            Int((red * 255).rounded()),
            Int((green * 255).rounded()),
            Int((blue * 255).rounded())
        )
        #else
        return nil
        #endif
    }
}
