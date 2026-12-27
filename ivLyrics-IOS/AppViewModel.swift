import AuthenticationServices
import Combine
import Foundation

#if os(iOS)
import AVFoundation
import UIKit
#endif

@MainActor
final class PlaybackClock: ObservableObject {
    let objectWillChange = ObservableObjectPublisher()
    fileprivate(set) var nowPositionMs: Int64 = 0 {
        willSet { if publishes { objectWillChange.send() } }
    }
    /// Off while the app is in the background: picture in picture reads the position on its own, and the views that
    /// follow this clock are not on screen. Turning it on again publishes the position they missed.
    fileprivate var publishes = true {
        didSet { if publishes, !oldValue { objectWillChange.send() } }
    }

    /// Never publishes. A view that should stop following the clock observes it in place of the
    /// live one, which keeps the view's identity and state.
    static let never = PlaybackClock()
}

/// Publishes when the lyric list, its scroll view and the main-page preview would derive a
/// different state from the playback position (LyricsDisplayKey), and on every frame of a lyric
/// travel. Parts that paint continuously (timed karaoke, pronunciation fill, completed-color fades,
/// interlude entry, the preview slide) follow PlaybackClock themselves, so the list is not rebuilt
/// on every display frame.
@MainActor
final class LyricsDisplayClock: ObservableObject {
    /// Observed by a covered page; never publishes.
    static let frozen = LyricsDisplayClock()

    private var key: LyricsDisplayKey?

    /// nil publishes unconditionally (a frame of lyric travel).
    func update(_ next: LyricsDisplayKey?) {
        guard self !== Self.frozen else { return }
        if let next, next == key { return }
        key = next
        objectWillChange.send()
    }
}

/// Everything the lyric list, its scroll view and the main-page preview derive from the playback
/// position, except what rows paint continuously (LyricsTimelineDisplayBuilder
/// .lineFollowsPlaybackClock, interlude entry, the preview rows). The model compares it on every
/// display frame and republishes LyricsDisplayClock only when it changes.
struct LyricsDisplayKey: Equatable {
    struct LineState: Equatable {
        var index: Int
        var highlighted: Bool
        var animating: Bool
        /// LyricsTimelineDisplayBuilder.completedColorFadePhase.
        var fade: UInt8
    }

    /// Cached per query interval (TimelineIntervalCache); a new instance means different rows.
    var snapshot: LyricsTimelineDisplaySnapshot
    var previewItemID: String?
    var advancedItemID: String?
    var scrollTargetID: String?
    var activeLineIndices: [Int]
    var activeLineIndex: Int
    /// Lines that are highlighted, animating or fading.
    var lines: [LineState]
    var interludeEntering: Bool

    static func == (lhs: LyricsDisplayKey, rhs: LyricsDisplayKey) -> Bool {
        lhs.snapshot === rhs.snapshot
            && lhs.previewItemID == rhs.previewItemID
            && lhs.advancedItemID == rhs.advancedItemID
            && lhs.scrollTargetID == rhs.scrollTargetID
            && lhs.activeLineIndices == rhs.activeLineIndices
            && lhs.activeLineIndex == rhs.activeLineIndex
            && lhs.lines == rhs.lines
            && lhs.interludeEntering == rhs.interludeEntering
    }
}

extension LyricsTimelineDisplayBuilder {
    /// 0 before a line's completed-color fade, 1 while it runs, 2 after it.
    static func completedColorFadePhase(_ state: LyricsLinePlaybackVisualState) -> UInt8 {
        if state.highlighted || state.completedColorOpacity >= 1 { return 0 }
        return state.completedColorOpacity > 0 ? 1 : 2
    }

    /// Whether a line row paints from the playback clock at this moment: timed karaoke, timed
    /// vocal parts, the synced-line karaoke animation and the pronunciation fill while the row
    /// animates, and the completed-color fade of any row. Other rows only change with
    /// LyricsDisplayKey.
    static func lineFollowsPlaybackClock(
        line: LyricsLine,
        visualState: LyricsLinePlaybackVisualState,
        syncedLyricsKaraokeAnimation: Bool,
        pronunciationFill: PronunciationFirst.LineFill
    ) -> Bool {
        if completedColorFadePhase(visualState) == 1 { return true }
        guard visualState.animating else { return false }
        return syncedLyricsKaraokeAnimation
            || !line.vocalParts.isEmpty
            || pronunciationFill != .empty
            // Any syllables, even zero-length ones, switch at their start times.
            || !line.syllables.isEmpty
    }

    /// Lines that started this long ago are settled (past their hold, release and fade).
    private static let displayKeyLookbackMs: Int64 = 60_000

    static func displayKey(
        context: LyricsTimelineContext,
        positionMs: Int64,
        trackDurationMs: Int64,
        autoInstrumentalBreakEnabled: Bool,
        syncedLyricsKaraokeAnimation: Bool,
        vocalPartAnchorsEnabled: Bool,
        activeLineIndex: Int
    ) -> LyricsDisplayKey {
        let preview = previewItem(context: context, positionMs: positionMs, trackDurationMs: trackDurationMs,
                                  autoInstrumentalBreakEnabled: autoInstrumentalBreakEnabled)
        // The scroll and center look 300 ms ahead while the synced-line animation is on.
        let advanced = syncedLyricsKaraokeAnimation
            ? previewItem(context: context, positionMs: positionMs + 300, trackDurationMs: trackDurationMs,
                          autoInstrumentalBreakEnabled: autoInstrumentalBreakEnabled)
            : nil
        var lines: [LyricsDisplayKey.LineState] = []
        let earliestStartMs = positionMs - displayKeyLookbackMs
        for index in context.lines.indices {
            let startTimeMs = context.lines[index].startTimeMs
            guard startTimeMs <= positionMs, startTimeMs >= earliestStartMs else { continue }
            let state = playbackVisualState(context: context, lineIndex: index, positionMs: positionMs,
                                            trackDurationMs: trackDurationMs,
                                            autoInstrumentalBreakEnabled: autoInstrumentalBreakEnabled)
            let fade = completedColorFadePhase(state)
            guard state.highlighted || state.animating || fade == 1 else { continue }
            lines.append(.init(index: index, highlighted: state.highlighted, animating: state.animating, fade: fade))
        }
        var interludeEntering = false
        if syncedLyricsKaraokeAnimation, case .interlude(let info)? = preview {
            interludeEntering = InterludeTransition.entryOpacity(
                positionMs: Double(positionMs), startMs: info.startTimeMs, enabled: true) < 1
        }
        return LyricsDisplayKey(
            snapshot: displaySnapshot(context: context, positionMs: positionMs, trackDurationMs: trackDurationMs,
                                      autoInstrumentalBreakEnabled: autoInstrumentalBreakEnabled),
            previewItemID: preview?.id,
            advancedItemID: advanced?.id,
            scrollTargetID: scrollTargetID(context: context, positionMs: positionMs, trackDurationMs: trackDurationMs,
                                           autoInstrumentalBreakEnabled: autoInstrumentalBreakEnabled,
                                           vocalPartAnchorsEnabled: vocalPartAnchorsEnabled),
            activeLineIndices: activeLineIndices(context: context, positionMs: positionMs),
            activeLineIndex: activeLineIndex,
            lines: lines,
            interludeEntering: interludeEntering
        )
    }
}

/// Coarse companion of PlaybackClock for the progress bars and the elapsed and remaining time
/// labels. The playback clock publishes on every display frame, while a 3-4 minute track moves a
/// phone-wide bar by about a pixel every quarter second and the labels once a second. This clock
/// publishes only when one of them can change on screen: a whole second of elapsed or remaining
/// time, half a device pixel on the widest registered track, a duration change or a seek.
@MainActor
final class PlaybackProgressClock: ObservableObject {
    /// Observed by a covered page; never publishes.
    static let frozen = PlaybackProgressClock()

    private var trackPixelWidths: [UUID: CGFloat] = [:]
    private var publishedPositionMs: Int64?
    private var publishedDurationMs: Int64 = -1
    /// Off while the app is in the background, like PlaybackClock.publishes.
    fileprivate var publishes = true

    /// nil removes the track (it left the screen).
    func setTrackPixelWidth(_ pixels: CGFloat?, for id: UUID) {
        trackPixelWidths[id] = pixels
    }

    func update(positionMs: Int64, durationMs: Int64) {
        guard self !== Self.frozen, publishes else { return }
        if let published = publishedPositionMs, durationMs == publishedDurationMs,
           !Self.changesOnScreen(from: published, to: positionMs, durationMs: durationMs,
                                 widestTrackPixels: trackPixelWidths.values.max()) {
            return
        }
        publishedPositionMs = positionMs
        publishedDurationMs = durationMs
        objectWillChange.send()
    }

    nonisolated static func changesOnScreen(from published: Int64, to position: Int64, durationMs: Int64,
                                            widestTrackPixels: CGFloat?) -> Bool {
        guard position != published else { return false }
        // The labels show whole seconds of max(0, ms), truncated (androidPlayerTime).
        func seconds(_ ms: Int64) -> Int64 { max(0, ms) / 1_000 }
        if seconds(position) != seconds(published)
            || seconds(durationMs - position) != seconds(durationMs - published) {
            return true
        }
        guard durationMs > 0, let widestTrackPixels, widestTrackPixels > 0 else { return false }
        let clampedPosition = max(0, min(durationMs, position))
        let clampedPublished = max(0, min(durationMs, published))
        return Double(abs(clampedPosition - clampedPublished)) / Double(durationMs)
            * Double(widestTrackPixels) >= 0.5
    }
}

enum CreatorPrivacyState: Equatable {
    case signedOut
    case loading
    case notLoaded
    case publicProfile
    case privateProfile
}

struct FirstLanguagePrompt: Identifiable, Equatable {
    let sourceLang: String
    let languageName: String
    let trackKey: String

    var id: String { "\(trackKey)|\(sourceLang)" }
}

enum FirstLanguagePromptChoice {
    case original
    case pronunciation
    case translation
    case both
}

struct SpotifyWebAPIAuthorizationCoordinator {
    enum RequestAction: Equatable {
        case authorize
        case validateExistingAuthorization
        case waitForInFlightAuthorization
        case suppressedAfterFailure
    }

    enum CompletionAction: Equatable {
        case keepAppRemote
        case startWebAPIPolling
        case fallbackUnavailable
    }

    private(set) var authorizationInFlight = false
    private(set) var authorizationSuppressed = false
    private(set) var recoveryDeferredUntilActive = false
    private var pollingFallbackRequested = false

    mutating func request(
        storedAuthorizationAvailable: Bool,
        requiresPollingFallback: Bool
    ) -> RequestAction {
        if authorizationInFlight {
            pollingFallbackRequested = pollingFallbackRequested || requiresPollingFallback
            return .waitForInFlightAuthorization
        }
        if storedAuthorizationAvailable {
            authorizationInFlight = true
            pollingFallbackRequested = requiresPollingFallback
            return .validateExistingAuthorization
        }
        guard !authorizationSuppressed else { return .suppressedAfterFailure }
        authorizationInFlight = true
        pollingFallbackRequested = requiresPollingFallback
        return .authorize
    }

    mutating func complete(
        succeeded: Bool,
        appRemoteConnected: Bool
    ) -> CompletionAction {
        authorizationInFlight = false
        authorizationSuppressed = !succeeded
        let requiresPollingFallback = pollingFallbackRequested
        pollingFallbackRequested = false
        if succeeded {
            return requiresPollingFallback && !appRemoteConnected
                ? .startWebAPIPolling
                : .keepAppRemote
        }
        return requiresPollingFallback && !appRemoteConnected
            ? .fallbackUnavailable
            : .keepAppRemote
    }

    mutating func resetForUserInitiatedConnection() {
        guard !authorizationInFlight else { return }
        authorizationSuppressed = false
        recoveryDeferredUntilActive = false
        pollingFallbackRequested = false
    }

    mutating func deferRecoveryUntilActive() {
        authorizationInFlight = false
        authorizationSuppressed = false
        recoveryDeferredUntilActive = true
        pollingFallbackRequested = false
    }

    mutating func consumeDeferredRecovery() -> Bool {
        let deferred = recoveryDeferredUntilActive
        recoveryDeferredUntilActive = false
        return deferred
    }

    mutating func retryAfterInvalidStoredAuthorization() -> Bool {
        let requiresPollingFallback = pollingFallbackRequested
        authorizationInFlight = false
        authorizationSuppressed = false
        pollingFallbackRequested = false
        return requiresPollingFallback
    }

    mutating func completeTemporaryValidationFailure(
        appRemoteConnected: Bool
    ) -> CompletionAction {
        authorizationInFlight = false
        authorizationSuppressed = false
        let requiresPollingFallback = pollingFallbackRequested
        pollingFallbackRequested = false
        return requiresPollingFallback && !appRemoteConnected
            ? .fallbackUnavailable
            : .keepAppRemote
    }

    mutating func cancel() {
        authorizationInFlight = false
        authorizationSuppressed = false
        recoveryDeferredUntilActive = false
        pollingFallbackRequested = false
    }
}

enum SpotifyWebAPIFeaturePolicy {
    static func allowsAuthorization(enabled: Bool) -> Bool {
        enabled
    }

    static func canUseUserToken(enabled: Bool, connected: Bool) -> Bool {
        enabled && connected
    }

    static func shouldPrefetchQueue(enabled: Bool, connected: Bool) -> Bool {
        enabled && connected
    }

    static func shouldContinueQueuePrefetch(
        enabled: Bool,
        isCancelled: Bool,
        sourceMatches: Bool
    ) -> Bool {
        enabled && !isCancelled && sourceMatches
    }
}

@MainActor
final class AppViewModel: ObservableObject {
    private static let spotifyQueuePrefetchDelayNs: UInt64 = 1_000_000_000
    private static let spotifyQueueRecheckSeconds: TimeInterval = 30
    private static let spotifyPlaybackRefreshBurstDelays: [UInt64] = [
        0,
        120_000_000,
        420_000_000,
        1_100_000_000
    ]

    @Published var inputTitle: String
    @Published var inputArtist: String
    @Published var inputAlbum: String
    @Published var inputDuration: String
    @Published var inputSpotifyId: String
    @Published var inputIsrc: String
    @Published private(set) var currentTrack: TrackSnapshot? {
        didSet {
            #if os(iOS)
            if oldValue?.playing != currentTrack?.playing {
                refreshDisplayClockIdle()
            }
            #endif
            if oldValue?.durationMs != currentTrack?.durationMs {
                playbackProgress.update(positionMs: nowPositionMs, durationMs: durationMs)
            }
        }
    }
    @Published private(set) var lyricsResult = LyricsResult.empty("") {
        didSet {
            // Supplements built on line-timed lrc.red lyrics keep word timing that arrived meanwhile.
            if let timed = lyricsTimingUpgrade, LyricsTimingUpgrade.upgrades(lyricsResult, to: timed) {
                lyricsResult = LyricsTimingUpgrade.retime(lyricsResult, with: timed)
            }
            cachedTimelineContext = nil
            culturalAnnotationLineCache.removeAll()
            cachedCurrentLyricsSourceLang = nil
            refreshCreatorSupportPresentations(for: lyricsResult)
            // Pronunciation-first and the pronunciation fill follow the lyrics they were made for.
            lyricsResultRevision &+= 1
            schedulePronunciationTiming()
            adoptLocalTimelineLength()
        }
    }
    @Published private(set) var baseLyricsResult = LyricsResult.empty("") {
        didSet { cachedCurrentLyricsSourceLang = nil }
    }
    @Published private(set) var creatorSupportPresentations: [String: CreatorSupportPresentation] = [:]
    @Published private(set) var lyricsSupplementLayoutRevision = 0
    @Published private(set) var status: AppStatus = .idle
    @Published private(set) var logs: [String] = []
    @Published private(set) var metadataTranslation: AiLyricsRepository.MetadataTranslation?
    @Published private(set) var metadataTranslationLoading = false
    @Published private(set) var researchTokenConsentPresented = false
    @Published var tmiPresented = false
    @Published private(set) var tmiTrack: TrackSnapshot?
    @Published private(set) var tmiInfo: AiLyricsRepository.TmiInfo?
    @Published private(set) var tmiLoading = false
    @Published private(set) var tmiError = ""
    @Published private(set) var tmiWebSearchFallback = false
    @Published private(set) var youtubeInfo: YouTubeVideoInfo? {
        didSet {
            youtubePlayerSessionID = UUID()
            youtubePlayerReadiness = YouTubePlayerReadiness()
            activeYouTubePlayerIdentity = nil
        }
    }
    @Published private(set) var youtubePlayerReadiness = YouTubePlayerReadiness()
    @Published private(set) var activeYouTubePlayerIdentity: YouTubePlayerIdentity?
    private var youtubePlayerSessionID = UUID()
    @Published private(set) var videoTimingShareInFlight = false
    @Published private(set) var manualCandidates: [ManualLrclibCandidate] = []
    @Published private(set) var searchingManualCandidates = false
    @Published private(set) var manualLrclibStatus = ""
    @Published private(set) var resolvingSpotifyMetadata = false
    @Published private(set) var spotifyUserConnected = false
    @Published private(set) var spotifyWebAPIConnected = false
    @Published private(set) var spotifyWebAPIAuthorizationStored = false
    @Published private(set) var spotifyLivePolling = false
    @Published private(set) var spotifyDeviceName = ""
    @Published private(set) var spotifyAppRemoteConnected = false
    @Published private(set) var spotifyCredentialsValidationInFlight = false
    @Published private(set) var spotifyValidationStatus = ""
    @Published private(set) var spotifyCredentialsValidationFailed = false
    @Published private(set) var bluetoothAudioDeviceName = ""
    @Published private(set) var bluetoothAudioDeviceKey = ""
    @Published private(set) var inAppBrowserURL: URL?
    @Published private(set) var pollinationsAuthInFlight = false
    @Published private(set) var pollinationsAuthStatus = ""
    @Published private(set) var pollinationsAuthUserCode = ""
    @Published private(set) var pollinationsAuthVerificationURL: URL?
    @Published private(set) var updateStatus = ""
    @Published private(set) var toastMessage = ""
    @Published private(set) var updateCheckInFlight = false
    @Published private(set) var creatorAccountConnected = false
    @Published private(set) var creatorPrivacyState: CreatorPrivacyState = .signedOut
    @Published private(set) var creatorPrivacyRequestInFlight = false
    @Published private(set) var creatorPrivacyLoginInProgress = false
    @Published private(set) var cloudSettingsRequestInFlight = false
    @Published private(set) var cloudSettingsLoaded = false
    @Published private(set) var cloudSettingsExists = false
    @Published private(set) var cloudSettingsRevision: Int64 = 0
    @Published private(set) var cloudSettingsUpdatedAt: Int64 = 0
    @Published private(set) var cloudMonthlyRequiredAlertPresented = false
    @Published private(set) var aiLyricsGenerating = false
    @Published private(set) var culturalAnnotations: [CulturalAnnotation] = [] {
        didSet { culturalAnnotationLineCache.removeAll() }
    }
    @Published private(set) var culturalAnnotationsLoading = false
    @Published private(set) var lyricsLoadingProviderName = ""
    @Published private var supplementProviderProgress = SupplementProviderProgress()
    var lyricsSupplementTranslationProviderName: String { supplementProviderProgress.translation }
    var lyricsSupplementPronunciationProviderName: String { supplementProviderProgress.pronunciation }
    @Published private(set) var lyricsSupplementPronunciationLoading = false
    @Published private(set) var lyricsSupplementTranslationLoading = false
    /// The voices of each line that get a translation, in display order, when the song already is
    /// in the translation language (the foreign lines of a Korean song). Nil when every line does.
    private(set) var translatedVoices: [Int: Set<Int>]?
    @Published private(set) var lyricsSupplementFuriganaLoading = false
    // lrc.red word timing generated for the displayed lyrics, and its progress.
    @Published private(set) var lyricsWordSyncLoading = false
    @Published private(set) var lyricsWordSyncFailed = false
    private var lyricsTimingUpgrade: LyricsResult?
    private var wordTimingTask: Task<Void, Never>?
    private var wordSyncFailureResetTask: Task<Void, Never>?
    // AI unit timing for the pronunciation (pronunciation-first and the pronunciation fill).
    @Published private(set) var pronunciationSyncLoading = false
    @Published private(set) var pronunciationSyncFailed = false
    @Published private(set) var pronunciationTimedRevision = 0
    private var pronunciationTimedParts: [String: [String]] = [:]
    private var pronunciationTimedSignature = ""
    private var pronunciationTimingRequestSignature = ""
    private var pronunciationTimingTask: Task<Void, Never>?
    private var pronunciationTimingDebounceTask: Task<Void, Never>?
    private var pronunciationSyncFailureResetTask: Task<Void, Never>?
    private var lyricsResultRevision = 0
    private var pronunciationSignatureCache: (revision: Int, source: String, target: String, value: String)?
    private var pronunciationDisplayCache: (key: PronunciationDisplayKey, value: LyricsResult)?
    private var pronunciationFillCache: (key: PronunciationDisplayKey, value: PronunciationFirst.Fill)?
    private var cachedTimelineDisplayKey: PronunciationDisplayKey?
    @Published private(set) var lyricsFocusRequestRevision = 0
    @Published var selectedRuleSourceLang = "auto"
    @Published private(set) var pendingUpdateInfo: AppUpdateInfo?
    @Published var updateDialogPresented = false
    @Published var initialSetupPresented = false
    @Published var onboardingStep = 0
    /// Lyrics search: finds lyrics by title and artist and plays them on the app's own timer.
    @Published var lyricsSearchPresented = false
    private var localTimelineEndTask: Task<Void, Never>?
    @Published var setupWelcomeGreeting = SetupWelcomeGreeting()
    @Published private(set) var firstLanguagePrompt: FirstLanguagePrompt?

    var lyricsLoadingText: String {
        let providerName = lyricsLoadingProviderName.trimmed
        return providerName.isEmpty
            ? settings.t("status.lyrics_loading")
            : settings.tf("status.lyrics_loading_provider_format", providerName)
    }

    /// lyricsResult is the "Loading lyrics…" placeholder rather than a final message. Tracked
    /// explicitly so the check works in every UI language.
    var showsLyricsLoadingPlaceholder: Bool {
        guard let lyricsLoadingPlaceholder else { return false }
        return lyricsResult == lyricsLoadingPlaceholder
    }

    private func showLyricsLoadingPlaceholder() {
        let placeholder = LyricsResult.empty(lyricsLoadingText)
        lyricsLoadingPlaceholder = placeholder
        baseLyricsResult = placeholder
        lyricsResult = placeholder
    }

    var aiTranslationLoadingText: String {
        aiProviderLoadingText(
            formatKey: "loading.translation_provider_format",
            fallbackKey: "loading.translation",
            providerName: lyricsSupplementTranslationProviderName
        )
    }

    var aiPronunciationLoadingText: String {
        aiProviderLoadingText(
            formatKey: "loading.pronunciation_provider_format",
            fallbackKey: "loading.pronunciation",
            providerName: lyricsSupplementPronunciationProviderName
        )
    }

    var aiLyricsLoadingText: String {
        aiProviderLoadingText(
            formatKey: "status.ai_generating_provider_format",
            fallbackKey: "status.ai_generating"
        )
    }

    var culturalAnnotationsLoadingText: String {
        settings.t("loading.cultural_annotations")
    }

    var lyricsGenerationLoadingText: String? {
        var texts = supplementGenerationLoadingText.map { [$0] } ?? []
        if lyricsWordSyncLoading { texts.append(settings.t("loading.word_sync")) }
        if pronunciationSyncLoading { texts.append(settings.t("loading.pronunciation_sync")) }
        return texts.isEmpty ? nil : texts.joined(separator: " · ")
    }

    /// The generation pill: work in progress, or a timing failure shown briefly.
    var lyricsGenerationStatus: (text: String, failed: Bool)? {
        if let text = lyricsGenerationLoadingText { return (text, false) }
        if lyricsWordSyncFailed { return (settings.t("status.word_sync_failed"), true) }
        if pronunciationSyncFailed { return (settings.t("status.pronunciation_sync_failed"), true) }
        return nil
    }

    private var supplementGenerationLoadingText: String? {
        if metadataTranslationLoading {
            return settings.t("loading.translation")
        }
        if lyricsSupplementTranslationLoading && lyricsSupplementPronunciationLoading {
            return aiTranslationLoadingText + " · " + aiPronunciationLoadingText
        }
        if lyricsSupplementTranslationLoading {
            return aiTranslationLoadingText
        }
        if lyricsSupplementPronunciationLoading {
            return aiPronunciationLoadingText
        }
        if lyricsSupplementFuriganaLoading {
            return settings.t("loading.pronunciation")
        }
        if culturalAnnotationsLoading {
            return culturalAnnotationsLoadingText
        }
        return nil
    }

    var tmiLoadingText: String {
        aiProviderLoadingText(
            formatKey: "tmi.loading_provider_format",
            fallbackKey: "tmi.loading",
            providerName: settings.snapshot.forResearch.provider.label
        )
    }

    let playbackClock = PlaybackClock()
    let playbackProgress = PlaybackProgressClock()
    let lyricsDisplay = LyricsDisplayClock()
    private(set) var nowPositionMs: Int64 {
        get { playbackClock.nowPositionMs }
        set {
            // Writes outside the frame clock (seeks, track changes, Spotify sync) restart the
            // continuous position at the same whole millisecond.
            if Int64(nowContinuousPositionMs.rounded()) != newValue {
                nowContinuousPositionMs = Double(newValue)
            }
            if playbackClock.nowPositionMs != newValue {
                playbackClock.nowPositionMs = newValue
            }
            playbackProgress.update(positionMs: newValue, durationMs: durationMs)
            #if os(iOS)
            // An idle clock last sampled the frame time up to half a second ago; a seek while
            // paused starts its lyric travel from now.
            if displayClock?.idle == true {
                playbackFrameUptime = ProcessInfo.processInfo.systemUptime
            }
            #endif
            refreshLyricsDisplay()
        }
    }
    /// Unrounded playback position sampled for the same display frame as nowPositionMs.
    /// Discrete lyric state keeps using whole milliseconds; only continuously painted values
    /// (karaoke fill edge and bounce) read this, so they advance by exactly one frame per frame.
    private(set) var nowContinuousPositionMs: Double = 0
    /// Uptime of the display frame being prepared (its vsync time in the foreground).
    private(set) var playbackFrameUptime: TimeInterval = ProcessInfo.processInfo.systemUptime
    private var lyricsFrameUpdatesUntilUptime: TimeInterval = 0

    /// Lyric line travel is painted from the playback clock. While playback is paused the clock
    /// stops publishing, so a travel in flight asks for frame updates until it lands.
    func keepLyricsFramesUpdating(until uptime: TimeInterval) {
        lyricsFrameUpdatesUntilUptime = max(lyricsFrameUpdatesUntilUptime, uptime)
        #if os(iOS)
        refreshDisplayClockIdle()
        #endif
    }
    @Published var trackOffsetMs: Int = 0 {
        didSet {
            let clamped = Self.clampSyncOffset(trackOffsetMs)
            if trackOffsetMs != clamped {
                trackOffsetMs = clamped
                return
            }
            guard let key = currentTrack?.stableKey else { return }
            settings.setTrackSyncOffsetMs(key, trackOffsetMs)
        }
    }
    @Published var globalOffsetMs: Int = 0 {
        didSet {
            let clamped = Self.clampSyncOffset(globalOffsetMs)
            if globalOffsetMs != clamped {
                globalOffsetMs = clamped
                return
            }
            settings.setGlobalSyncOffsetMs(globalOffsetMs)
        }
    }
    @Published var videoOffsetMs: Int = 0 {
        didSet {
            let clamped = Self.clampSyncOffset(videoOffsetMs)
            if videoOffsetMs != clamped {
                videoOffsetMs = clamped
                return
            }
            guard let key = currentTrack?.stableKey else { return }
            settings.setTrackVideoSyncOffsetMs(key, videoOffsetMs)
        }
    }
    @Published var bluetoothOffsetMs: Int = 0 {
        didSet {
            let clamped = Self.clampSyncOffset(bluetoothOffsetMs)
            if bluetoothOffsetMs != clamped {
                bluetoothOffsetMs = clamped
                return
            }
            guard !bluetoothAudioDeviceKey.isEmpty else { return }
            settings.setBluetoothSyncOffsetMs(bluetoothAudioDeviceKey, bluetoothOffsetMs)
        }
    }

    let settings: AppSettings
    private let lyricsRepository = LyricsRepository()
    private let aiRepository = AiLyricsRepository()
    private let youtubeRepository = YouTubeBackgroundRepository()
    private let communityVideoClient = CommunityVideoClient()
    private let furiganaRepository = FuriganaRepository()
    private let spotifyUserPlaybackService = SpotifyUserPlaybackService()
    private let spotifyAppRemotePlaybackService = SpotifyAppRemotePlaybackService()
    let pictureInPictureController = LyricsPictureInPictureController()
    private let pollinationsAuthClient = PollinationsAuthClient()
    private let creatorAccountClient = CreatorAccountClient()
    private lazy var cloudSettingsClient = CloudSettingsClient(accountClient: creatorAccountClient)
    private let creatorSupportClient = CreatorSupportClient()
    private let updateChecker = UpdateChecker()
    private var culturalAnnotationTask: Task<Void, Never>?
    private var culturalAnnotationRequestKey = ""
    private let creatorProfileEndpoint = "https://lyrics.api.ivl.is/user/creator-profile"
    private let syncDataSpotifyOrigin = "https://xpui.app.spotify.com"
    private let syncDataSpotifyReferer = "https://xpui.app.spotify.com/"
    private var loadTask: Task<Void, Never>?
    private var metadataTranslationTask: Task<Void, Never>?
    private var furiganaRefreshTask: Task<Void, Never>?
    private var manualTask: Task<Void, Never>?
    private var manualSearchRequestID = UUID()
    private var tmiTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var pollinationsAuthTask: Task<Void, Never>?
    private var creatorPrivacyTask: Task<Void, Never>?
    private var cloudSettingsTask: Task<Void, Never>?
    private var cloudSettingsRecord = CloudSettingsClient.Record.empty
    private var cloudSettingsStatusOverrideKey = ""
    private var lyricsLoadingPlaceholder: LyricsResult?
    // Each status line keeps the closure that built it, so a UI language change can rebuild it.
    private var manualLrclibStatusText: (AppSettings) -> String = { $0.t("lyrics.lrclib_search.ready") }
    private var updateStatusText: (AppSettings) -> String = { $0.t("update.status_idle") }
    private var spotifyValidationStatusText: (AppSettings) -> String = { _ in "" }
    private var pollinationsAuthStatusSource: (AppSettings) -> String = { _ in "" }
    private var failedStatusSource: (message: String, text: (AppSettings) -> String)?
    private var creatorSupportTask: Task<Void, Never>?
    private var creatorSupportRequestKey = ""
    private var spotifyPollTask: Task<Void, Never>?
    private var pipActiveCancellable: AnyCancellable?
    private var spotifyMetadataHydrationTask: Task<Void, Never>?
    private var spotifyPlaybackRefreshBurstTask: Task<Void, Never>?
    private var spotifyQueuePrefetchTask: Task<Void, Never>?
    private var spotifyWebAPIAuthorizationTask: Task<Void, Never>?
    private var youtubeBackgroundLoadTask: Task<Void, Never>?
    private var updateTask: Task<Void, Never>?
    #if os(iOS)
    private var displayClock: DisplayRefreshClock?
    #else
    private var timer: Timer?
    #endif
    private var lastPiPClockUpdateUptime: TimeInterval = 0
    private var cachedTimelineContext: LyricsTimelineContext?
    private var cachedCurrentLyricsSourceLang: String?
    private var lastDetectedSourceLang: (lines: [LyricsLine], language: String)?
    private let culturalAnnotationLineCache = CulturalAnnotationLineCache()
    private var audioRouteObserver: NSObjectProtocol?
    private var spotifyMetadataHydrationTrackId = ""
    private var spotifyQueuePrefetchSourceKey = ""
    private var spotifyQueuePrefetchedTrackKey = ""
    private var spotifyWebAPIAuthorizationCoordinator = SpotifyWebAPIAuthorizationCoordinator()
    private var spotifyArtworkURLsByTrackId = BoundedLRUCache<String, URL>(capacity: 200)
    private var spotifyMetadataHydrationRetryAfter = BoundedLRUCache<String, Date>(capacity: 200)
    private var currentYouTubeBackgroundRequestKey = ""
    private var youTubeSelectionRevision = UUID()
    private var currentYouTubeBackgroundLoading = false
    /// Whether loadTask looks the video up itself, as its last step, and takes the lookup with it when it is cancelled.
    private var youTubeLookupBelongsToLoad = false
    private var currentTmiRequestKey = ""
    private var pendingResearchBypassCache: Bool?
    private var currentFuriganaKey = ""
    private var currentFuriganaResult: LyricsResult?
    private var lastSeekCommandUptimeMs: Int64 = 0
    private var lastSeekCommandPositionMs: Int64 = -1
    private var spotifyPlaybackInteractionGuard = SpotifyPlaybackInteractionGuard()
    private var spotifyDJLyricsTimeline = SpotifyDJLyricsTimeline()
    private var spotifyDJLyricsOffsetMs: Int64 = 0
    private var currentSpotifyDJContext = false
    private var currentSpotifyContextKnown = false
    private var automaticUpdateCheckStarted = false
    private let defaults: UserDefaults = {
#if DEBUG
        if DebugSettingsUIHarness.enabled { return DebugSettingsUIHarness.defaults }
#endif
        return .standard
    }()
#if DEBUG
    @Published private(set) var debugSettingsUIActionCount = 0
    @Published private(set) var debugLastVideoTimingShare: CommunityVideoSubmission?
    func applyDebugVideoSharingFixture() {
        guard DebugSettingsUIHarness.enabled else { return }
        currentTrack?.isrc = "USAAA2600001"
        youtubeInfo = YouTubeVideoInfo(isrc: "USAAA2600001", spotifyTrackId: currentTrack?.trackId ?? "",
            youtubeVideoId: "Abc_123-xyz", youtubeTitle: "Applied fixture video", hasCaptionStartTime: true,
            captionStartTimeSeconds: 12.5, autoGenerated: false, submitterId: "")
        if let selection = currentYouTubePlayerSelection {
            let identity = YouTubePlayerIdentity(selection: selection)
            registerYouTubePlayer(identity)
            let state = ProcessInfo.processInfo.environment["IVLYRICS_UI_VIDEO_SHARE"]
            if state == "1" || state == "failed" { receiveYouTubePlayerEvent(identity, event: "ready") }
            if state == "failed" { receiveYouTubePlayerEvent(identity, event: "failed") }
            if state == "stale" {
                receiveYouTubePlayerEvent(YouTubePlayerIdentity(selection: selection), event: "ready")
            }
            if state == "remounted" {
                receiveYouTubePlayerEvent(identity, event: "ready")
                receiveYouTubePlayerEvent(identity, event: "detached")
                let remounted = YouTubePlayerIdentity(selection: selection)
                registerYouTubePlayer(remounted)
                receiveYouTubePlayerEvent(remounted, event: "ready")
            }
        }
    }
    private func debugSettingsUIConsumesAction() -> Bool {
        guard DebugSettingsUIHarness.enabled else { return false }
        debugSettingsUIActionCount += 1
        return true
    }
#endif
    private let keyLastAutoUpdateCheckMs = "last_auto_update_check_ms"
    private let keyInitialSetupDismissed = "initial_setup_dismissed"
    private let keySpotifyValidatedSourceKey = "spotify_validated_source_key"
    private let keyResearchTokenConsentV1 = "research_token_consent_v1"
    private let autoUpdateCheckIntervalMs: Int64 = 24 * 60 * 60 * 1000
    private var lyricsLoadRequestID = UUID()

    var timelineContext: LyricsTimelineContext {
        let cacheLyricEndTimes = settings.autoInstrumentalBreakEnabled
        let displayKey = pronunciationFirstActive ? pronunciationDisplayKey : nil
        if let cachedTimelineContext,
           cachedTimelineContext.cachesLyricEndTimes == cacheLyricEndTimes,
           cachedTimelineDisplayKey == displayKey {
            return cachedTimelineContext
        }
        let context = LyricsTimelineContext(
            lines: displayLyricsResult.lines,
            cacheLyricEndTimes: cacheLyricEndTimes
        )
        cachedTimelineContext = context
        cachedTimelineDisplayKey = displayKey
        return context
    }

    init(settings: AppSettings) {
        self.settings = settings
        globalOffsetMs = settings.globalSyncOffsetMs()
        lyricsResult = LyricsResult.empty(settings.t("status.waiting_current_track"))
        manualLrclibStatus = settings.t("lyrics.lrclib_search.ready")
        updateStatus = settings.t("update.status_idle")
#if DEBUG
        if DebugSettingsUIHarness.enabled {
            let track = TrackSnapshot(title: "A deliberately long track title with 日本語 and 한국어 for narrow-screen layout",
                                      artist: "Offline artist with a long translated name", album: "Fixture album",
                                      mediaId: "", durationMs: 180_000, positionMs: 2_000, playing: false)
            // Complete definite initialization before reading any @Published property.
            inputTitle = track.title
            inputArtist = track.artist
            inputAlbum = track.album
            inputDuration = String(track.durationMs / 1_000)
            inputSpotifyId = ""
            inputIsrc = ""
            currentTrack = track
            let line = LyricsLine(startTimeMs: 0, endTimeMs: 20_000, text: "静かな夜に歌う",
                                  pronunciationText: "shizukana yoru ni utau",
                                  translationText: "An intentionally long translated lyric used to inspect native controls, safe areas and text wrapping without any account or network request.")
            lyricsResult = LyricsResult(lines: [line], providerLabel: "Offline fixture", detail: "DEBUG UI fixture", karaoke: false, providerId: "fixture")
            baseLyricsResult = lyricsResult
            status = .loaded
            return
        }
#endif
        inputTitle = defaults.string(forKey: "manual_track_title") ?? ""
        inputArtist = defaults.string(forKey: "manual_track_artist") ?? ""
        inputAlbum = defaults.string(forKey: "manual_track_album") ?? ""
        inputDuration = defaults.string(forKey: "manual_track_duration") ?? ""
        inputSpotifyId = defaults.string(forKey: "manual_track_spotify_id") ?? ""
        inputIsrc = defaults.string(forKey: "manual_track_isrc") ?? ""
        spotifyUserConnected = SpotifyWebAPIFeaturePolicy.canUseUserToken(
            enabled: settings.spotifyWebAPIEnabled,
            connected: spotifyUserPlaybackService.connected
        )
        spotifyWebAPIConnected = spotifyUserPlaybackService.connected
        spotifyWebAPIAuthorizationStored = spotifyUserPlaybackService.hasStoredAuthorization
        creatorAccountConnected = creatorAccountClient.currentSession() != nil
        creatorPrivacyState = creatorAccountConnected ? .notLoaded : .signedOut
        spotifyAppRemotePlaybackService.onPlaybackSnapshot = { [weak self] playback in
            guard let self else { return }
            spotifyAppRemoteConnected = true
            spotifyUserConnected = true
            spotifyLivePolling = true
            spotifyDeviceName = playback.deviceName
            applySpotifyPlayback(playback, loadLyricsIfNeeded: true)
            hydrateSpotifyAppRemoteMetadataIfNeeded(playback)
        }
        spotifyAppRemotePlaybackService.onLog = { [weak self] message in
            self?.appendLog(message)
        }
        spotifyUserPlaybackService.onDiagnostic = { [weak self] message in
            self?.appendLog(message)
        }
        spotifyUserPlaybackService.uiLanguage = { [weak self] in
            self?.settings.uiLang ?? "en"
        }
        spotifyUserPlaybackService.onAuthorizationRecoveryNeeded = { [weak self] in
            guard let self else { return }
            spotifyWebAPIAuthorizationStored = spotifyUserPlaybackService.hasStoredAuthorization
            guard settings.spotifyWebAPIEnabled else {
                appendLog("spotify queue auth: recovery ignored because Web API is disabled")
                return
            }
            let clientId = settings.spotifyClientId.trimmed
            guard !clientId.isEmpty else { return }
            spotifyQueuePrefetchTask?.cancel()
            spotifyQueuePrefetchTask = nil
            spotifyQueuePrefetchSourceKey = ""
            spotifyQueuePrefetchedTrackKey = ""
            guard UIApplication.shared.applicationState == .active else {
                spotifyWebAPIAuthorizationCoordinator.deferRecoveryUntilActive()
                appendLog("spotify queue auth: recovery deferred until app becomes active")
                return
            }
            ensureSpotifyWebAPIAuthorization(
                clientId: clientId,
                requiresPollingFallback: !spotifyAppRemotePlaybackService.connected && spotifyLivePolling
            )
        }
        spotifyAppRemotePlaybackService.onConnectionChanged = { [weak self] connected in
            guard let self else { return }
            spotifyAppRemoteConnected = connected
            if connected {
                let clientId = settings.spotifyClientId.trimmed
                if settings.spotifyWebAPIEnabled, !clientId.isEmpty {
                    ensureSpotifyWebAPIAuthorization(
                        clientId: clientId,
                        requiresPollingFallback: false
                    )
                }
                return
            }
            guard !connected,
                  UIApplication.shared.applicationState != .active,
                  pictureInPictureController.isEngaged,
                  spotifyLivePolling else { return }
            guard settings.spotifyWebAPIEnabled else {
                spotifyPollTask?.cancel()
                spotifyPollTask = nil
                appendLog("spotify live: App Remote dropped in background; Web API fallback is disabled")
                return
            }
            if spotifyWebAPIAuthorizationCoordinator.authorizationInFlight {
                let clientId = settings.spotifyClientId.trimmed
                if !clientId.isEmpty {
                    ensureSpotifyWebAPIAuthorization(
                        clientId: clientId,
                        requiresPollingFallback: true
                    )
                }
            }
            guard spotifyUserPlaybackService.connected else {
                spotifyPollTask?.cancel()
                spotifyPollTask = nil
                appendLog("spotify live: PIP active but Web API not connected; track updates paused")
                return
            }
            guard spotifyPollTask == nil else { return }
            startSpotifyPollingTask()
            appendLog("spotify live: App Remote dropped in background; web polling takes over")
        }
        pictureInPictureController.onSetPlaying = { [weak self] playing in
            self?.setPlayback(playing: playing)
        }
        pictureInPictureController.onSkip = { [weak self] deltaMs in
            self?.skip(by: deltaMs)
        }
        pictureInPictureController.onLog = { [weak self] message in
            self?.appendLog(message)
        }
        pictureInPictureController.onStartFailure = { [weak self] in
            guard let self else { return }
            self.showSavedToast(self.settings.t("pip.enter_failed"))
        }
        pictureInPictureController.onEngagementEnded = { [weak self] in
            guard let self else { return }
            self.updatePlaybackClockMode()
            guard UIApplication.shared.applicationState != .active,
                  self.spotifyLivePolling,
                  !self.pictureInPictureController.active else { return }
            self.suspendSpotifyLiveInBackground()
        }
        pipActiveCancellable = pictureInPictureController.$active
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] active in
                Task { @MainActor [weak self] in
                    self?.handlePictureInPictureActiveChange(active)
                }
            }
        startBluetoothRouteMonitoring()
        startClock()
    }

    deinit {
        #if os(iOS)
        displayClock?.invalidate()
        #else
        timer?.invalidate()
        #endif
        loadTask?.cancel()
        metadataTranslationTask?.cancel()
        furiganaRefreshTask?.cancel()
        manualTask?.cancel()
        tmiTask?.cancel()
        culturalAnnotationTask?.cancel()
        toastTask?.cancel()
        pollinationsAuthTask?.cancel()
        creatorPrivacyTask?.cancel()
        cloudSettingsTask?.cancel()
        creatorSupportTask?.cancel()
        spotifyPollTask?.cancel()
        spotifyMetadataHydrationTask?.cancel()
        spotifyPlaybackRefreshBurstTask?.cancel()
        spotifyQueuePrefetchTask?.cancel()
        spotifyWebAPIAuthorizationTask?.cancel()
        youtubeBackgroundLoadTask?.cancel()
        updateTask?.cancel()
        if let audioRouteObserver {
            NotificationCenter.default.removeObserver(audioRouteObserver)
        }
    }

    var hasTrackInput: Bool {
        !inputTitle.trimmed.isEmpty && !inputArtist.trimmed.isEmpty
    }

    var pollinationsConnected: Bool {
        !settings.pollinationsAccessToken.trimmed.isEmpty
    }

    var pollinationsAuthStatusText: String {
        if !pollinationsAuthStatus.trimmed.isEmpty {
            return pollinationsAuthStatus
        }
        if pollinationsConnected {
            return settings.tf("pollinations.status_connected_format", maskAccessToken(settings.pollinationsAccessToken))
        }
        return settings.t("pollinations.status_disconnected")
    }

    var creatorPrivacyIsPrivate: Bool {
        creatorPrivacyState == .privateProfile
    }

    func creatorSupportPresentation(for contributor: LyricsResult.SyncContributor) -> CreatorSupportPresentation? {
        guard !contributor.identityHidden else { return nil }
        return creatorSupportPresentations[contributor.userHash.trimmed]
    }

    private func refreshCreatorSupportPresentations(for result: LyricsResult) {
        let userHashes = result.contributors.prefix(3).compactMap { contributor -> String? in
            guard !contributor.identityHidden else { return nil }
            let value = contributor.userHash.trimmed
            guard (15...22).contains(value.count), value.allSatisfy(\.isNumber) else { return nil }
            return value
        }
        guard !userHashes.isEmpty else {
            creatorSupportTask?.cancel()
            creatorSupportTask = nil
            creatorSupportRequestKey = ""
            creatorSupportPresentations = [:]
            return
        }

        let trackKey = currentTrack?.stableKey ?? result.spotifyTrackId
        let requestKey = ([trackKey] + userHashes).joined(separator: "|")
        guard requestKey != creatorSupportRequestKey else { return }
        creatorSupportRequestKey = requestKey
        creatorSupportTask?.cancel()
        let client = creatorSupportClient
        let contributors = result.contributors
        creatorSupportTask = Task { [weak self] in
            let presentations = await client.load(contributors: contributors)
            guard !Task.isCancelled, let self,
                  self.creatorSupportRequestKey == requestKey else { return }
            self.creatorSupportPresentations = presentations
        }
    }

    var creatorPrivacyCanEdit: Bool {
        creatorAccountConnected
            && !creatorPrivacyRequestInFlight
            && (creatorPrivacyState == .publicProfile || creatorPrivacyState == .privateProfile)
    }

    var creatorPrivacyStatusText: String {
        if creatorPrivacyRequestInFlight {
            return settings.t("creator_privacy.status_loading")
        }
        switch creatorPrivacyState {
        case .signedOut:
            return settings.t("creator_privacy.status_signed_out")
        case .loading:
            return settings.t("creator_privacy.status_loading")
        case .notLoaded:
            return settings.t("creator_privacy.status_not_loaded")
        case .publicProfile:
            return settings.t("creator_privacy.status_public")
        case .privateProfile:
            return settings.t("creator_privacy.status_private")
        }
    }

    var cloudSettingsCanApply: Bool {
        creatorAccountConnected && cloudSettingsLoaded && cloudSettingsExists && !cloudSettingsRequestInFlight
    }

    var cloudSettingsActionsEnabled: Bool {
        creatorAccountConnected && !cloudSettingsRequestInFlight
    }

    var cloudSettingsSupportBlocked: Bool {
        cloudSettingsStatusOverrideKey == "cloud_sync.monthly_required"
    }

    var cloudSettingsStatusText: String {
        if cloudSettingsRequestInFlight {
            return settings.t("cloud_sync.status_working")
        }
        if !cloudSettingsStatusOverrideKey.isEmpty {
            return settings.t(cloudSettingsStatusOverrideKey)
        }
        guard creatorAccountConnected else {
            return settings.t("cloud_sync.login_required")
        }
        guard cloudSettingsLoaded else {
            return settings.t("cloud_sync.status_not_loaded")
        }
        guard cloudSettingsExists else {
            return settings.t("cloud_sync.status_empty")
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: settings.uiLang)
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        let updated = formatter.string(from: Date(timeIntervalSince1970: TimeInterval(cloudSettingsUpdatedAt)))
        return settings.tf("cloud_sync.status_found_format", cloudSettingsRevision, updated)
    }

    var pollinationsCanOpenLoginPage: Bool {
        pollinationsAuthInFlight && pollinationsAuthVerificationURL != nil
    }

    var pollinationsCanTestToken: Bool {
        !pollinationsAuthInFlight && !firstPollinationsAuthToken().isEmpty
    }

    var canResolveSpotifyMetadata: Bool {
        !TrackSnapshot.extractSpotifyTrackId(inputSpotifyId).isEmpty
    }

    var initialSetupComplete: Bool {
        settings.snapshot.hasSpotifyClientId
    }

    var titleText: String {
        let title = metadataTranslation?.title.trimmed.isEmpty == false ? metadataTranslation!.title : (currentTrack?.title ?? inputTitle)
        return VinylMotionPolicy.title(title, simplified: settings.simplifyTitleEnabled)
    }

    var artistText: String {
        metadataTranslation?.artist.trimmed.isEmpty == false ? metadataTranslation!.artist : (currentTrack?.artist ?? inputArtist)
    }

    var albumText: String {
        currentTrack?.album ?? inputAlbum
    }

    var durationMs: Int64 {
        currentTrack?.durationMs ?? parseDurationMs(inputDuration)
    }

    var hasBluetoothAudioDevice: Bool {
        !bluetoothAudioDeviceKey.isEmpty
    }

    var currentTrackKey: String {
        currentTrack?.stableKey ?? ""
    }

    /// The key of the Spotify id the lyrics were found with. A few songs play under another one, and so do files on the device.
    var lyricsTrackKey: String {
        TrackSnapshot.stableKey(spotifyTrackId: lyricsResult.spotifyTrackId)
    }

    var adjustedPositionMs: Int64 {
        let adjusted = nowPositionMs
            + spotifyDJLyricsOffsetMs
            + Int64(globalOffsetMs + trackOffsetMs + bluetoothOffsetMs + pronunciationLeadMs)
        if lyricsDurationMs > 0 {
            return max(0, min(lyricsDurationMs, adjusted))
        }
        return max(0, adjusted)
    }

    /// adjustedPositionMs without whole-millisecond rounding; equal to it while paused.
    var adjustedContinuousPositionMs: Double {
        let adjusted = nowContinuousPositionMs
            + Double(spotifyDJLyricsOffsetMs)
            + Double(globalOffsetMs + trackOffsetMs + bluetoothOffsetMs + pronunciationLeadMs)
        if lyricsDurationMs > 0 {
            return max(0, min(Double(lyricsDurationMs), adjusted))
        }
        return max(0, adjusted)
    }

    var lyricsDurationMs: Int64 {
        durationMs > 0 ? durationMs + spotifyDJLyricsOffsetMs : 0
    }

    // MARK: Motion lyrics

    /// The lyric position at this instant, sync offsets applied. The motion lyrics page runs its
    /// own clock between reports, so it needs a fresh reading: the frame clock's last one can be
    /// half a second old while that clock idles.
    func motionLyricsPositionMs() -> Double {
        guard let track = currentTrack else { return 0 }
        let position = track.continuousPositionMs(uptime: ProcessInfo.processInfo.systemUptime)
        return max(0, position + Double(spotifyDJLyricsOffsetMs) + Double(globalOffsetMs + trackOffsetMs + bluetoothOffsetMs))
    }

    /// Show the models in request order, including any OpenAI-compatible fallbacks.
    var motionDirector: String? {
        let snapshot = settings.snapshot.forResearch
        guard !snapshot.provider.translationOnly && snapshot.hasApiKey && snapshot.hasModel else { return nil }
        var seen = Set<String>()
        let models = snapshot.openAIConnectionSnapshots.compactMap { connection -> String? in
            let model = connection.model.trimmed
            let hasKey = connection.provider.id == "chatgpt" ? !connection.apiKeys.trimmed.isEmpty : connection.hasApiKey
            return hasKey && !model.isEmpty && seen.insert(model).inserted ? model : nil
        }
        guard !models.isEmpty else { return nil }
        return snapshot.provider.label + " · " + models.joined(separator: ", ")
    }

    /// The provider's raw answer to the motion lyrics page's direction prompt.
    func requestMotionDirection(prompt: String) async throws -> String {
        let snapshot = settings.snapshot.forResearch
        guard !snapshot.provider.translationOnly && snapshot.hasApiKey && snapshot.hasModel else {
            throw CancellationError()
        }
        appendLog("motion lyrics: asking \(snapshot.provider.label) for a direction")
        do {
            return try await aiRepository.motionDirection(prompt: prompt, settings: snapshot)
        } catch {
            appendLog("motion lyrics: direction failed: \(error.localizedDescription)")
            throw error
        }
    }

    func cachedMotionDirection(_ key: String) async -> String {
        await aiRepository.cachedMotionDirection(key)
    }

    func storeMotionDirection(_ key: String, value: String) {
        Task { await aiRepository.storeMotionDirection(key, body: value) }
    }

    func logMotionLyrics(_ message: String) {
        appendLog(message)
    }

    var firstLyricTimeMs: Int64 {
        let source = baseLyricsResult.lines.isEmpty ? lyricsResult : baseLyricsResult
        return Self.firstLyricTimeMs(in: source)
    }

    var effectiveDetectedLyricsSourceLang: String {
        currentLyricsSourceLang()
    }

    var effectiveSelectedRuleSourceLang: String {
        selectedRuleSourceLang.caseInsensitiveCompare("auto") == .orderedSame
            ? currentLyricsSourceLang()
            : AppSettings.normalizeSourceLanguageKey(selectedRuleSourceLang)
    }

    var activeLineIndex: Int {
        activeLineIndex(at: adjustedPositionMs)
    }

    func refreshLocalizedStatusStrings() {
        if status == .idle, currentTrack == nil, lyricsResult.lines.isEmpty {
            lyricsResult = LyricsResult.empty(settings.t("status.waiting_current_track"))
        } else if let placeholder = lyricsLoadingPlaceholder, lyricsResult == placeholder {
            let rebuilt = LyricsResult.empty(lyricsLoadingText)
            lyricsLoadingPlaceholder = rebuilt
            if baseLyricsResult == placeholder { baseLyricsResult = rebuilt }
            lyricsResult = rebuilt
        }
        manualLrclibStatus = manualLrclibStatusText(settings)
        updateStatus = updateStatusText(settings)
        spotifyValidationStatus = spotifyValidationStatusText(settings)
        pollinationsAuthStatus = pollinationsAuthStatusSource(settings)
        if let failed = failedStatusSource, status == .failed(failed.message) {
            let message = failed.text(settings)
            failedStatusSource = (message, failed.text)
            if lyricsResult == LyricsResult.empty(failed.message) {
                lyricsResult = .empty(message)
            }
            status = .failed(message)
        }
        relocalizeEmptyLyricsDetail()
    }

    /// Keys whose text is shown in place of lyrics (the detail of an empty result).
    private static let emptyLyricsDetailKeys = [
        "repo.lyrics_not_found", "repo.instrumental", "repo.no_renderable_lyrics",
        "repo.metadata_waiting", "status.lyrics_waiting"
    ]

    /// Messages shown in place of lyrics ("Lyrics not found", "Instrumental track") were built in
    /// the previous UI language; show them in the current one.
    private func relocalizeEmptyLyricsDetail() {
        let current = lyricsResult
        guard current.lines.isEmpty, !current.detail.isEmpty,
              let key = Self.emptyLyricsDetailKeys.first(where: { key in
                  AppI18n.uiLanguages.contains { AppI18n.t($0.code, key) == current.detail }
              })
        else { return }
        var rebuilt = current
        rebuilt.detail = settings.t(key)
        guard rebuilt != current else { return }
        if baseLyricsResult == current { baseLyricsResult = rebuilt }
        lyricsResult = rebuilt
    }

    private func setManualLrclibStatus(_ text: @escaping (AppSettings) -> String) {
        manualLrclibStatusText = text
        manualLrclibStatus = text(settings)
    }

    private func setUpdateStatus(_ text: @escaping (AppSettings) -> String) {
        updateStatusText = text
        updateStatus = text(settings)
    }

    private func setSpotifyValidationStatus(_ text: @escaping (AppSettings) -> String) {
        spotifyValidationStatusText = text
        spotifyValidationStatus = text(settings)
    }

    private func setPollinationsAuthStatus(_ text: @escaping (AppSettings) -> String) {
        pollinationsAuthStatusSource = text
        pollinationsAuthStatus = text(settings)
    }

    private func setFailedStatus(_ text: @escaping (AppSettings) -> String) {
        let message = text(settings)
        failedStatusSource = (message, text)
        status = .failed(message)
    }

    /// An error's message for a status line. A message that was built from an i18n key is rebuilt
    /// in the current UI language every time; server, HTTP and system messages keep their text.
    private func errorMessageText(_ error: Error) -> (AppSettings) -> String {
        let message = error.localizedDescription.trimmed
        if let key = AppI18n.key(forText: message, language: settings.uiLang) {
            return { $0.t(key) }
        }
        return { message.isEmpty ? $0.t("error.unknown") : message }
    }

#if DEBUG
    func applyDebugLyricsLoadingState() {
        cancelLyricsLoadTask()
        status = .loading
        lyricsLoadingProviderName = "LRCLIB"
        showLyricsLoadingPlaceholder()
    }

    /// Plays DebugKaraokeFixture through the production clock and lyric renderers.
    func applyDebugKaraokeFixture() {
        let environment = ProcessInfo.processInfo.environment
        let startMs = max(0, Int64(environment["IVLYRICS_DEBUG_FIXTURE_START_MS"] ?? "") ?? 0)
        let playing = environment["IVLYRICS_DEBUG_FIXTURE_PAUSED"] != "1"
        let fixture = DebugKaraokeFixture.make()
        cancelLyricsLoadTask()
        initialSetupPresented = false
        lyricsLoadingProviderName = ""
        var track = TrackSnapshot(
            title: environment["IVLYRICS_DEBUG_FIXTURE_TITLE"] ?? DebugKaraokeFixture.title,
            artist: environment["IVLYRICS_DEBUG_FIXTURE_ARTIST"] ?? DebugKaraokeFixture.artist,
            album: "DEBUG",
            packageName: "ios.debug-fixture",
            durationMs: fixture.durationMs,
            positionMs: startMs,
            lastPositionUpdateUptime: ProcessInfo.processInfo.systemUptime,
            playing: playing,
            artworkURL: environment["IVLYRICS_DEBUG_FIXTURE_ARTWORK"].map { URL(fileURLWithPath: $0) }
        )
        if environment["IVLYRICS_DEBUG_FIXTURE_FROZEN"] == "1" {
            // init clamps the speed to a positive value; a frozen "playing" track keeps its position.
            track.playbackSpeed = 0
        }
        currentTrack = track
        nowPositionMs = startMs
        baseLyricsResult = fixture.result
        lyricsResult = fixture.result
        status = .loaded
        if environment["IVLYRICS_DEBUG_PIP_CURRENT"] == "1" {
            // The PiP layout preview reads the controller state, which the foreground clock
            // feeds only in live sessions; give it the fixture track once.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.updatePictureInPictureState(force: true)
            }
        }
    }

    /// Replaces the fixture track with a second one (same lyrics) to exercise track changes.
    func debugAdvanceFixtureTrack() {
        guard let track = currentTrack else { return }
        currentTrack = TrackSnapshot(
            title: track.title + " 2",
            artist: track.artist,
            album: track.album,
            packageName: track.packageName,
            durationMs: track.durationMs,
            positionMs: track.positionNow(),
            lastPositionUpdateUptime: ProcessInfo.processInfo.systemUptime,
            playing: track.playing
        )
    }
#endif

    func setSelectedRuleSourceLang(_ sourceLang: String) {
        let normalized = sourceLang.caseInsensitiveCompare("auto") == .orderedSame
            ? "auto"
            : AppSettings.normalizeSourceLanguageKey(sourceLang)
        guard selectedRuleSourceLang != normalized else { return }
        selectedRuleSourceLang = normalized
        saveLanguageRuleAndRegenerate()
    }

    var youtubePlaybackSeconds: Double {
        guard let youtubeInfo else { return 0 }
        let offsetMs = globalOffsetMs + trackOffsetMs + bluetoothOffsetMs + videoOffsetMs
        var value = Double(max(0, nowPositionMs + Int64(offsetMs))) / 1000.0
        if youtubeInfo.hasCaptionStartTime && !youtubeInfo.isAutoMatchedUnknownCaptionStart {
            value += youtubeInfo.captionStartTimeSeconds - Double(firstLyricTimeMs) / 1000.0
        }
        return max(0, value)
    }

    var youtubePlayerSeconds: Double {
        Double(max(0, nowPositionMs)) / 1000.0
    }

    var youtubeFirstLyricSeconds: Double {
        Double(firstLyricTimeMs) / 1000.0
    }

    var youtubeOffsetSeconds: Double {
        Double(globalOffsetMs + trackOffsetMs + bluetoothOffsetMs + videoOffsetMs) / 1000.0
    }

    func applyManualTrack(loadImmediately: Bool = true) {
        saveManualInputs()
        let duration = parseDurationMs(inputDuration)
        let track = TrackSnapshot(
            title: inputTitle,
            artist: inputArtist,
            album: inputAlbum,
            packageName: "ios.manual",
            mediaId: inputSpotifyId,
            isrc: inputIsrc,
            durationMs: duration,
            positionMs: 0,
            playing: false
        )
        resetSpotifyDJLyricsTimeline()
        currentTrack = track
        nowPositionMs = 0
        selectedRuleSourceLang = "auto"
        metadataTranslation = nil
        resetYouTubeBackgroundForTrack()
        trackOffsetMs = settings.trackSyncOffsetMs(track.stableKey)
        videoOffsetMs = settings.trackVideoSyncOffsetMs(track.stableKey)
        if loadImmediately {
            reloadLyrics(bypassCache: false)
        }
    }

    func resolveSpotifyMetadata(loadImmediately: Bool = true) {
#if DEBUG
        if debugSettingsUIConsumesAction() { return }
#endif
        let raw = inputSpotifyId
        let trackId = TrackSnapshot.extractSpotifyTrackId(raw)
        guard !trackId.isEmpty else {
            setFailedStatus { $0.t("status.spotify_track_required") }
            return
        }
        let canUseUserToken = SpotifyWebAPIFeaturePolicy.canUseUserToken(
            enabled: settings.spotifyWebAPIEnabled,
            connected: spotifyUserPlaybackService.connected
        )
        guard settings.snapshot.hasSpotifyCredentials || canUseUserToken else {
            setSpotifyValidationStatus { $0.t("toast.spotify_missing") }
            status = .setupRequired
            appendLog("spotify manual metadata: Client Secret or enabled Web API authorization is required")
            return
        }
        resolvingSpotifyMetadata = true
        status = .loading
        Task { [weak self] in
            guard let self else { return }
            do {
                let userAccessToken = await spotifyMetadataUserAccessToken()
                guard let resolved = try await lyricsRepository.resolveSpotifyTrack(
                    raw,
                    settings: settings.snapshot,
                    spotifyUserAccessToken: userAccessToken
                ) else {
                    resolvingSpotifyMetadata = false
                    setFailedStatus { $0.t("status.spotify_metadata_not_found") }
                    appendLog("spotify manual metadata: no track found")
                    return
                }
                appendLogs(resolved.logs)
                guard !resolved.title.isEmpty, !resolved.artist.isEmpty else {
                    resolvingSpotifyMetadata = false
                    status = .setupRequired
                    appendLog("spotify manual metadata: Spotify API credentials unavailable")
                    return
                }
                inputSpotifyId = resolved.spotifyId
                inputTitle = resolved.title
                inputArtist = resolved.artist
                inputAlbum = resolved.album
                inputIsrc = resolved.isrc
                if resolved.durationMs > 0 {
                    inputDuration = formatDurationInput(resolved.durationMs)
                }
                let track = TrackSnapshot(
                    title: resolved.title,
                    artist: resolved.artist,
                    album: resolved.album,
                    packageName: "ios.spotify",
                    mediaId: resolved.spotifyId,
                    isrc: resolved.isrc,
                    durationMs: resolved.durationMs,
                    positionMs: 0,
                    playing: false,
                    artworkURL: resolved.artworkURL
                )
                resetSpotifyDJLyricsTimeline()
                currentTrack = track
                nowPositionMs = 0
                selectedRuleSourceLang = "auto"
                metadataTranslation = nil
                resetYouTubeBackgroundForTrack()
                trackOffsetMs = settings.trackSyncOffsetMs(track.stableKey)
                videoOffsetMs = settings.trackVideoSyncOffsetMs(track.stableKey)
                saveManualInputs()
                resolvingSpotifyMetadata = false
                if loadImmediately {
                    reloadLyrics(bypassCache: false)
                } else {
                    status = .idle
                }
            } catch {
                resolvingSpotifyMetadata = false
                setFailedStatus(errorMessageText(error))
                appendLog("spotify manual metadata failed: \(error.localizedDescription)")
            }
        }
    }

    func connectSpotifyUserAndStartPolling() {
#if DEBUG
        if debugSettingsUIConsumesAction() { return }
#endif
        let clientId = settings.spotifyClientId.trimmed
        guard requireSpotifyLiveClientId(logMessage: "spotify live: Spotify Client ID is required") else {
            return
        }
        spotifyPollTask?.cancel()
        spotifyPollTask = nil
        spotifyWebAPIAuthorizationCoordinator.resetForUserInitiatedConnection()
        spotifyUserPlaybackService.prepare(clientId: clientId)
        spotifyWebAPIAuthorizationStored = spotifyUserPlaybackService.hasStoredAuthorization
        spotifyUserConnected = SpotifyWebAPIFeaturePolicy.canUseUserToken(
            enabled: settings.spotifyWebAPIEnabled,
            connected: spotifyUserPlaybackService.connected
        )
        spotifyWebAPIConnected = spotifyUserPlaybackService.connected
        spotifyLivePolling = true
        spotifyAppRemoteConnected = false
        appendLog("spotify live: App Remote connection starting")
        spotifyAppRemotePlaybackService.start(clientId: clientId) { [weak self] in
            Task { @MainActor [weak self] in
                self?.startSpotifyWebApiLive(clientId: clientId)
            }
        }
    }

    func setSpotifyWebAPIEnabled(_ enabled: Bool) {
#if DEBUG
        if DebugSettingsUIHarness.enabled {
            settings.spotifyWebAPIEnabled = enabled
            debugSettingsUIActionCount += 1
            return
        }
#endif
        guard settings.spotifyWebAPIEnabled != enabled else { return }
        settings.spotifyWebAPIEnabled = enabled
        if enabled {
            spotifyWebAPIAuthorizationCoordinator.resetForUserInitiatedConnection()
            appendLog("spotify Web API: enabled by user")
            guard spotifyLivePolling else { return }
            let clientId = settings.spotifyClientId.trimmed
            guard !clientId.isEmpty else { return }
            if spotifyAppRemotePlaybackService.connected {
                ensureSpotifyWebAPIAuthorization(
                    clientId: clientId,
                    requiresPollingFallback: false
                )
            } else {
                startSpotifyWebApiLive(clientId: clientId)
            }
            return
        }

        cancelSpotifyWebAPIActivity()
        spotifyUserConnected = spotifyAppRemotePlaybackService.connected
        spotifyLivePolling = spotifyAppRemotePlaybackService.connected
        appendLog("spotify Web API: disabled by user; App Remote remains available")
    }

    private func cancelSpotifyWebAPIActivity() {
        spotifyPollTask?.cancel()
        spotifyPollTask = nil
        spotifyQueuePrefetchTask?.cancel()
        spotifyQueuePrefetchTask = nil
        spotifyQueuePrefetchSourceKey = ""
        spotifyQueuePrefetchedTrackKey = ""
        spotifyWebAPIAuthorizationTask?.cancel()
        spotifyWebAPIAuthorizationTask = nil
        spotifyUserPlaybackService.cancelPendingAuthorization()
        spotifyWebAPIAuthorizationCoordinator.cancel()
    }

    func startSpotifyLivePolling() {
#if DEBUG
        if debugSettingsUIConsumesAction() { return }
#endif
        guard settings.spotifyWebAPIEnabled else {
            appendLog("spotify live: Web API polling skipped because the feature is disabled")
            return
        }
        guard spotifyUserPlaybackService.connected else {
            connectSpotifyUserAndStartPolling()
            return
        }
        spotifyPollTask?.cancel()
        spotifyLivePolling = true
        appendLog("spotify live: polling started")
        startSpotifyPollingTask()
    }

    private func startSpotifyPollingTask() {
        spotifyPollTask = Task { @MainActor [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                await refreshSpotifyPlayback(loadLyricsIfNeeded: true)
                let delay = spotifyAppRemotePlaybackService.connected ? 3 : spotifyUserPlaybackService.playbackPollingDelay
                try? await Task.sleep(nanoseconds: UInt64(min(3_600, delay) * 1_000_000_000))
            }
        }
    }

    func resumeSpotifyLiveIfAuthorized() {
#if DEBUG
        if debugSettingsUIConsumesAction() { return }
#endif
#if targetEnvironment(simulator)
        let hasReusableAuthorization = settings.spotifyWebAPIEnabled
            && spotifyUserPlaybackService.connected
#else
        let hasReusableAuthorization = spotifyAppRemotePlaybackService.hasStoredAuthorization
            || (settings.spotifyWebAPIEnabled && spotifyUserPlaybackService.connected)
#endif
        guard !spotifyLivePolling,
              !settings.spotifyClientId.trimmed.isEmpty,
              hasReusableAuthorization else { return }
        appendLog("spotify live: restoring authorized connection")
        connectSpotifyUserAndStartPolling()
    }

    func appDidBecomeActive() {
        publishViewClocks(true)
        pictureInPictureController.applicationDidBecomeActive()
        spotifyUserPlaybackService.requestImmediatePlaybackRefresh()
        updatePlaybackClockMode(foregroundActive: true)
        updatePictureInPictureState()
        let deferredAuthorizationRecovery = spotifyWebAPIAuthorizationCoordinator
            .consumeDeferredRecovery()
        if settings.spotifyWebAPIEnabled,
           deferredAuthorizationRecovery,
           spotifyAppRemotePlaybackService.connected {
            let clientId = settings.spotifyClientId.trimmed
            if !clientId.isEmpty {
                ensureSpotifyWebAPIAuthorization(
                    clientId: clientId,
                    requiresPollingFallback: false
                )
            }
        }
        if spotifyLivePolling,
           spotifyPollTask != nil,
           !spotifyAppRemotePlaybackService.connected {
            spotifyPollTask?.cancel()
            spotifyPollTask = nil
        }
        guard spotifyLivePolling,
              !spotifyAppRemotePlaybackService.connected,
              !spotifyAppRemotePlaybackService.connecting,
              !spotifyUserPlaybackService.authorizing,
              spotifyPollTask == nil else { return }
        let clientId = settings.spotifyClientId.trimmed
        guard !clientId.isEmpty else { return }
        appendLog("spotify live: foreground reconnect")
        spotifyAppRemotePlaybackService.start(clientId: clientId) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.settings.spotifyWebAPIEnabled,
                   self.spotifyUserPlaybackService.connected {
                    self.startSpotifyLivePolling()
                } else {
                    self.startSpotifyWebApiLive(clientId: clientId)
                }
            }
        }
    }

    func appWillResignActive() {
        // Also the step between the background and the active app, whose views are visible again by then.
        publishViewClocks(true)
        if pictureInPictureController.isEngaged {
            updatePictureInPictureState(force: true)
        }
        pictureInPictureController.setReadyForUserRequest(false)
        updatePlaybackClockMode(foregroundActive: false)
    }

    func appDidEnterBackground() {
        publishViewClocks(false)
        updatePlaybackClockMode(foregroundActive: false)
        pictureInPictureController.applicationDidEnterBackground()
        guard spotifyLivePolling else { return }
        if pictureInPictureController.isEngaged {
            if let currentTrack {
                scheduleSpotifyQueuePrefetch(after: currentTrack)
            }
            spotifyPlaybackRefreshBurstTask?.cancel()
            spotifyPlaybackRefreshBurstTask = nil
            if spotifyAppRemotePlaybackService.connected {
                appendLog("spotify live: keeping App Remote connection for PIP")
            } else {
                suspendSpotifyAppRemoteInBackground()
            }
            guard spotifyAppRemotePlaybackService.connected
                    || SpotifyWebAPIFeaturePolicy.canUseUserToken(
                        enabled: settings.spotifyWebAPIEnabled,
                        connected: spotifyUserPlaybackService.connected
                    ) else {
                appendLog("spotify live: PIP active but Web API not connected; track updates paused")
                return
            }
            if spotifyPollTask == nil {
                startSpotifyPollingTask()
            }
            appendLog("spotify live: background polling continues for PIP")
            return
        }
        suspendSpotifyLiveInBackground()
    }

    private func handlePictureInPictureActiveChange(_ active: Bool) {
        updatePlaybackClockMode()
        guard UIApplication.shared.applicationState != .active,
              spotifyLivePolling else { return }
        if active {
            if let currentTrack {
                scheduleSpotifyQueuePrefetch(after: currentTrack)
            }
            guard spotifyPollTask == nil else { return }
            guard spotifyAppRemotePlaybackService.connected
                    || SpotifyWebAPIFeaturePolicy.canUseUserToken(
                        enabled: settings.spotifyWebAPIEnabled,
                        connected: spotifyUserPlaybackService.connected
                    ) else {
                appendLog("spotify live: PIP active but Web API not connected; track updates paused")
                return
            }
            startSpotifyPollingTask()
            appendLog("spotify live: background polling continues for PIP")
        } else {
            suspendSpotifyLiveInBackground()
        }
    }

    private func suspendSpotifyLiveInBackground() {
        spotifyPollTask?.cancel()
        spotifyPollTask = nil
        spotifyQueuePrefetchTask?.cancel()
        spotifyQueuePrefetchTask = nil
        spotifyQueuePrefetchSourceKey = ""
        spotifyQueuePrefetchedTrackKey = ""
        suspendSpotifyAppRemoteInBackground()
        appendLog("spotify live: background connection suspended")
    }

    private func suspendSpotifyAppRemoteInBackground() {
        spotifyPlaybackRefreshBurstTask?.cancel()
        spotifyPlaybackRefreshBurstTask = nil
        spotifyAppRemotePlaybackService.suspend()
    }

    func stopSpotifyLivePolling() {
        spotifyPollTask?.cancel()
        spotifyPollTask = nil
        spotifyMetadataHydrationTask?.cancel()
        spotifyMetadataHydrationTask = nil
        spotifyPlaybackRefreshBurstTask?.cancel()
        spotifyPlaybackRefreshBurstTask = nil
        spotifyQueuePrefetchTask?.cancel()
        spotifyQueuePrefetchTask = nil
        spotifyWebAPIAuthorizationTask?.cancel()
        spotifyWebAPIAuthorizationTask = nil
        spotifyUserPlaybackService.cancelPendingAuthorization()
        spotifyWebAPIAuthorizationCoordinator.cancel()
        spotifyMetadataHydrationTrackId = ""
        spotifyQueuePrefetchSourceKey = ""
        spotifyQueuePrefetchedTrackKey = ""
        spotifyLivePolling = false
        spotifyAppRemoteConnected = false
        spotifyPlaybackInteractionGuard.reset()
        resetSpotifyDJLyricsTimeline()
        spotifyAppRemotePlaybackService.stop()
        appendLog("spotify live: polling stopped")
    }

    func disconnectSpotifyUser() {
#if DEBUG
        if debugSettingsUIConsumesAction() { return }
#endif
        stopSpotifyLivePolling()
        spotifyAppRemotePlaybackService.disconnectAndForget()
        spotifyUserPlaybackService.disconnect()
        spotifyUserConnected = false
        spotifyWebAPIConnected = false
        spotifyWebAPIAuthorizationStored = false
        spotifyDeviceName = ""
        appendLog("spotify live: disconnected")
    }

    func handleOpenURL(_ url: URL) {
        if handleCreatorAuthRedirect(url) {
            return
        }
        if spotifyAppRemotePlaybackService.handleOpenURL(url) {
            return
        }
    }

    func prepareCreatorPrivacySettings() {
        let authenticated = creatorAccountClient.currentSession() != nil
        creatorAccountConnected = authenticated
        guard authenticated else {
            creatorPrivacyTask?.cancel()
            creatorPrivacyTask = nil
            creatorAccountClient.cancelPendingLogin()
            creatorPrivacyRequestInFlight = false
            creatorPrivacyLoginInProgress = false
            creatorPrivacyState = .signedOut
            resetCloudSettingsState()
            return
        }
        if creatorPrivacyState == .signedOut {
            creatorPrivacyState = .notLoaded
        }
        refreshCreatorPrivacy(announceFailure: false)
    }

    func startCreatorAccountLogin() {
#if DEBUG
        if debugSettingsUIConsumesAction() { return }
#endif
        guard !AppDistribution.isAppStore else { return }
        guard !creatorPrivacyRequestInFlight, !creatorPrivacyLoginInProgress else { return }
        creatorPrivacyTask?.cancel()
        creatorPrivacyRequestInFlight = true
        creatorPrivacyState = .loading
        creatorPrivacyTask = Task { [weak self] in
            guard let self else { return }
            do {
                let url = try await creatorAccountClient.startDiscordLogin(language: settings.uiLang)
                if Task.isCancelled { return }
                creatorPrivacyRequestInFlight = false
                creatorPrivacyLoginInProgress = true
                creatorPrivacyState = .signedOut
                inAppBrowserURL = url
                appendLog("creator privacy login: Discord authorization opened")
            } catch {
                if Task.isCancelled { return }
                creatorPrivacyRequestInFlight = false
                creatorPrivacyLoginInProgress = false
                creatorAccountConnected = false
                creatorPrivacyState = .signedOut
                appendLog("creator privacy login start failed: \(error.localizedDescription)")
                showSavedToast(settings.t("creator_privacy.login_failed"))
            }
        }
    }

    @discardableResult
    func handleCreatorAuthRedirect(_ url: URL) -> Bool {
        guard creatorPrivacyLoginInProgress,
              url.scheme?.lowercased() == "spotify",
              url.host?.lowercased() == "ivlyrics",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return false
        }
        let queryItems = components.queryItems ?? []
        let action = queryItems.first { $0.name == "action" }?.value?.trimmed ?? ""
        let loginToken = queryItems.first { $0.name == "loginToken" }?.value?.trimmed ?? ""
        guard action == "discord-auth", !loginToken.isEmpty else { return false }
        finishCreatorAccountLogin(loginToken: loginToken)
        return true
    }

    func refreshCreatorPrivacy(announceFailure: Bool = true) {
#if DEBUG
        if debugSettingsUIConsumesAction() { return }
#endif
        guard !creatorPrivacyRequestInFlight else { return }
        guard creatorAccountClient.currentSession() != nil else {
            creatorAccountConnected = false
            creatorPrivacyState = .signedOut
            if announceFailure {
                showSavedToast(settings.t("creator_privacy.login_required"))
            }
            return
        }
        creatorAccountConnected = true
        creatorPrivacyTask?.cancel()
        creatorPrivacyRequestInFlight = true
        creatorPrivacyState = .loading
        creatorPrivacyTask = Task { [weak self] in
            guard let self else { return }
            do {
                let privacy = try await creatorAccountClient.getPrivacy(language: settings.uiLang)
                if Task.isCancelled { return }
                creatorPrivacyRequestInFlight = false
                creatorPrivacyState = privacy.isPrivate ? .privateProfile : .publicProfile
            } catch {
                if Task.isCancelled { return }
                creatorPrivacyRequestInFlight = false
                handleCreatorPrivacyFailure(error, fallbackState: .notLoaded)
                appendLog("creator privacy load failed: \(error.localizedDescription)")
                if announceFailure {
                    showSavedToast(settings.t(isCreatorAuthenticationError(error)
                        ? "creator_privacy.login_required"
                        : "creator_privacy.load_failed"))
                }
            }
        }
    }

    func setCreatorPrivacy(_ isPrivate: Bool) {
#if DEBUG
        if debugSettingsUIConsumesAction() { return }
#endif
        guard creatorPrivacyCanEdit else {
            if !creatorAccountConnected {
                showSavedToast(settings.t("creator_privacy.login_required"))
                startCreatorAccountLogin()
            }
            return
        }
        let previousState = creatorPrivacyState
        creatorPrivacyTask?.cancel()
        creatorPrivacyRequestInFlight = true
        creatorPrivacyState = isPrivate ? .privateProfile : .publicProfile
        creatorPrivacyTask = Task { [weak self] in
            guard let self else { return }
            do {
                let privacy = try await creatorAccountClient.setPrivacy(isPrivate, language: settings.uiLang)
                if Task.isCancelled { return }
                creatorPrivacyRequestInFlight = false
                creatorPrivacyState = privacy.isPrivate ? .privateProfile : .publicProfile
                await clearCreatorIdentityCachesAndReload()
                showSavedToast(settings.t(privacy.isPrivate
                    ? "creator_privacy.saved_private"
                    : "creator_privacy.saved_public"))
            } catch {
                if Task.isCancelled { return }
                creatorPrivacyRequestInFlight = false
                handleCreatorPrivacyFailure(error, fallbackState: previousState)
                appendLog("creator privacy update failed: \(error.localizedDescription)")
                showSavedToast(settings.t(isCreatorAuthenticationError(error)
                    ? "creator_privacy.login_required"
                    : "creator_privacy.save_failed"))
            }
        }
    }

    func disconnectCreatorAccount() {
#if DEBUG
        if debugSettingsUIConsumesAction() { return }
#endif
        guard !creatorPrivacyRequestInFlight else { return }
        let previousState = creatorPrivacyState
        creatorPrivacyTask?.cancel()
        creatorPrivacyRequestInFlight = true
        creatorPrivacyTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await creatorAccountClient.logout(language: settings.uiLang)
                creatorAccountConnected = false
                creatorPrivacyRequestInFlight = false
                creatorPrivacyLoginInProgress = false
                creatorPrivacyState = .signedOut
                resetCloudSettingsState()
                inAppBrowserURL = nil
                appendLog("creator privacy: signed out")
                showSavedToast(settings.t("creator_privacy.disconnected"))
            } catch {
                creatorPrivacyRequestInFlight = false
                creatorAccountConnected = creatorAccountClient.currentSession() != nil
                creatorPrivacyState = creatorAccountConnected ? previousState : .signedOut
                appendLog("creator privacy logout failed: \(error.localizedDescription)")
                showSavedToast(settings.t("creator_privacy.logout_failed"))
            }
        }
    }

    func refreshCloudSettings() {
#if DEBUG
        if debugSettingsUIConsumesAction() { return }
#endif
        guard prepareCloudSettingsOperation() else { return }
        cloudSettingsTask?.cancel()
        cloudSettingsStatusOverrideKey = ""
        cloudSettingsRequestInFlight = true
        cloudSettingsTask = Task { [weak self] in
            guard let self else { return }
            guard await ensureMonthlyCloudSupport() else {
                cloudSettingsRequestInFlight = false
                return
            }
            do {
                let record = try await cloudSettingsClient.load(language: settings.uiLang)
                if Task.isCancelled { return }
                setCloudSettingsRecord(record)
                cloudSettingsRequestInFlight = false
            } catch {
                if Task.isCancelled { return }
                finishCloudSettingsFailure(error)
            }
        }
    }

    func uploadCloudSettings() {
#if DEBUG
        if debugSettingsUIConsumesAction() { return }
#endif
        guard prepareCloudSettingsOperation() else { return }
        cloudSettingsTask?.cancel()
        cloudSettingsStatusOverrideKey = ""
        cloudSettingsRequestInFlight = true
        cloudSettingsTask = Task { [weak self] in
            guard let self else { return }
            guard await ensureMonthlyCloudSupport() else {
                cloudSettingsRequestInFlight = false
                return
            }
            do {
                let current = try await cloudSettingsClient.load(language: settings.uiLang)
                if Task.isCancelled { return }
                let saved = try await cloudSettingsClient.save(
                    settings: settings.exportCloudSettings(),
                    baseRevision: current.revision,
                    language: settings.uiLang
                )
                if Task.isCancelled { return }
                setCloudSettingsRecord(saved)
                cloudSettingsRequestInFlight = false
                showSavedToast(settings.t("cloud_sync.uploaded"))
            } catch {
                if Task.isCancelled { return }
                finishCloudSettingsFailure(error)
            }
        }
    }

    func applyCloudSettings() {
#if DEBUG
        if debugSettingsUIConsumesAction() { return }
#endif
        guard prepareCloudSettingsOperation() else { return }
        cloudSettingsTask?.cancel()
        cloudSettingsStatusOverrideKey = ""
        cloudSettingsRequestInFlight = true
        cloudSettingsTask = Task { [weak self] in
            guard let self else { return }
            guard await ensureMonthlyCloudSupport() else {
                cloudSettingsRequestInFlight = false
                return
            }
            do {
                let record = try await cloudSettingsClient.load(language: settings.uiLang)
                guard record.exists else {
                    throw CloudSettingsClient.CloudError(
                        code: "not_found",
                        statusCode: 404,
                        message: "No iOS cloud settings were found"
                    )
                }
                if Task.isCancelled { return }
                settings.importCloudSettings(record.settings)
                globalOffsetMs = settings.globalSyncOffsetMs()
                refreshLocalizedStatusStrings()
                setCloudSettingsRecord(record)
                cloudSettingsRequestInFlight = false
                showSavedToast(settings.t("cloud_sync.applied"))
                refreshBackgroundForCurrentTrack()
                reloadLyrics(bypassCache: false)
            } catch {
                if Task.isCancelled { return }
                finishCloudSettingsFailure(error)
            }
        }
    }

    func deleteCloudSettings() {
#if DEBUG
        if debugSettingsUIConsumesAction() { return }
#endif
        guard prepareCloudSettingsOperation() else { return }
        cloudSettingsTask?.cancel()
        cloudSettingsStatusOverrideKey = ""
        cloudSettingsRequestInFlight = true
        cloudSettingsTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await cloudSettingsClient.delete(language: settings.uiLang)
                if Task.isCancelled { return }
                setCloudSettingsRecord(.empty)
                cloudSettingsRequestInFlight = false
                showSavedToast(settings.t("cloud_sync.deleted"))
            } catch {
                if Task.isCancelled { return }
                finishCloudSettingsFailure(error)
            }
        }
    }

    private func prepareCloudSettingsOperation() -> Bool {
        guard !cloudSettingsRequestInFlight else { return false }
        guard creatorAccountClient.currentSession() != nil else {
            creatorAccountConnected = false
            showSavedToast(settings.t("cloud_sync.login_required"))
            startCreatorAccountLogin()
            return false
        }
        creatorAccountConnected = true
        return true
    }

    private func ensureMonthlyCloudSupport() async -> Bool {
        guard let session = creatorAccountClient.currentSession() else {
            creatorAccountConnected = false
            cloudSettingsStatusOverrideKey = "cloud_sync.login_required"
            showSavedToast(settings.t("cloud_sync.login_required"))
            return false
        }
        do {
            let tier = try await creatorSupportClient.tier(userHash: session.userHash, forceRefresh: true)
            guard tier == "monthly" else {
                cloudSettingsStatusOverrideKey = "cloud_sync.monthly_required"
                cloudMonthlyRequiredAlertPresented = true
                showSavedToast(settings.t("cloud_sync.monthly_required"))
                return false
            }
            return true
        } catch {
            cloudSettingsStatusOverrideKey = "cloud_sync.failed"
            appendLog("cloud supporter role lookup failed: \(error.localizedDescription)")
            showSavedToast(settings.t("cloud_sync.failed"))
            return false
        }
    }

    func dismissCloudMonthlyRequiredAlert() {
        cloudMonthlyRequiredAlertPresented = false
    }

    private func setCloudSettingsRecord(_ record: CloudSettingsClient.Record) {
        cloudSettingsRecord = record
        cloudSettingsLoaded = true
        cloudSettingsExists = record.exists
        cloudSettingsRevision = record.revision
        cloudSettingsUpdatedAt = record.updatedAt
        cloudSettingsStatusOverrideKey = ""
    }

    private func resetCloudSettingsState() {
        cloudSettingsTask?.cancel()
        cloudSettingsTask = nil
        cloudSettingsRequestInFlight = false
        cloudSettingsLoaded = false
        cloudSettingsExists = false
        cloudSettingsRevision = 0
        cloudSettingsUpdatedAt = 0
        cloudSettingsRecord = .empty
        cloudSettingsStatusOverrideKey = ""
    }

    private func finishCloudSettingsFailure(_ error: Error) {
        cloudSettingsRequestInFlight = false
        var key = "cloud_sync.failed"
        if let cloudError = error as? CloudSettingsClient.CloudError {
            switch cloudError.code {
            case "monthly_supporter_required": key = "cloud_sync.monthly_required"
            case "revision_conflict": key = "cloud_sync.conflict"
            case "discord_login_required": key = "cloud_sync.login_required"
            default: break
            }
        }
        cloudSettingsStatusOverrideKey = key
        if key == "cloud_sync.monthly_required" {
            cloudMonthlyRequiredAlertPresented = true
        }
        appendLog("cloud settings failed: \(error.localizedDescription)")
        showSavedToast(settings.t(key))
    }

    func refreshSpotifyPlayback(loadLyricsIfNeeded: Bool = true) async {
        if spotifyAppRemotePlaybackService.connected {
            spotifyAppRemotePlaybackService.refreshPlayerState()
            return
        }
        guard SpotifyWebAPIFeaturePolicy.canUseUserToken(
            enabled: settings.spotifyWebAPIEnabled,
            connected: spotifyUserPlaybackService.connected
        ) else {
            appendLog("spotify live: Web API playback refresh skipped because the feature is disabled or disconnected")
            return
        }
        let clientId = settings.spotifyClientId.trimmed
        guard requireSpotifyLiveClientId(logMessage: "spotify live: Spotify Client ID is required") else {
            return
        }
        do {
            guard let playback = try await spotifyUserPlaybackService.currentPlayback(clientId: clientId) else {
                spotifyUserConnected = SpotifyWebAPIFeaturePolicy.canUseUserToken(
                    enabled: settings.spotifyWebAPIEnabled,
                    connected: spotifyUserPlaybackService.connected
                )
                spotifyWebAPIConnected = spotifyUserPlaybackService.connected
                appendLog("spotify live: no currently playing track")
                return
            }
            spotifyUserConnected = true
            spotifyWebAPIConnected = true
            spotifyDeviceName = playback.deviceName
            applySpotifyPlayback(playback, loadLyricsIfNeeded: loadLyricsIfNeeded)
        } catch {
            if error is SpotifyPlaybackPollDeferred { return }
            spotifyUserConnected = SpotifyWebAPIFeaturePolicy.canUseUserToken(
                enabled: settings.spotifyWebAPIEnabled,
                connected: spotifyUserPlaybackService.connected
            )
            spotifyWebAPIConnected = spotifyUserPlaybackService.connected
            appendLog("spotify live refresh failed: \(error.localizedDescription)")
            if !spotifyUserPlaybackService.connected {
                if pictureInPictureController.isEngaged,
                   UIApplication.shared.applicationState != .active {
                    spotifyPollTask?.cancel()
                    spotifyPollTask = nil
                    appendLog("spotify live: background refresh unavailable; polling paused until foreground")
                } else {
                    spotifyLivePolling = false
                }
            }
        }
    }

    func selectTrackLyricsProvider(_ id: String) {
        let key = currentTrackKey
        guard !key.isEmpty else { return }
        settings.selectLyricsProvider(id, trackKey: key)
        cancelLyricsLoadTask()
        Task {
            await lyricsRepository.clearCacheForTrack(key)
            guard currentTrackKey == key else { return }
            reloadLyrics(bypassCache: true)
        }
    }

    @discardableResult
    func updateLrclibCustomEndpoint(_ value: String) -> Bool {
        guard let endpoint = LrclibEndpoint.normalized(value) else { return false }
        guard endpoint != settings.lrclibCustomEndpoint else { return true }
        cancelLyricsLoadTask()
        clearManualSearch()
        settings.setLrclibCustomEndpoint(endpoint)
        if currentTrack != nil { showLyricsLoadingPlaceholder() }
        Task { [weak self] in
            guard let self, settings.lrclibCustomEndpoint == endpoint else { return }
            await lyricsRepository.updateLrclibEndpoint(endpoint)
            guard settings.lrclibCustomEndpoint == endpoint else { return }
            if currentTrack != nil { reloadLyrics(bypassCache: true) }
        }
        return true
    }

    func reloadLyrics(bypassCache: Bool) {
#if DEBUG
        if debugSettingsUIConsumesAction() { return }
#endif
        if currentTrack == nil {
            applyManualTrack(loadImmediately: false)
        }
        guard let track = currentTrack, track.hasUsableMetadata else {
            setFailedStatus { $0.t("status.manual_track_required") }
            return
        }
        cancelLyricsLoadTask()
        status = .loading
        lyricsLoadingProviderName = ""
        logs = []
        manualCandidates = []
        metadataTranslation = nil
        showLyricsLoadingPlaceholder()
        resetYouTubeBackgroundForTrack()
        let requestID = lyricsLoadRequestID
        loadTask = Task { [weak self] in
            await self?.lyricsRepository.forgetMissingLyrics(track.stableKey)
            await self?.runLyricsPipeline(track: track, bypassCache: bypassCache, requestID: requestID)
        }
    }

    func applyFirstLanguagePromptChoice(
        _ choice: FirstLanguagePromptChoice,
        prompt selectedPrompt: FirstLanguagePrompt? = nil
    ) {
        guard let prompt = selectedPrompt ?? firstLanguagePrompt,
              firstLanguagePrompt?.id == prompt.id else { return }
        firstLanguagePrompt = nil
        let pronunciationEnabled: Bool
        let translationEnabled: Bool
        switch choice {
        case .original:
            pronunciationEnabled = false
            translationEnabled = false
        case .pronunciation:
            pronunciationEnabled = true
            translationEnabled = false
        case .translation:
            pronunciationEnabled = false
            translationEnabled = true
        case .both:
            pronunciationEnabled = true
            translationEnabled = true
        }
        settings.setLanguageRule(
            sourceLang: prompt.sourceLang,
            translationEnabled: translationEnabled,
            pronunciationEnabled: pronunciationEnabled
        )
        if currentTrack?.stableKey == prompt.trackKey {
            reloadLyrics(bypassCache: false)
        }
    }

    func dismissFirstLanguagePrompt(prompt selectedPrompt: FirstLanguagePrompt? = nil) {
        guard let prompt = selectedPrompt ?? firstLanguagePrompt,
              firstLanguagePrompt?.id == prompt.id else { return }
        firstLanguagePrompt = nil
        if currentTrack?.stableKey == prompt.trackKey {
            reloadLyrics(bypassCache: false)
        }
    }

#if DEBUG
    func applyDebugFirstLanguagePrompt() {
        settings.markFirstLanguagePrompted("ja")
        let locale = Locale(identifier: settings.uiLang)
        firstLanguagePrompt = FirstLanguagePrompt(
            sourceLang: "ja",
            languageName: locale.localizedString(forLanguageCode: "ja") ?? "日本語",
            trackKey: ProcessInfo.processInfo.environment["IVLYRICS_UI_STALE_TRACK"] == "1"
                ? "previous-track" : (currentTrack?.stableKey ?? "debug-first-language")
        )
    }
#endif

    func showTmiForCurrentTrack(bypassCache: Bool = false) {
#if DEBUG
        if debugSettingsUIConsumesAction() { return }
#endif
        let snapshot = currentTrack ?? pendingManualTrackSnapshot()
        guard let snapshot, snapshot.hasUsableMetadata, !snapshot.isSpotifyDjSegment else {
            appendLog("ai tmi skipped: current track missing")
            return
        }
        let snapshotSettings = settings.snapshot.forResearch
        if snapshotSettings.hasApiKey,
           snapshotSettings.hasModel,
           !defaults.bool(forKey: keyResearchTokenConsentV1) {
            pendingResearchBypassCache = bypassCache
            researchTokenConsentPresented = true
            return
        }
        let trackKey = snapshot.stableKey
        let sameRequest = currentTmiRequestKey == trackKey
        if sameRequest, tmiLoading, !bypassCache, tmiTask != nil {
            tmiTrack = snapshot
            tmiPresented = true
            return
        }
        let needsNewDialog = !tmiPresented || currentTmiRequestKey != trackKey
        currentTmiRequestKey = trackKey
        tmiTrack = snapshot
        tmiPresented = true
        tmiLoading = true
        tmiError = ""
        tmiWebSearchFallback = false
        if needsNewDialog || bypassCache {
            tmiInfo = nil
        }

        guard snapshotSettings.hasApiKey else {
            tmiLoading = false
            tmiError = settings.t("tmi.require_key")
            return
        }
        // paxsenix has no default model: say so here instead of failing inside the request.
        guard snapshotSettings.hasModel else {
            tmiLoading = false
            tmiError = settings.t("status.ai_model_needed")
            return
        }

        tmiTask?.cancel()
        tmiTask = Task { [weak self] in
            guard let self else { return }
            let lyrics = baseLyricsResult.lines.isEmpty ? lyricsResult : baseLyricsResult
            let response = await aiRepository.loadTmi(
                track: snapshot,
                lyrics: lyrics,
                settings: snapshotSettings,
                bypassCache: bypassCache
            ) { [weak self] info, webSearchFallback, reset in
                await MainActor.run {
                    guard let self, self.currentTmiRequestKey == trackKey else { return }
                    self.tmiWebSearchFallback = webSearchFallback
                    if reset { self.tmiInfo = nil }
                    else if let info { self.tmiInfo = info }
                    self.tmiLoading = true
                }
            }
            if Task.isCancelled { return }
            appendLogs(response.logs)
            guard response.trackKey == currentTmiRequestKey else { return }
            tmiLoading = false
            if let info = response.info {
                tmiInfo = info
                tmiWebSearchFallback = info.webSearchFallback == true
                tmiError = ""
            } else {
                tmiError = localizedTmiError(response.errorMessage)
            }
        }
    }

    func acceptResearchTokenConsent() {
        defaults.set(true, forKey: keyResearchTokenConsentV1)
        let bypassCache = pendingResearchBypassCache ?? false
        pendingResearchBypassCache = nil
        researchTokenConsentPresented = false
        showTmiForCurrentTrack(bypassCache: bypassCache)
    }

    func dismissResearchTokenConsent() {
        pendingResearchBypassCache = nil
        researchTokenConsentPresented = false
    }

    func regenerateTmiForCurrentTrack() {
        showTmiForCurrentTrack(bypassCache: true)
    }

    func adjustTrackOffsetMs(_ deltaMs: Int) {
        setTrackOffsetMs(trackOffsetMs + deltaMs, notify: true)
    }

    func adjustGlobalOffsetMs(_ deltaMs: Int) {
        setGlobalOffsetMs(globalOffsetMs + deltaMs, notify: true)
    }

    func setGlobalOffsetMs(_ offsetMs: Int, notify: Bool) {
        let nextOffset = Self.clampSyncOffset(offsetMs)
        globalOffsetMs = nextOffset
        if notify {
            showSavedToast(settings.tf("toast.global_sync_offset_format", formatSignedMs(nextOffset)))
        }
    }

    func setTrackOffsetMs(_ offsetMs: Int, notify: Bool) {
        let nextOffset = Self.clampSyncOffset(offsetMs)
        trackOffsetMs = nextOffset
        if notify {
            showSavedToast(settings.tf("toast.sync_offset_format", formatSignedMs(nextOffset)))
        }
    }

    func adjustBluetoothOffsetMs(_ deltaMs: Int) {
        setBluetoothOffsetMs(bluetoothOffsetMs + deltaMs, notify: true)
    }

    func setBluetoothOffsetMs(_ offsetMs: Int, notify: Bool) {
        guard !bluetoothAudioDeviceKey.isEmpty else {
            bluetoothOffsetMs = 0
            if notify {
                showSavedToast(settings.t("lyrics.bluetooth_sync.no_device"))
            }
            return
        }
        let nextOffset = Self.clampSyncOffset(offsetMs)
        bluetoothOffsetMs = nextOffset
        if notify {
            showSavedToast(settings.tf("toast.bluetooth_sync_offset_format", bluetoothAudioDeviceName, formatSignedMs(nextOffset)))
        }
    }

    func adjustVideoOffsetMs(_ deltaMs: Int) {
        setVideoOffsetMs(videoOffsetMs + deltaMs, notify: true)
    }

    func setVideoOffsetMs(_ offsetMs: Int, notify: Bool) {
        let nextOffset = Self.clampSyncOffset(offsetMs)
        videoOffsetMs = nextOffset
        if notify {
            showSavedToast(settings.tf("toast.video_sync_offset_format", formatSignedMs(nextOffset)))
        }
    }

    func showSavedToast(_ message: String) {
        let trimmed = message.trimmed
        guard !trimmed.isEmpty else { return }
        toastTask?.cancel()
        toastMessage = trimmed
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            self?.toastMessage = ""
        }
    }

    private func localizedTmiError(_ message: String) -> String {
        let trimmed = message.trimmed
        guard !trimmed.isEmpty else {
            return settings.t("tmi.no_data")
        }
        let lower = trimmed.lowercased()
        if trimmed == "tmi.require_key"
            || (lower.contains("api key") && lower.contains("required")) {
            return settings.t("tmi.require_key")
        }
        if trimmed == "status.ai_model_needed" {
            return settings.t("status.ai_model_needed")
        }
        return trimmed
    }

    private static func clampSyncOffset(_ offsetMs: Int) -> Int {
        max(-10_000, min(10_000, offsetMs))
    }

    private func formatSignedMs(_ offsetMs: Int) -> String {
        offsetMs > 0 ? "+\(offsetMs)ms" : "\(offsetMs)ms"
    }

    func togglePlayback() {
        guard let track = currentTrack else { return }
        if track.isLocalTimeline, !track.playing, track.durationMs > 0, track.positionNow() >= track.durationMs {
            // Play at the end of a searched song starts it again.
            var restarted = track
            seekPlayer(to: 0, track: &restarted)
        }
        setPlayback(playing: !track.playing)
    }

    func pausePlayback() {
        setPlayback(playing: false, forceCommand: true)
    }

    private func setPlayback(playing targetPlaying: Bool, forceCommand: Bool = false) {
        guard var track = currentTrack else { return }
        let playbackChanged = track.playing != targetPlaying
        guard playbackChanged || forceCommand else { return }
        let position = track.positionNow()
#if DEBUG && os(iOS)
        DebugFrameProbe.shared.recordEvent("playback", ["playing": targetPlaying, "positionMs": position,
                                                       "changed": playbackChanged])
#endif
        if spotifyAppRemotePlaybackService.connected || spotifyLivePolling {
            spotifyPlaybackInteractionGuard.registerPlayback(
                trackKey: track.stableKey,
                playing: targetPlaying,
                uptime: ProcessInfo.processInfo.systemUptime
            )
        }
        if playbackChanged {
            track = track.withPlayback(positionMs: position, playing: targetPlaying)
            currentTrack = track
            nowPositionMs = track.positionNow()
        }
        if track.isLocalTimeline {
            scheduleLocalTimelineEnd()
            return
        }
        if spotifyAppRemotePlaybackService.connected {
            spotifyAppRemotePlaybackService.setPlayback(playing: targetPlaying)
            scheduleSpotifyPlaybackRefreshBurst(loadLyricsIfNeeded: false)
            return
        }
        guard settings.spotifyWebAPIEnabled,
              spotifyLivePolling,
              spotifyUserPlaybackService.connected else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let clientId = self.settings.spotifyClientId
            await self.sendSpotifyPlaybackCommand {
                try await self.spotifyUserPlaybackService.setPlayback(playing: targetPlaying, clientId: clientId)
            }
        }
    }

    func startLyricsPictureInPicture() -> Bool {
        updatePictureInPictureState(force: true)
        return pictureInPictureController.start()
    }

    func stopLyricsPictureInPicture() {
        pictureInPictureController.stop()
    }

    func seek(to fraction: Double) {
        guard var track = currentTrack else { return }
        let duration = max(0, track.durationMs)
        let position = Int64((max(0, min(1, fraction)) * Double(duration)).rounded())
        seekPlayer(to: position, track: &track)
    }

    func seek(toPlaybackPositionMs positionMs: Int64) {
        guard var track = currentTrack else { return }
        let upperBound = track.durationMs > 0 ? track.durationMs : Int64.max
        let position = max(0, min(upperBound, positionMs))
        seekPlayer(to: position, track: &track)
    }

    func seek(toLyricsTimeMs lyricsTimeMs: Int64) {
        guard var track = currentTrack else { return }
        let duration = max(0, track.durationMs)
        let target = lyricsTimeMs
            - spotifyDJLyricsOffsetMs
            - Int64(globalOffsetMs + trackOffsetMs + bluetoothOffsetMs + pronunciationLeadMs)
        let position = duration > 0 ? max(0, min(duration, target)) : max(0, target)
        seekPlayer(to: position, track: &track)
        lyricsFocusRequestRevision &+= 1
    }

    private func seekPlayer(to position: Int64, track: inout TrackSnapshot) {
#if DEBUG && os(iOS)
        DebugFrameProbe.shared.recordEvent("seek", ["positionMs": position, "fromMs": track.positionNow()])
#endif
        track = track.withPlayback(positionMs: position, playing: track.playing)
        currentTrack = track
        nowPositionMs = position
        spotifyDJLyricsTimeline.registerExplicitSeek(
            trackKey: track.stableKey,
            playerPositionMs: position,
            uptime: ProcessInfo.processInfo.systemUptime
        )
        if track.isLocalTimeline {
            scheduleLocalTimelineEnd()
            return
        }
        guard shouldSendSeekCommand(target: position) else { return }
        if spotifyAppRemotePlaybackService.connected || spotifyLivePolling {
            spotifyPlaybackInteractionGuard.registerSeek(
                trackKey: track.stableKey,
                positionMs: position,
                uptime: ProcessInfo.processInfo.systemUptime
            )
        }
        if spotifyAppRemotePlaybackService.connected {
            spotifyAppRemotePlaybackService.seek(positionMs: position)
            scheduleSpotifyPlaybackRefreshBurst(loadLyricsIfNeeded: false)
            return
        }
        guard settings.spotifyWebAPIEnabled,
              spotifyLivePolling,
              spotifyUserPlaybackService.connected else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let clientId = self.settings.spotifyClientId
            await self.sendSpotifyPlaybackCommand {
                try await self.spotifyUserPlaybackService.seek(positionMs: position, clientId: clientId)
            }
        }
    }

    func skip(by deltaMs: Int64) {
        guard var track = currentTrack else { return }
        let target = max(0, min(track.durationMs > 0 ? track.durationMs : Int64.max, track.positionNow() + deltaMs))
        seekPlayer(to: target, track: &track)
    }

    func skipToNextTrack() {
        if currentTrack?.isLocalTimeline == true {
            appendLog("lyrics search: a searched song has no next track")
            return
        }
        if spotifyAppRemotePlaybackService.connected {
            spotifyAppRemotePlaybackService.skipToNext()
            scheduleSpotifyPlaybackRefreshBurst(loadLyricsIfNeeded: true)
            return
        }
        guard settings.spotifyWebAPIEnabled,
              spotifyLivePolling,
              spotifyUserPlaybackService.connected else {
            appendLog("spotify live: next track requires App Remote or enabled Web API")
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let clientId = self.settings.spotifyClientId
            await self.sendSpotifyPlaybackCommand(loadLyricsIfNeeded: true) {
                try await self.spotifyUserPlaybackService.skipToNext(clientId: clientId)
            }
        }
    }

    func skipToPreviousTrack() {
        if var track = currentTrack, track.isLocalTimeline {
            seekPlayer(to: 0, track: &track)
            return
        }
        if spotifyAppRemotePlaybackService.connected {
            spotifyAppRemotePlaybackService.skipToPrevious()
            scheduleSpotifyPlaybackRefreshBurst(loadLyricsIfNeeded: true)
            return
        }
        guard settings.spotifyWebAPIEnabled,
              spotifyLivePolling,
              spotifyUserPlaybackService.connected else {
            appendLog("spotify live: previous track requires App Remote or enabled Web API")
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let clientId = self.settings.spotifyClientId
            await self.sendSpotifyPlaybackCommand(loadLyricsIfNeeded: true) {
                try await self.spotifyUserPlaybackService.skipToPrevious(clientId: clientId)
            }
        }
    }

    private func shouldSendSeekCommand(target: Int64) -> Bool {
        let now = monotonicUptimeMs()
        if now - lastSeekCommandUptimeMs < 220, abs(target - lastSeekCommandPositionMs) < 700 {
            return false
        }
        lastSeekCommandUptimeMs = now
        lastSeekCommandPositionMs = target
        return true
    }

    private func monotonicUptimeMs() -> Int64 {
        Int64((ProcessInfo.processInfo.systemUptime * 1000).rounded())
    }

    func importLocalLyrics(from url: URL, for track: TrackSnapshot) {
        let store = LocalLyricsStore()
        let request = store.beginImport(key: track.stableKey)
        Task { [weak self] in
            guard let self else {
                _ = store.finishImport(key: track.stableKey, request: request)
                return
            }
            do {
                let saved = try await Task.detached(priority: .userInitiated) {
                    try store.importFile(url, key: track.stableKey, durationMs: track.durationMs, request: request)
                }.value
                guard store.finishImport(key: track.stableKey, request: request), saved else { return }
                if currentTrackKey == track.stableKey { reloadLyrics(bypassCache: false) }
                showSavedToast(settings.t("lyrics.local.saved"))
            } catch {
                guard store.finishImport(key: track.stableKey, request: request) else { return }
                showSavedToast(settings.t("lyrics.local.error"))
            }
        }
    }

    func removeLocalLyrics(for track: TrackSnapshot) {
        do {
            try LocalLyricsStore().remove(key: track.stableKey)
            if currentTrackKey == track.stableKey { reloadLyrics(bypassCache: false) }
            showSavedToast(settings.t("lyrics.local.removed"))
        } catch { showSavedToast(settings.t("lyrics.local.error")) }
    }

    func searchManualCandidates() {
#if DEBUG
        if debugSettingsUIConsumesAction() { return }
#endif
        manualTask?.cancel()
        let requestID = UUID()
        manualSearchRequestID = requestID
        let title = inputTitle.trimmed
        guard !title.isEmpty else {
            manualCandidates = []
            searchingManualCandidates = false
            setManualLrclibStatus { $0.t("lyrics.lrclib_search.empty_title") }
            return
        }
        searchingManualCandidates = true
        manualCandidates = []
        setManualLrclibStatus { $0.t("lyrics.lrclib_search.loading") }
        let track = currentTrack
        let trackKey = currentTrackKey
        let artist = inputArtist.trimmed
        manualTask = Task { [weak self] in
            guard let self else { return }
            defer { if manualSearchRequestID == requestID { searchingManualCandidates = false } }
            do {
                let candidates = try await lyricsRepository.searchManualLrclib(track: track, title: title, artist: artist)
                guard !Task.isCancelled, manualSearchRequestID == requestID, trackKey == currentTrackKey else { return }
                manualCandidates = candidates
                setManualLrclibStatus {
                    candidates.isEmpty
                        ? $0.t("lyrics.lrclib_search.no_results")
                        : $0.tf("lyrics.lrclib_search.result_count_format", candidates.count)
                }
                appendLog("manual LRCLIB search: candidates=\(candidates.count)")
            } catch {
                guard !Task.isCancelled, manualSearchRequestID == requestID, trackKey == currentTrackKey else { return }
                let detail = error.localizedDescription.trimmed
                manualCandidates = []
                setManualLrclibStatus { $0.tf("lyrics.lrclib_search.error_format", detail.isEmpty ? $0.t("error.unknown") : detail) }
                showSavedToast(manualLrclibStatus)
                appendLog("manual LRCLIB search failed: \(detail.isEmpty ? "unknown error" : detail)")
            }
        }
    }

    /// The results belong to the song they were searched for: choosing one saves it as that song's lyrics.
    private func clearManualSearch() {
        manualTask?.cancel()
        manualSearchRequestID = UUID()
        manualCandidates = []
        searchingManualCandidates = false
        setManualLrclibStatus { $0.t("lyrics.lrclib_search.ready") }
    }

    func applyManualCandidate(_ candidate: ManualLrclibCandidate) {
#if DEBUG
        if debugSettingsUIConsumesAction() { return }
#endif
        guard let track = currentTrack else { return }
        let previousBase = baseLyricsResult
        let previousResult = lyricsResult
        let previousStatus = status
        let previousAnnotations = culturalAnnotations
        let interruptsLoad = loadTask != nil || status == .loading || aiLyricsGenerating
        cancelLyricsLoadTask()
        status = .loading
        lyricsLoadingProviderName = "LRCLIB"
        setManualLrclibStatus { $0.t("lyrics.lrclib_search.selecting") }
        let requestID = lyricsLoadRequestID
        loadTask = Task { [weak self] in
            guard let self else { return }
            defer { finishLyricsLoad(requestID) }
            do {
                let result = try await lyricsRepository.loadManualLrclibCandidate(track: track, selected: candidate, settings: settings.snapshot)
                guard isLyricsLoadCurrent(requestID, trackKey: track.stableKey) else { return }
                let base = localizedLyricsResult(result)
                baseLyricsResult = base
                lyricsResult = base
                resetCurrentFurigana()
                requestMetadataTranslation(track: track, base: base, bypassCache: false)
                let final = await applyLyricsSupplements(track: track, base: base, bypassCache: false)
                guard isLyricsLoadCurrent(requestID, trackKey: track.stableKey) else { return }
                publishFinalSupplementResult(final)
                lyricsLoadingProviderName = ""
                status = .loaded
                setManualLrclibStatus { $0.t("lyrics.lrclib_search.loaded") }
                showSavedToast(manualLrclibStatus)
                appendLog("manual LRCLIB applied: id=\(candidate.id)")
                await loadYouTubeIfNeeded(track: track, result: final, belongsToLoad: true)
            } catch {
                guard isLyricsLoadCurrent(requestID, trackKey: track.stableKey) else { return }
                let detail = error.localizedDescription.trimmed
                let message = errorMessageText(error)
                baseLyricsResult = previousBase
                lyricsResult = previousResult
                culturalAnnotations = previousAnnotations
                lyricsLoadingProviderName = ""
                setManualLrclibStatus { $0.tf("lyrics.lrclib_search.error_format", message($0)) }
                status = previousStatus
                showSavedToast(manualLrclibStatus)
                appendLog("manual LRCLIB apply failed: \(detail.isEmpty ? "unknown error" : detail)")
                if interruptsLoad {
                    // Choosing the result cancelled this load, and nothing else would finish it.
                    await runLyricsPipeline(track: track, bypassCache: false, requestID: requestID)
                }
            }
        }
    }

    private func localizedLyricsResult(_ result: LyricsResult) -> LyricsResult {
        guard result.lines.isEmpty else { return result }
        let key: String
        switch result.detail {
        case "가사를 찾지 못했습니다":
            key = "repo.lyrics_not_found"
        case "연주곡입니다":
            key = "repo.instrumental"
        case "표시할 수 있는 가사가 없습니다":
            key = "repo.no_renderable_lyrics"
        default:
            return result
        }
        return LyricsResult(
            lines: result.lines,
            providerLabel: result.providerLabel,
            detail: settings.t(key),
            karaoke: result.karaoke,
            isrc: result.isrc,
            spotifyTrackId: result.spotifyTrackId,
            contributors: result.contributors,
            providerId: result.providerId,
            selectionPolicyKey: result.selectionPolicyKey,
            syncType: result.syncType,
            syncPoints: result.syncPoints
        )
    }

    func clearCachesForCurrentTrack() {
#if DEBUG
        if debugSettingsUIConsumesAction() { return }
#endif
        guard let track = currentTrack else {
            showSavedToast(settings.t("toast.current_track_missing"))
            return
        }
        culturalAnnotationTask?.cancel()
        culturalAnnotations = []
        culturalAnnotationsLoading = false
        furiganaRepository.clearTrackCache(track.stableKey)
        let cacheIsrc = IvLyricsUtilities.firstNonEmpty(baseLyricsResult.isrc, lyricsResult.isrc, track.isrc)
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.lyricsRepository.clearCacheForTrack(track.stableKey)
            await self.lyricsRepository.clearSyncDataCacheForIsrc(cacheIsrc)
            await self.aiRepository.clearTrackCache(track.stableKey)
            await self.youtubeRepository.clearCacheForIsrc(cacheIsrc)
            self.appendLog("track caches cleared")
            self.showSavedToast(self.settings.t("toast.current_cache_cleared"))
            self.reloadLyrics(bypassCache: true)
        }
    }

    func clearAllCaches() {
#if DEBUG
        if debugSettingsUIConsumesAction() { return }
#endif
        culturalAnnotationTask?.cancel()
        culturalAnnotations = []
        culturalAnnotationsLoading = false
        furiganaRepository.clearCache()
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.lyricsRepository.clearCache()
            await self.aiRepository.clearCache()
            await self.youtubeRepository.clearCache()
            self.appendLog("all caches cleared")
            self.showSavedToast(self.settings.t("toast.all_cache_cleared"))
            self.reloadLyrics(bypassCache: true)
        }
    }

    func clearAiCaches() {
#if DEBUG
        if debugSettingsUIConsumesAction() { return }
#endif
        culturalAnnotationTask?.cancel()
        culturalAnnotations = []
        culturalAnnotationsLoading = false
        furiganaRepository.clearCache()
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.aiRepository.clearCache()
            self.appendLog(self.settings.t("status.ai_cache_cleared"))
            self.showSavedToast(self.settings.t("toast.ai_cache_cleared"))
        }
    }

    @Published private(set) var aiConnectionTesting = false

    /// Tests the connection of one provider, whichever is chosen for research.
    func testAIConnection(_ providerId: String) {
#if DEBUG
        if debugSettingsUIConsumesAction() { return }
#endif
        guard !aiConnectionTesting else { return }
        guard let tested = settings.snapshot.selectingAIProvider(providerId) else { return }
        guard tested.hasApiKey, tested.provider.translationOnly || !tested.model.trimmed.isEmpty else {
            showSavedToast(settings.t(!tested.hasApiKey ? "status.ai_key_needed" : "status.ai_model_needed"))
            return
        }
        aiConnectionTesting = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            var valid = false
            do { try await aiRepository.testConnection(settings: tested); valid = true }
            catch { /* Do not expose provider error bodies containing credentials. */ }
            aiConnectionTesting = false
            guard let current = settings.snapshot.selectingAIProvider(providerId), current.apiKeys == tested.apiKeys,
                  current.baseUrl == tested.baseUrl, current.model == tested.model,
                  current.pollinationsAccessToken == tested.pollinationsAccessToken else { return }
            showSavedToast(settings.t(valid ? "pollinations.status_valid" : "pollinations.status_invalid"))
        }
    }

    @Published private(set) var pronunciationLabTesting = false

    /// Pronunciation Lab's connection test, the same on every platform: 猫 read as Japanese and
    /// written for Korean readers passes when a reading comes back (네코). The first test of a
    /// session downloads the library and the Japanese dictionaries.
    func testPronunciationLab() {
#if DEBUG
        if debugSettingsUIConsumesAction() { return }
#endif
        guard !pronunciationLabTesting else { return }
        pronunciationLabTesting = true
        Task { @MainActor [weak self] in
            var reason = ""
            var valid = false
            do {
                let conversion = try await PronunciationLabRepository.shared.convert(
                    lines: ["猫"],
                    sourceLang: "ja",
                    lang: "ko",
                    notation: AppSettings.pronunciationNotationTranslation
                )
                let reading = conversion.lines.first?.trimmed ?? ""
                valid = !reading.isEmpty && reading != "猫"
                self?.appendLog("pronunciation lab test: 猫 -> \(reading) / version=\(conversion.version)")
            } catch let error as PronunciationLabError {
                reason = error.message(uiLanguage: self?.settings.uiLang ?? "en")
                self?.appendLog("pronunciation lab test failed: \(error.code) / \(error.localizedDescription)")
            } catch {
                self?.appendLog("pronunciation lab test failed: \(error.localizedDescription)")
            }
            guard let self else { return }
            pronunciationLabTesting = false
            let result = settings.t(valid ? "pollinations.status_valid" : "pollinations.status_invalid")
            // Nothing secret is involved, so a known reason is shown with the result.
            showSavedToast(reason.isEmpty ? result : "\(result) · \(reason)")
        }
    }

    func saveAiSettingsAndRegenerate() {
        showSavedToast(settings.t("toast.settings_saved"))
        regenerateCurrentAiSupplements(statusKey: "toast.settings_saved")
    }

    func translationProviderSettingsChanged() {
        regenerateCurrentAiSupplements(statusKey: "toast.translation_provider_saved")
    }

    func saveLanguageRuleAndRegenerate() {
        regenerateCurrentAiSupplements(statusKey: "toast.language_rule_saved")
    }

    func outputLanguageChanged() {
        regenerateCurrentAiSupplements(
            statusKey: "toast.pronunciation_language_saved",
            bypassSupplementCache: false,
            refreshMetadataTranslation: false
        )
    }

    func pronunciationNotationChanged() {
        regenerateCurrentAiSupplements(
            statusKey: "toast.settings_saved",
            bypassSupplementCache: false,
            refreshMetadataTranslation: false
        )
    }

    func uiLanguageChanged() {
        refreshLocalizedStatusStrings()
        guard settings.outputLang.caseInsensitiveCompare(AppSettings.outputLangSameUI) == .orderedSame else {
            return
        }
        regenerateCurrentAiSupplements(statusKey: "toast.ui_language_saved")
    }

    func metadataTranslationSettingChanged(enabled: Bool) {
#if DEBUG
        if DebugSettingsUIHarness.enabled { return }
#endif
        metadataTranslationTask?.cancel()
        metadataTranslationTask = nil
        metadataTranslationLoading = false
        metadataTranslation = nil
        guard enabled,
              let track = currentTrack,
              !baseLyricsResult.lines.isEmpty else {
            return
        }
        requestMetadataTranslation(track: track, base: baseLyricsResult, bypassCache: true)
    }

    func culturalAnnotationsSettingChanged(enabled: Bool) {
        culturalAnnotationTask?.cancel()
        culturalAnnotationTask = nil
        culturalAnnotationRequestKey = ""
        culturalAnnotations = []
        culturalAnnotationsLoading = false
        guard enabled else { return }
        regenerateCulturalAnnotations()
    }

    func regenerateCulturalAnnotations() {
#if DEBUG
        if DebugSettingsUIHarness.enabled { debugSettingsUIActionCount += 1; return }
#endif
        culturalAnnotationTask?.cancel()
        culturalAnnotationRequestKey = ""
        culturalAnnotations = []
        culturalAnnotationsLoading = false
        guard settings.culturalAnnotationsEnabled,
              let track = currentTrack,
              !baseLyricsResult.lines.isEmpty else {
            return
        }
        let base = baseLyricsResult
        culturalAnnotationTask = Task { [weak self] in
            guard let self else { return }
            await self.loadCulturalAnnotationsIfNeeded(
                track: track,
                base: base,
                bypassCache: true
            )
        }
    }

    func japaneseFuriganaSettingChanged(enabled: Bool) {
#if DEBUG
        if DebugSettingsUIHarness.enabled { return }
#endif
        furiganaRefreshTask?.cancel()
        furiganaRefreshTask = nil
        guard enabled else {
            setLyricsSupplementLoading(
                pronunciation: lyricsSupplementPronunciationLoading,
                translation: lyricsSupplementTranslationLoading,
                furigana: false
            )
            return
        }
        guard let track = currentTrack,
              !baseLyricsResult.lines.isEmpty else {
            appendLog(settings.t("status.no_lyrics_to_apply"))
            return
        }
        let trackKey = track.stableKey
        let base = baseLyricsResult
        furiganaRefreshTask = Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.loadFuriganaIfNeeded(track: track, base: base, bypassCache: false)
            guard !Task.isCancelled,
                  self.settings.japaneseFuriganaEnabled,
                  self.currentTrack?.stableKey == trackKey else {
                return
            }
            self.appendLog("furigana setting applied to current track")
        }
    }

    func maybeShowInitialSetup() {
        guard !initialSetupComplete, !defaults.bool(forKey: keyInitialSetupDismissed) else { return }
        showInitialSetup()
    }

    func showInitialSetup() {
        onboardingStep = initialSetupComplete ? 1 : 0
        initialSetupPresented = true
    }

    @discardableResult
    private func requireSpotifyLiveClientId(logMessage: String) -> Bool {
        guard settings.snapshot.hasSpotifyClientId else {
            setSpotifyValidationStatus { $0.t("toast.spotify_client_id_missing") }
            status = .setupRequired
            showSavedToast(spotifyValidationStatus)
            appendLog(logMessage)
            if !initialSetupPresented {
                showInitialSetup()
            }
            return false
        }
        return true
    }

    @discardableResult
    private func requireSpotifyApiCredentials(logMessage: String) -> Bool {
        guard settings.snapshot.hasSpotifyCredentials else {
            setSpotifyValidationStatus { $0.t("toast.spotify_missing") }
            status = .setupRequired
            showSavedToast(settings.t("toast.spotify_missing"))
            appendLog(logMessage)
            if !initialSetupPresented {
                showInitialSetup()
            }
            return false
        }
        return true
    }

    func advanceOnboarding() {
        onboardingStep = min(2, onboardingStep + 1)
    }

    func retreatOnboarding() {
        onboardingStep = max(0, onboardingStep - 1)
    }

    func dismissInitialSetup(remindLater: Bool = true) {
        if !remindLater {
            defaults.set(true, forKey: keyInitialSetupDismissed)
        }
        initialSetupPresented = false
    }

    // MARK: Lyrics search without Spotify

    /// ivLyrics is usable without Spotify: setup can be left for lyrics search at any step.
    func continueWithoutSpotify() {
        defaults.set(true, forKey: keyInitialSetupDismissed)
        initialSetupPresented = false
        appendLog("setup: continuing without Spotify; lyrics search opens")
        presentAfterCurrentCover { $0.lyricsSearchPresented = true }
    }

    /// Lyrics search stays offered while no Spotify connection is following playback.
    var offersLyricsSearch: Bool {
        !spotifyAppRemoteConnected && !spotifyLivePolling
    }

    func presentLyricsSearch() {
        lyricsSearchPresented = true
    }

    /// Connects Spotify when a Client ID is saved; otherwise opens setup at its Spotify steps.
    func connectSpotifyOrOpenSetup() {
        if settings.snapshot.hasSpotifyClientId {
            connectSpotifyUserAndStartPolling()
        } else {
            showInitialSetup()
            onboardingStep = 1
        }
    }

    func connectSpotifyFromLyricsSearch() {
        lyricsSearchPresented = false
        presentAfterCurrentCover { $0.connectSpotifyOrOpenSetup() }
    }

    /// Opens a searched song. Its lyrics play on the app's own timer once timed lyrics arrive.
    func searchLyricsWithoutSpotify(title: String, artist: String) {
        let safeTitle = title.trimmed
        let safeArtist = artist.trimmed
        guard !safeTitle.isEmpty, !safeArtist.isEmpty else {
            setFailedStatus { $0.t("status.manual_track_required") }
            return
        }
        lyricsSearchPresented = false
        localTimelineEndTask?.cancel()
        localTimelineEndTask = nil
        let track = TrackSnapshot(
            title: safeTitle,
            artist: safeArtist,
            packageName: TrackSnapshot.localTimelinePackage
        )
        resetSpotifyDJLyricsTimeline()
        currentTrack = track
        nowPositionMs = 0
        selectedRuleSourceLang = "auto"
        metadataTranslation = nil
        resetYouTubeBackgroundForTrack()
        trackOffsetMs = settings.trackSyncOffsetMs(track.stableKey)
        videoOffsetMs = settings.trackVideoSyncOffsetMs(track.stableKey)
        reloadLyrics(bypassCache: false)
        appendLog("lyrics search: \(safeTitle) - \(safeArtist) on the app timer")
    }

    /// A searched song has no player to report its length. Timed lyrics give it one, and the
    /// first timed lyrics for it start its timer.
    private func adoptLocalTimelineLength() {
        guard var track = currentTrack, track.isLocalTimeline, track.durationMs == 0 else { return }
        let lastTimeMs = lyricsResult.lines.reduce(Int64(0)) { max($0, max($1.startTimeMs, $1.endTimeMs)) }
        guard lastTimeMs > 0 else { return }
        track.durationMs = lastTimeMs + 4_000
        track = track.withPlayback(positionMs: 0, playing: true)
        currentTrack = track
        nowPositionMs = 0
        appendLog("lyrics search: timer length \(track.durationMs)ms from the lyrics")
        scheduleLocalTimelineEnd()
    }

    private func scheduleLocalTimelineEnd() {
        localTimelineEndTask?.cancel()
        localTimelineEndTask = nil
        guard let track = currentTrack, track.isLocalTimeline, track.playing, track.durationMs > 0 else { return }
        let remainingMs = max(0, track.durationMs - track.positionNow())
        let key = track.stableKey
        localTimelineEndTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(remainingMs + 50) * 1_000_000)
            guard !Task.isCancelled, let self, let current = self.currentTrack,
                  current.isLocalTimeline, current.playing, current.stableKey == key else { return }
            let ended = current.withPlayback(positionMs: current.durationMs, playing: false)
            self.currentTrack = ended
            self.nowPositionMs = ended.durationMs
        }
    }

    /// A sheet or cover presented while another one is still leaving would be dropped.
    private func presentAfterCurrentCover(_ action: @escaping (AppViewModel) -> Void) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard let self else { return }
            action(self)
        }
    }

    func finishInitialSetup(validateMetadata: Bool = true) {
        // Metadata enrichment is separate from Web API/PKCE playback authorization.
        // An old optional Secret must not prevent the basic Client ID connection.
        if !validateMetadata && settings.snapshot.hasSpotifyClientId {
            setSpotifyValidationStatus { $0.t("spotify.status_app_remote_ready") }
            defaults.set(true, forKey: keyInitialSetupDismissed)
            initialSetupPresented = false
            showSavedToast(settings.t("toast.spotify_saved"))
            connectSpotifyUserAndStartPolling()
            return
        }
        validateSpotifyApiCredentials(reloadOnChange: true, startLiveAfterSuccess: true)
    }

    func validateSpotifyApiCredentials(reloadOnChange: Bool = true, startLiveAfterSuccess: Bool = false) {
        guard !spotifyCredentialsValidationInFlight else {
            appendLog("spotify api validation: already in flight")
            return
        }
        let clientId = settings.spotifyClientId.trimmed
        let clientSecret = settings.spotifyClientSecret.trimmed
        spotifyCredentialsValidationFailed = false
        guard !clientId.isEmpty else {
            spotifyCredentialsValidationFailed = true
            setSpotifyValidationStatus { $0.t("toast.spotify_client_id_missing") }
            status = .setupRequired
            showSavedToast(spotifyValidationStatus)
            appendLog("spotify api validation: missing client id")
            return
        }
        guard !clientSecret.isEmpty else {
            setSpotifyValidationStatus { $0.t("spotify.status_app_remote_ready") }
            showSavedToast(settings.t("toast.spotify_saved"))
            appendLog("spotify api validation: Client ID saved for App Remote; Client Secret not configured")
            if startLiveAfterSuccess {
                defaults.set(true, forKey: keyInitialSetupDismissed)
                initialSetupPresented = false
                connectSpotifyUserAndStartPolling()
            }
            return
        }
        spotifyCredentialsValidationInFlight = true
        setSpotifyValidationStatus { $0.t("spotify.status_checking") }
        showSavedToast(settings.t("toast.spotify_checking"))
#if DEBUG
        if DebugSettingsUIHarness.enabled {
            // Exercise the real form's failure/retry state without contacting Spotify or
            // treating an offline fixture as authenticated. Successful handoff uses ID-only.
            debugSettingsUIActionCount += 1
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard let self else { return }
                spotifyCredentialsValidationInFlight = false
                spotifyCredentialsValidationFailed = true
                setSpotifyValidationStatus { $0.tf("spotify.status_invalid_format", $0.t("error.unknown")) }
            }
            return
        }
#endif
        Task { [weak self] in
            guard let self else { return }
            defer { spotifyCredentialsValidationInFlight = false }
            do {
                let validation = try await lyricsRepository.validateSpotifyCredentials(
                    clientId: clientId,
                    clientSecret: clientSecret,
                    uiLanguage: settings.uiLang
                )
                guard settings.spotifyClientId.trimmed == clientId,
                      settings.spotifyClientSecret.trimmed == clientSecret else {
                    setSpotifyValidationStatus { _ in "" }
                    return
                }
                appendLogs(validation.logs)
                let sourceKey = spotifyCredentialsSourceKey(clientId: clientId, clientSecret: clientSecret)
                let changed = defaults.string(forKey: keySpotifyValidatedSourceKey) != sourceKey
                defaults.set(sourceKey, forKey: keySpotifyValidatedSourceKey)
                setSpotifyValidationStatus { $0.t("spotify.status_configured") }
                showSavedToast(settings.t("toast.spotify_saved"))
                appendLog("spotify api validation: token verified, ttl=\(validation.expiresInSeconds)s")
                if changed {
                    await lyricsRepository.clearCache()
                    spotifyArtworkURLsByTrackId.removeAll()
                    spotifyMetadataHydrationRetryAfter.removeAll()
                    appendLog("spotify api settings changed: token verified, credentials saved, lyrics cache cleared")
                }
                guard settings.spotifyClientId.trimmed == clientId,
                      settings.spotifyClientSecret.trimmed == clientSecret else {
                    setSpotifyValidationStatus { _ in "" }
                    return
                }
                if changed && reloadOnChange && currentTrack?.hasUsableMetadata == true {
                    reloadLyrics(bypassCache: true)
                }
                // Back may leave a valid credential check running, but should not
                // unexpectedly close another phase or launch Spotify from there.
                if startLiveAfterSuccess && initialSetupPresented && onboardingStep == 2 {
                    defaults.set(true, forKey: keyInitialSetupDismissed)
                    initialSetupPresented = false
                    connectSpotifyUserAndStartPolling()
                }
            } catch {
                guard settings.spotifyClientId.trimmed == clientId,
                      settings.spotifyClientSecret.trimmed == clientSecret else {
                    setSpotifyValidationStatus { _ in "" }
                    return
                }
                spotifyCredentialsValidationFailed = true
                let detail = error.localizedDescription.trimmed
                let message = errorMessageText(error)
                setSpotifyValidationStatus { $0.tf("spotify.status_invalid_format", message($0)) }
                showSavedToast(settings.t("toast.spotify_invalid"))
                appendLog("spotify api validation failed: \(detail.isEmpty ? "unknown error" : detail)")
            }
        }
    }

    func maybeStartAutomaticUpdateCheck() {
        // App Store installs update through the App Store, never from GitHub IPAs.
        guard !AppDistribution.isAppStore, !automaticUpdateCheckStarted else { return }
#if DEBUG
        // Fixture runs (UI tests, screenshots) replay a fixed track offline. A release published
        // on GitHub must not put an update dialog over the screen they check.
        if DebugKaraokeFixture.isEnabled { return }
#endif
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let last = Int64(defaults.double(forKey: keyLastAutoUpdateCheckMs))
        guard now - last >= autoUpdateCheckIntervalMs else { return }
        automaticUpdateCheckStarted = true
        defaults.set(Double(now), forKey: keyLastAutoUpdateCheckMs)
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            self?.checkForUpdates(manual: false)
        }
    }

    func checkForUpdates(manual: Bool) {
#if DEBUG
        if debugSettingsUIConsumesAction() { return }
#endif
        guard !AppDistribution.isAppStore else { return }
        if updateCheckInFlight {
            if manual {
                appendLog("update check: already in flight")
            }
            return
        }
        updateTask?.cancel()
        updateCheckInFlight = true
        setUpdateStatus { $0.t("update.status_checking") }
        if manual {
            showSavedToast(settings.t("toast.update_checking"))
            appendLog("update check: started")
        }
        updateTask = Task { [weak self] in
            guard let self else { return }
            do {
                let info = try await updateChecker.checkLatest()
                if Task.isCancelled { return }
                updateCheckInFlight = false
                pendingUpdateInfo = info
                if info.updateAvailable {
                    let version = info.latestDisplayVersion
                    setUpdateStatus { $0.tf("update.status_available_format", version) }
                    updateDialogPresented = true
                    if manual {
                        showSavedToast(settings.tf("toast.update_available_format", version))
                    }
                    appendLog("update available: current=\(info.currentVersionName) latest=\(version)")
                } else {
                    let currentVersion = info.currentVersionName
                    setUpdateStatus { $0.tf("update.status_latest_format", currentVersion) }
                    if manual {
                        showSavedToast(settings.t("toast.update_latest"))
                        appendLog("update check: latest version")
                    }
                }
            } catch {
                if Task.isCancelled { return }
                updateCheckInFlight = false
                let detail = error.localizedDescription.trimmed
                setUpdateStatus { $0.tf("update.status_failed_format", detail.isEmpty ? $0.t("error.unknown") : detail) }
                if manual {
                    showSavedToast(settings.t("toast.update_failed"))
                }
                appendLog("update check failed: \(detail.isEmpty ? "unknown error" : detail)")
            }
        }
    }

    func openUpdateReleasePage(_ info: AppUpdateInfo? = nil) {
#if DEBUG
        if debugSettingsUIConsumesAction() { return }
#endif
        let urlString = IvLyricsUtilities.firstNonEmpty(
            info?.releaseURL,
            pendingUpdateInfo?.releaseURL,
            "https://github.com/ivLis-Studio/ivLyrics-IOS/releases"
        )
        guard let url = URL(string: urlString) else { return }
        #if os(iOS)
        UIApplication.shared.open(url)
        #else
        inAppBrowserURL = url
        #endif
    }

    func syncContributorProfileURL(_ contributor: LyricsResult.SyncContributor) async -> URL? {
        guard !contributor.identityHidden else { return nil }
        let userHash = contributor.userHash.trimmed
        guard contributor.profileAvailable, !userHash.isEmpty else { return nil }
        do {
            // A creator may have enabled privacy on another device since this
            // lyric response was cached. Verify the public profile on every tap
            // before opening it instead of trusting a stale URL cache.
            return try await fetchSyncContributorProfileURL(userHash: userHash)
        } catch {
            appendLog("sync creator profile lookup failed: \(error.localizedDescription)")
            return nil
        }
    }

    func openSyncContributorProfile(_ contributor: LyricsResult.SyncContributor) async {
        guard let url = await syncContributorProfileURL(contributor) else { return }
        inAppBrowserURL = url
    }

    func openSpotifyForCurrentTrack() {
        let trackId = TrackSnapshot.extractSpotifyTrackId(
            IvLyricsUtilities.firstNonEmpty(currentTrack?.trackId, lyricsResult.spotifyTrackId, inputSpotifyId)
        )
        let appURLString = trackId.isEmpty ? "spotify://" : "spotify:track:\(trackId)"
        let webURLString = trackId.isEmpty ? "https://open.spotify.com" : "https://open.spotify.com/track/\(trackId)"
        guard let appURL = URL(string: appURLString), let webURL = URL(string: webURLString) else {
            showSavedToast(settings.t("toast.spotify_open_failed"))
            return
        }
        if trackId.isEmpty {
            appendLog("spotify open: no Spotify track id, opening Spotify app")
        }
#if os(iOS)
        let failureMessage = settings.t("toast.spotify_open_failed")
        UIApplication.shared.open(appURL, options: [:]) { [weak self] opened in
            if opened {
                return
            }
            UIApplication.shared.open(webURL, options: [:]) { webOpened in
                guard !webOpened else { return }
                Task { @MainActor in
                    self?.showSavedToast(failureMessage)
                }
            }
        }
#else
        inAppBrowserURL = webURL
#endif
    }

    func handleTitleTap() {
        if currentTrack?.isLocalTimeline == true {
            presentLyricsSearch()
            return
        }
        switch AppearancePolicy.titleAction(settings.titleTapAction) {
        case "disabled": return
        case "album": openSpotifyDestination(currentTrack?.albumURI ?? "")
        case "context": openSpotifyDestination(currentTrack?.playbackContextURI ?? "")
        default: openSpotifyForCurrentTrack()
        }
    }

    private func openSpotifyDestination(_ uri: String) {
        guard let destination = AppearancePolicy.spotifyDestination(uri) else {
            showSavedToast(settings.t("toast.spotify_open_failed"))
            return
        }
#if os(iOS)
        UIApplication.shared.open(destination.app, options: [:]) { [weak self] opened in
            guard !opened else { return }
            UIApplication.shared.open(destination.web, options: [:]) { webOpened in
                guard !webOpened else { return }
                Task { @MainActor in self?.showSavedToast(self?.settings.t("toast.spotify_open_failed") ?? "") }
            }
        }
#else
        inAppBrowserURL = destination.web
#endif
    }

    func openInAppBrowser(_ url: URL) {
        inAppBrowserURL = url
    }

    func closeInAppBrowser() {
        inAppBrowserURL = nil
        if creatorPrivacyLoginInProgress {
            creatorAccountClient.cancelPendingLogin()
            creatorPrivacyLoginInProgress = false
            creatorPrivacyRequestInFlight = false
            creatorPrivacyState = creatorAccountConnected ? .notLoaded : .signedOut
        }
    }

    private func finishCreatorAccountLogin(loginToken: String) {
        guard !creatorPrivacyRequestInFlight else { return }
        creatorPrivacyTask?.cancel()
        creatorPrivacyLoginInProgress = false
        creatorPrivacyRequestInFlight = true
        creatorPrivacyState = .loading
        inAppBrowserURL = nil
        creatorPrivacyTask = Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await creatorAccountClient.finishDiscordLogin(
                    loginToken: loginToken,
                    language: settings.uiLang
                )
                if Task.isCancelled { return }
                creatorAccountConnected = true
                creatorPrivacyState = .notLoaded
                showSavedToast(settings.t("creator_privacy.login_success"))
                appendLog("creator privacy login: authenticated session saved")
                do {
                    let privacy = try await creatorAccountClient.getPrivacy(language: settings.uiLang)
                    if Task.isCancelled { return }
                    creatorPrivacyState = privacy.isPrivate ? .privateProfile : .publicProfile
                } catch {
                    if Task.isCancelled { return }
                    handleCreatorPrivacyFailure(error, fallbackState: .notLoaded)
                    appendLog("creator privacy initial load failed: \(error.localizedDescription)")
                }
                creatorPrivacyRequestInFlight = false
            } catch {
                if Task.isCancelled { return }
                creatorAccountClient.cancelPendingLogin()
                creatorPrivacyRequestInFlight = false
                creatorPrivacyLoginInProgress = false
                creatorAccountConnected = creatorAccountClient.currentSession() != nil
                creatorPrivacyState = creatorAccountConnected ? .notLoaded : .signedOut
                appendLog("creator privacy login finish failed: \(error.localizedDescription)")
                showSavedToast(settings.t("creator_privacy.login_failed"))
            }
        }
    }

    private func handleCreatorPrivacyFailure(_ error: Error, fallbackState: CreatorPrivacyState) {
        if isCreatorAuthenticationError(error) || creatorAccountClient.currentSession() == nil {
            creatorAccountClient.clearSession()
            creatorAccountConnected = false
            creatorPrivacyLoginInProgress = false
            creatorPrivacyState = .signedOut
            resetCloudSettingsState()
        } else {
            creatorAccountConnected = true
            creatorPrivacyState = fallbackState
        }
    }

    private func isCreatorAuthenticationError(_ error: Error) -> Bool {
        guard let httpError = error as? HTTPStatusError else { return false }
        return httpError.statusCode == 401 || httpError.statusCode == 403
    }

    private func clearCreatorIdentityCachesAndReload() async {
        furiganaRepository.clearCache()
        await lyricsRepository.clearCache()
        await aiRepository.clearCache()
        guard currentTrack?.hasUsableMetadata == true else { return }
        reloadLyrics(bypassCache: true)
    }

    func startPollinationsLogin() {
#if DEBUG
        if debugSettingsUIConsumesAction() { return }
#endif
        guard !pollinationsAuthInFlight else { return }
        pollinationsAuthTask?.cancel()
        pollinationsAuthInFlight = true
        pollinationsAuthVerificationURL = nil
        pollinationsAuthUserCode = ""
        setPollinationsAuthStatus { $0.t("pollinations.status_requesting") }
        pollinationsAuthTask = Task { [weak self] in
            guard let self else { return }
            do {
                let device = try await pollinationsAuthClient.requestDeviceCode()
                pollinationsAuthVerificationURL = device.verificationURL
                pollinationsAuthUserCode = device.userCode
                setPollinationsAuthStatus { $0.tf("pollinations.status_code_format", device.userCode) }
                openPollinationsLoginPage()

                var intervalMs = device.intervalMs
                while pollinationsAuthInFlight && Date() < device.expiresAt {
                    try await Task.sleep(nanoseconds: UInt64(max(Int64(1), intervalMs)) * 1_000_000)
                    if Task.isCancelled { return }
                    let result = try await pollinationsAuthClient.pollDeviceToken(deviceCode: device.deviceCode)
                    if result.pending {
                        if result.slowDown {
                            intervalMs += 2_000
                        }
                        continue
                    }
                    finishPollinationsLogin(result.accessToken)
                    return
                }
                throw NSError(domain: "ivLyrics.Pollinations", code: -3, userInfo: [NSLocalizedDescriptionKey: settings.t("pollinations.error_login_timeout")])
            } catch {
                if Task.isCancelled { return }
                failPollinationsLogin(error)
            }
        }
    }

    func openPollinationsLoginPage() {
#if DEBUG
        if debugSettingsUIConsumesAction() { return }
#endif
        let url = pollinationsAuthVerificationURL ?? URL(string: PollinationsAuthClient.authBaseURL)
        guard let url else { return }
#if os(iOS)
        UIApplication.shared.open(url)
#else
        inAppBrowserURL = url
#endif
    }

    func disconnectPollinationsLogin() {
#if DEBUG
        if debugSettingsUIConsumesAction() { return }
#endif
        pollinationsAuthTask?.cancel()
        pollinationsAuthTask = nil
        pollinationsAuthInFlight = false
        pollinationsAuthVerificationURL = nil
        pollinationsAuthUserCode = ""
        settings.pollinationsAccessToken = ""
        setPollinationsAuthStatus { $0.t("pollinations.status_disconnected") }
        appendLog("pollinations auth: disconnected")
        showSavedToast(settings.t("pollinations.toast_disconnected"))
    }

    func testPollinationsToken() {
        let token = firstPollinationsAuthToken()
        guard !token.isEmpty else {
            setPollinationsAuthStatus { $0.t("pollinations.status_no_token") }
            return
        }
        setPollinationsAuthStatus { $0.t("pollinations.status_testing") }
        Task { [weak self] in
            guard let self else { return }
            do {
                let info = try await pollinationsAuthClient.fetchKeyInfo(accessToken: token)
                let type = info.type.trimmed.isEmpty ? "API" : info.type.trimmed
                let expiresDays: Int? = info.expiresInSeconds > 0
                    ? Int(max(Int64(1), (info.expiresInSeconds + 86_399) / 86_400))
                    : nil
                let valid = info.valid
                setPollinationsAuthStatus { strings in
                    let expires = expiresDays.map { " · " + strings.tf("pollinations.expires_days_format", $0) } ?? ""
                    return strings.t(valid ? "pollinations.status_valid" : "pollinations.status_invalid") + " · " + type + expires
                }
                appendLog(info.valid ? "pollinations auth: token verified" : "pollinations auth: token invalid")
                showSavedToast(info.valid ? settings.t("pollinations.toast_valid") : settings.t("pollinations.toast_failed"))
            } catch {
                let detail = error.localizedDescription.trimmed
                let message = errorMessageText(error)
                setPollinationsAuthStatus { $0.tf("pollinations.status_failed_format", message($0)) }
                appendLog("pollinations auth failed: \(detail.isEmpty ? "unknown error" : detail)")
                showSavedToast(settings.t("pollinations.toast_failed"))
            }
        }
    }

    func selectTrackVideo(_ info: YouTubeVideoInfo?, trackKey: String) async {
        guard currentTrackKey == trackKey else { return }
        youtubeInfo = nil
#if DEBUG
        if DebugSettingsUIHarness.enabled {
            guard currentTrackKey == trackKey else { return }
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            youtubeInfo = info
            debugSettingsUIActionCount += 1
            return
        }
#endif
        let lyricsKey = lyricsTrackKey
        await youtubeRepository.selectVideo(info, trackKey: trackKey)
        if info == nil { await youtubeRepository.selectVideo(nil, trackKey: lyricsKey) }
        guard currentTrackKey == trackKey else { return }
        youTubeSelectionRevision = UUID()
        if info == nil, let track = currentTrack {
            await youtubeRepository.clearCacheForIsrc(IvLyricsUtilities.firstNonEmpty(lyricsResult.isrc, track.isrc))
        }
        refreshBackgroundForCurrentTrack()
    }

    var currentYouTubePlayerSelection: YouTubePlayerSelection? {
        guard let video = youtubeInfo, !currentTrackKey.isEmpty else { return nil }
        return YouTubePlayerSelection(trackKey: currentTrackKey, videoID: video.youtubeVideoId, selectionID: youtubePlayerSessionID)
    }

    func registerYouTubePlayer(_ identity: YouTubePlayerIdentity) {
        guard identity.selection == currentYouTubePlayerSelection,
              identity != activeYouTubePlayerIdentity else { return }
        activeYouTubePlayerIdentity = identity
        youtubePlayerReadiness = YouTubePlayerReadiness()
    }

    func receiveYouTubePlayerEvent(_ identity: YouTubePlayerIdentity, event: String) {
        guard identity == activeYouTubePlayerIdentity,
              identity.selection == currentYouTubePlayerSelection else { return }
        youtubePlayerReadiness.receive(event, for: identity)
    }

    var currentVideoTimingSubmission: CommunityVideoSubmission? {
        guard let track = currentTrack, let video = youtubeInfo,
              let identity = activeYouTubePlayerIdentity,
              identity.selection == currentYouTubePlayerSelection,
              youtubePlayerReadiness.permitsSharing(for: identity) else { return nil }
        let source = baseLyricsResult.lines.isEmpty ? lyricsResult : baseLyricsResult
        let hasTimedLyrics = source.lines.contains { line in
            line.isTimed || line.vocalParts.contains { $0.startTimeMs >= 0 }
        }
        return CommunityVideoSubmission.capture(
            track: track, lyricsISRC: lyricsResult.isrc, lyricsTrackId: lyricsResult.spotifyTrackId, video: video,
            firstLyricTimeMs: hasTimedLyrics ? firstLyricTimeMs : nil,
            videoOffsetMs: videoOffsetMs
        )
    }

    func shareCurrentVideoTiming() async {
        guard !videoTimingShareInFlight else { return }
        guard let submission = currentVideoTimingSubmission else {
            showSavedToast(settings.t("video.share_invalid"))
            return
        }
#if DEBUG
        if DebugSettingsUIHarness.enabled {
            videoTimingShareInFlight = true
            defer { videoTimingShareInFlight = false }
            debugLastVideoTimingShare = submission
            debugSettingsUIActionCount += 1
            try? await Task.sleep(for: .milliseconds(400))
            return
        }
#endif
        guard let session = creatorAccountClient.currentSession() else {
            showSavedToast(settings.t("video.share_login_required"))
            return
        }
        videoTimingShareInFlight = true
        defer { videoTimingShareInFlight = false }
        do {
            try await communityVideoClient.submit(submission, bearerToken: session.authToken, language: settings.uiLang)
            showSavedToast(settings.t("video.shared"))
        } catch {
            let status = (error as? HTTPStatusError)?.statusCode
            showSavedToast(settings.t(status == 401 || status == 403 ? "video.share_login_required" : "video.share_failed"))
        }
    }

    func communityVideosForCurrentTrack() async throws -> [YouTubeVideoInfo] {
#if DEBUG
        if DebugSettingsUIHarness.enabled { return [] }
#endif
        guard let track = currentTrack else { return [] }
        return try await youtubeRepository.communityVideos(track: track, lyricsResult: lyricsResult)
    }

    func refreshBackgroundForCurrentTrack() {
        guard let track = currentTrack else {
            resetYouTubeBackgroundForTrack()
            return
        }
        resetYouTubeBackgroundForTrack()
        Task {
            await loadYouTubeIfNeeded(track: track, result: lyricsResult)
        }
    }

    func progress(for line: LyricsLine) -> Double {
        let position = adjustedPositionMs
        if !line.syllables.isEmpty {
            let start = line.syllables.first?.startTimeMs ?? line.startTimeMs
            let end = line.syllables.last?.endTimeMs ?? line.endTimeMs
            guard end > start else { return position >= start ? 1 : 0 }
            return max(0, min(1, Double(position - start) / Double(end - start)))
        }
        guard line.endTimeMs > line.startTimeMs else {
            return position >= line.startTimeMs ? 1 : 0
        }
        return max(0, min(1, Double(position - line.startTimeMs) / Double(line.endTimeMs - line.startTimeMs)))
    }

    func culturalAnnotations(forLine lineIndex: Int, text: String) -> [CulturalAnnotation] {
        culturalAnnotationLineCache.value(lineIndex: lineIndex, text: text) {
            CulturalAnnotation.forLine(culturalAnnotations, lineIndex: lineIndex, text: text)
        }
    }

    func displayText(for line: LyricsLine) -> String {
        if !line.text.trimmed.isEmpty {
            return line.text
        }
        var result = ""
        for part in line.vocalParts {
            let value: String
            if !part.text.trimmed.isEmpty {
                value = part.text
            } else {
                var syllableText = ""
                for syllable in part.syllables {
                    syllableText.append(contentsOf: syllable.text)
                }
                guard !syllableText.trimmed.isEmpty else { continue }
                value = syllableText
            }
            if !result.isEmpty {
                result.append(" / ")
            }
            result.append(contentsOf: value)
        }
        return result
    }

    private func pendingManualTrackSnapshot() -> TrackSnapshot? {
        guard hasTrackInput else { return nil }
        return TrackSnapshot(
            title: inputTitle,
            artist: inputArtist,
            album: inputAlbum,
            packageName: "ios.manual",
            mediaId: inputSpotifyId,
            isrc: inputIsrc,
            durationMs: parseDurationMs(inputDuration),
            positionMs: nowPositionMs,
            playing: currentTrack?.playing ?? false,
            artworkURL: currentTrack?.artworkURL
        )
    }

    private func spotifyMetadataUserAccessToken() async -> String {
        guard SpotifyWebAPIFeaturePolicy.canUseUserToken(
            enabled: settings.spotifyWebAPIEnabled,
            connected: spotifyUserPlaybackService.connected
        ) else {
            return ""
        }
        let clientId = settings.spotifyClientId.trimmed
        guard !clientId.isEmpty else { return "" }
        do {
            let token = try await spotifyUserPlaybackService.metadataAccessToken(clientId: clientId) ?? ""
            spotifyWebAPIConnected = spotifyUserPlaybackService.connected
            spotifyWebAPIAuthorizationStored = spotifyUserPlaybackService.hasStoredAuthorization
            return token
        } catch {
            spotifyWebAPIConnected = spotifyUserPlaybackService.connected
            spotifyWebAPIAuthorizationStored = spotifyUserPlaybackService.hasStoredAuthorization
            appendLog("spotify metadata: user token unavailable; optional Client Secret fallback will be used")
            return ""
        }
    }

    private func runLyricsPipeline(track: TrackSnapshot, bypassCache: Bool, requestID: UUID) async {
        defer { finishLyricsLoad(requestID) }
        do {
            appendLog("ios input: manual TrackSnapshot -> Android-compatible lyrics pipeline")
            var spotifyUserAccessToken = ""
            if !(await lyricsRepository.hasLocalLyrics(for: track)) {
                spotifyUserAccessToken = await spotifyMetadataUserAccessToken()
            }
            let loaded = try await lyricsRepository.loadLyrics(
                track: track,
                settings: settings.snapshotForTrack(track.stableKey),
                spotifyUserAccessToken: spotifyUserAccessToken,
                onCachedLyricsLoaded: { [weak self] cached in
                    self?.applyCachedLyricsPreview(cached, track: track, requestID: requestID)
                },
                onProviderLoading: { [weak self] providerName in
                    self?.applyLyricsProviderLoading(
                        providerName,
                        track: track,
                        requestID: requestID
                    )
                },
                onSpotifyMetadataResolved: { [weak self] metadata in
                    self?.applyEarlySpotifyLyricsMetadata(metadata)
                }
            )
            guard isLyricsLoadCurrent(requestID, trackKey: track.stableKey) else { return }
            appendLogs(loaded.logs)
            guard let latestTrack = currentTrack, latestTrack.stableKey == track.stableKey else { return }
            var resolvedTrack = latestTrack
            if !loaded.resolvedIsrc.isEmpty || !loaded.resolvedSpotifyTrackId.isEmpty || loaded.artworkURL != nil {
                resolvedTrack = TrackSnapshot(
                    title: latestTrack.title,
                    artist: latestTrack.artist,
                    album: latestTrack.album,
                    packageName: latestTrack.packageName,
                    // A file on the device, or a song Spotify replaces per country, resolves to another id. Taking it
                    // over would make Spotify's next update look like a new song and load everything again.
                    mediaId: latestTrack.isReportedBySpotify
                        ? latestTrack.mediaId
                        : IvLyricsUtilities.firstNonEmpty(loaded.resolvedSpotifyTrackId, track.mediaId),
                    isrc: IvLyricsUtilities.firstNonEmpty(loaded.resolvedIsrc, track.isrc),
                    durationMs: latestTrack.durationMs > 0 ? latestTrack.durationMs : track.durationMs,
                    positionMs: latestTrack.positionNow(),
                    playbackSpeed: latestTrack.playbackSpeed,
                    playing: latestTrack.playing,
                    artworkURL: loaded.artworkURL ?? latestTrack.artworkURL,
                    albumURI: latestTrack.albumURI,
                    playbackContextURI: latestTrack.playbackContextURI
                )
            }
            currentTrack = resolvedTrack
            let baseResult = localizedLyricsResult(loaded.result)
            let cachedBaseAlreadyVisible = status == .loaded && baseLyricsResult == baseResult
            baseLyricsResult = baseResult
            if !cachedBaseAlreadyVisible {
                lyricsResult = baseResult
                resetCurrentFurigana()
            }
            trackOffsetMs = settings.trackSyncOffsetMs(loaded.trackKey)
            videoOffsetMs = settings.trackVideoSyncOffsetMs(loaded.trackKey)
            lyricsLoadingProviderName = ""
            status = .loaded
            appendLog("lyrics base ready: lines=\(baseResult.lines.count); supplements continue independently")
            startWordTimingIfNeeded(track: resolvedTrack, base: baseResult)
            await Task.yield()
            guard isLyricsLoadCurrent(requestID, trackKey: resolvedTrack.stableKey) else { return }
            requestMetadataTranslation(track: resolvedTrack, base: baseResult, bypassCache: bypassCache)
            let finalResult = await applyLyricsSupplements(track: resolvedTrack, base: baseResult, bypassCache: bypassCache)
            guard isLyricsLoadCurrent(requestID, trackKey: resolvedTrack.stableKey) else { return }
            publishFinalSupplementResult(finalResult)
            status = .loaded
            await loadYouTubeIfNeeded(track: resolvedTrack, result: finalResult, belongsToLoad: true)
        } catch {
            guard isLyricsLoadCurrent(requestID, trackKey: track.stableKey), let failedTrack = currentTrack else { return }
            lyricsLoadingProviderName = ""
            if !baseLyricsResult.lines.isEmpty {
                status = .loaded
                appendLog("lyrics background sync-data recheck failed: \(error.localizedDescription); cached lyrics kept")
                let cachedBase = baseLyricsResult
                requestMetadataTranslation(track: failedTrack, base: cachedBase, bypassCache: bypassCache)
                let finalResult = await applyLyricsSupplements(track: failedTrack, base: cachedBase, bypassCache: bypassCache)
                guard isLyricsLoadCurrent(requestID, trackKey: failedTrack.stableKey) else { return }
                publishFinalSupplementResult(finalResult)
                await loadYouTubeIfNeeded(track: failedTrack, result: finalResult, belongsToLoad: true)
                return
            }
            requestMetadataTranslation(
                track: failedTrack,
                base: LyricsResult.empty(error.localizedDescription),
                bypassCache: false
            )
            let message = errorMessageText(error)
            lyricsResult = .empty(message(settings))
            setFailedStatus(message)
            appendLog("lyrics pipeline failed: \(error.localizedDescription)")
        }
    }

    private func applyCachedLyricsPreview(
        _ loaded: LyricsRepository.LoadedLyrics,
        track: TrackSnapshot,
        requestID: UUID
    ) {
        guard loaded.trackKey == track.stableKey,
              isLyricsLoadCurrent(requestID, trackKey: track.stableKey) else {
            return
        }
        appendLogs(loaded.logs)
        let cached = localizedLyricsResult(loaded.result)
        guard !cached.lines.isEmpty else { return }
        baseLyricsResult = cached
        lyricsResult = cached
        lyricsLoadingProviderName = ""
        status = .loaded
        appendLog("lyrics cache ready: lines=\(cached.lines.count); sync-data recheck continues in background")
    }

    private func applyLyricsProviderLoading(
        _ providerName: String,
        track: TrackSnapshot,
        requestID: UUID
    ) {
        guard status == .loading,
              isLyricsLoadCurrent(requestID, trackKey: track.stableKey) else {
            return
        }
        lyricsLoadingProviderName = providerName.trimmed
        showLyricsLoadingPlaceholder()
    }

    private func hydrateSpotifyAppRemoteMetadataIfNeeded(_ playback: SpotifyPlaybackSnapshot) {
        let track = playback.track
        let trackId = track.trackId
        let retryAfter = spotifyMetadataHydrationRetryAfter.value(forKey: trackId) ?? .distantPast
        guard !trackId.isEmpty,
              (settings.snapshot.hasSpotifyCredentials
                || SpotifyWebAPIFeaturePolicy.canUseUserToken(
                    enabled: settings.spotifyWebAPIEnabled,
                    connected: spotifyUserPlaybackService.connected
                )),
              spotifyArtworkURLsByTrackId.value(forKey: trackId) == nil,
              retryAfter <= Date(),
              spotifyMetadataHydrationTrackId != trackId else {
            return
        }
        spotifyMetadataHydrationTask?.cancel()
        spotifyMetadataHydrationTrackId = trackId
        let settingsSnapshot = settings.snapshot
        spotifyMetadataHydrationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let spotifyUserAccessToken = await spotifyMetadataUserAccessToken()
            let hydration = await lyricsRepository.hydrateSpotifyTrackMetadata(
                track: track,
                settings: settingsSnapshot,
                spotifyUserAccessToken: spotifyUserAccessToken
            )
            if Task.isCancelled { return }
            spotifyMetadataHydrationTrackId = ""
            appendLogs(hydration.logs)
            if let spotifyArtworkURL = hydration.spotifyArtworkURL {
                spotifyArtworkURLsByTrackId.insert(spotifyArtworkURL, forKey: trackId)
                spotifyMetadataHydrationRetryAfter.removeValue(forKey: trackId)
                appendLog("spotify artwork cached for playback: \(spotifyArtworkURL.absoluteString)")
            } else {
                spotifyMetadataHydrationRetryAfter.insert(Date().addingTimeInterval(30), forKey: trackId)
                appendLog("spotify artwork hydration unavailable; retry scheduled")
            }
            guard currentTrack?.trackId == trackId else { return }
            let hydratedTrack = hydration.track
            guard hydratedTrack != track else { return }
            let progress = hydratedTrack.positionNow()
            applySpotifyPlayback(
                SpotifyPlaybackSnapshot(
                    track: hydratedTrack.withPlayback(positionMs: progress, playing: playback.playing),
                    progressMs: progress,
                    playing: playback.playing,
                    fetchedAt: Date(),
                    deviceName: playback.deviceName,
                    spotifyDJContext: playback.spotifyDJContext,
                    spotifyContextKnown: playback.spotifyContextKnown
                ),
                loadLyricsIfNeeded: false
            )
        }
    }

    private func applySpotifyPlayback(_ playback: SpotifyPlaybackSnapshot, loadLyricsIfNeeded: Bool) {
#if DEBUG
        if ProcessInfo.processInfo.environment["IVLYRICS_DEBUG_LYRICS_LOADING"] == "1"
            || DebugKaraokeFixture.isEnabled {
            return
        }
#endif
        let uptime = ProcessInfo.processInfo.systemUptime
        let playback = spotifyPlaybackInteractionGuard.reconcile(
            playback,
            currentTrack: currentTrack,
            uptime: uptime
        )
        var incoming = playback.track
        let incomingTrackId = incoming.trackId
        if incoming.packageName == "spotify.web-api", let artworkURL = incoming.artworkURL, !incomingTrackId.isEmpty {
            spotifyArtworkURLsByTrackId.insert(artworkURL, forKey: incomingTrackId)
            spotifyMetadataHydrationRetryAfter.removeValue(forKey: incomingTrackId)
        } else if let spotifyArtworkURL = spotifyArtworkURLsByTrackId.value(forKey: incomingTrackId) {
            incoming.artworkURL = spotifyArtworkURL
        }
        let incomingKey = incoming.stableKey
        let previousKey = currentTrack?.stableKey ?? ""
        let changedTrack = previousKey != incomingKey
        if !changedTrack, incoming.artworkURL == nil {
            // Spotify has no cover for a file on the device: keep the one its lyrics search found.
            incoming.artworkURL = currentTrack?.artworkURL
        }
        // The LRCLIB search uses these two. What is typed there stays until the song changes.
        if changedTrack || inputTitle == currentTrack?.title { inputTitle = incoming.title }
        if changedTrack || inputArtist == currentTrack?.artist { inputArtist = incoming.artist }
        inputAlbum = incoming.album
        inputSpotifyId = incoming.trackId
        inputIsrc = incoming.isrc
        inputDuration = formatDurationInput(incoming.durationMs)
        currentSpotifyDJContext = playback.spotifyDJContext
        currentSpotifyContextKnown = playback.spotifyContextKnown
        updateSpotifyDJLyricsTimeline(
            track: incoming,
            playerPositionMs: playback.progressMs,
            spotifyDJContext: playback.spotifyDJContext,
            spotifyContextKnown: playback.spotifyContextKnown,
            uptime: uptime
        )
        currentTrack = incoming
        nowPositionMs = playback.progressMs
        let nextTrackOffsetMs = settings.trackSyncOffsetMs(incomingKey)
        if trackOffsetMs != nextTrackOffsetMs {
            trackOffsetMs = nextTrackOffsetMs
        }
        let nextVideoOffsetMs = settings.trackVideoSyncOffsetMs(incomingKey)
        if videoOffsetMs != nextVideoOffsetMs {
            videoOffsetMs = nextVideoOffsetMs
        }
        saveManualInputs(title: incoming.title, artist: incoming.artist)
        if changedTrack {
            selectedRuleSourceLang = "auto"
            metadataTranslation = nil
            clearManualSearch()
            resetYouTubeBackgroundForTrack()
            appendLog("spotify live track: \(incoming.title) / \(incoming.artist)" + (playback.deviceName.isEmpty ? "" : " / \(playback.deviceName)"))
            cancelLyricsLoadTask()
            lyricsLoadingProviderName = ""
            if loadLyricsIfNeeded {
                showLyricsLoadingPlaceholder()
            } else {
                let waitingResult = LyricsResult.empty(settings.t("status.lyrics_waiting"))
                baseLyricsResult = waitingResult
                lyricsResult = waitingResult
            }
            status = loadLyricsIfNeeded ? .loading : .idle
            logs = Array(logs.suffix(40))
            spotifyQueuePrefetchTask?.cancel()
            spotifyQueuePrefetchTask = nil
            spotifyQueuePrefetchSourceKey = ""
            spotifyQueuePrefetchedTrackKey = ""
            scheduleSpotifyQueuePrefetch(after: incoming)
            guard loadLyricsIfNeeded else { return }
            let requestID = lyricsLoadRequestID
            loadTask = Task { [weak self] in
                await self?.runLyricsPipeline(track: incoming, bypassCache: false, requestID: requestID)
            }
        }
    }

    private func scheduleSpotifyQueuePrefetch(after current: TrackSnapshot) {
        guard SpotifyWebAPIFeaturePolicy.shouldPrefetchQueue(
            enabled: settings.spotifyWebAPIEnabled,
            connected: spotifyUserPlaybackService.connected
        ),
        current.hasUsableMetadata,
        !current.isSpotifyDjSegment else {
            return
        }
        let sourceKey = current.stableKey
        guard spotifyQueuePrefetchSourceKey != sourceKey else { return }
        let clientId = settings.spotifyClientId.trimmed
        guard !clientId.isEmpty else { return }

        spotifyQueuePrefetchTask?.cancel()
        spotifyQueuePrefetchSourceKey = sourceKey
        spotifyQueuePrefetchTask = Task(priority: .utility) { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if spotifyQueuePrefetchSourceKey == sourceKey {
                    spotifyQueuePrefetchTask = nil
                    spotifyQueuePrefetchSourceKey = ""
                }
            }
            do {
                try await Task.sleep(nanoseconds: Self.spotifyQueuePrefetchDelayNs)
                while !Task.isCancelled, currentTrack?.stableKey == sourceKey {
                    let lookup = await spotifyUserPlaybackService.nextQueuedTrack(
                        clientId: clientId,
                        excludingSourceKey: sourceKey
                    )
                    guard !Task.isCancelled, currentTrack?.stableKey == sourceKey else { return }
                    switch lookup {
                    case .track(let nextTrack):
                        guard nextTrack.stableKey != sourceKey,
                              nextTrack.hasUsableMetadata,
                              !nextTrack.isSpotifyDjSegment else {
                            try await Self.sleepSpotifyQueuePrefetch(seconds: 20)
                            continue
                        }
                        if spotifyQueuePrefetchedTrackKey == nextTrack.stableKey {
                            try await Self.sleepSpotifyQueuePrefetch(seconds: Self.spotifyQueueRecheckSeconds)
                            continue
                        }
                        do {
                            try await prefetchSpotifyQueueTrack(nextTrack, sourceKey: sourceKey)
                        } catch is CancellationError {
                            throw CancellationError()
                        } catch {
                            let nsError = error as NSError
                            appendLog("spotify queue prefetch waiting: lyrics provider failed (\(nsError.domain):\(nsError.code))")
                        }
                        try await Self.sleepSpotifyQueuePrefetch(seconds: Self.spotifyQueueRecheckSeconds)
                    case .retry(let afterSeconds):
                        try await Self.sleepSpotifyQueuePrefetch(seconds: afterSeconds)
                    case .unavailable:
                        return
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                let nsError = error as NSError
                appendLog("spotify queue prefetch stopped: unexpected failure (\(nsError.domain):\(nsError.code))")
            }
        }
    }

    private func prefetchSpotifyQueueTrack(
        _ nextTrack: TrackSnapshot,
        sourceKey: String
    ) async throws {
        let settingsSnapshot = settings.snapshotForTrack(nextTrack.stableKey)
        let spotifyUserAccessToken = await spotifyMetadataUserAccessToken()
        guard SpotifyWebAPIFeaturePolicy.shouldContinueQueuePrefetch(
            enabled: settings.spotifyWebAPIEnabled,
            isCancelled: Task.isCancelled,
            sourceMatches: currentTrack?.stableKey == sourceKey
        ) else {
            throw CancellationError()
        }
        let loaded = try await lyricsRepository.loadLyrics(
            track: nextTrack,
            settings: settingsSnapshot,
            spotifyUserAccessToken: spotifyUserAccessToken
        )
        guard SpotifyWebAPIFeaturePolicy.shouldContinueQueuePrefetch(
            enabled: settings.spotifyWebAPIEnabled,
            isCancelled: Task.isCancelled,
            sourceMatches: currentTrack?.stableKey == sourceKey
        ) else {
            throw CancellationError()
        }
        guard !loaded.result.lines.isEmpty else {
            appendLog("spotify queue prefetch waiting: lyrics unavailable after provider lookup")
            return
        }
        spotifyQueuePrefetchedTrackKey = nextTrack.stableKey
        appendLog("spotify queue prefetch: base lyrics cached")

        let sourceLang = detectedSourceLang(lines: loaded.result.lines)
        guard Self.shouldPrefetchSpotifyQueueSupplements(
            settings: settings,
            sourceLang: sourceLang
        ) else {
            appendLog("spotify queue prefetch: supplements deferred for first-language choice")
            return
        }
        async let supplementResponse = aiRepository.loadSupplements(
            track: nextTrack,
            baseResult: loaded.result,
            settings: settingsSnapshot,
            sourceLangOverride: sourceLang,
            bypassCache: false,
            partialUpdate: nil
        )
        async let metadataResponse = aiRepository.loadMetadataTranslation(
            track: nextTrack,
            settings: settingsSnapshot,
            sourceLangOverride: sourceLang,
            bypassCache: false
        )
        _ = await (supplementResponse, metadataResponse)
        guard !Task.isCancelled, currentTrack?.stableKey == sourceKey else {
            throw CancellationError()
        }
        appendLog("spotify queue prefetch: lyrics and enabled supplements cached")
    }

    private static func sleepSpotifyQueuePrefetch(seconds: TimeInterval) async throws {
        let clamped = min(300, max(1, seconds))
        try await Task.sleep(nanoseconds: UInt64(clamped * 1_000_000_000))
    }

    static func shouldPrefetchSpotifyQueueSupplements(
        settings: AppSettings,
        sourceLang: String
    ) -> Bool {
        !settings.shouldPromptForFirstLanguage(sourceLang)
    }

    private func regenerateCurrentAiSupplements(
        statusKey: String,
        bypassSupplementCache: Bool = true,
        refreshMetadataTranslation: Bool = true
    ) {
#if DEBUG
        if DebugSettingsUIHarness.enabled { debugSettingsUIActionCount += 1; return }
#endif
        appendLog(settings.t(statusKey))
        guard let track = currentTrack, !baseLyricsResult.lines.isEmpty else {
            appendLog(settings.t("status.no_lyrics_to_apply"))
            return
        }
        cancelLyricsLoadTask()
        if refreshMetadataTranslation {
            metadataTranslation = nil
        }
        status = .loading
        let base = baseLyricsResult
        let snapshot = settings.snapshot
        let requestID = lyricsLoadRequestID
        loadTask = Task { [weak self] in
            guard let self else { return }
            defer { finishLyricsLoad(requestID) }
            guard isLyricsLoadCurrent(requestID, trackKey: track.stableKey) else { return }
            self.lyricsResult = base
            self.resetCurrentFurigana()
            if refreshMetadataTranslation {
                self.requestMetadataTranslation(track: track, base: base, bypassCache: true)
            }
            let finalResult = await self.applyLyricsSupplements(
                track: track,
                base: base,
                bypassCache: bypassSupplementCache
            )
            guard self.isLyricsLoadCurrent(requestID, trackKey: track.stableKey) else { return }
            self.publishFinalSupplementResult(finalResult)
            self.status = .loaded
            self.appendLog(self.settings.t(snapshot.enabled ? "status.ai_applied" : "status.ai_disabled"))
            if self.currentYouTubeBackgroundRequestKey.isEmpty {
                // The load this replaced asks for the video last, so it may not have got there.
                await self.loadYouTubeIfNeeded(track: track, result: finalResult, belongsToLoad: true)
            }
        }
    }

    private func startSpotifyWebApiLive(clientId: String) {
        if !settings.spotifyWebAPIEnabled, spotifyAppRemotePlaybackService.spotifyAppMissing {
            // Without the Spotify app, Spotify's sign-in inside ivLyrics is the way to follow playback.
            settings.spotifyWebAPIEnabled = true
            spotifyWebAPIAuthorizationCoordinator.resetForUserInitiatedConnection()
            showSavedToast(settings.t("spotify.app_missing_web_login"))
            appendLog("spotify live: Spotify app missing; in-app Spotify sign-in enabled")
        }
        guard SpotifyWebAPIFeaturePolicy.allowsAuthorization(
            enabled: settings.spotifyWebAPIEnabled
        ) else {
            finishSpotifyWebAPIFallbackUnavailable(
                message: { $0.t("error.spotify_web_api_disabled") }
            )
            return
        }
        appendLog("spotify live: falling back to Web API polling")
        ensureSpotifyWebAPIAuthorization(
            clientId: clientId,
            requiresPollingFallback: true
        )
    }

    private func ensureSpotifyWebAPIAuthorization(
        clientId: String,
        requiresPollingFallback: Bool
    ) {
        guard SpotifyWebAPIFeaturePolicy.allowsAuthorization(
            enabled: settings.spotifyWebAPIEnabled
        ) else {
            appendLog("spotify Web API: authorization skipped because the feature is disabled")
            if requiresPollingFallback, !spotifyAppRemotePlaybackService.connected {
                finishSpotifyWebAPIFallbackUnavailable(
                    message: { $0.t("error.spotify_web_api_disabled") }
                )
            }
            return
        }
        let action = spotifyWebAPIAuthorizationCoordinator.request(
            storedAuthorizationAvailable: spotifyUserPlaybackService.hasStoredAuthorization,
            requiresPollingFallback: requiresPollingFallback
        )
        switch action {
        case .validateExistingAuthorization:
            spotifyWebAPIAuthorizationTask = Task { @MainActor [weak self] in
                guard let self else { return }
                let validation = await spotifyUserPlaybackService.validateStoredAuthorization(
                    clientId: clientId
                )
                guard !Task.isCancelled else { return }
                spotifyWebAPIAuthorizationTask = nil
                switch validation {
                case .reusable:
                    finishSpotifyWebAPIAuthorization(
                        succeeded: true,
                        error: nil,
                        didRequestAuthorization: false
                    )
                case .requiresInteractiveAuthorization:
                    let retryRequiresPollingFallback = spotifyWebAPIAuthorizationCoordinator
                        .retryAfterInvalidStoredAuthorization()
                    ensureSpotifyWebAPIAuthorization(
                        clientId: clientId,
                        requiresPollingFallback: retryRequiresPollingFallback
                    )
                case .temporarilyUnavailable:
                    finishSpotifyWebAPITemporaryValidationFailure()
                }
            }
        case .waitForInFlightAuthorization:
            if requiresPollingFallback {
                appendLog("spotify live: Web API fallback waiting for active authorization")
            }
        case .suppressedAfterFailure:
            if requiresPollingFallback && !spotifyAppRemotePlaybackService.connected {
                finishSpotifyWebAPIFallbackUnavailable(
                    message: { $0.t("error.spotify_web_api_authorization_failed") }
                )
            }
        case .authorize:
            guard UIApplication.shared.applicationState == .active else {
                spotifyWebAPIAuthorizationCoordinator.deferRecoveryUntilActive()
                appendLog("spotify queue auth: authorization deferred until app becomes active")
                return
            }
            appendLog(
                requiresPollingFallback
                    ? "spotify live: Web API authorization starting for playback fallback"
                    : "spotify queue auth: Web API authorization starting for queue prefetch"
            )
            spotifyWebAPIAuthorizationTask = Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    try await spotifyUserPlaybackService.authorize(clientId: clientId)
                    guard !Task.isCancelled else { return }
                    spotifyWebAPIAuthorizationTask = nil
                    finishSpotifyWebAPIAuthorization(
                        succeeded: spotifyUserPlaybackService.connected,
                        error: nil,
                        didRequestAuthorization: true
                    )
                } catch {
                    guard !Task.isCancelled else { return }
                    spotifyWebAPIAuthorizationTask = nil
                    finishSpotifyWebAPIAuthorization(
                        succeeded: false,
                        error: error,
                        didRequestAuthorization: true
                    )
                }
            }
        }
    }

    private func finishSpotifyWebAPIAuthorization(
        succeeded: Bool,
        error: Error?,
        didRequestAuthorization: Bool
    ) {
        let completion = spotifyWebAPIAuthorizationCoordinator.complete(
            succeeded: succeeded,
            appRemoteConnected: spotifyAppRemotePlaybackService.connected
        )
        spotifyUserConnected = spotifyAppRemotePlaybackService.connected
            || SpotifyWebAPIFeaturePolicy.canUseUserToken(
                enabled: settings.spotifyWebAPIEnabled,
                connected: spotifyUserPlaybackService.connected
            )
        spotifyWebAPIConnected = spotifyUserPlaybackService.connected
        spotifyWebAPIAuthorizationStored = spotifyUserPlaybackService.hasStoredAuthorization

        if didRequestAuthorization {
            if succeeded {
                appendLog("spotify queue auth: Web API authorization ready; App Remote remains primary")
            } else if let error, Self.isSpotifyWebAPIAuthorizationCancellation(error) {
                appendLog("spotify queue auth: Web API authorization cancelled; App Remote playback remains available")
            } else if let error {
                let nsError = error as NSError
                appendLog("spotify queue auth: Web API authorization failed (\(nsError.domain):\(nsError.code)); App Remote playback remains available")
            } else {
                appendLog("spotify queue auth: Web API authorization did not produce a reusable token")
            }
        }

        switch completion {
        case .keepAppRemote:
            if succeeded, let currentTrack {
                scheduleSpotifyQueuePrefetch(after: currentTrack)
            }
        case .startWebAPIPolling:
            startSpotifyLivePolling()
        case .fallbackUnavailable:
            let message: (AppSettings) -> String = error.map { errorMessageText($0) }
                ?? { $0.t("error.spotify_web_api_authorization_failed") }
            finishSpotifyWebAPIFallbackUnavailable(message: message)
        }
    }

    private func finishSpotifyWebAPITemporaryValidationFailure() {
        let completion = spotifyWebAPIAuthorizationCoordinator.completeTemporaryValidationFailure(
            appRemoteConnected: spotifyAppRemotePlaybackService.connected
        )
        spotifyUserConnected = spotifyAppRemotePlaybackService.connected
            || SpotifyWebAPIFeaturePolicy.canUseUserToken(
                enabled: settings.spotifyWebAPIEnabled,
                connected: spotifyUserPlaybackService.connected
            )
        spotifyWebAPIConnected = spotifyUserPlaybackService.connected
        spotifyWebAPIAuthorizationStored = spotifyUserPlaybackService.hasStoredAuthorization
        if completion == .fallbackUnavailable {
            finishSpotifyWebAPIFallbackUnavailable(
                message: { $0.t("error.spotify_web_api_validation_unavailable") },
                preserveLiveModeForRetry: true
            )
        }
    }

    private func finishSpotifyWebAPIFallbackUnavailable(
        message: @escaping (AppSettings) -> String,
        preserveLiveModeForRetry: Bool = false
    ) {
        spotifyUserConnected = SpotifyWebAPIFeaturePolicy.canUseUserToken(
            enabled: settings.spotifyWebAPIEnabled,
            connected: spotifyUserPlaybackService.connected
        )
        spotifyWebAPIConnected = spotifyUserPlaybackService.connected
        spotifyWebAPIAuthorizationStored = spotifyUserPlaybackService.hasStoredAuthorization
        if !preserveLiveModeForRetry {
            spotifyLivePolling = false
        }
        spotifyAppRemoteConnected = false
        setFailedStatus(message)
        appendLog("spotify live auth failed: Web API authorization unavailable")
    }

    private static func isSpotifyWebAPIAuthorizationCancellation(_ error: Error) -> Bool {
        guard let sessionError = error as? ASWebAuthenticationSessionError else { return false }
        return sessionError.code == .canceledLogin
    }

    private func sendSpotifyPlaybackCommand(
        loadLyricsIfNeeded: Bool = false,
        _ operation: @escaping () async throws -> Void
    ) async {
        do {
            try await operation()
            scheduleSpotifyPlaybackRefreshBurst(loadLyricsIfNeeded: loadLyricsIfNeeded)
        } catch {
            appendLog("spotify live command failed: \(error.localizedDescription)")
        }
    }

    private func scheduleSpotifyPlaybackRefreshBurst(loadLyricsIfNeeded: Bool) {
        guard spotifyAppRemotePlaybackService.connected || spotifyLivePolling else { return }
        spotifyUserPlaybackService.requestImmediatePlaybackRefresh()
        spotifyPlaybackRefreshBurstTask?.cancel()
        spotifyPlaybackRefreshBurstTask = Task { @MainActor [weak self] in
            for delay in Self.spotifyPlaybackRefreshBurstDelays {
                if delay > 0 {
                    try? await Task.sleep(nanoseconds: delay)
                }
                guard !Task.isCancelled, let self else { return }
                await self.refreshSpotifyPlayback(loadLyricsIfNeeded: loadLyricsIfNeeded)
            }
        }
    }

    private func applyLyricsSupplements(track: TrackSnapshot, base: LyricsResult, bypassCache: Bool) async -> LyricsResult {
        if presentFirstLanguagePromptIfNeeded(track: track, base: base) {
            resetLyricsSupplementLoading()
            return base
        }
        async let aiResult = applySupplements(track: track, base: base, bypassCache: bypassCache)
        async let furiganaResult = loadFuriganaIfNeeded(track: track, base: base, bypassCache: bypassCache)
        async let culturalResult: Void = loadCulturalAnnotationsIfNeeded(
            track: track,
            base: base,
            bypassCache: bypassCache
        )
        let (supplemented, furigana, _) = await (aiResult, furiganaResult, culturalResult)
        return mergeFuriganaIntoResult(supplemented, furiganaSource: furigana)
    }

    private func presentFirstLanguagePromptIfNeeded(track: TrackSnapshot, base: LyricsResult) -> Bool {
        guard currentTrack?.stableKey == track.stableKey, !base.lines.isEmpty else { return false }
        let source = effectiveSelectedSourceLang(lines: base.lines)
        guard settings.shouldPromptForFirstLanguage(source) else { return false }
        settings.markFirstLanguagePrompted(source)
        let languageCode = AppSettings.normalizeLanguageCode(source)
        let displayCode = languageCode.split(separator: "-").first.map(String.init) ?? languageCode
        let locale = Locale(identifier: settings.uiLang)
        let languageName = locale.localizedString(forLanguageCode: displayCode)
            ?? AppSettings.languageInfo(languageCode).nativeName
        firstLanguagePrompt = FirstLanguagePrompt(
            sourceLang: source,
            languageName: languageName,
            trackKey: track.stableKey
        )
        return true
    }

    private func publishFinalSupplementResult(_ result: LyricsResult) {
        lyricsResult = result
        lyricsSupplementLayoutRevision &+= 1
    }

    private func loadCulturalAnnotationsIfNeeded(
        track: TrackSnapshot,
        base: LyricsResult,
        bypassCache: Bool
    ) async {
        let snapshot = settings.snapshot.forResearch
        guard snapshot.culturalAnnotationsEnabled,
              !base.lines.isEmpty,
              snapshot.hasApiKey,
              !snapshot.model.trimmed.isEmpty else {
            culturalAnnotationRequestKey = ""
            culturalAnnotations = []
            culturalAnnotationsLoading = false
            return
        }
        let trackKey = track.stableKey
        let sourceLang = effectiveSelectedSourceLang(lines: base.lines)
        let requestToken = UUID().uuidString
        culturalAnnotationRequestKey = requestToken
        culturalAnnotationsLoading = true
        let response = await aiRepository.loadCulturalAnnotations(
            track: track,
            baseResult: base,
            settings: snapshot,
            sourceLangOverride: sourceLang,
            bypassCache: bypassCache
        )
        if Task.isCancelled { return }
        appendLogs(response.logs)
        guard currentTrack?.stableKey == trackKey,
              culturalAnnotationRequestKey == requestToken,
              settings.culturalAnnotationsEnabled else {
            return
        }
        culturalAnnotations = response.annotations
        culturalAnnotationsLoading = false
    }

    private func applySupplements(track: TrackSnapshot, base: LyricsResult, bypassCache: Bool) async -> LyricsResult {
        let snapshot = settings.snapshot
        let sourceLang = effectiveSelectedSourceLang(lines: base.lines)
        var result = base
        let requestID = supplementProviderProgress.begin(trackKey: track.stableKey)
        setLyricsSupplementLoading(pronunciation: false, translation: false, furigana: lyricsSupplementFuriganaLoading)
        let loading = aiSupplementLoadingState(track: track, base: base, snapshot: snapshot, sourceLang: sourceLang)
        guard loading.pronunciation || loading.translation else {
            return result
        }

        translatedVoices = loading.voices
        setLyricsSupplementLoading(
            pronunciation: loading.pronunciation,
            translation: loading.translation,
            furigana: lyricsSupplementFuriganaLoading
        )
        let response = await aiRepository.loadSupplements(
            track: track,
            baseResult: base,
            settings: snapshot,
            sourceLangOverride: sourceLang,
            bypassCache: bypassCache,
            providerUpdate: { [weak self] task, provider in
                guard !Task.isCancelled, let self,
                      self.currentTrack?.stableKey == track.stableKey else { return }
                self.supplementProviderProgress.update(request: requestID, trackKey: track.stableKey,
                                                       task: task, provider: provider)
            }
        ) { [weak self] partial in
            guard let self, self.supplementProviderProgress.isCurrent(requestID, trackKey: track.stableKey) else { return }
            self.applyAiSupplementPartial(track: track, response: partial)
        }
        if Task.isCancelled || !supplementProviderProgress.isCurrent(requestID, trackKey: track.stableKey) { return result }
        appendLogs(response.logs)
        result = response.result
        setLyricsSupplementLoading(pronunciation: false, translation: false, furigana: lyricsSupplementFuriganaLoading)
        return result
    }

    private func requestMetadataTranslation(track: TrackSnapshot, base: LyricsResult, bypassCache: Bool) {
        metadataTranslationTask?.cancel()
        metadataTranslationLoading = false
        guard track.hasUsableMetadata, !track.isSpotifyDjSegment else {
            metadataTranslation = nil
            return
        }

        let snapshot = settings.snapshot
        let sourceLang = effectiveSelectedSourceLang(lines: base.lines)
        let targetLang = snapshot.resolveTargetLanguage(sourceLang: sourceLang)
        guard snapshot.metadataTranslationEnabled,
              !AppSettings.isSameLanguage(sourceLang, targetLang),
              snapshot.hasAnyTranslationProvider else {
            metadataTranslation = nil
            return
        }

        let trackKey = track.stableKey
        metadataTranslationLoading = true
        metadataTranslationTask = Task { [weak self] in
            guard let self else { return }
            let response = await aiRepository.loadMetadataTranslation(
                track: track,
                settings: snapshot,
                sourceLangOverride: sourceLang,
                bypassCache: bypassCache
            )
            if Task.isCancelled { return }
            appendLogs(response.logs)
            guard currentTrack?.stableKey == trackKey else {
                return
            }
            metadataTranslationLoading = false
            guard let translation = response.translation else { return }

            let currentSnapshot = settings.snapshot
            let currentSource = effectiveSelectedSourceLang(lines: baseLyricsResult.lines)
            let currentTarget = currentSnapshot.resolveTargetLanguage(sourceLang: currentSource)
            guard currentSnapshot.metadataTranslationEnabled,
                  !AppSettings.isSameLanguage(currentSource, currentTarget),
                  AppSettings.normalizeLanguageCode(currentSource).caseInsensitiveCompare(translation.sourceLang) == .orderedSame,
                  AppSettings.normalizeLanguageCode(currentTarget).caseInsensitiveCompare(translation.targetLang) == .orderedSame else {
                return
            }
            metadataTranslation = translation
        }
    }

    private func applyAiSupplementPartial(track: TrackSnapshot, response: AiLyricsRepository.SupplementResponse) {
        guard !Task.isCancelled, currentTrack?.stableKey == track.stableKey else { return }
        lyricsResult = mergeCurrentFurigana(into: response.result, trackKey: track.stableKey)
        lyricsSupplementLayoutRevision &+= 1
        setLyricsSupplementLoading(
            pronunciation: response.pronunciationLoading,
            translation: response.translationLoading,
            furigana: lyricsSupplementFuriganaLoading
        )
    }

    private func loadFuriganaIfNeeded(track: TrackSnapshot, base: LyricsResult, bypassCache: Bool) async -> LyricsResult {
        guard track.hasUsableMetadata, settings.snapshot.japaneseFuriganaEnabled else {
            setLyricsSupplementLoading(
                pronunciation: lyricsSupplementPronunciationLoading,
                translation: lyricsSupplementTranslationLoading,
                furigana: false
            )
            return base
        }
        guard shouldLoadFurigana(base: base) else {
            setLyricsSupplementLoading(
                pronunciation: lyricsSupplementPronunciationLoading,
                translation: lyricsSupplementTranslationLoading,
                furigana: false
            )
            return base
        }
        setLyricsSupplementLoading(
            pronunciation: lyricsSupplementPronunciationLoading,
            translation: lyricsSupplementTranslationLoading,
            furigana: true
        )
        let furigana = await furiganaRepository.loadFurigana(track: track, baseResult: base, bypassCache: bypassCache)
        if Task.isCancelled { return base }
        appendLogs(furigana.logs)
        if !furigana.hadError, currentTrack?.stableKey == track.stableKey {
            currentFuriganaKey = track.stableKey
            currentFuriganaResult = furigana.result
            lyricsResult = mergeFuriganaIntoResult(lyricsResult, furiganaSource: furigana.result)
        }
        setLyricsSupplementLoading(
            pronunciation: lyricsSupplementPronunciationLoading,
            translation: lyricsSupplementTranslationLoading,
            furigana: false
        )
        return furigana.result
    }

    private func shouldLoadFurigana(base: LyricsResult) -> Bool {
        guard !base.lines.isEmpty else { return false }
        let payload = supplementDetectionPayload(lines: base.lines)
        guard !payload.trimmed.isEmpty else { return false }
        return effectiveSelectedSourceLang(lines: base.lines) == "ja" && containsKanji(payload)
    }

    private func containsKanji(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x3400...0x4dbf).contains(Int(scalar.value))
                || (0x4e00...0x9fff).contains(Int(scalar.value))
                || (0xf900...0xfaff).contains(Int(scalar.value))
        }
    }

    private func mergeCurrentFurigana(into target: LyricsResult, trackKey: String) -> LyricsResult {
        guard currentFuriganaKey == trackKey, let currentFuriganaResult else { return target }
        return mergeFuriganaIntoResult(target, furiganaSource: currentFuriganaResult)
    }

    private func mergeFuriganaIntoResult(_ target: LyricsResult, furiganaSource: LyricsResult) -> LyricsResult {
        guard !target.lines.isEmpty else { return target }
        let lines = target.lines.enumerated().map { index, targetLine in
            let sourceLine = index < furiganaSource.lines.count ? furiganaSource.lines[index] : nil
            return mergeFuriganaIntoLine(targetLine, furiganaSource: sourceLine)
        }
        return LyricsResult(
            lines: lines,
            providerLabel: target.providerLabel,
            detail: target.detail,
            karaoke: target.karaoke,
            isrc: target.isrc,
            spotifyTrackId: target.spotifyTrackId,
            contributors: target.contributors,
            providerId: target.providerId,
            selectionPolicyKey: target.selectionPolicyKey,
            syncType: target.syncType,
            syncPoints: target.syncPoints
        )
    }

    private func mergeFuriganaIntoLine(_ target: LyricsLine, furiganaSource: LyricsLine?) -> LyricsLine {
        let lineFurigana = IvLyricsUtilities.firstNonEmpty(furiganaSource?.furiganaText, target.furiganaText)
        guard !target.vocalParts.isEmpty else {
            return target.withSupplements(
                pronunciation: target.pronunciationText,
                translation: target.translationText,
                furigana: lineFurigana
            )
        }

        let parts = target.vocalParts.enumerated().map { index, targetPart in
            let sourcePart = index < (furiganaSource?.vocalParts.count ?? 0)
                ? furiganaSource?.vocalParts[index]
                : nil
            var partFurigana = IvLyricsUtilities.firstNonEmpty(sourcePart?.furiganaText, targetPart.furiganaText)
            if partFurigana.isEmpty, target.vocalParts.count == 1 {
                partFurigana = lineFurigana
            }
            return targetPart.withSupplements(
                pronunciation: targetPart.pronunciationText,
                translation: targetPart.translationText,
                furigana: partFurigana
            )
        }
        return LyricsLine(
            startTimeMs: target.startTimeMs,
            endTimeMs: target.endTimeMs,
            text: target.text,
            syllables: target.syllables,
            speaker: target.speaker,
            speakerColor: target.speakerColor,
            speakerFallback: target.speakerFallback,
            kind: target.kind,
            vocalParts: parts,
            pronunciationText: target.pronunciationText,
            translationText: target.translationText,
            furiganaText: lineFurigana
        )
    }

    private func cancelLyricsLoadTask() {
        lyricsLoadRequestID = UUID()
        loadTask?.cancel()
        loadTask = nil
        if youTubeLookupBelongsToLoad, currentYouTubeBackgroundLoading {
            // The next load asks for the video again.
            currentYouTubeBackgroundRequestKey = ""
            currentYouTubeBackgroundLoading = false
        }
        culturalAnnotationTask?.cancel()
        culturalAnnotationTask = nil
        culturalAnnotationRequestKey = ""
        culturalAnnotations = []
        culturalAnnotationsLoading = false
        metadataTranslationTask?.cancel()
        metadataTranslationTask = nil
        metadataTranslationLoading = false
        furiganaRefreshTask?.cancel()
        furiganaRefreshTask = nil
        lyricsLoadingProviderName = ""
        resetCurrentFurigana()
        resetLyricsSupplementLoading()
        resetWordTiming()
        resetPronunciationTiming()
    }

    /// loadTask is set only while a load has work left. A newer load has another request ID.
    private func finishLyricsLoad(_ requestID: UUID) {
        if lyricsLoadRequestID == requestID { loadTask = nil }
    }

    /// Requests lrc.red word timing for line-timed lrc.red lyrics shown because no enabled
    /// source had karaoke lyrics. Translation and pronunciation are not regenerated.
    private func startWordTimingIfNeeded(track: TrackSnapshot, base: LyricsResult) {
        let snapshot = settings.snapshotForTrack(track.stableKey)
        guard LyricsTimingUpgrade.canUpgrade(base), snapshot.automaticWordSyncFallback else { return }
        let trackKey = track.stableKey
        wordTimingTask?.cancel()
        wordTimingTask = Task { [weak self, lyricsRepository] in
            let outcome = await lyricsRepository.generateWordTiming(
                track: track,
                base: base,
                settings: snapshot,
                onStarted: { @MainActor [weak self] in
                    self?.markWordTimingStarted(base: base, trackKey: trackKey)
                }
            )
            guard let self, !Task.isCancelled else { return }
            self.appendLogs(outcome.logs)
            self.finishWordTiming(outcome, base: base, trackKey: trackKey)
        }
    }

    private func isCurrentWordTimingBase(_ base: LyricsResult, trackKey: String) -> Bool {
        currentTrack?.stableKey == trackKey && baseLyricsResult == base
    }

    private func markWordTimingStarted(base: LyricsResult, trackKey: String) {
        guard isCurrentWordTimingBase(base, trackKey: trackKey) else { return }
        wordSyncFailureResetTask?.cancel()
        lyricsWordSyncFailed = false
        lyricsWordSyncLoading = true
    }

    private func finishWordTiming(_ outcome: LyricsRepository.WordTimingOutcome, base: LyricsResult, trackKey: String) {
        guard isCurrentWordTimingBase(base, trackKey: trackKey) else { return }
        let announced = lyricsWordSyncLoading || outcome.announced
        lyricsWordSyncLoading = false
        if let upgraded = outcome.upgraded, LyricsTimingUpgrade.upgrades(base, to: upgraded) {
            // Only the timing changes; supplements on screen and in flight carry over.
            lyricsTimingUpgrade = upgraded
            baseLyricsResult = upgraded
            lyricsResult = LyricsTimingUpgrade.retime(lyricsResult, with: upgraded)
            lyricsSupplementLayoutRevision &+= 1
            appendLog("lrc.red word timing applied: lines=\(upgraded.lines.count)")
            return
        }
        guard announced else { return }
        // Keep the current lyrics and say so, instead of finishing as if timing loaded.
        lyricsWordSyncFailed = true
        wordSyncFailureResetTask?.cancel()
        wordSyncFailureResetTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            self?.lyricsWordSyncFailed = false
        }
        appendLog("lrc.red word timing unavailable; current lyrics kept")
    }

    private func resetWordTiming() {
        wordTimingTask?.cancel()
        wordTimingTask = nil
        wordSyncFailureResetTask?.cancel()
        wordSyncFailureResetTask = nil
        lyricsTimingUpgrade = nil
        lyricsWordSyncLoading = false
        lyricsWordSyncFailed = false
    }

    // MARK: - Pronunciation-first and pronunciation fill

    /// Cache key of the displayed pronunciation transforms.
    private struct PronunciationDisplayKey: Equatable {
        var lyrics: Int
        var timed: Int
        var source: String
        var target: String
        var first: Bool
        var fill: Bool
    }

    private var pronunciationShownForCurrentSource: Bool {
        let snapshot = settings.snapshot
        return snapshot.enabled && snapshot.ruleForSource(effectiveSelectedRuleSourceLang).pronunciationEnabled
    }

    /// The pronunciation and the original swap rows (the lyrics page toggle). It belongs to synced
    /// pronunciation, so it stays off without it whatever was stored.
    var pronunciationFirstActive: Bool {
        settings.syncedPronunciationEnabled && settings.pronunciationFirstEnabled && pronunciationShownForCurrentSource
    }

    /// Singing along reads slightly ahead of the voice: while pronunciation-first is shown, the
    /// lyric clock runs this much earlier. It is not a sync offset and never appears with them.
    static let pronunciationFirstLeadMs = 200

    private var pronunciationLeadMs: Int {
        pronunciationFirstActive ? Self.pronunciationFirstLeadMs : 0
    }

    /// Pronunciation rows fill along karaoke timing while pronunciation-first is off.
    var pronunciationFillActive: Bool {
        settings.syncedPronunciationEnabled && settings.pronunciationKaraokeFillEnabled
            && !settings.pronunciationFirstEnabled && pronunciationShownForCurrentSource
    }

    /// The lyrics page offers the pronunciation-first toggle while synced pronunciation is on and
    /// pronunciation is shown.
    var pronunciationFirstAvailable: Bool {
        settings.syncedPronunciationEnabled && pronunciationShownForCurrentSource && lyricsResult.lines.contains { line in
            !line.pronunciationText.trimmed.isEmpty
                || line.vocalParts.contains { !$0.pronunciationText.trimmed.isEmpty }
        }
    }

    private var pronunciationTimingWanted: Bool {
        pronunciationFirstActive || pronunciationFillActive
    }

    private var pronunciationDisplayKey: PronunciationDisplayKey {
        let source = effectiveSelectedRuleSourceLang
        return PronunciationDisplayKey(
            lyrics: lyricsResultRevision,
            timed: pronunciationTimedRevision,
            source: source,
            target: settings.snapshot.resolveTargetLanguage(sourceLang: source),
            first: pronunciationFirstActive,
            fill: pronunciationFillActive
        )
    }

    /// The karaoke units and readings of the current lyrics, for matching AI unit timing.
    private var currentPronunciationSignature: String {
        let source = effectiveSelectedRuleSourceLang
        let target = settings.snapshot.resolveTargetLanguage(sourceLang: source)
        if let cache = pronunciationSignatureCache, cache.revision == lyricsResultRevision,
           cache.source == source, cache.target == target {
            return cache.value
        }
        let items = PronunciationFirst.timingItems(lyricsResult)
        let value = items.isEmpty ? "" : PronunciationFirst.signature(items, targetLang: target, sourceLang: source)
        pronunciationSignatureCache = (lyricsResultRevision, source, target, value)
        return value
    }

    /// AI unit timing, only when it was made for the current lyrics' units and readings.
    private var currentPronunciationTiming: [String: [String]]? {
        guard lyricsResult.karaoke else { return nil }
        let signature = currentPronunciationSignature
        return !signature.isEmpty && signature == pronunciationTimedSignature ? pronunciationTimedParts : nil
    }

    /// What the lyric views show: the lyrics, or their pronunciation-first copy.
    var displayLyricsResult: LyricsResult {
        guard pronunciationFirstActive, !lyricsResult.lines.isEmpty else { return lyricsResult }
        let key = pronunciationDisplayKey
        if let cache = pronunciationDisplayCache, cache.key == key { return cache.value }
        let value = PronunciationFirst.apply(lyricsResult, timed: currentPronunciationTiming)
        pronunciationDisplayCache = (key, value)
        return value
    }

    /// Timed pronunciation units for the rows that fill along karaoke timing.
    var pronunciationFill: PronunciationFirst.Fill {
        guard pronunciationFillActive, lyricsResult.karaoke else { return .empty }
        let key = pronunciationDisplayKey
        if let cache = pronunciationFillCache, cache.key == key { return cache.value }
        let value = PronunciationFirst.fill(lyricsResult, timed: currentPronunciationTiming)
        pronunciationFillCache = (key, value)
        return value
    }

    func setPronunciationFirst(_ enabled: Bool) {
        settings.pronunciationFirstEnabled = enabled
        pronunciationSettingsChanged()
    }

    func setPronunciationKaraokeFill(_ enabled: Bool) {
        settings.pronunciationKaraokeFillEnabled = enabled
        pronunciationSettingsChanged()
    }

    func setSyncedPronunciation(_ enabled: Bool) {
        settings.syncedPronunciationEnabled = enabled
        pronunciationSettingsChanged()
    }

    private func pronunciationSettingsChanged() {
        if !pronunciationTimingWanted {
            pronunciationTimingDebounceTask?.cancel()
            pronunciationSyncLoading = false
        }
        pronunciationTimedRevision &+= 1
        lyricsSupplementLayoutRevision &+= 1
        updatePictureInPictureState()
        schedulePronunciationTiming()
    }

    /// Asks AI for unit timing once the pronunciation of karaoke lyrics has settled.
    private func schedulePronunciationTiming() {
        pronunciationTimingDebounceTask?.cancel()
        // Settings first: with both displays off this runs on every lyrics update and does nothing.
        guard settings.syncedPronunciationEnabled,
              settings.pronunciationFirstEnabled || settings.pronunciationKaraokeFillEnabled,
              lyricsResult.karaoke, currentTrack != nil else { return }
        pronunciationTimingDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            self?.requestPronunciationTiming()
        }
    }

    private func requestPronunciationTiming() {
        guard pronunciationTimingWanted, lyricsResult.karaoke, !lyricsSupplementPronunciationLoading,
              let track = currentTrack else { return }
        let signature = currentPronunciationSignature
        guard !signature.isEmpty, signature != pronunciationTimedSignature,
              signature != pronunciationTimingRequestSignature else { return }
        pronunciationTimingRequestSignature = signature
        pronunciationTimingTask?.cancel()
        let result = lyricsResult
        let snapshot = settings.snapshot.forResearch
        let sourceLang = effectiveSelectedRuleSourceLang
        let trackKey = track.stableKey
        pronunciationTimingTask = Task { [weak self, aiRepository] in
            let response = await aiRepository.loadTimedPronunciation(
                track: track,
                result: result,
                settings: snapshot,
                sourceLang: sourceLang,
                onStarted: { @MainActor [weak self] in
                    self?.markPronunciationTimingStarted(signature: signature, trackKey: trackKey)
                }
            )
            guard let self, !Task.isCancelled else { return }
            self.appendLogs(response.logs)
            self.finishPronunciationTiming(response, signature: signature, trackKey: trackKey)
        }
    }

    private func markPronunciationTimingStarted(signature: String, trackKey: String) {
        guard currentTrack?.stableKey == trackKey, pronunciationTimingRequestSignature == signature else { return }
        pronunciationSyncFailureResetTask?.cancel()
        pronunciationSyncFailed = false
        pronunciationSyncLoading = true
    }

    private func finishPronunciationTiming(
        _ response: AiLyricsRepository.TimedPronunciationResponse,
        signature: String,
        trackKey: String
    ) {
        guard currentTrack?.stableKey == trackKey, pronunciationTimingRequestSignature == signature else { return }
        pronunciationSyncLoading = false
        if !response.parts.isEmpty {
            pronunciationTimedParts = response.parts
            pronunciationTimedSignature = signature
            pronunciationTimedRevision &+= 1
            lyricsSupplementLayoutRevision &+= 1
            updatePictureInPictureState()
            appendLog("pronunciation timing applied: items=\(response.parts.count)")
            return
        }
        // Proportional timing stays on screen; say that the AI timing failed.
        guard response.announced else { return }
        pronunciationSyncFailed = true
        pronunciationSyncFailureResetTask?.cancel()
        pronunciationSyncFailureResetTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            self?.pronunciationSyncFailed = false
        }
    }

    private func resetPronunciationTiming() {
        pronunciationTimingDebounceTask?.cancel()
        pronunciationTimingDebounceTask = nil
        pronunciationTimingTask?.cancel()
        pronunciationTimingTask = nil
        pronunciationSyncFailureResetTask?.cancel()
        pronunciationSyncFailureResetTask = nil
        pronunciationTimedParts = [:]
        pronunciationTimedSignature = ""
        pronunciationTimingRequestSignature = ""
        pronunciationSyncLoading = false
        pronunciationSyncFailed = false
    }

    private func aiProviderLoadingText(formatKey: String, fallbackKey: String, providerName: String? = nil) -> String {
        let providerName = (providerName ?? settings.snapshot.provider.label).trimmed
        return providerName.isEmpty
            ? settings.t(fallbackKey)
            : settings.tf(formatKey, providerName)
    }

    private func isLyricsLoadCurrent(_ requestID: UUID, trackKey: String) -> Bool {
        !Task.isCancelled
            && lyricsLoadRequestID == requestID
            && currentTrack?.stableKey == trackKey
    }

    private func resetCurrentFurigana() {
        currentFuriganaKey = ""
        currentFuriganaResult = nil
    }

    private func resetLyricsSupplementLoading() {
        supplementProviderProgress.invalidate()
        setLyricsSupplementLoading(pronunciation: false, translation: false, furigana: false)
    }

    private func setLyricsSupplementLoading(pronunciation: Bool, translation: Bool, furigana: Bool) {
        lyricsSupplementPronunciationLoading = pronunciation
        lyricsSupplementTranslationLoading = translation
        supplementProviderProgress.setLoading(pronunciation: pronunciation, translation: translation)
        lyricsSupplementFuriganaLoading = furigana
        aiLyricsGenerating = pronunciation || translation
        // Finished pronunciations may now be split over karaoke units.
        if !pronunciation { schedulePronunciationTiming() }
    }

    /// Whether a line still waits for its translation.
    func translationLoading(line index: Int) -> Bool {
        lyricsSupplementTranslationLoading && (translatedVoices.map { $0[index] != nil } ?? true)
    }

    private func aiSupplementLoadingState(
        track: TrackSnapshot,
        base: LyricsResult,
        snapshot: AppSettings.Snapshot,
        sourceLang: String
    ) -> (pronunciation: Bool, translation: Bool, voices: [Int: Set<Int>]?) {
        guard track.hasUsableMetadata,
              !base.lines.isEmpty,
              snapshot.enabled else {
            return (false, false, nil)
        }
        let payload = supplementDetectionPayload(lines: base.lines)
        guard !payload.trimmed.isEmpty else {
            return (false, false, nil)
        }
        let rule = snapshot.ruleForSource(sourceLang)
        let targetLang = snapshot.resolveTargetLanguage(sourceLang: sourceLang)
        // The same gate as AiLyricsRepository.loadSupplements: an AI provider or Pronunciation Lab.
        let pronunciationProviderReady = snapshot.hasLinePronunciationProvider
        let voices = aiRepository.translatedVoices(in: base.lines, settings: snapshot, sourceLang: sourceLang, targetLang: targetLang)
        let translationRequested = rule.translationEnabled
            && (voices != nil || !snapshot.shouldSkipTranslation(sourceLang: sourceLang, resolvedTargetLang: targetLang))
        let translation = translationRequested && snapshot.hasAnyTranslationProvider
        return (rule.pronunciationEnabled && pronunciationProviderReady, translation, voices)
    }

    private func effectiveSelectedSourceLang(lines: [LyricsLine]) -> String {
        selectedRuleSourceLang.caseInsensitiveCompare("auto") == .orderedSame
            ? detectedSourceLang(lines: lines)
            : AppSettings.normalizeSourceLanguageKey(selectedRuleSourceLang)
    }

    private func detectedSourceLang(lines: [LyricsLine]) -> String {
        // Every step of a load and every translation that streams in asks about the same lines.
        if let last = lastDetectedSourceLang, last.lines == lines { return last.language }
        let payload = supplementDetectionPayload(lines: lines)
        let normalized = AppSettings.normalizeLanguageCode(AiLyricsRepository.detectLanguage(payload))
        let language = normalized.isEmpty ? "en" : normalized
        lastDetectedSourceLang = (lines, language)
        return language
    }

    private func currentLyricsSourceLang() -> String {
        if let cachedCurrentLyricsSourceLang { return cachedCurrentLyricsSourceLang }
        let lines = baseLyricsResult.lines.isEmpty ? lyricsResult.lines : baseLyricsResult.lines
        let sourceLang = detectedSourceLang(lines: lines)
        cachedCurrentLyricsSourceLang = sourceLang
        return sourceLang
    }

    private func supplementDetectionPayload(lines: [LyricsLine]) -> String {
        var values: [String] = []
        for line in lines {
            let parts = LyricsTimelineDisplayBuilder.orderedVocalParts(line.vocalParts)
                .map { LyricsTimelineDisplayBuilder.vocalPartDisplayText($0).trimmed }
                .filter { !$0.isEmpty }
            if parts.count > 1 {
                values.append(contentsOf: parts)
            } else {
                let text = line.text.trimmed.isEmpty ? parts.joined(separator: " / ") : line.text.trimmed
                if !text.isEmpty {
                    values.append(text)
                }
            }
        }
        return values.joined(separator: "\n")
    }

    private func applyEarlySpotifyLyricsMetadata(_ metadata: LyricsRepository.ResolvedSpotifyMetadata) {
        guard var latestTrack = currentTrack, latestTrack.stableKey == metadata.trackKey else { return }
        let normalizedIsrc = TrackSnapshot.normalizeIsrc(metadata.isrc)
        let safeSpotifyTrackId = metadata.spotifyTrackId.trimmed
        let metadataChanged = (!normalizedIsrc.isEmpty && normalizedIsrc != latestTrack.isrc)
            || (!safeSpotifyTrackId.isEmpty && safeSpotifyTrackId != latestTrack.trackId)

        if !normalizedIsrc.isEmpty {
            latestTrack.isrc = normalizedIsrc
            inputIsrc = normalizedIsrc
        }
        if !safeSpotifyTrackId.isEmpty {
            inputSpotifyId = safeSpotifyTrackId
        }
        if let artworkURL = metadata.artworkURL, artworkURL != latestTrack.artworkURL {
            latestTrack.artworkURL = artworkURL
            appendLog("spotify artwork applied: \(artworkURL.absoluteString)")
        }
        let artworkTrackId = IvLyricsUtilities.firstNonEmpty(safeSpotifyTrackId, latestTrack.trackId)
        if let artworkURL = metadata.artworkURL, !artworkTrackId.isEmpty {
            spotifyArtworkURLsByTrackId.insert(artworkURL, forKey: artworkTrackId)
            spotifyMetadataHydrationRetryAfter.removeValue(forKey: artworkTrackId)
        }
        currentTrack = latestTrack

        guard metadataChanged, !normalizedIsrc.isEmpty else { return }
        appendLog("youtube background: metadata ready, preloading video isrc=\(normalizedIsrc)" + (safeSpotifyTrackId.isEmpty ? "" : " / trackId=\(safeSpotifyTrackId)"))
        scheduleYouTubeBackgroundLoad(
            track: latestTrack,
            result: youtubeMetadataResult(source: lyricsResult, isrc: normalizedIsrc, spotifyTrackId: safeSpotifyTrackId)
        )
    }

    private func scheduleYouTubeBackgroundLoad(track: TrackSnapshot, result: LyricsResult) {
        youtubeBackgroundLoadTask?.cancel()
        youtubeBackgroundLoadTask = Task { @MainActor [weak self] in
            await self?.loadYouTubeIfNeeded(track: track, result: result)
        }
    }

    private func resetYouTubeBackgroundForTrack() {
        youtubeBackgroundLoadTask?.cancel()
        youtubeBackgroundLoadTask = nil
        currentYouTubeBackgroundRequestKey = ""
        currentYouTubeBackgroundLoading = false
        youtubeInfo = nil
    }

    private func youtubeMetadataResult(source: LyricsResult, isrc: String, spotifyTrackId: String) -> LyricsResult {
        let normalizedIsrc = TrackSnapshot.normalizeIsrc(isrc)
        let safeSpotifyTrackId = spotifyTrackId.trimmed
        if normalizedIsrc == source.isrc && safeSpotifyTrackId == source.spotifyTrackId {
            return source
        }
        return LyricsResult(
            lines: source.lines,
            providerLabel: source.providerLabel,
            detail: source.detail,
            karaoke: source.karaoke,
            isrc: normalizedIsrc,
            spotifyTrackId: safeSpotifyTrackId,
            contributors: source.contributors,
            providerId: source.providerId,
            selectionPolicyKey: source.selectionPolicyKey,
            syncType: source.syncType,
            syncPoints: source.syncPoints
        )
    }

    private func loadYouTubeIfNeeded(track: TrackSnapshot, result: LyricsResult, belongsToLoad: Bool = false) async {
        settings.adoptTrackBackgroundSettings(from: TrackSnapshot.stableKey(spotifyTrackId: result.spotifyTrackId), to: track.stableKey)
        guard settings.effectiveBackgroundSettings(trackKey: track.stableKey).mode == AppSettings.backgroundVideo else {
            currentYouTubeBackgroundRequestKey = ""
            currentYouTubeBackgroundLoading = false
            youtubeInfo = nil
            return
        }
        let isrc = IvLyricsUtilities.firstNonEmpty(result.isrc, track.isrc)
        let requestKey = "\(track.stableKey)|\(isrc)|\(youTubeSelectionRevision)"
        if requestKey == currentYouTubeBackgroundRequestKey && (currentYouTubeBackgroundLoading || youtubeInfo != nil) {
            return
        }
        currentYouTubeBackgroundRequestKey = requestKey
        currentYouTubeBackgroundLoading = true
        youTubeLookupBelongsToLoad = belongsToLoad
        youtubeInfo = nil
        do {
            let loaded = try await youtubeRepository.load(track: track, lyricsResult: result)
            if Task.isCancelled { return }
            guard requestKey == currentYouTubeBackgroundRequestKey else { return }
            currentYouTubeBackgroundLoading = false
            youtubeInfo = loaded.info
            appendLogs(loaded.logs)
            appendLog("youtube background loaded: \(loaded.info.youtubeVideoId)" + (loaded.fromCache ? " / cache" : ""))
        } catch {
            guard !Task.isCancelled, requestKey == currentYouTubeBackgroundRequestKey else { return }
            currentYouTubeBackgroundLoading = false
            youtubeInfo = nil
            appendLog(error.localizedDescription)
        }
    }

    private func fetchSyncContributorProfileURL(userHash: String) async throws -> URL? {
        var components = URLComponents(string: creatorProfileEndpoint)!
        components.queryItems = [URLQueryItem(name: "userHash", value: userHash)]
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 12
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("ivLyrics-iOS/1", forHTTPHeaderField: "User-Agent")
        request.setValue(syncDataSpotifyOrigin, forHTTPHeaderField: "Origin")
        request.setValue(syncDataSpotifyReferer, forHTTPHeaderField: "Referer")
        request.setValue("no-cache, no-store, must-revalidate", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            return nil
        }
        if http.statusCode == 401 || http.statusCode == 403 || http.statusCode == 404 {
            return nil
        }
        guard (200..<300).contains(http.statusCode) else { return nil }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              boolValue(root["success"], fallback: false),
              let payload = root["data"] as? [String: Any] else {
            return nil
        }
        if boolValue(payload["anonymous"], fallback: false)
            || boolValue(payload["isPrivate"], fallback: false)
            || !boolValue(payload["profilePublic"], fallback: true) {
            return nil
        }
        let account = payload["account"] as? [String: Any]
        let identifier = IvLyricsUtilities.firstNonEmpty(
            stringValue(account?["username"]),
            stringValue(payload["nickname"]),
            stringValue(payload["userHash"])
        )
        return identifier.isEmpty ? nil : syncContributorProfileURL(identifier: identifier)
    }

    private func syncContributorProfileURL(identifier: String) -> URL {
        let safeIdentifier = identifier.replacingOccurrences(of: #"^@+"#, with: "", options: .regularExpression).trimmed
        guard !safeIdentifier.isEmpty else { return URL(string: "https://lyrics.ivl.is")! }
        return URL(string: "https://lyrics.ivl.is/@\(IvLyricsUtilities.urlEncode(safeIdentifier))") ?? URL(string: "https://lyrics.ivl.is")!
    }

    private func stringValue(_ value: Any?) -> String {
        if let value = value as? String { return value.trimmed }
        if let value = value as? NSNumber { return value.stringValue.trimmed }
        return ""
    }

    private func boolValue(_ value: Any?, fallback: Bool) -> Bool {
        if let value = value as? Bool { return value }
        if let value = value as? NSNumber { return value.boolValue }
        if let value = value as? String {
            let normalized = value.trimmed.lowercased()
            if ["true", "1", "yes"].contains(normalized) { return true }
            if ["false", "0", "no"].contains(normalized) { return false }
        }
        return fallback
    }

    private func activeLineIndex(at position: Int64) -> Int {
        guard !lyricsResult.lines.isEmpty else { return -1 }
        var candidate = 0
        for index in lyricsResult.lines.indices {
            let line = lyricsResult.lines[index]
            if position >= line.startTimeMs {
                candidate = index
            }
            if line.endTimeMs > line.startTimeMs, position >= line.startTimeMs, position < line.endTimeMs {
                return index
            }
        }
        return candidate
    }

    private static func firstLyricTimeMs(in result: LyricsResult) -> Int64 {
        var best = Int64.max
        for line in result.lines {
            if !line.vocalParts.isEmpty {
                for part in line.vocalParts where part.startTimeMs >= 0 {
                    best = min(best, part.startTimeMs)
                }
            } else if line.isTimed {
                best = min(best, line.startTimeMs)
            }
        }
        return best == Int64.max ? 0 : best
    }

    private func startClock() {
        #if os(iOS)
        displayClock?.invalidate()
        displayClock = DisplayRefreshClock { [weak self] frameUptime in
            MainActor.assumeIsolated { self?.refreshPlaybackClock(frameUptime: frameUptime) }
        }
        updatePlaybackClockMode()
        #else
        timer?.invalidate()
        let playbackTimer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPlaybackClock() }
        }
        playbackTimer.tolerance = 0.002
        RunLoop.main.add(playbackTimer, forMode: .common)
        timer = playbackTimer
        #endif
    }

    private func publishViewClocks(_ publishes: Bool) {
        playbackClock.publishes = publishes
        playbackProgress.publishes = publishes
        playbackProgress.update(positionMs: nowPositionMs, durationMs: durationMs)
    }

    private func updatePlaybackClockMode(foregroundActive: Bool? = nil) {
        #if os(iOS)
        displayClock?.setMode(PlaybackClockMode(
            foregroundActive: foregroundActive ?? (UIApplication.shared.applicationState == .active),
            pictureInPictureEngaged: pictureInPictureController.isEngaged
        ))
        refreshDisplayClockIdle()
        #endif
    }

    /// Republishes LyricsDisplayClock when the position-derived lyric state changes, and on every
    /// frame while a lyric travel is in flight (its row offsets are painted from the frame time).
    private func refreshLyricsDisplay() {
        if playbackFrameUptime < lyricsFrameUpdatesUntilUptime {
            lyricsDisplay.update(nil)
            return
        }
        let position = adjustedPositionMs
        lyricsDisplay.update(LyricsTimelineDisplayBuilder.displayKey(
            context: timelineContext,
            positionMs: position,
            trackDurationMs: lyricsDurationMs,
            autoInstrumentalBreakEnabled: settings.autoInstrumentalBreakEnabled,
            syncedLyricsKaraokeAnimation: settings.syncedLyricsKaraokeAnimationEnabled,
            vocalPartAnchorsEnabled: !settings.karaokeDataAsLineSynced,
            activeLineIndex: activeLineIndex(at: position)
        ))
    }

    #if os(iOS)
    /// The display link runs only while something can move with the clock: playback, a lyric
    /// travel in flight, or engaged PiP. Paused playback publishes nothing, so idling it changes no
    /// frame (see DisplayRefreshClock).
    private func refreshDisplayClockIdle(uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard let displayClock else { return }
        let idle = currentTrack?.playing != true
            && uptime >= lyricsFrameUpdatesUntilUptime
            && !pictureInPictureController.isEngaged
        if displayClock.setIdle(idle) {
            playbackFrameUptime = uptime
        }
    }
    #endif

    /// frameUptime is the vsync time of the display frame being prepared (CADisplayLink.timestamp);
    /// without it (background PiP timer, other platforms) the clock is sampled when called.
    private func refreshPlaybackClock(frameUptime: TimeInterval? = nil) {
#if DEBUG && os(iOS)
        // Before frame timestamps, the clock sampled systemUptime here; the probe compares both.
        let debugCallbackUptime = ProcessInfo.processInfo.systemUptime
#endif
        let uptime = frameUptime ?? ProcessInfo.processInfo.systemUptime
        playbackFrameUptime = uptime
        let position = currentTrack?.positionNow(uptime: uptime) ?? 0
        if let track = currentTrack {
            updateSpotifyDJLyricsTimeline(
                track: track, playerPositionMs: position,
                spotifyDJContext: currentSpotifyDJContext,
                spotifyContextKnown: currentSpotifyContextKnown, uptime: uptime
            )
        }
        nowContinuousPositionMs = currentTrack?.continuousPositionMs(uptime: uptime) ?? 0
#if DEBUG && os(iOS)
        if DebugFrameProbe.shared.recording, frameUptime != nil, let track = currentTrack {
            DebugFrameProbe.shared.recordClock(
                callbackUptime: debugCallbackUptime,
                frameUptime: uptime,
                painted: nowContinuousPositionMs,
                callbackSampled: Double(track.positionNow(uptime: debugCallbackUptime))
            )
        }
#endif
        if position != nowPositionMs {
            nowPositionMs = position
        } else if uptime < lyricsFrameUpdatesUntilUptime {
            playbackClock.objectWillChange.send()
            lyricsDisplay.update(nil)
        }
        // PiP renders at its own cadence. Avoid rebuilding settings and the inactive
        // priming frame for every foreground glyph update, including 120Hz displays.
        let pipInterval = pictureInPictureController.isEngaged ? 1.0 / 30.0 : 1.0
        if uptime - lastPiPClockUpdateUptime >= pipInterval {
            lastPiPClockUpdateUptime = uptime
            updatePictureInPictureState()
        }
        #if os(iOS)
        refreshDisplayClockIdle(uptime: uptime)
        #endif
    }

    private func updateSpotifyDJLyricsTimeline(
        track: TrackSnapshot,
        playerPositionMs: Int64,
        spotifyDJContext: Bool,
        spotifyContextKnown: Bool,
        uptime: TimeInterval
    ) {
        let previousOffsetMs = spotifyDJLyricsOffsetMs
        let lyricsPositionMs = spotifyDJLyricsTimeline.update(
            trackKey: track.stableKey,
            playerPositionMs: playerPositionMs,
            playing: track.playing,
            spotifyDJContext: spotifyDJContext,
            spotifyDJSegment: spotifyDJSegment(track),
            spotifyContextKnown: spotifyContextKnown,
            uptime: uptime
        )
        spotifyDJLyricsOffsetMs = max(0, lyricsPositionMs - playerPositionMs)
        if spotifyDJLyricsOffsetMs > 0, spotifyDJLyricsOffsetMs != previousOffsetMs {
            appendLog("spotify DJ: lyrics timeline corrected by \(spotifyDJLyricsOffsetMs)ms")
        }
    }

    private func resetSpotifyDJLyricsTimeline() {
        spotifyDJLyricsTimeline.reset()
        spotifyDJLyricsOffsetMs = 0
        currentSpotifyDJContext = false
        currentSpotifyContextKnown = false
    }

    private static func isSpotifyDJSegment(_ track: TrackSnapshot) -> Bool {
        guard track.artist.trimmed.lowercased() == "dj x" else { return false }
        let title = track.title.trimmed.lowercased()
        return title == "welcome" || title == "up next"
    }

    /// isSpotifyDJSegment(_:) for the track on screen. The display clock asks on every frame and
    /// the answer only changes with the title and artist, so it is not re-derived (two string
    /// copies per frame) while they stay the same.
    private var spotifyDJSegmentCheck: (title: String, artist: String, segment: Bool)?

    private func spotifyDJSegment(_ track: TrackSnapshot) -> Bool {
        if let check = spotifyDJSegmentCheck, check.title == track.title, check.artist == track.artist {
            return check.segment
        }
        let segment = Self.isSpotifyDJSegment(track)
        spotifyDJSegmentCheck = (track.title, track.artist, segment)
        return segment
    }

    private func updatePictureInPictureState(force: Bool = false) {
        guard force || currentTrack != nil || pictureInPictureController.needsStateUpdates else {
            pictureInPictureController.setReadyForUserRequest(false)
            return
        }
        pictureInPictureController.update(
            track: currentTrack,
            lyrics: displayLyricsResult,
            positionMs: adjustedPositionMs,
            title: titleText,
            artist: artistText,
            statusText: pipLyricsStatusText,
            lyricsLocale: effectiveSelectedRuleSourceLang,
            settings: settings.snapshot
        )
        // Preparation only: PiP still starts from the user's PiP action alone.
        pictureInPictureController.setReadyForUserRequest(
            currentTrack != nil && UIApplication.shared.applicationState == .active
        )
    }

    private var pipLyricsStatusText: String {
        guard lyricsResult.lines.isEmpty else { return "" }
        if status == .loading { return settings.t("pip.status_searching") }
        return lyricsResult.detail.trimmed
    }

    private func startBluetoothRouteMonitoring() {
        refreshBluetoothAudioRoute(deviceChanged: false)
        #if os(iOS)
        audioRouteObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshBluetoothAudioRoute(deviceChanged: true)
            }
        }
        #endif
    }

    private func refreshBluetoothAudioRoute(deviceChanged: Bool) {
        let previousKey = bluetoothAudioDeviceKey
        let device = currentBluetoothAudioDevice()
        bluetoothAudioDeviceKey = device?.key ?? ""
        bluetoothAudioDeviceName = device?.name ?? ""
        bluetoothOffsetMs = bluetoothAudioDeviceKey.isEmpty ? 0 : settings.bluetoothSyncOffsetMs(bluetoothAudioDeviceKey)
        if deviceChanged || previousKey != bluetoothAudioDeviceKey {
            appendLog(bluetoothAudioDeviceKey.isEmpty
                ? "bluetooth audio offset: no bluetooth output detected"
                : "bluetooth audio offset: device=\"\(bluetoothAudioDeviceName)\" / offset=\(bluetoothOffsetMs)ms")
        }
    }

    private func currentBluetoothAudioDevice() -> BluetoothAudioDevice? {
        #if os(iOS)
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        let devices = outputs.compactMap { port -> BluetoothAudioDevice? in
            guard Self.isBluetoothAudioPort(port.portType) else { return nil }
            let name = port.portName.trimmed.isEmpty ? Self.bluetoothAudioPortLabel(port.portType) : port.portName.trimmed
            let keyName = (name.isEmpty ? port.uid : name)
                .lowercased()
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            return BluetoothAudioDevice(key: "type:\(port.portType.rawValue)|name:\(keyName)", name: name.isEmpty ? "Unknown Bluetooth Device" : name)
        }
        return devices.first { $0.key.contains(AVAudioSession.Port.bluetoothA2DP.rawValue) || $0.key.contains(AVAudioSession.Port.bluetoothLE.rawValue) }
            ?? devices.first
        #else
        return nil
        #endif
    }

    #if os(iOS)
    private static func isBluetoothAudioPort(_ port: AVAudioSession.Port) -> Bool {
        port == .bluetoothA2DP || port == .bluetoothHFP || port == .bluetoothLE
    }

    private static func bluetoothAudioPortLabel(_ port: AVAudioSession.Port) -> String {
        switch port {
        case .bluetoothA2DP:
            return "Bluetooth A2DP"
        case .bluetoothHFP:
            return "Bluetooth HFP"
        case .bluetoothLE:
            return "Bluetooth LE"
        default:
            return "Bluetooth"
        }
    }
    #endif

    private func finishPollinationsLogin(_ accessToken: String) {
        pollinationsAuthInFlight = false
        pollinationsAuthVerificationURL = nil
        pollinationsAuthUserCode = ""
        settings.pollinationsAccessToken = accessToken.trimmed
        setPollinationsAuthStatus { $0.t("pollinations.status_saved") }
        appendLog("pollinations auth: connected through device login")
        showSavedToast(settings.t("pollinations.toast_connected"))
        if currentTrack?.hasUsableMetadata == true {
            reloadLyrics(bypassCache: true)
        }
    }

    private func failPollinationsLogin(_ error: Error) {
        pollinationsAuthInFlight = false
        pollinationsAuthVerificationURL = nil
        pollinationsAuthUserCode = ""
        let detail = error.localizedDescription.trimmed
        let message = errorMessageText(error)
        setPollinationsAuthStatus { $0.tf("pollinations.status_failed_format", message($0)) }
        appendLog("pollinations auth failed: \(detail.isEmpty ? "unknown error" : detail)")
        showSavedToast(settings.t("pollinations.toast_failed"))
    }

    private func firstPollinationsAuthToken() -> String {
        let loginToken = settings.pollinationsAccessToken.trimmed
        if !loginToken.isEmpty {
            return loginToken
        }
        let manual = (settings.aiProviderProfiles["pollinations"]?.apiKeys ?? "").trimmed
        guard !manual.isEmpty else { return "" }
        if manual.hasPrefix("["),
           let data = manual.data(using: .utf8),
           let array = try? JSONSerialization.jsonObject(with: data) as? [String],
           let first = array.map(\.trimmed).first(where: { !$0.isEmpty }) {
            return first
        }
        return manual.split { $0 == "\n" || $0 == "," }.map { String($0).trimmed }.first(where: { !$0.isEmpty }) ?? ""
    }

    private func spotifyCredentialsSourceKey(clientId: String, clientSecret: String) -> String {
        let safeClientId = clientId.trimmed
        let safeClientSecret = clientSecret.trimmed
        guard !safeClientId.isEmpty, !safeClientSecret.isEmpty else {
            return "spotify-client:missing"
        }
        return "spotify-client:\(safeClientId):\(IvLyricsUtilities.sha256(safeClientId + "\n" + safeClientSecret).prefix(12))"
    }

    private func maskAccessToken(_ token: String) -> String {
        let value = token.trimmed
        guard value.count > 12 else { return settings.t("pollinations.configured") }
        return String(value.prefix(5)) + "..." + String(value.suffix(4))
    }

    private func appendLog(_ message: String) {
        let text = message.trimmed
        guard !text.isEmpty else { return }
        logs.append(text)
        if logs.count > 160 {
            logs.removeFirst(logs.count - 160)
        }
    }

    private func appendLogs(_ messages: [String]) {
        for message in messages {
            appendLog(message)
        }
    }

    /// The title and artist fields can hold a search for other lyrics while a song plays.
    private func saveManualInputs(title: String? = nil, artist: String? = nil) {
        saveManualInput(title ?? inputTitle, key: "manual_track_title")
        saveManualInput(artist ?? inputArtist, key: "manual_track_artist")
        saveManualInput(inputAlbum, key: "manual_track_album")
        saveManualInput(inputDuration, key: "manual_track_duration")
        saveManualInput(inputSpotifyId, key: "manual_track_spotify_id")
        saveManualInput(inputIsrc, key: "manual_track_isrc")
    }

    private func saveManualInput(_ value: String, key: String) {
        let normalized = value.trimmed
        guard defaults.string(forKey: key) != normalized else { return }
        defaults.set(normalized, forKey: key)
    }

    private func parseDurationMs(_ value: String) -> Int64 {
        let text = value.trimmed
        guard !text.isEmpty else { return 0 }
        if text.contains(":") {
            let parts = text.split(separator: ":").compactMap { Double($0) }
            if parts.count == 2 {
                return Int64(((parts[0] * 60) + parts[1]) * 1000)
            }
            if parts.count == 3 {
                return Int64(((parts[0] * 3600) + (parts[1] * 60) + parts[2]) * 1000)
            }
        }
        if let seconds = Double(text) {
            return Int64(max(0, seconds) * 1000)
        }
        return 0
    }

    private func formatDurationInput(_ ms: Int64) -> String {
        let total = max(0, Int((Double(ms) / 1000.0).rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

private struct BluetoothAudioDevice {
    var key: String
    var name: String
}
