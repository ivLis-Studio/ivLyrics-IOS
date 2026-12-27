import Foundation

enum SpotifyMetadataTokenRecoveryPolicy {
    static func shouldRecover(statusCode: Int) -> Bool {
        statusCode == 401
    }
}

actor LyricsRepository {
    private let lrclibBase = "https://lrclib.net/api"
    private let lrclibClient = LrclibHTTPClient()
    private let syncDataBase = "https://lyrics.api.ivl.is/lyrics/sync-data"
    private let syncDataRequestVersion = "20260701"
    private let openDbOrigin = "https://ivlis.kr"
    private let openDbRoot = "https://ivlis.kr/ivLyrics/opendb"
    private let syncDataSpotifyOrigin = "https://xpui.app.spotify.com"
    private let syncDataSpotifyReferer = "https://xpui.app.spotify.com/"
    private let spotifyAccountsTokenEndpoint = "https://accounts.spotify.com/api/token"
    private let spotifySearchBase = "https://api.spotify.com/v1/search"
    private let spotifyTrackBase = "https://api.spotify.com/v1/tracks/"
    private let spotifyEnglishAcceptLanguage = "en-US,en;q=0.9"
    private let lrclibProviderId = "lrclib"
    private let syncDataCacheSchema = "sync-data-api-v3-v6"
    private let durationToleranceSeconds = 15.0
    private let syncedFallbackScoreWindow = 0.50
    private let syncedFallbackMinTitleScore = 0.78
    private let syncedFallbackMinArtistScore = 0.45
    private let spotifyTokenMaxAgeMs: Int64 = 50 * 60 * 1000
    private let spotifyTokenRefreshGraceMs: Int64 = 30_000
    private static let lyricsCacheMaxAgeMs = LyricsDiskCachePolicy.maxAgeMs
    private let openDbUnavailableRetryMs: Int64 = 5 * 60 * 1000
    private let syncDataServerCacheBypassMs: Int64 = 30 * 1000
    private let networkRequestTimeout: TimeInterval = 47
    private let lrclibSignatureTimeout: TimeInterval = 18

    func hasLocalLyrics(for track: TrackSnapshot) -> Bool {
        localLyricsStore.contains(key: track.stableKey)
    }

    private struct MemoryLyricsCacheEntry {
        var result: LyricsResult
        var savedAtMs: Int64
    }

    private struct ProviderVariants {
        var providerId: String
        var karaoke: LyricsResult?
        var synced: LyricsResult?
        var plain: LyricsResult?

        func result(for type: String) -> LyricsResult? {
            switch type {
            case AppSettings.lyricsTypeKaraoke: return karaoke
            case AppSettings.lyricsTypeSynced: return synced
            case AppSettings.lyricsTypePlain: return plain
            default: return nil
            }
        }
    }

    private var cache = BoundedLRUCache<String, MemoryLyricsCacheEntry>(capacity: 350)
    private let localLyricsStore: LocalLyricsStore
    private let diskCache: LyricsDiskCache
    private let syncDataResponseCache: RawResponseDiskCache
    private let defaults: UserDefaults
    private let secureStore: SecureStringStore
    private let showsContributors: Bool
    private var spotifyAccessToken = ""
    private var spotifyTokenSourceKey = ""
    private var spotifyTokenIssuedAtMs: Int64 = 0
    private var spotifyTokenExpiresAtMs: Int64 = 0
    private var syncDataServerCacheBypassUntil: [String: Int64] = [:]
    private var syncDataServerCacheBypassAllUntilMs: Int64 = 0
    // Songs with community sync by provider, read once per fetch. Every song looks itself up in thousands of ISRCs.
    private var openDbProviderMap: (fetchedAtMs: Double, isrcs: [String: Set<String>])?
    private var openDbRefresh: (id: UUID, task: Task<OpenDbRefresh, Error>)?
    // Spotify's answers for as long as it lets them be kept. URLCache would write them to disk with the token.
    private var spotifyAnswers = BoundedLRUCache<String, (expiresAtMs: Int64, body: String)>(capacity: 32)
    // lrc.red word timing: one generation at a time and at most four waiting.
    private static let maxPendingWordSyncs = 4
    private static let wordSyncRetryMs: Int64 = 10 * 60 * 1000
    private static let wordSyncSuccessRetryMs: Int64 = 60 * 60 * 1000
    private var wordSyncJobs: [String: WordSyncJob] = [:]
    private var wordSyncTail: Task<Void, Never>?
    private var pendingWordSyncs = 0
    private var lrcRedRecordIsrcs = BoundedLRUCache<String, String>(capacity: 64)
    // Independent sources looked up beside each other within one lyrics load.
    private static let concurrentLyricsProviderIds: Set<String> = [
        "open-lyrics", LrcRedLyricsProvider.providerId, "lyricsplus", "unison"
    ]
    private static let maxConcurrentProviderLookups = 3
    private var activeSyncDataLoads: [UUID: SyncDataLoadContext] = [:]
    private var lrclibEndpointIdentity: String?

    // Actor-confined, short-lived response reuse. A new lyric load must refresh
    // contributor privacy again, even when the previous load fetched this song.
    private final class SyncDataLoadContext {
        let id = UUID()
        let trackKey: String
        var isrc: String
        var isValid = true
        /// Providers that could not answer. Finding nothing there does not mean that there is nothing.
        var failedProviders: Set<String> = []
        var responses: [SyncDataLoadRequest: SyncDataResult] = [:]
        var acceptedMetadata: Set<SyncDataMetadataFingerprint> = []

        init(trackKey: String, isrc: String) {
            self.trackKey = trackKey
            self.isrc = TrackSnapshot.normalizeIsrc(isrc)
        }
    }

    private struct SyncDataLoadRequest: Hashable {
        var provider: String
        var requestVersion: String
        var metadata: SyncDataMetadataFingerprint
    }

    private struct SyncDataMetadataFingerprint: Hashable {
        var isrc: String
        var title: String
        var artist: String
        var album: String
        var trackId: String
    }

    private func checkSyncDataLoad(_ load: SyncDataLoadContext) throws {
        try Task.checkCancellation()
        guard load.isValid else { throw CancellationError() }
    }

    /// A song for which providers answered that they have no lyrics. A new release often gets its lyrics within
    /// hours, an old song hardly ever does. The answers therefore count for as long as the song is known to be
    /// without lyrics, but at least half an hour and at most a day.
    private struct MissingLyrics {
        var providers: Set<String>
        var isrc: String
        var spotifyTrackId: String
        var artworkURL: URL?
        var sinceMs: Int64
        var askedAtMs: Int64

        func counts(atMs nowMs: Int64) -> Bool {
            let keepMs = min(max(askedAtMs - sinceMs, 30 * 60 * 1000), 24 * 60 * 60 * 1000)
            return (0..<keepMs).contains(nowMs - askedAtMs)
        }
    }

    private var missingLyrics = BoundedLRUCache<String, MissingLyrics>(capacity: 300)

    /// The next lookup of this song asks every provider again.
    func forgetMissingLyrics(_ trackKey: String) {
        missingLyrics.removeValues { key, _ in key.hasPrefix("\(trackKey)|") }
    }

    init() {
        self.init(
            localLyricsStore: LocalLyricsStore(),
            diskCache: LyricsDiskCache(namespace: "base_lyrics", maxEntries: 350, maxAgeMs: Self.lyricsCacheMaxAgeMs),
            syncDataResponseCache: RawResponseDiskCache(namespace: "sync_data_api", maxEntries: 700,
                                                        maxAgeMs: Self.lyricsCacheMaxAgeMs, formatVersion: 2),
            defaults: .standard,
            secureStore: .shared
        )
    }

    /// Other hosts can reuse lookup logic without sharing app persistence.
    /// One that shows no contributors spares the requests that keep their names current.
    init(
        localLyricsStore: LocalLyricsStore,
        diskCache: LyricsDiskCache,
        syncDataResponseCache: RawResponseDiskCache,
        defaults: UserDefaults,
        secureStore: SecureStringStore,
        showsContributors: Bool = true
    ) {
        self.localLyricsStore = localLyricsStore
        self.diskCache = diskCache
        self.syncDataResponseCache = syncDataResponseCache
        self.defaults = defaults
        self.secureStore = secureStore
        self.showsContributors = showsContributors
        lrclibEndpointIdentity = LrclibEndpoint.cacheIdentity(defaults.string(forKey: LrclibEndpoint.settingsKey) ?? "")
#if DEBUG
        if DebugSettingsUIHarness.enabled { return }
#endif
        spotifyAccessToken = secureStore.migratedString(
            forKey: "spotify_token_cache_access_token",
            legacyDefaults: defaults
        ) ?? ""
        spotifyTokenSourceKey = defaults.string(forKey: "spotify_token_cache_source_key") ?? ""
        spotifyTokenIssuedAtMs = Int64(defaults.double(forKey: "spotify_token_cache_issued_at_ms"))
        spotifyTokenExpiresAtMs = Int64(defaults.double(forKey: "spotify_token_cache_expires_at_ms"))
    }

    struct LoadedLyrics: Sendable {
        var trackKey: String
        var result: LyricsResult
        var artworkURL: URL?
        var logs: [String]
        var resolvedIsrc: String
        var resolvedSpotifyTrackId: String
    }

    struct ResolvedSpotifyMetadata: Sendable {
        var trackKey: String
        var isrc: String
        var spotifyTrackId: String
        var artworkURL: URL?
    }

    struct SpotifyCredentialValidation: Sendable {
        var expiresInSeconds: Int64
        var logs: [String]
    }

    struct SpotifyTrackHydration: Sendable {
        var track: TrackSnapshot
        var spotifyArtworkURL: URL?
        var logs: [String]
    }

    private func getMemoryCachedLyrics(_ key: String) -> LyricsResult? {
        guard let entry = cache.value(forKey: key) else { return nil }
        if nowMs() - entry.savedAtMs > Self.lyricsCacheMaxAgeMs {
            cache.removeValue(forKey: key)
            return nil
        }
        guard OpenLyricsProvider.canReuseCachedResult(entry.result), Self.hasCurrentProviderTiming(entry.result),
              Self.hasCurrentSyncTiming(entry.result) else {
            cache.removeValue(forKey: key)
            return nil
        }
        return entry.result
    }

    private func putMemoryCachedLyrics(_ key: String, result: LyricsResult) {
        guard !key.trimmed.isEmpty, !result.lines.isEmpty else { return }
        cache.insert(MemoryLyricsCacheEntry(
            // The live response has already had creator privacy applied by the
            // API. Keep that response intact for this process so a public
            // creator does not immediately turn into "Anonymous" on the next
            // in-memory cache hit. Persistent caches remain redacted below and
            // are rehydrated from the network before their identity is trusted.
            result: result,
            savedAtMs: nowMs()
        ), forKey: key)
    }

    private func storeLyricsCache(_ key: String, result: LyricsResult) throws {
        try Task.checkCancellation()
        putMemoryCachedLyrics(key, result: result)
        try Task.checkCancellation()
        diskCache.put(key, result: result)
    }

    private func markProviderLyricsNormalized(_ result: LyricsResult) -> LyricsResult {
        // Every surface and cache reads this copy. Its lines fold radicals and keep the
        // provider's text for community sync.
        var marked = OpenLyricsProvider.markEntitiesDecoded(in: result).foldingRadicals()
        if marked.providerId == "lrclib", !marked.selectionPolicyKey.hasSuffix(LrcParser.lrclibTextCacheRevision) {
            marked.selectionPolicyKey += LrcParser.lrclibTextCacheRevision
        }
        if !Self.hasCurrentSyncTiming(marked) {
            marked.selectionPolicyKey = Self.syncTimingCacheRevision + marked.selectionPolicyKey
        }
        if !Self.hasCurrentProviderTiming(marked) {
            marked.selectionPolicyKey = Self.providerTimingCacheRevision + marked.selectionPolicyKey
        }
        return marked
    }

    private static let providerTimingCacheRevision = "provider-timing-v2|"

    private static func hasCurrentProviderTiming(_ result: LyricsResult) -> Bool {
        // These providers share the TTML parser. lrc.red also changed automatic selection.
        let affected = ["unison", "open-lyrics", "lrcred"]
        return result.selectionPolicyKey == "manual" || !affected.contains(result.providerId)
            || result.selectionPolicyKey.hasPrefix(providerTimingCacheRevision)
    }

    /// Changes when community sync gives the same lyrics other times, so cached results are timed again.
    private static let syncTimingCacheRevision = "sync-timing-v2|"

    private static func hasCurrentSyncTiming(_ result: LyricsResult) -> Bool {
        result.selectionPolicyKey == "manual" || !result.hasCommunityTiming
            || result.selectionPolicyKey.contains(syncTimingCacheRevision)
    }

    private func reusableDiskCachedLyrics(_ key: String) -> LyricsResult? {
        guard let result = diskCache.get(key) else { return nil }
        // A manual LRCLIB choice is kept, since reloading it would lose the user's selection.
        let lrclibTextIsCurrent = result.providerId != "lrclib" || result.selectionPolicyKey == "manual"
            || result.selectionPolicyKey.hasSuffix(LrcParser.lrclibTextCacheRevision)
        guard OpenLyricsProvider.canReuseCachedResult(result), lrclibTextIsCurrent,
              Self.hasCurrentProviderTiming(result), Self.hasCurrentSyncTiming(result) else {
            diskCache.remove(key)
            return nil
        }
        // An entry saved before radicals were folded reads back like a fresh result.
        return result.foldingRadicals()
    }

    private func privacySafeContributorFallback(_ result: LyricsResult) -> LyricsResult {
        guard !result.contributors.isEmpty else { return result }
        var redacted = result
        redacted.contributors = result.contributors.map { contributor in
            LyricsResult.SyncContributor(
                name: "Anonymous",
                userHash: "",
                profileAvailable: false,
                anonymous: true,
                isPrivate: contributor.isPrivate,
                syncType: contributor.syncType,
                syncPoints: contributor.syncPoints
            )
        }
        return redacted
    }

    private func lyricsForImmediateCachedPresentation(_ result: LyricsResult) -> LyricsResult {
        guard !result.contributors.isEmpty else { return result }
        var presentation = result
        // Timing can be displayed immediately, but cached identity must not be
        // shown until the no-store metadata refresh has confirmed its current
        // privacy state. An empty credit is less misleading than a public user
        // flashing as Anonymous (or a newly-private user flashing as public).
        presentation.contributors = []
        return presentation
    }

    private func cachedLyricsForHost(_ cached: LyricsResult?) -> LyricsResult? {
        showsContributors ? cached : cached.map(lyricsForImmediateCachedPresentation)
    }

    private func canApplyIvLyricsSyncToCachedResult(
        _ result: LyricsResult,
        settings: AppSettings.Snapshot
    ) -> Bool {
        guard !result.lines.isEmpty,
              !result.karaoke,
              let provider = AppSettings.lyricsProviderById(result.providerId),
              settings.enabledLyricsProviderOrder.contains(provider.id) else {
            return false
        }
        return settings.isLyricsTypeEnabled(
            providerId: provider.id,
            type: AppSettings.lyricsTypeKaraoke
        )
    }

    private func shouldRevalidateCachedResult(
        _ result: LyricsResult,
        settings: AppSettings.Snapshot,
        resolvedIsrc: String
    ) -> Bool {
        guard !result.lines.isEmpty else { return false }
        if !result.contributors.isEmpty {
            // Creator visibility can change independently of lyric timing.
            // Revalidate contributor metadata even for a live memory-cache hit
            // so a later privacy change cannot leak through a stale identity.
            return true
        }
        guard result.selectionPolicyKey != "manual" else { return false }
        if canApplyIvLyricsSyncToCachedResult(result, settings: settings) { return true }
        guard settings.preferSyncDataProvider,
              !TrackSnapshot.normalizeIsrc(resolvedIsrc).isEmpty else {
            return false
        }
        guard AppSettings.lyricsProviderById(result.providerId) != nil else { return true }
        return !result.karaoke
    }

    private func preferredIvLyricsSyncProviderId(
        settings: AppSettings.Snapshot,
        availableProviderIds: Set<String>
    ) -> String {
        guard settings.preferSyncDataProvider, !availableProviderIds.isEmpty else { return "" }
        return prioritizedIvLyricsSyncProviderIds(
            settings: settings,
            availableProviderIds: availableProviderIds
        ).first ?? ""
    }

    private func prioritizedIvLyricsSyncProviderIds(
        settings: AppSettings.Snapshot,
        availableProviderIds: Set<String>
    ) -> [String] {
        let eligible = settings.enabledLyricsProviderOrder.filter { providerId in
            guard AppSettings.lyricsProviderById(providerId) != nil else { return false }
            return availableProviderIds.contains(providerId)
                && settings.isLyricsTypeEnabled(
                    providerId: providerId,
                    type: AppSettings.lyricsTypeKaraoke
                )
        }
        guard eligible.contains("lrclib") else { return eligible }
        return ["lrclib"] + eligible.filter { $0 != "lrclib" }
    }

    func loadLyrics(
        track: TrackSnapshot,
        settings: AppSettings.Snapshot,
        spotifyUserAccessToken: String = "",
        onCachedLyricsLoaded: ((LoadedLyrics) async -> Void)? = nil,
        onProviderLoading: ((String) async -> Void)? = nil,
        onSpotifyMetadataResolved: ((ResolvedSpotifyMetadata) async -> Void)? = nil
    ) async throws -> LoadedLyrics {
        updateLrclibEndpoint(settings.lrclibCustomEndpoint)
        let syncDataLoad = SyncDataLoadContext(trackKey: track.stableKey, isrc: track.isrc)
        activeSyncDataLoads[syncDataLoad.id] = syncDataLoad
        defer { activeSyncDataLoads.removeValue(forKey: syncDataLoad.id) }
        try checkSyncDataLoad(syncDataLoad)
        guard track.hasUsableMetadata else {
            return LoadedLyrics(trackKey: "", result: .empty(ui("repo.metadata_waiting", settings: settings)), artworkURL: nil, logs: [], resolvedIsrc: "", resolvedSpotifyTrackId: "")
        }

        var logs: [String] = []
        func log(_ message: String) {
            logs.append(message)
        }
        // LRCLIB is also searched with the names Spotify gives and for the record a community sync names.
        func lrclibSourceFailed() {
            syncDataLoad.failedProviders.insert(lrclibProviderId)
        }

        let key = track.stableKey
        // Only a line result fetched during this load may skip revalidation.
        lrcRedRecordIsrcs.removeValue(forKey: key)
        if let imported = try localLyricsStore.load(key: key, durationMs: track.durationMs) {
            return LoadedLyrics(trackKey: key, result: imported, artworkURL: nil,
                                logs: ["Using imported local lyrics"], resolvedIsrc: track.isrc, resolvedSpotifyTrackId: track.trackId)
        }
        let cacheKey = lyricsCacheKey(trackKey: key, settings: settings)
        var publishedSpotifyMetadataKeys = Set<String>()
        func publishResolvedMetadata(isrc: String, spotifyTrackId: String, artworkURL: URL?) async {
            guard !Task.isCancelled, syncDataLoad.isValid, let onSpotifyMetadataResolved else { return }
            let normalizedIsrc = TrackSnapshot.normalizeIsrc(isrc)
            let safeSpotifyTrackId = spotifyTrackId.trimmed
            guard !normalizedIsrc.isEmpty || !safeSpotifyTrackId.isEmpty || artworkURL != nil else { return }
            let eventKey = "\(normalizedIsrc)|\(safeSpotifyTrackId)|\(artworkURL?.absoluteString ?? "")"
            guard !publishedSpotifyMetadataKeys.contains(eventKey) else { return }
            publishedSpotifyMetadataKeys.insert(eventKey)
            await onSpotifyMetadataResolved(
                ResolvedSpotifyMetadata(
                    trackKey: key,
                    isrc: normalizedIsrc,
                    spotifyTrackId: safeSpotifyTrackId,
                    artworkURL: artworkURL
                )
            )
        }

        var cachedBase: LyricsResult?
        if let cached = cachedLyricsForHost(getMemoryCachedLyrics(cacheKey)) {
            let cachedIsrc = IvLyricsUtilities.firstNonEmpty(cached.isrc, track.isrc)
            if !shouldRevalidateCachedResult(cached, settings: settings, resolvedIsrc: cachedIsrc) {
                log("cache hit: \(track.title) / \(track.artist)")
                return LoadedLyrics(trackKey: key, result: cached, artworkURL: nil, logs: logs, resolvedIsrc: cached.isrc, resolvedSpotifyTrackId: cached.spotifyTrackId)
            }
            cachedBase = cached
            log("cache hit: lyrics served immediately; rechecking OpenDB sync-data priority in background")
            if let onCachedLyricsLoaded {
                await onCachedLyricsLoaded(
                    LoadedLyrics(
                        trackKey: key,
                        result: lyricsForImmediateCachedPresentation(cached),
                        artworkURL: nil,
                        logs: logs,
                        resolvedIsrc: cached.isrc,
                        resolvedSpotifyTrackId: cached.spotifyTrackId
                    )
                )
                try checkSyncDataLoad(syncDataLoad)
                logs.removeAll(keepingCapacity: true)
            }
        }
        if cachedBase == nil, let diskCached = cachedLyricsForHost(reusableDiskCachedLyrics(cacheKey)) {
            try checkSyncDataLoad(syncDataLoad)
            putMemoryCachedLyrics(cacheKey, result: diskCached)
            let cachedIsrc = IvLyricsUtilities.firstNonEmpty(diskCached.isrc, track.isrc)
            if !shouldRevalidateCachedResult(diskCached, settings: settings, resolvedIsrc: cachedIsrc) {
                log("disk cache hit: provider=\(diskCached.providerId) / contributors=\(diskCached.contributors.count)")
                return LoadedLyrics(trackKey: key, result: diskCached, artworkURL: nil, logs: logs, resolvedIsrc: diskCached.isrc, resolvedSpotifyTrackId: diskCached.spotifyTrackId)
            }
            cachedBase = diskCached
            log("lyrics disk cache hit: served immediately; rechecking OpenDB sync-data priority in background")
            if let onCachedLyricsLoaded {
                await onCachedLyricsLoaded(
                    LoadedLyrics(
                        trackKey: key,
                        result: lyricsForImmediateCachedPresentation(diskCached),
                        artworkURL: nil,
                        logs: logs,
                        resolvedIsrc: diskCached.isrc,
                        resolvedSpotifyTrackId: diskCached.spotifyTrackId
                    )
                )
                try checkSyncDataLoad(syncDataLoad)
                logs.removeAll(keepingCapacity: true)
            }
        }
        // The same song can come with other names or another length, which can find what these did not.
        let missingKey = [cacheKey, track.title, track.artist, track.album, String(track.durationMs)].joined(separator: "\n")
        let missing = cachedBase == nil ? missingLyrics.value(forKey: missingKey) : nil
        let withoutLyrics = missing.map { $0.counts(atMs: nowMs()) && (track.isrc.isEmpty || track.isrc == $0.isrc) ? $0.providers : [] } ?? []
        if let missing, !withoutLyrics.isEmpty, withoutLyrics.isSuperset(of: settings.enabledLyricsProviderOrder) {
            log("no lyrics: every provider answered recently")
            await publishResolvedMetadata(isrc: missing.isrc, spotifyTrackId: missing.spotifyTrackId, artworkURL: missing.artworkURL)
            return LoadedLyrics(trackKey: key, result: .empty(ui("repo.lyrics_not_found", settings: settings)), artworkURL: missing.artworkURL,
                                logs: logs, resolvedIsrc: missing.isrc, resolvedSpotifyTrackId: missing.spotifyTrackId)
        }

        log("track: \"\(track.title)\" / \"\(track.artist)\"" + (track.album.isEmpty ? "" : " / album=\"\(track.album)\"") + " / duration=\(track.durationMs)ms" + (track.isrc.isEmpty ? "" : " / player ISRC=\(track.isrc)"))
        let hasCachedIsrc = cachedBase?.isrc.isEmpty == false
        log(hasCachedIsrc
            ? "flow: cached ISRC -> provider quality selection"
            : "flow: Spotify Web API search -> provider quality selection")

        let spotifyMatch: SpotifyTrackMatch?
        if let cachedBase, hasCachedIsrc {
            log("spotify lookup skipped: cached ISRC=\(cachedBase.isrc)" + (cachedBase.spotifyTrackId.isEmpty ? "" : " / trackId=\(cachedBase.spotifyTrackId)"))
            await publishResolvedMetadata(
                isrc: cachedBase.isrc,
                spotifyTrackId: cachedBase.spotifyTrackId,
                artworkURL: nil
            )
            spotifyMatch = nil
        } else {
            spotifyMatch = await fetchSpotifyIsrc(
                track: track,
                settings: settings,
                userAccessToken: spotifyUserAccessToken,
                log: log,
                onFailure: lrclibSourceFailed
            ) { match in
                await publishResolvedMetadata(isrc: match.isrc, spotifyTrackId: match.spotifyId, artworkURL: match.artworkURL)
            }
        }
        try checkSyncDataLoad(syncDataLoad)
        let isrc = IvLyricsUtilities.firstNonEmpty(spotifyMatch?.isrc, track.isrc, cachedBase?.isrc)
        let spotifyTrackId = IvLyricsUtilities.firstNonEmpty(spotifyMatch?.spotifyId, track.trackId, cachedBase?.spotifyTrackId)
        syncDataLoad.isrc = TrackSnapshot.normalizeIsrc(isrc)
        let hasSpotifyIsrc = spotifyMatch?.isrc.isEmpty == false
        let isrcFromCache = !hasSpotifyIsrc && track.isrc.isEmpty && cachedBase?.isrc.isEmpty == false
        let isrcSource = isrc.isEmpty ? "" : (hasSpotifyIsrc ? "Spotify Web API" : (isrcFromCache ? "lyrics cache" : "player metadata"))
        log(isrc.isEmpty ? "isrc: unavailable after Spotify lookup" : "isrc: \(isrc) (\(isrcSource))")
        if !isrc.isEmpty {
            await publishResolvedMetadata(isrc: isrc, spotifyTrackId: spotifyTrackId, artworkURL: spotifyMatch?.artworkURL)
            try checkSyncDataLoad(syncDataLoad)
        }

        if let cached = cachedBase, !cached.contributors.isEmpty {
            let supportsContributorRefresh = !isrc.isEmpty
                && AppSettings.lyricsProviderById(cached.providerId) != nil
            let currentSyncData: SyncDataResult?
            if supportsContributorRefresh {
                currentSyncData = await fetchSyncData(
                    isrc: isrc,
                    providerId: cached.providerId,
                    track: track,
                    spotifyMatch: spotifyMatch,
                    log: log,
                    load: syncDataLoad,
                    forceContributorRefresh: true
                )
                try checkSyncDataLoad(syncDataLoad)
            } else {
                currentSyncData = nil
            }
            if let currentSyncData {
                var hydrated = cached
                hydrated.contributors = currentSyncData.contributors
                hydrated.syncType = currentSyncData.syncType
                hydrated.syncPoints = currentSyncData.syncPoints
                cachedBase = hydrated
                try storeLyricsCache(cacheKey, result: hydrated)
                log("sync-data contributors refreshed for cached lyrics: count=\(currentSyncData.contributors.count)")
            } else {
                let privacySafe = privacySafeContributorFallback(cached)
                cachedBase = privacySafe
                try storeLyricsCache(cacheKey, result: privacySafe)
                log("sync-data contributor refresh failed; privacy-safe anonymous fallback used")
            }
        }

        let syncDataProviders: Set<String>
        if isrc.isEmpty {
            syncDataProviders = []
        } else {
            syncDataProviders = await availableSyncDataProviderIds(isrc: isrc, log: log, onFailure: lrclibSourceFailed)
            try checkSyncDataLoad(syncDataLoad)
        }
        if let cachedBase {
            let preferredSyncProvider = preferredIvLyricsSyncProviderId(
                settings: settings,
                availableProviderIds: syncDataProviders
            )
            let cachedProviderIsPreferred = !preferredSyncProvider.isEmpty
                && cachedBase.providerId == preferredSyncProvider
            if !preferredSyncProvider.isEmpty,
               (!cachedProviderIsPreferred || !cachedBase.karaoke) {
                if cachedProviderIsPreferred,
                   canApplyIvLyricsSyncToCachedResult(cachedBase, settings: settings) {
                    let syncData = await fetchSyncData(
                        isrc: isrc,
                        providerId: preferredSyncProvider,
                        track: track,
                        spotifyMatch: spotifyMatch,
                        log: log,
                        load: syncDataLoad
                    )
                    try checkSyncDataLoad(syncDataLoad)
                    if let applied = applySyncData(
                        syncData,
                        base: cachedBase,
                        providerName: AppSettings.lyricsProviderById(preferredSyncProvider)?.name ?? "LRCLIB",
                        track: track,
                        isrc: isrc,
                        spotifyTrackId: spotifyTrackId,
                        log: log
                    ) {
                        let selected = markProviderLyricsNormalized(
                            applied.withSelection(
                                providerId: preferredSyncProvider,
                                selectionPolicyKey: settings.lyricsProviderPolicySignature
                            )
                        )
                        try storeLyricsCache(cacheKey, result: selected)
                        return LoadedLyrics(trackKey: key, result: selected, artworkURL: spotifyMatch?.artworkURL, logs: logs, resolvedIsrc: isrc, resolvedSpotifyTrackId: spotifyTrackId)
                    }
                    log("cached provider sync-data apply failed; cached lyrics kept")
                    return LoadedLyrics(trackKey: key, result: cachedBase, artworkURL: spotifyMatch?.artworkURL, logs: logs, resolvedIsrc: isrc, resolvedSpotifyTrackId: spotifyTrackId)
                }
                log("cached provider \(cachedBase.providerId.isEmpty ? "unknown" : cachedBase.providerId) replaced by OpenDB sync-data provider \(preferredSyncProvider)")
            } else if canApplyIvLyricsSyncToCachedResult(cachedBase, settings: settings),
                      syncDataProviders.contains(cachedBase.providerId) {
                let syncData = await fetchSyncData(
                    isrc: isrc,
                    providerId: cachedBase.providerId,
                    track: track,
                    spotifyMatch: spotifyMatch,
                    log: log,
                    load: syncDataLoad
                )
                try checkSyncDataLoad(syncDataLoad)
                if let applied = applySyncData(
                    syncData,
                    base: cachedBase,
                    providerName: AppSettings.lyricsProviderById(cachedBase.providerId)?.name ?? "LRCLIB",
                    track: track,
                    isrc: isrc,
                    spotifyTrackId: spotifyTrackId,
                    log: log
                ) {
                    let selected = markProviderLyricsNormalized(
                        applied.withSelection(
                            providerId: cachedBase.providerId,
                            selectionPolicyKey: settings.lyricsProviderPolicySignature
                        )
                    )
                    try storeLyricsCache(cacheKey, result: selected)
                    return LoadedLyrics(trackKey: key, result: selected, artworkURL: spotifyMatch?.artworkURL, logs: logs, resolvedIsrc: isrc, resolvedSpotifyTrackId: spotifyTrackId)
                }
                log("cached provider sync-data unavailable; cached lyrics kept")
                return LoadedLyrics(trackKey: key, result: cachedBase, artworkURL: spotifyMatch?.artworkURL, logs: logs, resolvedIsrc: isrc, resolvedSpotifyTrackId: spotifyTrackId)
            } else {
                log("OpenDB sync-data priority unchanged; cached provider kept: \(cachedBase.providerId.isEmpty ? "unknown" : cachedBase.providerId)")
                return LoadedLyrics(trackKey: key, result: cachedBase, artworkURL: spotifyMatch?.artworkURL, logs: logs, resolvedIsrc: isrc, resolvedSpotifyTrackId: spotifyTrackId)
            }
        }
        var providerOrder = settings.enabledLyricsProviderOrder
        if settings.preferSyncDataProvider, !syncDataProviders.isEmpty {
            let preferred = prioritizedIvLyricsSyncProviderIds(
                settings: settings,
                availableProviderIds: syncDataProviders
            )
            let preferredSet = Set(preferred)
            providerOrder = preferred + providerOrder.filter { !preferredSet.contains($0) }
        }
        log("provider order: \(providerOrder.joined(separator: " -> ")) / sync-data=\(syncDataProviders.sorted()) / policy=\(settings.preferLyricsTypeOverProviderOrder ? "type-first" : "provider-first")")

        var attempts: [String: ProviderVariants] = [:]
        var attempted = Set<String>()
        // Lookups start in the configured order, three at a time; results are still taken in
        // that order, so a faster lower-priority source never replaces a higher one.
        let lookups = ProviderLookupWindow(
            providerIds: providerOrder.filter { Self.concurrentLyricsProviderIds.contains($0) && !withoutLyrics.contains($0) },
            limit: Self.maxConcurrentProviderLookups
        )
        lookups.launch = { [self] providerId in
            Task { [self] () async throws -> ProviderVariants? in
                do {
                    let variants = try await self.loadProviderVariants(
                        providerId: providerId,
                        track: track,
                        spotifyMatch: spotifyMatch,
                        isrc: isrc,
                        spotifyTrackId: spotifyTrackId,
                        syncDataAvailable: syncDataProviders.contains(providerId),
                        settings: settings,
                        log: log,
                        syncDataLoad: syncDataLoad
                    )
                    self.finishProviderLookup(lookups)
                    return variants
                } catch {
                    self.finishProviderLookup(lookups)
                    throw error
                }
            }
        }
        defer { lookups.cancel() }
        lookups.fill()
        func loadOnce(_ providerId: String) async throws -> ProviderVariants? {
            try checkSyncDataLoad(syncDataLoad)
            if attempted.contains(providerId) { return attempts[providerId] }
            attempted.insert(providerId)
            if withoutLyrics.contains(providerId) { return nil }
            if let providerName = AppSettings.lyricsProviderById(providerId)?.name {
                await onProviderLoading?(providerName)
                try checkSyncDataLoad(syncDataLoad)
            }
            do {
                let loaded: ProviderVariants?
                if let lookup = lookups.task(for: providerId) {
                    lookups.fill()
                    loaded = try await withTaskCancellationHandler {
                        try await lookup.value
                    } onCancel: {
                        lookup.cancel()
                    }
                } else {
                    loaded = try await loadProviderVariants(
                        providerId: providerId,
                        track: track,
                        spotifyMatch: spotifyMatch,
                        isrc: isrc,
                        spotifyTrackId: spotifyTrackId,
                        syncDataAvailable: syncDataProviders.contains(providerId),
                        settings: settings,
                        log: log,
                        syncDataLoad: syncDataLoad
                    )
                }
                if let variants = loaded {
                    try checkSyncDataLoad(syncDataLoad)
                    attempts[providerId] = variants
                    return variants
                }
            } catch {
                if isCancellationError(error) || Task.isCancelled {
                    throw CancellationError()
                }
                syncDataLoad.failedProviders.insert(providerId)
                log("provider \(providerId) error: \(error.localizedDescription)")
            }
            return nil
        }

        var selected: LyricsResult?
        var selectedProvider = ""
        var selectedType = ""
        // Generating lrc.red word timing first needs every source checked for karaoke lyrics.
        let wordSyncFallback = settings.automaticWordSyncFallback
        if settings.preferLyricsTypeOverProviderOrder || wordSyncFallback {
            typeSearch: for type in [AppSettings.lyricsTypeKaraoke, AppSettings.lyricsTypeSynced, AppSettings.lyricsTypePlain] {
                if wordSyncFallback, type == AppSettings.lyricsTypeSynced {
                    // No enabled source has karaoke lyrics. Give lrc.red's synced result
                    // priority while its word timing is generated.
                    let providerId = LrcRedLyricsProvider.providerId
                    if settings.isLyricsTypeEnabled(providerId: providerId, type: AppSettings.lyricsTypeSynced),
                       let result = try await loadOnce(providerId)?.synced,
                       result.lines.contains(where: \.isTimed) {
                        selected = result
                        selectedProvider = providerId
                        selectedType = AppSettings.lyricsTypeSynced
                        log("lrc.red word timing will be generated for its synced lyrics")
                        break typeSearch
                    }
                }
                for providerId in providerOrder {
                    guard settings.isLyricsTypeEnabled(providerId: providerId, type: type),
                          canProviderParticipate(
                            providerId: providerId,
                            type: type,
                            syncDataAvailable: syncDataProviders.contains(providerId)
                          ) else { continue }
                    if let result = try await loadOnce(providerId)?.result(for: type), !result.lines.isEmpty {
                        selected = result
                        selectedProvider = providerId
                        selectedType = type
                        break
                    }
                }
                if selected != nil { break }
            }
        } else {
            for providerId in providerOrder {
                let allowedTypes = [
                    AppSettings.lyricsTypeKaraoke,
                    AppSettings.lyricsTypeSynced,
                    AppSettings.lyricsTypePlain
                ].filter { type in
                    settings.isLyricsTypeEnabled(providerId: providerId, type: type)
                        && canProviderParticipate(
                            providerId: providerId,
                            type: type,
                            syncDataAvailable: syncDataProviders.contains(providerId)
                        )
                }
                guard !allowedTypes.isEmpty else { continue }
                guard let variants = try await loadOnce(providerId) else { continue }
                for type in allowedTypes {
                    if let result = variants.result(for: type), !result.lines.isEmpty {
                        selected = result
                        selectedProvider = providerId
                        selectedType = type
                        break
                    }
                }
                if selected != nil { break }
            }
        }

        try checkSyncDataLoad(syncDataLoad)
        if let selected {
            let selectedWithPolicy = markProviderLyricsNormalized(
                selected.withSelection(
                    providerId: selectedProvider,
                    selectionPolicyKey: settings.lyricsProviderPolicySignature
                )
            )
            log("provider selected: \(selectedProvider) / type=\(selectedType) / lines=\(selected.lines.count)")
            try storeLyricsCache(cacheKey, result: selectedWithPolicy)
            return LoadedLyrics(trackKey: key, result: selectedWithPolicy, artworkURL: spotifyMatch?.artworkURL, logs: logs, resolvedIsrc: isrc, resolvedSpotifyTrackId: spotifyTrackId)
        }
        if let cachedBase {
            log("provider refresh failed: keeping cached lyrics")
            return LoadedLyrics(trackKey: key, result: cachedBase, artworkURL: spotifyMatch?.artworkURL, logs: logs, resolvedIsrc: isrc, resolvedSpotifyTrackId: spotifyTrackId)
        }
        let result = LyricsResult.empty(ui("repo.lyrics_not_found", settings: settings))
        let answered = withoutLyrics.union(Set(settings.enabledLyricsProviderOrder).subtracting(syncDataLoad.failedProviders))
        if !syncDataLoad.isrc.isEmpty, !answered.isEmpty {
            let now = nowMs()
            missingLyrics.insert(MissingLyrics(
                providers: answered, isrc: syncDataLoad.isrc, spotifyTrackId: spotifyTrackId, artworkURL: spotifyMatch?.artworkURL,
                sinceMs: missing?.sinceMs ?? now, askedAtMs: withoutLyrics.isEmpty ? now : missing?.askedAtMs ?? now
            ), forKey: missingKey)
        }
        return LoadedLyrics(trackKey: key, result: result, artworkURL: spotifyMatch?.artworkURL, logs: logs, resolvedIsrc: isrc, resolvedSpotifyTrackId: spotifyTrackId)
    }

    func updateLrclibEndpoint(_ endpoint: String) {
        let identity = LrclibEndpoint.cacheIdentity(endpoint)
        guard lrclibEndpointIdentity != identity else { return }
        clearCache()
        lrclibEndpointIdentity = identity
    }

    private func lyricsCacheKey(trackKey: String, settings: AppSettings.Snapshot) -> String {
        "\(trackKey)|\(settings.lyricsProviderPolicySignature)"
    }

    private func availableSyncDataProviderIds(isrc: String, log: (String) -> Void, onFailure: () -> Void = {}) async -> Set<String> {
        let normalizedIsrc = TrackSnapshot.normalizeIsrc(isrc)
        guard !normalizedIsrc.isEmpty else { return [] }
        do {
            guard let providerMap = try await loadOpenDbProviderMap(log: log) else {
                onFailure()
                return []
            }
            return Set(providerMap.keys.filter {
                AppSettings.lyricsProviderById($0) != nil && providerMap[$0]?.contains(normalizedIsrc) == true
            })
        } catch {
            onFailure()
            if isCancellationError(error) {
                return []
            }
            markOpenDbUnavailable()
            log("sync-data opendb provider lookup error: \(error.localizedDescription)")
            return []
        }
    }

    private func canProviderParticipate(providerId: String, type: String, syncDataAvailable: Bool) -> Bool {
        guard let provider = AppSettings.lyricsProviderById(providerId) else { return false }
        switch type {
        case AppSettings.lyricsTypeKaraoke:
            return provider.supportsNativeKaraoke
                || syncDataAvailable
        case AppSettings.lyricsTypeSynced:
            return provider.supportsSynced
        case AppSettings.lyricsTypePlain:
            return provider.supportsPlain
        default:
            return false
        }
    }

    private func loadProviderVariants(
        providerId: String,
        track: TrackSnapshot,
        spotifyMatch: SpotifyTrackMatch?,
        isrc: String,
        spotifyTrackId: String,
        syncDataAvailable: Bool,
        settings: AppSettings.Snapshot,
        log: @escaping (String) -> Void,
        syncDataLoad: SyncDataLoadContext
    ) async throws -> ProviderVariants? {
        log("provider attempt: \(providerId)")
        switch providerId {
        case "open-lyrics":
            guard let outcome = try await OpenLyricsProvider.fetch(track: track, isrc: isrc) else {
                log("open lyrics: no lyrics found")
                return nil
            }
            outcome.logs.forEach(log)
            let detail = "Lyrics via Open Lyrics."
            let variants = ProviderVariants(
                providerId: providerId,
                karaoke: outcome.karaoke.map {
                    lyricsResult(lines: $0, providerName: "Open Lyrics", type: AppSettings.lyricsTypeKaraoke, detail: detail, karaoke: true, isrc: isrc, spotifyTrackId: spotifyTrackId)
                },
                synced: outcome.synced.map {
                    lyricsResult(lines: $0, providerName: "Open Lyrics", type: AppSettings.lyricsTypeSynced, detail: detail, karaoke: false, isrc: isrc, spotifyTrackId: spotifyTrackId)
                },
                plain: outcome.plain.map {
                    lyricsResult(lines: $0, providerName: "Open Lyrics", type: AppSettings.lyricsTypePlain, detail: detail, karaoke: false, isrc: isrc, spotifyTrackId: spotifyTrackId)
                }
            )
            return await applyingRegisteredSyncData(
                to: variants,
                providerId: providerId,
                syncDataAvailable: syncDataAvailable,
                track: track,
                spotifyMatch: spotifyMatch,
                isrc: isrc,
                spotifyTrackId: spotifyTrackId,
                settings: settings,
                log: log,
                syncDataLoad: syncDataLoad
            )

        case "lyricsplus":
            guard let outcome = try await LyricsPlusProvider.fetch(track: track, isrc: isrc) else {
                log("lyricsplus: no lyrics found")
                return nil
            }
            outcome.logs.forEach(log)
            let detail = "Lyrics from LyricsPlus (\(LyricsPlusProvider.projectURL))."
            let variants = ProviderVariants(
                providerId: providerId,
                karaoke: outcome.karaoke.map {
                    lyricsResult(lines: $0, providerName: "LyricsPlus", type: AppSettings.lyricsTypeKaraoke, detail: detail, karaoke: true, isrc: isrc, spotifyTrackId: spotifyTrackId)
                },
                synced: outcome.synced.map {
                    lyricsResult(lines: $0, providerName: "LyricsPlus", type: AppSettings.lyricsTypeSynced, detail: detail, karaoke: false, isrc: isrc, spotifyTrackId: spotifyTrackId)
                },
                plain: outcome.plain.map {
                    lyricsResult(lines: $0, providerName: "LyricsPlus", type: AppSettings.lyricsTypePlain, detail: detail, karaoke: false, isrc: isrc, spotifyTrackId: spotifyTrackId)
                }
            )
            return await applyingRegisteredSyncData(
                to: variants,
                providerId: providerId,
                syncDataAvailable: syncDataAvailable,
                track: track,
                spotifyMatch: spotifyMatch,
                isrc: isrc,
                spotifyTrackId: spotifyTrackId,
                settings: settings,
                log: log,
                syncDataLoad: syncDataLoad
            )

        case "unison":
            let outcome = try await UnisonLyricsProvider.fetch(track: track, isrc: isrc, spotifyTrackId: spotifyTrackId)
            outcome.logs.forEach(log)
            guard let base = outcome.result, !base.lines.isEmpty else { return nil }
            let isSynced = base.lines.contains(where: \.isTimed)
            let variants = ProviderVariants(
                providerId: providerId,
                karaoke: base.karaoke ? base : nil,
                synced: isSynced ? demotedResult(base, type: AppSettings.lyricsTypeSynced) : nil,
                plain: demotedResult(base, type: AppSettings.lyricsTypePlain, lines: outcome.plainLines)
            )
            return await applyingRegisteredSyncData(
                to: variants,
                providerId: providerId,
                syncDataAvailable: syncDataAvailable,
                track: track,
                spotifyMatch: spotifyMatch,
                isrc: isrc,
                spotifyTrackId: spotifyTrackId,
                settings: settings,
                log: log,
                syncDataLoad: syncDataLoad
            )

        case LrcRedLyricsProvider.providerId:
            guard let outcome = try await LrcRedLyricsProvider.fetch(track: track, isrc: isrc) else { return nil }
            outcome.logs.forEach(log)
            if outcome.hasLineTiming && !outcome.karaoke {
                lrcRedRecordIsrcs.insert(outcome.recordIsrc, forKey: track.stableKey)
            } else {
                lrcRedRecordIsrcs.removeValue(forKey: track.stableKey)
            }
            guard !outcome.lines.isEmpty else { return nil }
            let type = outcome.karaoke
                ? AppSettings.lyricsTypeKaraoke
                : (outcome.synced ? AppSettings.lyricsTypeSynced : AppSettings.lyricsTypePlain)
            let base = lyricsResult(
                lines: outcome.lines,
                providerName: "lrc.red",
                type: type,
                detail: LrcRedLyricsProvider.attribution,
                karaoke: outcome.karaoke,
                isrc: isrc,
                spotifyTrackId: spotifyTrackId
            )
            let variants = ProviderVariants(
                providerId: providerId,
                karaoke: outcome.karaoke ? base : nil,
                synced: outcome.hasLineTiming ? demotedResult(base, type: AppSettings.lyricsTypeSynced) : nil,
                plain: demotedResult(base, type: AppSettings.lyricsTypePlain, lines: outcome.plainLines)
            )
            return await applyingRegisteredSyncData(
                to: variants,
                providerId: providerId,
                syncDataAvailable: syncDataAvailable,
                track: track,
                spotifyMatch: spotifyMatch,
                isrc: isrc,
                spotifyTrackId: spotifyTrackId,
                settings: settings,
                log: log,
                syncDataLoad: syncDataLoad
            )

        case "lrclib":
            let syncData = syncDataAvailable
                && settings.isLyricsTypeEnabled(providerId: providerId, type: AppSettings.lyricsTypeKaraoke)
                ? await fetchSyncData(isrc: isrc, providerId: providerId, track: track, spotifyMatch: spotifyMatch, log: log, load: syncDataLoad)
                : nil
            return try await loadLrclibVariants(
                track: track,
                spotifyMatch: spotifyMatch,
                syncData: syncData,
                isrc: isrc,
                spotifyTrackId: spotifyTrackId,
                settings: settings,
                log: log
            )
        default:
            return nil
        }
    }

    private func applyingRegisteredSyncData(
        to variants: ProviderVariants,
        providerId: String,
        syncDataAvailable: Bool,
        track: TrackSnapshot,
        spotifyMatch: SpotifyTrackMatch?,
        isrc: String,
        spotifyTrackId: String,
        settings: AppSettings.Snapshot,
        log: @escaping (String) -> Void,
        syncDataLoad: SyncDataLoadContext
    ) async -> ProviderVariants {
        guard syncDataAvailable,
              settings.isLyricsTypeEnabled(providerId: providerId, type: AppSettings.lyricsTypeKaraoke),
              let provider = AppSettings.lyricsProviderById(providerId) else {
            return variants
        }
        let syncData = await fetchSyncData(
            isrc: isrc,
            providerId: providerId,
            track: track,
            spotifyMatch: spotifyMatch,
            log: log,
            load: syncDataLoad
        )
        let base = variants.synced ?? variants.plain ?? variants.karaoke
        guard let applied = applySyncData(
            syncData,
            base: base,
            providerName: provider.name,
            track: track,
            isrc: isrc,
            spotifyTrackId: spotifyTrackId,
            detail: ui("repo.detail.sync_applied_search", settings: settings),
            currentProvider: providerId,
            log: log
        ) else {
            return variants
        }
        var result = variants
        result.karaoke = applied
        return result
    }

    private func loadLrclibVariants(
        track: TrackSnapshot,
        spotifyMatch: SpotifyTrackMatch?,
        syncData: SyncDataResult?,
        isrc: String,
        spotifyTrackId: String,
        settings: AppSettings.Snapshot,
        log: @escaping (String) -> Void
    ) async throws -> ProviderVariants? {
        // Resolve the saved source once, then share it across both complete host stages.
        let syncDataContext = syncData.map(SyncDataCandidateContext.init)
        guard let candidate = try await findLrclibPlaybackCandidate(
            track: track, spotifyMatch: spotifyMatch, syncData: syncDataContext,
            customEndpoint: settings.lrclibCustomEndpoint, log: log
        ) else {
            log("lrclib: no candidate selected")
            return nil
        }
        let loadedFromSyncSource = candidate.canonicalLrclibId > 0
            && candidate.canonicalLrclibId == syncDataContext?.lrclibId
        log("lrclib selected: \(describeLrclibCandidate(candidate))" + (loadedFromSyncSource ? " / source=sync-data.lrclibId" : " / source=search"))
        if candidate.instrumental, !candidate.hasLyrics { return nil }

        let duration = secondsToMs(candidate.durationSeconds, fallbackDurationMs: track.durationMs)
        var plainLines = LrcParser.parsePlain(candidate.plainLyrics)
        // Shown lines get back the spaces LRCLIB's timed text lost, while sync offsets keep indexing that text.
        let syncedLines = LrcParser.restoreLrclibSpacing(
            LrcParser.parseSynced(candidate.syncedLyrics, durationMs: duration), plain: plainLines
        )
        if plainLines.isEmpty, !syncedLines.isEmpty {
            plainLines = syncedLines.map { demoteLine($0, type: AppSettings.lyricsTypePlain) }
        }
        let detail = ui(
            isrc.isEmpty ? "repo.detail.no_spotify_isrc" : (syncData == nil ? "repo.detail.no_sync_data" : "repo.detail.sync_apply_failed"),
            settings: settings
        )
        var variants = ProviderVariants(
            providerId: "lrclib",
            karaoke: nil,
            synced: syncedLines.isEmpty ? nil : lyricsResult(lines: syncedLines, providerName: "LRCLIB", type: AppSettings.lyricsTypeSynced, detail: detail, karaoke: false, isrc: isrc, spotifyTrackId: spotifyTrackId),
            plain: plainLines.isEmpty ? nil : lyricsResult(lines: plainLines, providerName: "LRCLIB", type: AppSettings.lyricsTypePlain, detail: detail, karaoke: false, isrc: isrc, spotifyTrackId: spotifyTrackId)
        )
        variants.karaoke = applySyncData(
            syncData,
            base: candidate.useSyncedLyrics() ? (variants.synced ?? variants.plain) : (variants.plain ?? variants.synced),
            providerName: "LRCLIB",
            track: track,
            isrc: isrc,
            spotifyTrackId: spotifyTrackId,
            detail: ui(loadedFromSyncSource ? "repo.detail.sync_applied_direct" : "repo.detail.sync_applied_search", settings: settings),
            currentProvider: "lrclib",
            currentLrclibId: candidate.canonicalLrclibId,
            log: log
        )
        return variants.karaoke == nil && variants.synced == nil && variants.plain == nil ? nil : variants
    }

    private func applySyncData(
        _ syncData: SyncDataResult?,
        base: LyricsResult?,
        providerName: String,
        track: TrackSnapshot,
        isrc: String,
        spotifyTrackId: String,
        detail: String? = nil,
        currentProvider: String = "",
        currentLrclibId: Int64 = 0,
        log: (String) -> Void
    ) -> LyricsResult? {
        guard let syncData, let base, !base.lines.isEmpty else { return nil }
        let applied = SyncDataApplier.applyWithDiagnostics(
            baseLyrics: base.lines,
            syncBody: syncData.syncBody,
            track: track,
            currentProvider: currentProvider,
            currentLrclibId: currentLrclibId
        )
        applied.diagnostics.forEach { log("sync-data apply [\(providerName)]: \($0)") }
        guard !applied.lines.isEmpty else { return nil }
        log("sync-data applied [\(providerName)]: lines=\(applied.lines.count) / vocalParts=\(applied.lines.reduce(0) { $0 + $1.vocalParts.count })")
        return LyricsResult(
            lines: applied.lines,
            providerLabel: "ivLyrics sync-data + \(providerName)",
            detail: detail ?? base.detail,
            karaoke: true,
            isrc: isrc,
            spotifyTrackId: spotifyTrackId,
            contributors: syncData.contributors,
            syncType: syncData.syncType,
            syncPoints: syncData.syncPoints
        )
    }

    private func lyricsResult(
        lines: [LyricsLine],
        providerName: String,
        type: String,
        detail: String,
        karaoke: Bool,
        isrc: String,
        spotifyTrackId: String
    ) -> LyricsResult {
        LyricsResult(
            lines: lines,
            providerLabel: "\(providerName) \(type)",
            detail: detail,
            karaoke: karaoke,
            isrc: isrc,
            spotifyTrackId: spotifyTrackId
        )
    }

    private func demotedResult(_ result: LyricsResult, type: String, lines: [LyricsLine]? = nil) -> LyricsResult {
        LyricsResult(
            lines: (lines ?? result.lines).map { demoteLine($0, type: type) },
            providerLabel: result.providerLabel.components(separatedBy: " ").first.map { "\($0) \(type)" } ?? result.providerLabel,
            detail: result.detail,
            karaoke: false,
            isrc: result.isrc,
            spotifyTrackId: result.spotifyTrackId,
            contributors: result.contributors,
            providerId: result.providerId,
            selectionPolicyKey: result.selectionPolicyKey,
            syncType: result.syncType,
            syncPoints: result.syncPoints
        )
    }

    private func demoteLine(_ line: LyricsLine, type: String) -> LyricsLine {
        LyricsLine(
            startTimeMs: type == AppSettings.lyricsTypePlain ? 0 : line.startTimeMs,
            endTimeMs: type == AppSettings.lyricsTypePlain ? 0 : line.endTimeMs,
            text: line.text,
            speaker: line.speaker,
            speakerColor: line.speakerColor,
            speakerFallback: line.speakerFallback
        )
    }

    func clearCache() {
        for load in activeSyncDataLoads.values { load.isValid = false }
        lrcRedRecordIsrcs.removeAll()
        missingLyrics.removeAll()
        cache.removeAll()
        diskCache.clear()
        syncDataResponseCache.clear()
        clearOpenDbCache()
        markSyncDataServerCacheBypass("")
    }

    func clearCacheForTrack(_ trackKey: String) {
        let key = trackKey.trimmed
        guard !key.isEmpty else { return }
        for load in activeSyncDataLoads.values where load.trackKey == key { load.isValid = false }
        lrcRedRecordIsrcs.removeValue(forKey: key)
        forgetMissingLyrics(key)
        cache.keys.filter { $0 == key || $0.hasPrefix("\(key)|provider-policy-") }.forEach { cache.removeValue(forKey: $0) }
        diskCache.remove(key)
        diskCache.removeByKeyPrefix("\(key)|provider-policy-")
    }

    func clearSyncDataCacheForIsrc(_ isrc: String) {
        let prefix = syncDataCacheKeyPrefix(isrc)
        guard !prefix.isEmpty else { return }
        let normalizedIsrc = TrackSnapshot.normalizeIsrc(isrc)
        for load in activeSyncDataLoads.values where load.isrc == normalizedIsrc { load.isValid = false }
        syncDataResponseCache.removeByKeyPrefix(prefix)
        clearOpenDbCache()
        markSyncDataServerCacheBypass(TrackSnapshot.normalizeIsrc(isrc))
    }

    func searchManualLrclib(track: TrackSnapshot?, title: String, artist: String) async throws -> [ManualLrclibCandidate] {
        let queryTitle = IvLyricsUtilities.firstNonEmpty(title, track?.title)
        let queryArtist = IvLyricsUtilities.firstNonEmpty(artist, track?.artist)
        guard !queryTitle.isEmpty else { return [] }
        var logs: [String] = []
        func log(_ message: String) { logs.append(message) }
        var candidates = try await searchManualLrclibCandidates(title: queryTitle, artist: queryArtist, log: log)
        let scoringTrack = manualScoringTrack(track: track, title: queryTitle, artist: queryArtist)
        for candidate in candidates {
            candidate.score = scoringTrack == nil ? 0 : scoreCandidate(track: scoringTrack!, candidate: candidate, hasSyncData: false)
        }
        candidates.sort(by: compareLrclibCandidates)
        return candidates.prefix(14).map { ManualLrclibCandidate(candidate: $0) }
    }

    func loadManualLrclibCandidate(track: TrackSnapshot?, selected: ManualLrclibCandidate, settings: AppSettings.Snapshot) async throws -> LyricsResult {
        var logs: [String] = []
        func log(_ message: String) { logs.append(message) }
        guard selected.id > 0, let candidate = await fetchLrclibCandidateById(selected.id, log: log) else {
            throw NSError(domain: "ivLyrics.LyricsRepository", code: -1, userInfo: [NSLocalizedDescriptionKey: ui("repo.lyrics_not_found", settings: settings)])
        }
        let lineSynced = candidate.useSyncedLyrics()
        let plain = LrcParser.parsePlain(candidate.plainLyrics)
        let duration = secondsToMs(candidate.durationSeconds, fallbackDurationMs: track?.durationMs ?? 0)
        // The user's choice shows folded radicals like any lookup (see LyricRadicals).
        let lines = (lineSynced
            ? LrcParser.restoreLrclibSpacing(LrcParser.parseSynced(candidate.syncedLyrics, durationMs: duration), plain: plain)
            : plain).map { $0.foldingRadicals(keepingSource: true) }
        if lines.isEmpty {
            return LyricsResult.empty(ui(candidate.instrumental ? "repo.instrumental" : "repo.no_renderable_lyrics", settings: settings))
        }
        let result = LyricsResult(
            lines: lines,
            providerLabel: lineSynced ? "LRCLIB synced" : "LRCLIB plain",
            detail: ui("repo.detail.manual_lrclib", settings: settings),
            karaoke: false,
            isrc: IvLyricsUtilities.firstNonEmpty(candidate.isrc, track?.isrc),
            spotifyTrackId: track?.trackId ?? ""
        ).withSelection(providerId: "lrclib", selectionPolicyKey: "manual")
        if let key = track?.stableKey, !key.isEmpty {
            let cacheKey = lyricsCacheKey(trackKey: key, settings: settings)
            putMemoryCachedLyrics(cacheKey, result: result)
            diskCache.put(cacheKey, result: result)
        }
        return result
    }

    private func ui(_ key: String, settings: AppSettings.Snapshot) -> String {
        AppI18n.t(settings.uiLang, key)
    }

    func resolveSpotifyTrack(
        _ rawTrackId: String,
        settings: AppSettings.Snapshot,
        spotifyUserAccessToken: String = ""
    ) async throws -> SpotifyResolvedTrack? {
        let trackId = TrackSnapshot.extractSpotifyTrackId(rawTrackId)
        guard !trackId.isEmpty else { return nil }
        var logs: [String] = []
        func log(_ message: String) { logs.append(message) }
        var token = try await spotifyMetadataAccessToken(
            userAccessToken: spotifyUserAccessToken,
            settings: settings,
            log: log
        )
        guard !token.isEmpty else {
            log("spotify manual metadata: Spotify API credentials unavailable")
            return SpotifyResolvedTrack(spotifyId: trackId, title: "", artist: "", album: "", isrc: "", durationMs: 0, artworkURL: nil, logs: logs)
        }
        let match: SpotifyTrackMatch?
        do {
            match = try await fetchSpotifyTrackById(
                token: token,
                trackId: trackId,
                label: "manual metadata",
                headers: ["Authorization": "Bearer \(token)"],
                requireIsrc: false,
                log: log
            )
        } catch let error as HTTPStatusError where isSpotifyTokenFailure(error) {
            token = try await recoverSpotifyMetadataAccessToken(
                rejectedToken: token,
                userAccessToken: spotifyUserAccessToken,
                settings: settings,
                log: log
            )
            guard !token.isEmpty else {
                return SpotifyResolvedTrack(spotifyId: trackId, title: "", artist: "", album: "", isrc: "", durationMs: 0, artworkURL: nil, logs: logs)
            }
            match = try await fetchSpotifyTrackById(
                token: token,
                trackId: trackId,
                label: "manual metadata after fallback",
                headers: ["Authorization": "Bearer \(token)"],
                requireIsrc: false,
                log: log
            )
        }
        guard let match else {
            return nil
        }
        return SpotifyResolvedTrack(
            spotifyId: match.spotifyId,
            title: match.title,
            artist: match.artist,
            album: match.album,
            isrc: match.isrc,
            durationMs: match.durationMs,
            artworkURL: match.artworkURL,
            logs: logs
        )
    }

    func validateSpotifyCredentials(clientId: String, clientSecret: String, uiLanguage: String) async throws -> SpotifyCredentialValidation {
        var logs: [String] = []
        func log(_ message: String) {
            logs.append(message)
        }
        let credentials = SpotifyCredentials(clientId: clientId, clientSecret: clientSecret)
        guard credentials.configured else {
            invalidateSpotifyToken()
            log(credentials.partial ? "spotify token: Spotify API client id/secret is incomplete" : "spotify token: Spotify API credentials not configured")
            let key = credentials.partial ? "spotify.error.incomplete_credentials" : "spotify.error.credentials_not_configured"
            throw HTTPStatusError(statusCode: 0, message: AppI18n.t(uiLanguage, key))
        }
        let response = try await requestSpotifyClientCredentialsToken(credentials: credentials, log: log)
        guard !response.accessToken.isEmpty else {
            throw HTTPStatusError(statusCode: 0, message: AppI18n.t(uiLanguage, "spotify.error.no_access_token"))
        }
        cacheSpotifyToken(credentials: credentials, response: response, log: log)
        return SpotifyCredentialValidation(expiresInSeconds: response.expiresInSeconds, logs: logs)
    }

    private func findLrclibPlaybackCandidate(
        track: TrackSnapshot, spotifyMatch: SpotifyTrackMatch?, syncData: SyncDataCandidateContext?,
        customEndpoint: String, log: @escaping (String) -> Void
    ) async throws -> LrclibCandidate? {
        var failure: Error?
        for base in LrclibEndpoint.playbackBases(customEndpoint) {
            try Task.checkCancellation()
            let stage = LrclibLookupStage(base: base)
            log("lrclib playback stage: \(stage.isOfficial ? "official" : "custom")")
            do {
                let sourceId = syncData?.hasLrclibSource == true ? (syncData?.lrclibId ?? 0) : 0
                if sourceId > 0,
                   let direct = try await fetchLrclibCandidateById(sourceId, stage: stage, log: log),
                   prepareLrclibPlaybackCandidate(direct, syncData: syncData, stage: stage, track: track, log: log) {
                    return direct
                }
                if let candidate = try await searchBestCandidate(
                    track: track, spotifyMatch: spotifyMatch, syncData: syncData, stage: stage, log: log
                ) { return candidate }
                failure = stage.failure ?? failure
            } catch {
                if isCancellationError(error) || Task.isCancelled { throw CancellationError() }
                log("lrclib playback stage ended: \(stage.isOfficial ? "official" : "custom") / \(error.localizedDescription)")
                if stage.isOfficial { throw error }
                failure = error
            }
        }
        if let incomplete = IncompleteLyricsLookup(failure) { throw incomplete }
        return nil
    }

    /// A mirror's ID is never a new authoring identity. Saved content constraints
    /// must all agree, even when the mirror uses the official source's numeric ID.
    private func prepareLrclibPlaybackCandidate(
        _ candidate: LrclibCandidate, syncData: SyncDataCandidateContext?, stage: LrclibLookupStage,
        track: TrackSnapshot, log: (String) -> Void
    ) -> Bool {
        guard !LrcParser.parseSynced(candidate.syncedLyrics, durationMs: track.durationMs).isEmpty
                || !LrcParser.parsePlain(candidate.plainLyrics).isEmpty else { return false }
        candidate.canonicalLrclibId = stage.isOfficial ? candidate.id : 0
        if !stage.isOfficial, let syncData {
            let fingerprint = syncData.sourceLyricsFingerprint
            let counts = syncData.sourceLineCharCounts.isEmpty ? syncData.lineCharCounts : syncData.sourceLineCharCounts
            let pinnedId = syncData.hasLrclibSource ? syncData.lrclibId : 0
            if pinnedId > 0 && candidate.id != pinnedId && fingerprint.isEmpty {
                log("lrclib custom: character counts cannot validate a different source ID")
                return false
            }
            if pinnedId > 0 && fingerprint.isEmpty && counts.isEmpty {
                guard candidate.id == pinnedId else {
                    log("lrclib custom: rejected legacy pinned ID mismatch")
                    return false
                }
                candidate.canonicalLrclibId = pinnedId
            }
            if !fingerprint.isEmpty || !counts.isEmpty {
                let sources = ([syncData.preferredLyricsSource] + ["synced", "plain"]).filter { !$0.isEmpty }
                guard let matched = sources.first(where: { source in
                    let payload = source == "synced" ? candidate.syncedLyrics : candidate.plainLyrics
                    guard payload?.trimmed.isEmpty == false else { return false }
                    if source == "synced" && LrcParser.parseSynced(payload, durationMs: track.durationMs).isEmpty { return false }
                    let text = candidateComparableText(candidate, preferredSource: source, normalizeParentheticalLines: syncData.shouldNormalizeParentheticalLines)
                    let actualCounts = candidateLineCharCounts(payload, stripTimestamps: source == "synced", normalizeParentheticalLines: syncData.shouldNormalizeParentheticalLines)
                    return (fingerprint.isEmpty || fingerprint == IvLyricsUtilities.lyricsFingerprint(text))
                        && (counts.isEmpty || hasExactLineShape(counts, actualCounts))
                }) else {
                    log("lrclib custom: rejected saved source fingerprint/line-shape mismatch")
                    return false
                }
                candidate.validatedLyricsSource = matched
                // This ID came from trusted ivSync metadata, never from the mirror.
                candidate.canonicalLrclibId = pinnedId
            }
        }
        decorateCandidateForSyncData(candidate, syncData: syncData)
        return true
    }

    private func searchBestCandidate(track: TrackSnapshot, spotifyMatch: SpotifyTrackMatch?, syncData: SyncDataCandidateContext?, stage: LrclibLookupStage, log: @escaping (String) -> Void) async throws -> LrclibCandidate? {
        var candidates: [LrclibCandidate] = []
        let spotifySearchTrack = buildSpotifyLrclibSearchTrack(track: track, spotifyMatch: spotifyMatch, log: log)
        let spotifySearchLabelPrefix = spotifyMatch?.hasEnglishMetadata == true ? "spotify-en" : "spotify"

        if let signatureCandidate = try await fetchLrclibCandidateBySignature(track: track, spotifyMatch: spotifyMatch, stage: stage, log: log),
           prepareLrclibPlaybackCandidate(signatureCandidate, syncData: syncData, stage: stage, track: track, log: log) {
            appendUniqueCandidates(&candidates, [signatureCandidate])
        }
        func selection(final: Bool = false) -> LrclibCandidate? {
            guard let best = rankLrclibPlaybackCandidates(candidates, track: track, spotifySearchTrack: spotifySearchTrack, syncData: syncData, log: log) else { return nil }
            if !final && needsLegacySyncLineShapeMatch(syncData, [best]) { return nil }
            if !final && shouldPreferSyncedLrclibFallback(syncData) && !best.useSyncedLyrics() { return nil }
            return best
        }
        if let best = selection() { return best }

        // Keep host stages sequential: no official lyric request may race a custom query.
        var searches: [([String: String], String)] = [(buildStructuredQuery(track), "structured")]
        if !track.album.isEmpty { searches.append((buildStructuredQuery(track, includeAlbum: false), "no-album")) }
        searches += [(["q": "\(track.title) \(track.artist)"], "q:title+artist"), (["q": track.title], "q:title")]
        if let spotifySearchTrack {
            searches.append((buildStructuredQuery(spotifySearchTrack, includeAlbum: false), "\(spotifySearchLabelPrefix):structured"))
            searches += [(["q": "\(spotifySearchTrack.title) \(spotifySearchTrack.artist)"], "\(spotifySearchLabelPrefix):q:title+artist"),
                         (["q": spotifySearchTrack.title], "\(spotifySearchLabelPrefix):q:title")]
        }
        for (params, label) in searches {
            let matches = try await searchLrclibFallback(params: params, label: label, stage: stage, log: log)
            let accepted = matches.filter { prepareLrclibPlaybackCandidate($0, syncData: syncData, stage: stage, track: track, log: log) }
            appendUniqueCandidates(&candidates, accepted)
            if let best = selection() { return best }
        }
        return selection(final: true)
    }

    private func rankLrclibPlaybackCandidates(_ candidates: [LrclibCandidate], track: TrackSnapshot, spotifySearchTrack: TrackSnapshot?, syncData: SyncDataCandidateContext?, log: (String) -> Void) -> LrclibCandidate? {
        var candidates = candidates
        if candidates.isEmpty { return nil }
        for candidate in candidates {
            decorateCandidateForSyncData(candidate, syncData: syncData)
            candidate.albumMatchScore = 0
            candidate.score = scoreCandidate(track: track, candidate: candidate, hasSyncData: syncData != nil)
            if let spotifySearchTrack {
                candidate.score = max(candidate.score, scoreCandidate(track: spotifySearchTrack, candidate: candidate, hasSyncData: syncData != nil))
            }
        }
        candidates.sort(by: compareLrclibCandidates)
        if let syncData, !syncData.lineCharCounts.isEmpty {
            log("lrclib sync-data exact line-shape candidates=\(countSyncLineExactCandidates(candidates))")
        }
        log("lrclib ranked candidates:")
        for (index, candidate) in candidates.prefix(5).enumerated() {
            log("  #\(index + 1) score=\(fmt(candidate.score)) album=\(fmt(candidate.albumMatchScore)) sourceScore=\(candidate.syncSourceMatchScore) syncLineExact=\(candidate.syncLineExactMatch) preferred=\(candidate.preferredLyricsSource) \(describeLrclibCandidate(candidate))")
        }
        if shouldPreferLegacyExactSyncLineShape(syncData),
           let exact = selectLegacyExactLineShapeCandidate(track: track, candidates: candidates, log: log) {
            return exact
        } else if shouldPreferLegacyExactSyncLineShape(syncData) {
            log("lrclib legacy sync-data: no exact line-shape candidate found; using ranked fallback")
        }

        let best = selectSyncedFallbackCandidate(track: track, spotifySearchTrack: spotifySearchTrack, syncData: syncData, candidates: candidates, best: candidates[0], log: log)
        if best.syncSourceMatchScore <= 0,
           !best.syncLineExactMatch,
           !isReasonableSyncedFallbackMatch(track: track, spotifySearchTrack: spotifySearchTrack, candidate: best) {
            log("lrclib selected: rejected top candidate, artist or duration mismatch: \(describeLrclibCandidate(best))")
            return nil
        }
        if best.score <= 2.2 && best.syncSourceMatchScore <= 0 && !best.syncLineExactMatch {
            log("lrclib selected: rejected top candidate, score below threshold: \(fmt(best.score))")
            return nil
        }
        return best
    }

    func hydrateSpotifyTrackMetadata(
        track: TrackSnapshot,
        settings: AppSettings.Snapshot,
        spotifyUserAccessToken: String = ""
    ) async -> SpotifyTrackHydration {
        var logs: [String] = []
        func log(_ message: String) {
            logs.append(message)
        }
        let trackId = track.trackId
        guard !trackId.isEmpty else {
            log("spotify live metadata: no Spotify track id to hydrate")
            return SpotifyTrackHydration(track: track, spotifyArtworkURL: nil, logs: logs)
        }
        do {
            var token = try await spotifyMetadataAccessToken(
                userAccessToken: spotifyUserAccessToken,
                settings: settings,
                log: log
            )
            guard !token.isEmpty else {
                log("spotify live metadata: token unavailable")
                return SpotifyTrackHydration(track: track, spotifyArtworkURL: nil, logs: logs)
            }
            let match: SpotifyTrackMatch?
            do {
                match = try await fetchSpotifyTrackById(
                    token: token,
                    trackId: trackId,
                    label: "live metadata",
                    headers: ["Authorization": "Bearer \(token)"],
                    requireIsrc: false,
                    log: log
                )
            } catch let error as HTTPStatusError where isSpotifyTokenFailure(error) {
                log("spotify token: rejected by live metadata request (\(error.localizedDescription)), refreshing")
                token = try await recoverSpotifyMetadataAccessToken(
                    rejectedToken: token,
                    userAccessToken: spotifyUserAccessToken,
                    settings: settings,
                    log: log
                )
                guard !token.isEmpty else {
                    log("spotify live metadata: token refresh failed")
                    return SpotifyTrackHydration(track: track, spotifyArtworkURL: nil, logs: logs)
                }
                match = try await fetchSpotifyTrackById(
                    token: token,
                    trackId: trackId,
                    label: "live metadata",
                    headers: ["Authorization": "Bearer \(token)"],
                    requireIsrc: false,
                    log: log
                )
            }
            guard let match else {
                return SpotifyTrackHydration(track: track, spotifyArtworkURL: nil, logs: logs)
            }
            return SpotifyTrackHydration(
                track: hydratedTrack(base: track, match: match),
                spotifyArtworkURL: match.artworkURL,
                logs: logs
            )
        } catch {
            log("spotify live metadata error: \(error.localizedDescription)")
            return SpotifyTrackHydration(track: track, spotifyArtworkURL: nil, logs: logs)
        }
    }

    private func buildSpotifyLrclibSearchTrack(track: TrackSnapshot, spotifyMatch: SpotifyTrackMatch?, log: (String) -> Void) -> TrackSnapshot? {
        guard let spotifyMatch else { return nil }
        let spotifyTitle = IvLyricsUtilities.firstNonEmpty(spotifyMatch.englishTitle, spotifyMatch.title)
        let spotifyArtist = IvLyricsUtilities.firstNonEmpty(spotifyMatch.englishArtist, spotifyMatch.artist)
        let spotifyAlbum = IvLyricsUtilities.firstNonEmpty(spotifyMatch.englishAlbum, spotifyMatch.album)
        guard !spotifyTitle.isEmpty, !spotifyArtist.isEmpty else { return nil }
        if IvLyricsUtilities.sameSearchMetadata(track.title, spotifyTitle)
            && IvLyricsUtilities.sameSearchMetadata(track.artist, spotifyArtist)
            && (spotifyAlbum.isEmpty || IvLyricsUtilities.sameSearchMetadata(track.album, spotifyAlbum)) {
            return nil
        }
        let englishMetadata = spotifyMatch.hasEnglishMetadata
        log("lrclib spotify metadata search enabled / english=\(englishMetadata) / title=\"\(spotifyTitle)\" / artist=\"\(spotifyArtist)\"" + (spotifyAlbum.isEmpty || englishMetadata ? "" : " / album=\"\(spotifyAlbum)\""))
        return TrackSnapshot(
            title: spotifyTitle,
            artist: spotifyArtist,
            album: englishMetadata ? "" : spotifyAlbum,
            packageName: track.packageName,
            mediaId: track.mediaId,
            isrc: IvLyricsUtilities.firstNonEmpty(spotifyMatch.isrc, track.isrc),
            durationMs: spotifyMatch.durationMs > 0 ? spotifyMatch.durationMs : track.durationMs,
            positionMs: track.positionMs,
            lastPositionUpdate: track.lastPositionUpdate,
            lastPositionUpdateUptime: track.lastPositionUpdateUptime,
            playbackSpeed: track.playbackSpeed,
            playing: track.playing,
            artworkURL: track.artworkURL
        )
    }

    private func hydratedTrack(base track: TrackSnapshot, match: SpotifyTrackMatch) -> TrackSnapshot {
        let position = track.positionNow()
        return TrackSnapshot(
            title: IvLyricsUtilities.firstNonEmpty(match.title, track.title),
            artist: IvLyricsUtilities.firstNonEmpty(match.artist, track.artist),
            album: IvLyricsUtilities.firstNonEmpty(match.album, track.album),
            packageName: track.packageName,
            mediaId: track.mediaId,
            isrc: IvLyricsUtilities.firstNonEmpty(match.isrc, track.isrc),
            durationMs: match.durationMs > 0 ? match.durationMs : track.durationMs,
            positionMs: position,
            lastPositionUpdate: Date(),
            playbackSpeed: track.playbackSpeed,
            playing: track.playing,
            artworkURL: match.artworkURL ?? track.artworkURL,
            albumURI: track.albumURI,
            playbackContextURI: track.playbackContextURI
        )
    }

    private func searchManualLrclibCandidates(title: String, artist: String, log: (String) -> Void) async throws -> [LrclibCandidate] {
        var candidates: [LrclibCandidate] = []
        var structured = ["track_name": title]
        if !artist.trimmed.isEmpty {
            structured["artist_name"] = artist.trimmed
        }
        try await appendUniqueCandidates(&candidates, searchLrclib(params: structured, label: "manual:structured", log: log))
        if !artist.trimmed.isEmpty {
            try await appendUniqueCandidates(&candidates, searchLrclib(params: ["q": "\(title) \(artist.trimmed)"], label: "manual:q:title+artist", log: log))
        }
        try await appendUniqueCandidates(&candidates, searchLrclib(params: ["q": title], label: "manual:q:title", log: log))
        return candidates
    }

    private func manualScoringTrack(track: TrackSnapshot?, title: String, artist: String) -> TrackSnapshot? {
        let scoreTitle = IvLyricsUtilities.firstNonEmpty(title, track?.title)
        let scoreArtist = IvLyricsUtilities.firstNonEmpty(artist, track?.artist)
        guard !scoreTitle.isEmpty, !scoreArtist.isEmpty else { return nil }
        return TrackSnapshot(
            title: scoreTitle,
            artist: scoreArtist,
            album: track?.album ?? "",
            packageName: track?.packageName ?? "",
            mediaId: track?.mediaId ?? "",
            isrc: track?.isrc ?? "",
            durationMs: track?.durationMs ?? 0,
            positionMs: track?.positionMs ?? 0,
            lastPositionUpdate: track?.lastPositionUpdate ?? Date(),
            lastPositionUpdateUptime: track?.lastPositionUpdateUptime,
            playbackSpeed: track?.playbackSpeed ?? 1,
            playing: track?.playing ?? false,
            artworkURL: track?.artworkURL
        )
    }

    private func searchLrclib(params: [String: String], label: String, stage: LrclibLookupStage? = nil, log: (String) -> Void) async throws -> [LrclibCandidate] {
        let startedAt = ProcessInfo.processInfo.systemUptime
        log("lrclib search [\(label)]: \(describeParams(params))")
        let body: String
        if let stage {
            body = try await lrclibClient.get(base: stage.base, path: "search", params: params, timeout: stage.timeout(default: networkRequestTimeout))
        } else {
            // Manual/editor searches stay official-only.
            body = try await get("\(lrclibBase)/search?\(IvLyricsUtilities.encodeParams(params))")
        }
        let array = try jsonArray(body)
        let candidates = array.compactMap { item -> LrclibCandidate? in
            guard let object = item as? [String: Any] else { return nil }
            let candidate = LrclibCandidate(json: object)
            return candidate.hasLyrics ? candidate : nil
        }
        log("lrclib search [\(label)]: candidates=\(candidates.count) / elapsed=\(fmt(ProcessInfo.processInfo.systemUptime - startedAt))s")
        return candidates
    }

    private func searchLrclibFallback(params: [String: String], label: String, stage: LrclibLookupStage? = nil, log: (String) -> Void) async throws -> [LrclibCandidate] {
        let startedAt = ProcessInfo.processInfo.systemUptime
        do {
            return try await searchLrclib(params: params, label: label, stage: stage, log: log)
        } catch {
            try stage?.continueAfter(error)
            if isCancellationError(error) {
                throw error
            }
            log("lrclib search [\(label)] failed after \(fmt(ProcessInfo.processInfo.systemUptime - startedAt))s: \(error.localizedDescription); continuing fallback")
            return []
        }
    }

    private func fetchLrclibCandidateBySignature(track: TrackSnapshot, spotifyMatch: SpotifyTrackMatch?, stage: LrclibLookupStage, log: (String) -> Void) async throws -> LrclibCandidate? {
        let title = IvLyricsUtilities.firstNonEmpty(spotifyMatch?.title, track.title)
        let artist = IvLyricsUtilities.firstNonEmpty(spotifyMatch?.artist, track.artist)
        let album = IvLyricsUtilities.firstNonEmpty(spotifyMatch?.album, track.album)
        let spotifyDurationMs = spotifyMatch?.durationMs ?? 0
        let durationMs = spotifyDurationMs > 0 ? spotifyDurationMs : track.durationMs
        guard !title.isEmpty, !artist.isEmpty, !album.isEmpty, durationMs > 0 else {
            log("lrclib signature: skipped, album or duration unavailable")
            return nil
        }

        let params = [
            "track_name": title,
            "artist_name": artist,
            "album_name": album,
            "duration": String(Double(durationMs) / 1000.0)
        ]
        let startedAt = ProcessInfo.processInfo.systemUptime
        log("lrclib signature: \(describeParams(params))")
        do {
            let body = try await lrclibClient.get(base: stage.base, path: "get", params: params,
                                                timeout: stage.timeout(default: lrclibSignatureTimeout))
            let candidate = LrclibCandidate(json: try jsonObject(body))
            guard candidate.hasLyrics else {
                log("lrclib signature: response has no lyrics payload")
                return nil
            }
            log("lrclib signature: matched in \(fmt(ProcessInfo.processInfo.systemUptime - startedAt))s / \(describeLrclibCandidate(candidate))")
            return candidate
        } catch let error as HTTPStatusError where error.statusCode == 404 {
            log("lrclib signature: no exact match after \(fmt(ProcessInfo.processInfo.systemUptime - startedAt))s")
            return nil
        } catch {
            try stage.continueAfter(error)
            if isCancellationError(error) {
                throw error
            }
            log("lrclib signature error after \(fmt(ProcessInfo.processInfo.systemUptime - startedAt))s: \(error.localizedDescription); continuing search")
            return nil
        }
    }

    private func fetchLrclibCandidateById(_ lrclibId: Int64, log: (String) -> Void) async -> LrclibCandidate? {
        // Manual selection is explicitly an official LRCLIB operation.
        try? await fetchLrclibCandidateById(lrclibId, stage: LrclibLookupStage(base: lrclibBase), log: log)
    }

    private func fetchLrclibCandidateById(_ lrclibId: Int64, stage: LrclibLookupStage, log: (String) -> Void) async throws -> LrclibCandidate? {
        guard lrclibId > 0 else { return nil }
        do {
            let body = try await lrclibClient.get(base: stage.base, path: "get/\(lrclibId)", timeout: stage.timeout(default: networkRequestTimeout))
            let candidate = LrclibCandidate(json: try jsonObject(body))
            guard candidate.id == lrclibId || !stage.isOfficial else {
                log("lrclib direct: response ID does not match requested official ID")
                return nil
            }
            if candidate.hasLyrics {
                log("lrclib direct: \(describeLrclibCandidate(candidate))")
                return candidate
            }
            log("lrclib direct: id=\(lrclibId) has no lyrics payload")
            return nil
        } catch {
            try stage.continueAfter(error)
            log("lrclib direct error: id=\(lrclibId) / \(error.localizedDescription)")
            return nil
        }
    }

    private func fetchSyncData(
        isrc: String,
        providerId: String,
        track: TrackSnapshot,
        spotifyMatch: SpotifyTrackMatch?,
        log: (String) -> Void,
        load: SyncDataLoadContext,
        forceContributorRefresh: Bool = false
    ) async -> SyncDataResult? {
        do {
            try checkSyncDataLoad(load)
            let normalizedIsrc = TrackSnapshot.normalizeIsrc(isrc)
            let normalizedProvider = providerId.trimmed.lowercased()
            guard !normalizedIsrc.isEmpty, AppSettings.lyricsProviderById(normalizedProvider) != nil else { return nil }
            let metadata = SyncDataMetadataFingerprint(
                isrc: normalizedIsrc,
                title: IvLyricsUtilities.firstNonEmpty(spotifyMatch?.title, track.title),
                artist: IvLyricsUtilities.firstNonEmpty(spotifyMatch?.artist, track.artist),
                album: IvLyricsUtilities.firstNonEmpty(spotifyMatch?.album, track.album),
                trackId: IvLyricsUtilities.firstNonEmpty(spotifyMatch?.spotifyId, track.trackId)
            )
            let requestKey = SyncDataLoadRequest(provider: normalizedProvider, requestVersion: syncDataRequestVersion, metadata: metadata)
            if let currentResponse = load.responses[requestKey] {
                log("sync-data reused within current lyric load: isrc=\(normalizedIsrc) / provider=\(normalizedProvider)")
                return currentResponse
            }
            let cacheKey = syncDataCacheKey(isrc, providerId: normalizedProvider)
            let cachedResponse = syncDataResponseCache.get(cacheKey)
            let cachedIdentityRedacted = cachedResponse.contains("\"identityRedacted\":true")
            if !forceContributorRefresh, !cachedResponse.isEmpty, !cachedIdentityRedacted {
                log("sync-data cache hit: isrc=\(normalizedIsrc)")
                return try parseSyncDataResponse(
                    cachedResponse,
                    expectedProvider: normalizedProvider,
                    log: log,
                    fromCache: true
                )
            }
            if forceContributorRefresh || cachedIdentityRedacted {
                log("sync-data timing cache hit; refreshing contributor privacy metadata")
            }

            let bypassServerCache = shouldBypassSyncDataServerCache(normalizedIsrc)
            if !forceContributorRefresh, !cachedIdentityRedacted {
                if bypassServerCache {
                    if await isOpenDbUnavailable(log: log) {
                        log("sync-data opendb: unavailable after cache clear, skip direct sync-data request")
                        return nil
                    }
                } else {
                    guard await shouldRequestSyncDataFromOpenDb(isrc: normalizedIsrc, provider: normalizedProvider, log: log) else {
                        return nil
                    }
                }
            }

            try checkSyncDataLoad(load)
            var params: [String: String] = [
                "isrc": normalizedIsrc,
                "provider": normalizedProvider,
                "request-version": syncDataRequestVersion,
                "format": "6",
                "title": metadata.title,
                "artist": metadata.artist,
                "album": metadata.album
            ]
            if !load.acceptedMetadata.contains(metadata) {
                params["metadata"] = "1"
                params["metadata_ack"] = "1"
            }
            if bypassServerCache {
                params["bypassCache"] = "1"
            }
            let trackId = metadata.trackId
            if !trackId.isEmpty {
                params["trackId"] = trackId
            }
            log("sync-data request: \(describeParams(params))")
            let headers = syncDataHeaders()
            log("sync-data headers: Origin=\(headers["Origin"] ?? "")")
            var metadataAccepted = false
            let response = try await get("\(syncDataBase)?\(IvLyricsUtilities.encodeParams(params))", headers: headers, onSyncMetadataAccepted: {
                metadataAccepted = true
            })
            let result = try parseSyncDataResponse(
                response,
                expectedProvider: normalizedProvider,
                log: log,
                fromCache: false
            )
            try checkSyncDataLoad(load)
            if metadataAccepted, params["metadata"] == "1" {
                load.acceptedMetadata.insert(metadata)
            }
            if let result {
                // Reuse a successful live payload, not a metadata-write ACK.
                // Failures/absence/disk results never suppress a later attempt.
                load.responses[requestKey] = result
            }
            if !cacheKey.isEmpty,
               let persistentResponse = redactedSyncDataResponseForPersistence(response) {
                syncDataResponseCache.put(cacheKey, body: persistentResponse)
            }
            return result
        } catch {
            load.failedProviders.insert(providerId)
            if isCancellationError(error) {
                return nil
            }
            log("sync-data error: \(error.localizedDescription)")
            return nil
        }
    }

    private func shouldRequestSyncDataFromOpenDb(isrc: String, provider: String, log: (String) -> Void) async -> Bool {
        let normalizedIsrc = TrackSnapshot.normalizeIsrc(isrc)
        let normalizedProvider = provider.trimmed.lowercased()
        guard !normalizedIsrc.isEmpty, !normalizedProvider.isEmpty else { return false }
        do {
            guard let providerMap = try await loadOpenDbProviderMap(log: log) else {
                log("sync-data opendb: unavailable, skip direct sync-data request")
                return false
            }
            let exists = providerMap[normalizedProvider]?.contains(normalizedIsrc) == true
            if !exists {
                log("sync-data opendb: not listed, skip direct sync-data request / provider=\(normalizedProvider) / isrc=\(normalizedIsrc)")
            }
            return exists
        } catch {
            if !isCancellationError(error) { markOpenDbUnavailable() }
            log("sync-data opendb error: \(error.localizedDescription)")
            return false
        }
    }

    private func isOpenDbUnavailable(log: (String) -> Void) async -> Bool {
        do {
            return try await loadOpenDbProviderMap(log: log) == nil
        } catch {
            if !isCancellationError(error) { markOpenDbUnavailable() }
            log("sync-data opendb error: \(error.localizedDescription)")
            return true
        }
    }

    private struct OpenDbRefresh: Sendable {
        var providerMap: [String: Set<String>]
        var logs: [String]
    }

    private func loadOpenDbProviderMap(log: (String) -> Void) async throws -> [String: Set<String>]? {
        let now = nowMs()
        let unavailableUntil = Int64(defaults.double(forKey: "sync_data_opendb_unavailable_until_ms"))
        if unavailableUntil > now {
            return nil
        }
        if OpenDBRefreshPolicy.isFresh(nowMs: now, fetchedAtMs: Int64(defaults.double(forKey: "sync_data_opendb_fetched_at_ms"))),
           let providerMap = storedOpenDbProviderMap() {
            return providerMap
        }
        // The current and the next song ask together, and a skipped song must not throw the download away.
        let refresh: Task<OpenDbRefresh, Error>
        if let openDbRefresh {
            refresh = openDbRefresh.task
        } else {
            let id = UUID()
            refresh = Task { try await refreshOpenDb(id: id, now: now) }
            openDbRefresh = (id, refresh)
        }
        let refreshed = try await refresh.value
        refreshed.logs.forEach(log)
        return refreshed.providerMap
    }

    private func storedOpenDbProviderMap() -> [String: Set<String>]? {
        let fetchedAtMs = defaults.double(forKey: "sync_data_opendb_fetched_at_ms")
        if let openDbProviderMap, openDbProviderMap.fetchedAtMs == fetchedAtMs { return openDbProviderMap.isrcs }
        guard let stored = defaults.string(forKey: "sync_data_opendb_provider_map"), !stored.isEmpty,
              let object = try? jsonObject(stored) else { return nil }
        // The ISRCs were normalized before they were stored.
        let isrcs = Dictionary(object.map { ($0.key.trimmed.lowercased(), Set($0.value as? [String] ?? [])) },
                               uniquingKeysWith: { $0.union($1) })
        openDbProviderMap = (fetchedAtMs, isrcs)
        return isrcs
    }

    private func refreshOpenDb(id: UUID, now: Int64) async throws -> OpenDbRefresh {
        defer { if openDbRefresh?.id == id { openDbRefresh = nil } }
        var logs = ["sync-data opendb manifest request"]
        do {
            let manifest = try jsonObject(try await get("\(openDbRoot)/data/manifest.json"))
            let signature = openDbManifestSignature(manifest)
            if !signature.isEmpty,
               signature == (defaults.string(forKey: "sync_data_opendb_manifest_signature") ?? ""),
               let providerMap = storedOpenDbProviderMap() {
                defaults.set(Double(now), forKey: "sync_data_opendb_fetched_at_ms")
                defaults.set(0.0, forKey: "sync_data_opendb_unavailable_until_ms")
                openDbProviderMap?.fetchedAtMs = Double(now)
                logs.append("sync-data opendb manifest unchanged: cached provider map reused")
                return OpenDbRefresh(providerMap: providerMap, logs: logs)
            }

            let refreshed = try await refreshOpenDbProviderMap(manifest: manifest) { logs.append($0) }
            // Clearing the cache meanwhile leaves this answer to the songs that wait for it.
            if openDbRefresh?.id == id,
               let data = try? JSONSerialization.data(withJSONObject: refreshed.mapValues { $0.sorted() }),
               let raw = String(data: data, encoding: .utf8) {
                openDbProviderMap = (Double(now), refreshed)
                defaults.set(raw, forKey: "sync_data_opendb_provider_map")
                defaults.set(Double(now), forKey: "sync_data_opendb_fetched_at_ms")
                defaults.set(signature, forKey: "sync_data_opendb_manifest_signature")
                defaults.set(stringValue((manifest["base"] as? [String: Any])?["date"]), forKey: "sync_data_opendb_base_date")
                defaults.set(0.0, forKey: "sync_data_opendb_unavailable_until_ms")
            }
            return OpenDbRefresh(providerMap: refreshed, logs: logs)
        } catch {
            if openDbRefresh?.id == id, !isCancellationError(error) {
                defaults.set(Double(now + openDbUnavailableRetryMs), forKey: "sync_data_opendb_unavailable_until_ms")
            }
            throw error
        }
    }

    private func openDbManifestSignature(_ manifest: [String: Any]) -> String {
        let deltas = (manifest["deltas"] as? [[String: Any]]) ?? []
        let base = manifest["base"] as? [String: Any]
        let current = manifest["current"] as? [String: Any]
        let signatureObject: [String: Any] = [
            "schema": (manifest["schema"] as? NSNumber)?.intValue ?? 0,
            "base": IvLyricsUtilities.firstNonEmpty(stringValue(base?["sha256"]), stringValue(base?["url"])),
            "deltas": deltas.map {
                IvLyricsUtilities.firstNonEmpty(stringValue($0["sha256"]), stringValue($0["url"]), stringValue($0["date"]))
            },
            "current": IvLyricsUtilities.firstNonEmpty(
                stringValue(current?["sha256"]),
                stringValue(current?["updatedAt"]),
                stringValue(current?["url"])
            )
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: signatureObject, options: [.sortedKeys]),
              let signature = String(data: data, encoding: .utf8) else {
            return ""
        }
        return signature
    }

    private func refreshOpenDbProviderMap(manifest: [String: Any], log: (String) -> Void) async throws -> [String: Set<String>] {
        var providerMap: [String: Set<String>] = [:]
        if let base = manifest["base"] as? [String: Any] {
            try await mergeOpenDbProviderFile(providerMap: &providerMap, entry: base, delta: false)
        }
        if let deltas = manifest["deltas"] as? [[String: Any]] {
            for delta in deltas {
                try await mergeOpenDbProviderFile(providerMap: &providerMap, entry: delta, delta: true)
            }
        }
        if let current = manifest["current"] as? [String: Any] {
            try await mergeOpenDbProviderFile(providerMap: &providerMap, entry: current, delta: true, keep: false)
        }
        log("sync-data opendb refreshed: lrclib=\(providerMap[lrclibProviderId]?.count ?? 0)")
        return providerMap
    }

    private func mergeOpenDbProviderFile(providerMap: inout [String: Set<String>], entry: [String: Any], delta: Bool, keep: Bool = true) async throws {
        let url = resolveOpenDbUrl(stringValue(entry["url"]))
        guard !url.isEmpty else { return }
        // The base and the finished days never change under their hash; only the current day is new every time.
        let hash = stringValue(entry["sha256"]).lowercased()
        let storageKey = "opendb-file|\(hash)"
        var body = keep && !hash.isEmpty ? syncDataResponseCache.get(storageKey) : ""
        if body.isEmpty {
            body = try await get(url)
            if keep, IvLyricsUtilities.sha256(body) == hash { syncDataResponseCache.put(storageKey, body: body) }
        }
        let file = try jsonObject(body)
        if delta {
            mergeOpenDbProviderObject(providerMap: &providerMap, source: file["add"] as? [String: Any], add: true)
            mergeOpenDbProviderObject(providerMap: &providerMap, source: file["remove"] as? [String: Any], add: false)
        } else {
            mergeOpenDbProviderObject(providerMap: &providerMap, source: file["items"] as? [String: Any], add: true)
        }
    }

    private func mergeOpenDbProviderObject(providerMap: inout [String: Set<String>], source: [String: Any]?, add: Bool) {
        guard let source else { return }
        for (rawProvider, rawEntries) in source {
            let provider = rawProvider.trimmed.lowercased()
            let entries = rawEntries as? [String] ?? []
            var target = providerMap[provider] ?? []
            for entry in entries {
                let normalizedIsrc = TrackSnapshot.normalizeIsrc(entry)
                guard !normalizedIsrc.isEmpty else { continue }
                if add {
                    target.insert(normalizedIsrc)
                } else {
                    target.remove(normalizedIsrc)
                }
            }
            providerMap[provider] = target
        }
    }

    private func resolveOpenDbUrl(_ relativeUrl: String) -> String {
        let value = relativeUrl.trimmed
        if value.isEmpty { return "" }
        if value.hasPrefix("http://") || value.hasPrefix("https://") { return value }
        if value.hasPrefix("/") { return openDbOrigin + value }
        return "\(openDbRoot)/\(value)"
    }

    private func clearOpenDbCache() {
        openDbProviderMap = nil
        openDbRefresh = nil
        defaults.removeObject(forKey: "sync_data_opendb_provider_map")
        defaults.removeObject(forKey: "sync_data_opendb_fetched_at_ms")
        defaults.removeObject(forKey: "sync_data_opendb_manifest_signature")
        defaults.removeObject(forKey: "sync_data_opendb_base_date")
        defaults.removeObject(forKey: "sync_data_opendb_unavailable_until_ms")
    }

    private func markSyncDataServerCacheBypass(_ normalizedIsrc: String) {
        let expiresAt = nowMs() + syncDataServerCacheBypassMs
        let key = normalizedIsrc.trimmed
        if key.isEmpty {
            syncDataServerCacheBypassAllUntilMs = expiresAt
            syncDataServerCacheBypassUntil.removeAll()
            return
        }
        syncDataServerCacheBypassUntil[key] = expiresAt
    }

    private func shouldBypassSyncDataServerCache(_ normalizedIsrc: String) -> Bool {
        let now = nowMs()
        if syncDataServerCacheBypassAllUntilMs > now {
            return true
        }
        if syncDataServerCacheBypassAllUntilMs > 0 {
            syncDataServerCacheBypassAllUntilMs = 0
        }

        let key = normalizedIsrc.trimmed
        guard !key.isEmpty, let expiresAt = syncDataServerCacheBypassUntil[key] else {
            return false
        }
        if expiresAt <= now {
            syncDataServerCacheBypassUntil.removeValue(forKey: key)
            return false
        }
        return true
    }

    private func markOpenDbUnavailable() {
        defaults.set(Double(nowMs() + openDbUnavailableRetryMs), forKey: "sync_data_opendb_unavailable_until_ms")
    }

    private func parseSyncDataResponse(
        _ response: String,
        expectedProvider: String,
        log: (String) -> Void,
        fromCache: Bool
    ) throws -> SyncDataResult? {
        let prefix = fromCache ? "sync-data cached response" : "sync-data response"
        let root = try jsonObject(response)
        guard let data = root["data"] as? [String: Any] else {
            log("\(prefix): no data")
            return nil
        }
        let normalizedExpectedProvider = expectedProvider.trimmed.lowercased()
        let responseProvider = stringValue(data["provider"], fallback: normalizedExpectedProvider).trimmed.lowercased()
        guard responseProvider == normalizedExpectedProvider else {
            log("\(prefix): provider mismatch / expected=\(normalizedExpectedProvider) / actual=\(responseProvider)")
            return nil
        }
        if let syncData = data["syncData"] as? [String: Any] {
            let body = syncBodyWithDurationFallback(syncBody: syncData, wrapper: data)
            let result = SyncDataResult(
                syncBody: body,
                provider: responseProvider,
                contributors: parseSyncContributors(data: data, syncData: syncData),
                syncType: stringValue(data["syncType"], fallback: "unknown"),
                syncPoints: max(0, (data["syncPoints"] as? NSNumber)?.intValue ?? Int(stringValue(data["syncPoints"])) ?? 0)
            )
            log("\(prefix): provider=\(result.provider) / lines=\(result.lineCharCounts.count) / lrclibId=\(result.lrclibId) / contributors=\(result.contributors.count)\(syncDurationSuffix(result.syncBody))")
            return result
        }
        if data["lines"] is [[String: Any]] {
            let body = syncBodyWithDurationFallback(syncBody: data, wrapper: data)
            let result = SyncDataResult(
                syncBody: body,
                provider: responseProvider,
                contributors: parseSyncContributors(data: data, syncData: data),
                syncType: stringValue(data["syncType"], fallback: "unknown"),
                syncPoints: max(0, (data["syncPoints"] as? NSNumber)?.intValue ?? Int(stringValue(data["syncPoints"])) ?? 0)
            )
            log("\(prefix): legacy body / provider=\(result.provider) / lines=\(result.lineCharCounts.count) / lrclibId=\(result.lrclibId) / contributors=\(result.contributors.count)\(syncDurationSuffix(result.syncBody))")
            return result
        }
        log("\(prefix): data without lines")
        return nil
    }

    private func syncBodyWithDurationFallback(syncBody: [String: Any], wrapper: [String: Any]) -> [String: Any] {
        let durationMs = SyncDataApplier.normalizeDurationMs(syncBody["trackDurationMs"], wrapper["trackDurationMs"], syncBody["durationMs"], wrapper["durationMs"], syncBody["duration_ms"], wrapper["duration_ms"])
        if durationMs <= 0 || SyncDataApplier.normalizeDurationMs(syncBody["trackDurationMs"]) > 0 {
            return syncBody
        }
        var copy = syncBody
        copy["trackDurationMs"] = durationMs
        return copy
    }

    private func syncDurationSuffix(_ syncBody: [String: Any]) -> String {
        let durationMs = SyncDataApplier.normalizeDurationMs(syncBody["trackDurationMs"], syncBody["durationMs"], syncBody["duration_ms"])
        return durationMs <= 0 ? "" : " / durationMs=\(durationMs)"
    }

    private func fetchSpotifyIsrc(
        track: TrackSnapshot,
        settings: AppSettings.Snapshot,
        userAccessToken: String,
        log: (String) -> Void,
        onFailure: () -> Void,
        onResolved: ((SpotifyTrackMatch) async -> Void)? = nil
    ) async -> SpotifyTrackMatch? {
        guard !track.title.trimmed.isEmpty, !track.artist.trimmed.isEmpty else {
            log("spotify search: missing title or artist metadata")
            return nil
        }
        do {
            var token = try await spotifyMetadataAccessToken(
                userAccessToken: userAccessToken,
                settings: settings,
                log: log
            )
            guard !token.isEmpty else {
                // Without a client ID there is no token to wait for.
                if !settings.spotifyClientId.trimmed.isEmpty { onFailure() }
                log("spotify token: unavailable; configure Spotify API client id/secret in settings")
                return nil
            }

            if !track.trackId.isEmpty {
                do {
                    if var direct = try await fetchSpotifyTrackById(token: token, trackId: track.trackId, log: log), !direct.isrc.isEmpty {
                        if isSpotifyDurationCompatible(track: track, match: direct) {
                            await onResolved?(direct)
                            direct = await attachSpotifyEnglishMetadata(token: token, match: direct, log: log, onFailure: onFailure)
                            log("spotify selected ISRC: direct track metadata \(describeSpotifyMatch(direct))")
                            return direct
                        }
                        log("spotify track: direct metadata skipped by duration, \(spotifyDurationNote(track: track, match: direct)) \(describeSpotifyMatch(direct))")
                    }
                } catch let error as HTTPStatusError where isSpotifyTokenFailure(error) {
                    log("spotify token: rejected by direct track request (\(error.localizedDescription)), refreshing")
                    token = try await recoverSpotifyMetadataAccessToken(
                        rejectedToken: token,
                        userAccessToken: userAccessToken,
                        settings: settings,
                        log: log
                    )
                    if !token.isEmpty,
                       var direct = try await fetchSpotifyTrackById(token: token, trackId: track.trackId, log: log),
                       !direct.isrc.isEmpty {
                        if isSpotifyDurationCompatible(track: track, match: direct) {
                            await onResolved?(direct)
                            direct = await attachSpotifyEnglishMetadata(token: token, match: direct, log: log, onFailure: onFailure)
                            log("spotify selected ISRC: direct track metadata after refresh \(describeSpotifyMatch(direct))")
                            return direct
                        }
                        log("spotify track: direct metadata after refresh skipped by duration, \(spotifyDurationNote(track: track, match: direct)) \(describeSpotifyMatch(direct))")
                    }
                }
            }

            var matches: [SpotifyTrackMatch]
            do {
                matches = try await searchSpotifyCandidates(track: track, token: token, log: log)
            } catch let error as HTTPStatusError where isSpotifyTokenFailure(error) {
                log("spotify token: rejected by Spotify API (\(error.localizedDescription)), refreshing")
                token = try await recoverSpotifyMetadataAccessToken(
                    rejectedToken: token,
                    userAccessToken: userAccessToken,
                    settings: settings,
                    log: log
                )
                guard !token.isEmpty else {
                    onFailure()
                    log("spotify token: refresh failed")
                    return nil
                }
                matches = try await searchSpotifyCandidates(track: track, token: token, log: log)
            }
            guard !matches.isEmpty else {
                log("spotify search: no candidates with ISRC")
                return nil
            }
            guard let selected = selectSpotifyMatchByApiOrder(track: track, matches: matches, log: log) else {
                return nil
            }
            await onResolved?(selected)
            return await attachSpotifyEnglishMetadata(token: token, match: selected, log: log, onFailure: onFailure)
        } catch {
            onFailure()
            log("spotify search error: \(error.localizedDescription)")
            return nil
        }
    }

    private func fetchSpotifyTrackById(token: String, trackId: String, log: (String) -> Void) async throws -> SpotifyTrackMatch? {
        try await fetchSpotifyTrackById(token: token, trackId: trackId, label: "direct metadata", headers: ["Authorization": "Bearer \(token)"], requireIsrc: true, log: log)
    }

    private func fetchSpotifyTrackById(token: String, trackId: String, label: String, headers: [String: String], requireIsrc: Bool, log: (String) -> Void) async throws -> SpotifyTrackMatch? {
        guard !trackId.trimmed.isEmpty else { return nil }
        log("spotify track: \(label) lookup id=\(trackId)")
        let response = try await get("\(spotifyTrackBase)\(IvLyricsUtilities.urlEncode(trackId.trimmed))", headers: headers)
        let match = SpotifyTrackMatch(json: try jsonObject(response), requireIsrc: requireIsrc)
        if let match {
            log("spotify track: \(label) ready \(describeSpotifyMatch(match))")
        } else {
            log("spotify track: no usable \(label)")
        }
        return match
    }

    private func attachSpotifyEnglishMetadata(token: String, match: SpotifyTrackMatch, log: (String) -> Void, onFailure: () -> Void) async -> SpotifyTrackMatch {
        guard !match.spotifyId.isEmpty, !token.trimmed.isEmpty else { return match }
        do {
            let headers = ["Authorization": "Bearer \(token)", "Accept-Language": spotifyEnglishAcceptLanguage]
            guard let english = try await fetchSpotifyTrackById(token: token, trackId: match.spotifyId, label: "english metadata", headers: headers, requireIsrc: false, log: log),
                  !english.title.isEmpty, !english.artist.isEmpty else {
                return match
            }
            let merged = match.withEnglishMetadata(english)
            if merged.hasEnglishMetadata {
                log("spotify english metadata: title=\"\(merged.englishTitle)\" / artist=\"\(merged.englishArtist)\"")
            } else {
                log("spotify english metadata: same as selected metadata")
            }
            return merged
        } catch {
            // LRCLIB is also searched with the English title.
            onFailure()
            log("spotify english metadata error: \(error.localizedDescription)")
            return match
        }
    }

    private func searchSpotifyCandidates(track: TrackSnapshot, token: String, log: (String) -> Void) async throws -> [SpotifyTrackMatch] {
        var matches: [SpotifyTrackMatch] = []
        matches.append(contentsOf: try await searchSpotifyTracks(token: token, query: "\(track.title) \(track.artist)", label: "plain", log: log))
        matches.append(contentsOf: try await searchSpotifyTracks(token: token, query: buildSpotifyFieldQuery(track), label: "field", log: log))
        var ordered: [String: SpotifyTrackMatch] = [:]
        var keys: [String] = []
        for match in matches {
            let key = match.spotifyId.isEmpty ? "\(match.isrc)|\(match.title)|\(match.artist)|\(match.durationMs)" : match.spotifyId
            guard !key.trimmed.isEmpty, ordered[key] == nil else { continue }
            ordered[key] = match
            keys.append(key)
        }
        return keys.compactMap { ordered[$0] }
    }

    private func searchSpotifyTracks(token: String, query: String, label: String, log: (String) -> Void) async throws -> [SpotifyTrackMatch] {
        let params = ["q": query, "type": "track", "limit": "10"]
        log("spotify search [\(label)]: q=\(query)")
        let response = try await get("\(spotifySearchBase)?\(IvLyricsUtilities.encodeParams(params))", headers: ["Authorization": "Bearer \(token)"])
        let root = try jsonObject(response)
        let items = ((root["tracks"] as? [String: Any])?["items"] as? [[String: Any]]) ?? []
        let matches = items.compactMap { SpotifyTrackMatch(json: $0, requireIsrc: true) }
        log("spotify search [\(label)]: candidates=\(matches.count)")
        return matches
    }

    private func selectSpotifyMatchByApiOrder(track: TrackSnapshot, matches: [SpotifyTrackMatch], log: (String) -> Void) -> SpotifyTrackMatch? {
        log("spotify ordered candidates:")
        for (index, match) in matches.prefix(8).enumerated() {
            log("  #\(index + 1) \(spotifyDurationNote(track: track, match: match)) \(describeSpotifyMatch(match))")
        }
        for (index, match) in matches.enumerated() where isSpotifyDurationCompatible(track: track, match: match) {
            log("spotify selected ISRC: \(match.isrc) / responseOrder=\(index + 1) / trackId=\(match.spotifyId)")
            return match
        }
        log("spotify selected ISRC: rejected all candidates by duration mismatch")
        return nil
    }

    private func getSpotifyAccessToken(forceRefresh: Bool, settings: AppSettings.Snapshot, log: (String) -> Void) async throws -> String {
        let credentials = SpotifyCredentials(clientId: settings.spotifyClientId, clientSecret: settings.spotifyClientSecret)
        guard credentials.configured else {
            invalidateSpotifyToken()
            log(credentials.partial ? "spotify token: Spotify API client id/secret is incomplete" : "spotify token: Spotify API credentials not configured")
            return ""
        }
        let tokenSourceKey = credentials.sourceKey
        let now = nowMs()
        if !forceRefresh, isSpotifyTokenUsable(now: now, tokenSourceKey: tokenSourceKey) {
            log("spotify token: cached token reused (\(credentials.sourceLabel))")
            return spotifyAccessToken
        }
        if forceRefresh {
            log("spotify token: forced refresh")
        } else if !spotifyAccessToken.isEmpty, tokenSourceKey != spotifyTokenSourceKey {
            log("spotify token: cached token source changed, refreshing")
        } else if !spotifyAccessToken.isEmpty {
            log("spotify token: cached token expired, refreshing")
        }
        do {
            let response = try await requestSpotifyClientCredentialsToken(credentials: credentials, log: log)
            guard !response.accessToken.isEmpty else { return "" }
            cacheSpotifyToken(credentials: credentials, response: response, log: log)
            return spotifyAccessToken
        } catch {
            invalidateSpotifyToken()
            log("spotify token: refresh error (\(credentials.sourceLabel)): \(error.localizedDescription)")
            return ""
        }
    }

    private func spotifyMetadataAccessToken(
        userAccessToken: String,
        settings: AppSettings.Snapshot,
        log: (String) -> Void
    ) async throws -> String {
        let userToken = userAccessToken.trimmed
        if !userToken.isEmpty {
            log("spotify token: user OAuth token reused for metadata")
            return userToken
        }
        return try await getSpotifyAccessToken(forceRefresh: false, settings: settings, log: log)
    }

    private func recoverSpotifyMetadataAccessToken(
        rejectedToken: String,
        userAccessToken: String,
        settings: AppSettings.Snapshot,
        log: (String) -> Void
    ) async throws -> String {
        let userToken = userAccessToken.trimmed
        if !userToken.isEmpty, rejectedToken == userToken {
            log("spotify token: user OAuth token rejected; trying optional Client Secret fallback")
            return try await getSpotifyAccessToken(forceRefresh: false, settings: settings, log: log)
        }
        invalidateSpotifyToken()
        return try await getSpotifyAccessToken(forceRefresh: true, settings: settings, log: log)
    }

    private func requestSpotifyClientCredentialsToken(credentials: SpotifyCredentials, log: (String) -> Void) async throws -> SpotifyTokenResponse {
        log("spotify token: requesting with Spotify API credentials")
        let basic = Data("\(credentials.clientId):\(credentials.clientSecret)".utf8).base64EncodedString()
        let response = try await postForm(spotifyAccountsTokenEndpoint, params: ["grant_type": "client_credentials"], headers: ["Authorization": "Basic \(basic)"])
        let root = try jsonObject(response)
        return SpotifyTokenResponse(accessToken: extractSpotifyToken(root), expiresInSeconds: max(60, int64Value(root["expires_in"], fallback: int64Value(root["expiresIn"], fallback: 3600))))
    }

    private func cacheSpotifyToken(credentials: SpotifyCredentials, response: SpotifyTokenResponse, log: (String) -> Void) {
        let issuedAtMs = nowMs()
        let providerTtlMs = max(60, response.expiresInSeconds) * 1000
        let effectiveTtlMs = min(providerTtlMs, spotifyTokenMaxAgeMs)
        spotifyAccessToken = response.accessToken
        spotifyTokenSourceKey = credentials.sourceKey
        spotifyTokenIssuedAtMs = issuedAtMs
        spotifyTokenExpiresAtMs = issuedAtMs + effectiveTtlMs
        persistSpotifyToken()
        log("spotify token: refreshed and saved (\(credentials.sourceLabel)), ttl=\(Int((Double(effectiveTtlMs) / 1000.0).rounded()))s")
    }

    private func isSpotifyTokenUsable(now: Int64, tokenSourceKey: String) -> Bool {
        guard !spotifyAccessToken.isEmpty, tokenSourceKey == spotifyTokenSourceKey else { return false }
        guard spotifyTokenIssuedAtMs > 0, now - spotifyTokenIssuedAtMs < spotifyTokenMaxAgeMs else { return false }
        return spotifyTokenExpiresAtMs > now + spotifyTokenRefreshGraceMs
    }

    private func persistSpotifyToken() {
        if secureStore.set(spotifyAccessToken, forKey: "spotify_token_cache_access_token") {
            defaults.removeObject(forKey: "spotify_token_cache_access_token")
        }
        defaults.set(spotifyTokenSourceKey, forKey: "spotify_token_cache_source_key")
        defaults.set(Double(spotifyTokenIssuedAtMs), forKey: "spotify_token_cache_issued_at_ms")
        defaults.set(Double(spotifyTokenExpiresAtMs), forKey: "spotify_token_cache_expires_at_ms")
    }

    private func invalidateSpotifyToken() {
        spotifyAccessToken = ""
        spotifyTokenSourceKey = ""
        spotifyTokenIssuedAtMs = 0
        spotifyTokenExpiresAtMs = 0
        secureStore.remove(forKey: "spotify_token_cache_access_token")
        defaults.removeObject(forKey: "spotify_token_cache_access_token")
        defaults.removeObject(forKey: "spotify_token_cache_source_key")
        defaults.removeObject(forKey: "spotify_token_cache_issued_at_ms")
        defaults.removeObject(forKey: "spotify_token_cache_expires_at_ms")
    }

    private func isSpotifyTokenFailure(_ error: HTTPStatusError) -> Bool {
        SpotifyMetadataTokenRecoveryPolicy.shouldRecover(statusCode: error.statusCode)
    }

    private func scoreCandidate(track: TrackSnapshot, candidate: LrclibCandidate, hasSyncData: Bool) -> Double {
        let titleScore = IvLyricsUtilities.titleScore(track.title, candidate.trackName)
        let artistScore = IvLyricsUtilities.bestArtistScore(track.artist, candidate.artistName)
        let albumScore = IvLyricsUtilities.albumScore(track.album, candidate.albumName)
        let durationScore = IvLyricsUtilities.durationScore(expectedDurationMs: track.durationMs, candidateDurationSeconds: candidate.durationSeconds, tolerance: durationToleranceSeconds)
        let lyricsScore = candidate.useSyncedLyrics() ? 0.8 : (candidate.plainLyrics?.trimmed.isEmpty == false ? 0.25 : 0)
        candidate.albumMatchScore = max(candidate.albumMatchScore, albumScore)
        var score = titleScore * 4.0 + artistScore * 3.0 + albumScore * 1.25 + durationScore * 2.0 + lyricsScore
        if track.durationMs > 0, candidate.durationSeconds > 0 {
            let diff = abs(Double(track.durationMs) / 1000.0 - candidate.durationSeconds)
            if diff > durationToleranceSeconds {
                score -= min(2.5, (diff - durationToleranceSeconds) / 15.0)
            }
        }
        if hasSyncData, candidate.syncLineExactMatch {
            score += 2.5
        }
        return score
    }

    private func decorateCandidateForSyncData(_ candidate: LrclibCandidate, syncData: SyncDataCandidateContext?) {
        candidate.preferredLyricsSource = candidate.validatedLyricsSource
        candidate.syncLineExactMatch = false
        candidate.exactSyncedLineMatch = false
        candidate.exactPlainLineMatch = false
        candidate.syncSourceMatchScore = 0
        candidate.syncSourceIdMatch = false
        candidate.syncSourceTextMatch = false
        candidate.syncSourceLineCountMatch = false
        candidate.hasOriginalLyricsScript = false
        guard let syncData else { return }

        let syncLineCounts = syncData.lineCharCounts
        let normalizeParentheticalLines = syncData.shouldNormalizeParentheticalLines
        let syncedLineCharCounts = candidateLineCharCounts(
            candidate.syncedLyrics,
            stripTimestamps: true,
            normalizeParentheticalLines: normalizeParentheticalLines
        )
        let plainLineCharCounts = candidateLineCharCounts(
            candidate.plainLyrics,
            stripTimestamps: false,
            normalizeParentheticalLines: normalizeParentheticalLines
        )
        candidate.exactSyncedLineMatch = hasExactLineShape(syncLineCounts, syncedLineCharCounts)
        candidate.exactPlainLineMatch = hasExactLineShape(syncLineCounts, plainLineCharCounts)
        candidate.syncLineExactMatch = candidate.exactSyncedLineMatch || candidate.exactPlainLineMatch
        candidate.preferredLyricsSource = IvLyricsUtilities.firstNonEmpty(candidate.validatedLyricsSource,
            candidate.exactSyncedLineMatch ? "synced" : (candidate.exactPlainLineMatch ? "plain" : syncData.preferredLyricsSource))
        let initialPreferredSource = candidate.preferredLyricsSource
        let initialCandidateText = candidateComparableText(candidate, preferredSource: initialPreferredSource, normalizeParentheticalLines: normalizeParentheticalLines)
        candidate.hasOriginalLyricsScript = IvLyricsUtilities.hasOriginalLyricsScript(initialCandidateText)

        guard syncData.hasLrclibSource else { return }
        let sourceId = syncData.lrclibId
        candidate.syncSourceIdMatch = sourceId > 0 && candidate.canonicalLrclibId == sourceId
        let sourceLineCounts = syncData.sourceLineCharCounts
        let sourceSyncedLineMatch = hasExactLineShape(sourceLineCounts, syncedLineCharCounts)
        let sourcePlainLineMatch = hasExactLineShape(sourceLineCounts, plainLineCharCounts)
        if candidate.preferredLyricsSource.isEmpty {
            candidate.preferredLyricsSource = sourceSyncedLineMatch ? "synced" : (sourcePlainLineMatch ? "plain" : syncData.preferredLyricsSource)
        }

        let preferredSource = IvLyricsUtilities.firstNonEmpty(candidate.preferredLyricsSource, syncData.preferredLyricsSource)
        let candidateText = preferredSource == initialPreferredSource
            ? initialCandidateText
            : candidateComparableText(candidate, preferredSource: preferredSource, normalizeParentheticalLines: normalizeParentheticalLines)
        let sourceFingerprint = syncData.sourceLyricsFingerprint
        candidate.syncSourceTextMatch = !sourceFingerprint.isEmpty && sourceFingerprint == IvLyricsUtilities.lyricsFingerprint(candidateText)
        candidate.syncSourceLineCountMatch = hasExactLineShape(sourceLineCounts, IvLyricsUtilities.lineCharCounts(IvLyricsUtilities.comparableLyricsLines(candidateText, stripTimestamps: false)))

        if candidate.syncSourceIdMatch {
            candidate.syncSourceMatchScore = 100
        } else if candidate.syncSourceTextMatch {
            candidate.syncSourceMatchScore = 90
        } else if candidate.syncSourceLineCountMatch {
            candidate.syncSourceMatchScore = 60
        }
    }

    private func candidateLineCharCounts(_ text: String?, stripTimestamps: Bool, normalizeParentheticalLines: Bool) -> [Int] {
        guard let text, !text.isEmpty else { return [] }
        return IvLyricsUtilities.lineCharCounts(IvLyricsUtilities.comparableLyricsLines(text, stripTimestamps: stripTimestamps, normalizeParentheticalLines: normalizeParentheticalLines))
    }

    private func candidateComparableText(_ candidate: LrclibCandidate, preferredSource: String, normalizeParentheticalLines: Bool) -> String {
        let useSynced = preferredSource == "synced"
            ? candidate.syncedLyrics != nil
            : (preferredSource != "plain" && candidate.plainLyrics == nil && candidate.syncedLyrics != nil)
        let text = useSynced ? IvLyricsUtilities.stripLrcTimestamps(candidate.syncedLyrics) : IvLyricsUtilities.firstNonEmpty(candidate.plainLyrics, IvLyricsUtilities.stripLrcTimestamps(candidate.syncedLyrics))
        return IvLyricsUtilities.joinLinesForFingerprint(IvLyricsUtilities.comparableLyricsLines(text, stripTimestamps: false, normalizeParentheticalLines: normalizeParentheticalLines))
    }

    private func hasExactLineShape(_ expectedCounts: [Int], _ actualCounts: [Int]) -> Bool {
        !expectedCounts.isEmpty && expectedCounts == actualCounts
    }

    private func needsLegacySyncLineShapeMatch(_ syncData: SyncDataCandidateContext?, _ candidates: [LrclibCandidate]) -> Bool {
        shouldPreferLegacyExactSyncLineShape(syncData) && !hasSyncLineExactCandidate(candidates, syncData: syncData)
    }

    private func shouldPreferLegacyExactSyncLineShape(_ syncData: SyncDataCandidateContext?) -> Bool {
        guard let syncData else { return false }
        return !syncData.lineCharCounts.isEmpty && syncData.lrclibId <= 0 && syncData.sourceLineCharCounts.isEmpty
    }

    private func hasSyncLineExactCandidate(_ candidates: [LrclibCandidate], syncData: SyncDataCandidateContext?) -> Bool {
        guard let syncData else { return false }
        for candidate in candidates {
            decorateCandidateForSyncData(candidate, syncData: syncData)
            if candidate.syncLineExactMatch { return true }
        }
        return false
    }

    private func countSyncLineExactCandidates(_ candidates: [LrclibCandidate]) -> Int {
        candidates.filter(\.syncLineExactMatch).count
    }

    private func selectLegacyExactLineShapeCandidate(track: TrackSnapshot, candidates: [LrclibCandidate], log: (String) -> Void) -> LrclibCandidate? {
        let exact = candidates.filter(\.syncLineExactMatch)
        guard !exact.isEmpty else { return nil }
        let selected = exact.sorted { left, right in compareLegacyExactLineShapeCandidates(track: track, left: left, right: right) }.first!
        log("lrclib legacy sync-data: selected exact line-shape candidate / group=\(legacyExactLineShapeGroup(selected)) / withinDuration=\(isWithinDurationTolerance(track: track, candidate: selected)) / \(describeLrclibCandidate(selected))")
        return selected
    }

    private func compareLegacyExactLineShapeCandidates(track: TrackSnapshot, left: LrclibCandidate, right: LrclibCandidate) -> Bool {
        let groupLeft = legacyExactLineShapeGroup(left)
        let groupRight = legacyExactLineShapeGroup(right)
        if groupLeft != groupRight { return groupLeft > groupRight }
        let leftWithin = isWithinDurationTolerance(track: track, candidate: left)
        let rightWithin = isWithinDurationTolerance(track: track, candidate: right)
        if leftWithin != rightWithin { return leftWithin && !rightWithin }
        let leftDiff = durationDiffSeconds(track: track, candidate: left)
        let rightDiff = durationDiffSeconds(track: track, candidate: right)
        if leftDiff != rightDiff { return leftDiff < rightDiff }
        return compareLrclibCandidates(left, right)
    }

    private func legacyExactLineShapeGroup(_ candidate: LrclibCandidate) -> Int {
        if candidate.hasOriginalLyricsScript && candidate.exactSyncedLineMatch { return 4 }
        if candidate.hasOriginalLyricsScript && candidate.exactPlainLineMatch { return 3 }
        if candidate.exactSyncedLineMatch { return 2 }
        return candidate.exactPlainLineMatch ? 1 : 0
    }

    private func selectSyncedFallbackCandidate(track: TrackSnapshot, spotifySearchTrack: TrackSnapshot?, syncData: SyncDataCandidateContext?, candidates: [LrclibCandidate], best: LrclibCandidate, log: (String) -> Void) -> LrclibCandidate {
        guard shouldPreferSyncedLrclibFallback(syncData), !best.useSyncedLyrics() else { return best }
        if hasSyncedLyricsPayload(best), isReasonableSyncedFallbackMatch(track: track, spotifySearchTrack: spotifySearchTrack, candidate: best) {
            best.preferredLyricsSource = "synced"
            log("lrclib synced fallback: using synced lyrics from top candidate / score=\(fmt(best.score)) / \(describeLrclibCandidate(best))")
            return best
        }
        let floor = best.score - syncedFallbackScoreWindow
        for candidate in candidates where candidate !== best && hasSyncedLyricsPayload(candidate) {
            if candidate.score + 0.0001 < floor { continue }
            if !isReasonableSyncedFallbackMatch(track: track, spotifySearchTrack: spotifySearchTrack, candidate: candidate) { continue }
            if !passesLrclibSelectionThreshold(candidate) { continue }
            candidate.preferredLyricsSource = "synced"
            log("lrclib synced fallback: selected synced candidate within score window / bestPlainScore=\(fmt(best.score)) / syncedScore=\(fmt(candidate.score)) / window=\(fmt(syncedFallbackScoreWindow)) / \(describeLrclibCandidate(candidate))")
            return candidate
        }
        return best
    }

    private func shouldPreferSyncedLrclibFallback(_ syncData: SyncDataCandidateContext?) -> Bool {
        syncData == nil || (syncData!.lrclibId <= 0 && syncData!.lineCharCounts.isEmpty)
    }

    private func passesLrclibSelectionThreshold(_ candidate: LrclibCandidate) -> Bool {
        candidate.score > 2.2 || candidate.syncSourceMatchScore > 0 || candidate.syncLineExactMatch
    }

    private func hasSyncedLyricsPayload(_ candidate: LrclibCandidate) -> Bool {
        candidate.syncedLyrics?.trimmed.isEmpty == false
    }

    private func isReasonableSyncedFallbackMatch(track: TrackSnapshot, spotifySearchTrack: TrackSnapshot?, candidate: LrclibCandidate) -> Bool {
        if !candidate.isrc.isEmpty {
            if candidate.isrc == track.isrc { return true }
            if let spotifySearchTrack, candidate.isrc == spotifySearchTrack.isrc { return true }
        }
        return isReasonableSyncedFallbackMatch(track: track, candidate: candidate)
            || (spotifySearchTrack.map { isReasonableSyncedFallbackMatch(track: $0, candidate: candidate) } ?? false)
    }

    private func isReasonableSyncedFallbackMatch(track: TrackSnapshot, candidate: LrclibCandidate) -> Bool {
        let title = IvLyricsUtilities.titleScore(track.title, candidate.trackName)
        let artist = IvLyricsUtilities.bestArtistScore(track.artist, candidate.artistName)
        let durationOk = track.durationMs <= 0 || candidate.durationSeconds <= 0 || isWithinDurationTolerance(track: track, candidate: candidate)
        return title >= syncedFallbackMinTitleScore && artist >= syncedFallbackMinArtistScore && durationOk
    }

    private func isWithinDurationTolerance(track: TrackSnapshot, candidate: LrclibCandidate) -> Bool {
        durationDiffSeconds(track: track, candidate: candidate) <= durationToleranceSeconds
    }

    private func durationDiffSeconds(track: TrackSnapshot, candidate: LrclibCandidate) -> Double {
        if track.durationMs <= 0 || candidate.durationSeconds <= 0 { return Double.greatestFiniteMagnitude }
        return abs(Double(track.durationMs) / 1000.0 - candidate.durationSeconds)
    }

    private func appendUniqueCandidates(_ target: inout [LrclibCandidate], _ next: [LrclibCandidate]) {
        for candidate in next where !containsCandidate(target, candidate) {
            target.append(candidate)
        }
    }

    private func containsCandidate(_ candidates: [LrclibCandidate], _ candidate: LrclibCandidate) -> Bool {
        for existing in candidates {
            if existing.id > 0 && candidate.id > 0 && existing.id == candidate.id {
                return true
            }
            if existing.id <= 0 || candidate.id <= 0 {
                let existingKey = lrclibCandidateKey(existing)
                let nextKey = lrclibCandidateKey(candidate)
                if !existingKey.isEmpty && existingKey == nextKey {
                    return true
                }
            }
        }
        return false
    }

    private func lrclibCandidateKey(_ candidate: LrclibCandidate) -> String {
        "\(candidate.trackName)\n\(candidate.artistName)\n\(candidate.albumName)".lowercased().trimmed
    }

    private func compareLrclibCandidates(_ left: LrclibCandidate, _ right: LrclibCandidate) -> Bool {
        if left.syncSourceMatchScore != right.syncSourceMatchScore { return left.syncSourceMatchScore > right.syncSourceMatchScore }
        if left.syncLineExactMatch != right.syncLineExactMatch { return left.syncLineExactMatch && !right.syncLineExactMatch }
        if left.exactSyncedLineMatch != right.exactSyncedLineMatch { return left.exactSyncedLineMatch && !right.exactSyncedLineMatch }
        return left.score > right.score
    }

    private func buildStructuredQuery(_ track: TrackSnapshot, includeAlbum: Bool = true) -> [String: String] {
        var params = ["track_name": track.title, "artist_name": track.artist]
        if includeAlbum, !track.album.isEmpty {
            params["album_name"] = track.album
        }
        return params
    }

    private func buildSpotifyFieldQuery(_ track: TrackSnapshot) -> String {
        var builder = "track:\(spotifySearchValue(track.title)) artist:\(spotifySearchValue(track.artist))"
        if !track.album.isEmpty {
            builder += " album:\(spotifySearchValue(track.album))"
        }
        return builder
    }

    private func spotifySearchValue(_ value: String) -> String {
        let normalized = value.trimmed.replacingOccurrences(of: "\"", with: "")
        return normalized.contains(" ") ? "\"\(normalized)\"" : normalized
    }

    private func isSpotifyDurationCompatible(track: TrackSnapshot, match: SpotifyTrackMatch) -> Bool {
        track.durationMs <= 0 || match.durationMs <= 0 || spotifyDurationDiffSeconds(track: track, match: match) <= durationToleranceSeconds
    }

    private func spotifyDurationNote(track: TrackSnapshot, match: SpotifyTrackMatch) -> String {
        guard track.durationMs > 0, match.durationMs > 0 else { return "duration=unchecked" }
        let diff = spotifyDurationDiffSeconds(track: track, match: match)
        return "\(diff <= durationToleranceSeconds ? "duration=ok" : "duration=skip") diff=\(fmt(diff))s"
    }

    private func spotifyDurationDiffSeconds(track: TrackSnapshot, match: SpotifyTrackMatch) -> Double {
        abs(Double(track.durationMs - match.durationMs) / 1000.0)
    }

    private func syncDataCacheKey(_ isrc: String, providerId: String) -> String {
        let normalized = TrackSnapshot.normalizeIsrc(isrc)
        let provider = providerId.trimmed.lowercased()
        return normalized.isEmpty || provider.isEmpty ? "" : "\(syncDataCacheSchema)|isrc:\(normalized)|provider:\(provider)"
    }

    private func syncDataCacheKeyPrefix(_ isrc: String) -> String {
        let normalized = TrackSnapshot.normalizeIsrc(isrc)
        return normalized.isEmpty ? "" : "\(syncDataCacheSchema)|isrc:\(normalized)|provider:"
    }

    private func syncDataHeaders() -> [String: String] {
        [
            "Origin": syncDataSpotifyOrigin,
            "Referer": syncDataSpotifyReferer,
            "X-ivLyrics-Client": "ios",
            "Cache-Control": "no-cache, no-store, must-revalidate",
            "Pragma": "no-cache"
        ]
    }

    private func get(_ url: String, headers: [String: String] = [:], timeoutInterval: TimeInterval? = nil, onSyncMetadataAccepted: (() -> Void)? = nil) async throws -> String {
        guard let parsed = URL(string: url) else { throw URLError(.badURL) }
        var request = URLRequest(url: parsed, timeoutInterval: timeoutInterval ?? networkRequestTimeout)
        request.httpMethod = "GET"
        if headers["Cache-Control"]?.contains("no-cache") == true {
            request.cachePolicy = .reloadIgnoringLocalCacheData
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("ivLyrics-iOS/0.1", forHTTPHeaderField: "User-Agent")
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        let answerKey = headers["Authorization"] == nil ? "" : url + "|" + (headers["Accept-Language"] ?? "")
        if !answerKey.isEmpty {
            if let answer = spotifyAnswers.value(forKey: answerKey), answer.expiresAtMs > nowMs() { return answer.body }
            request.keepOutOfURLCache()
        }
        let (data, response) = try await URLSession.shared.ivLyricsData(for: request)
        if response.value(forHTTPHeaderField: "X-Sync-Metadata-Accepted") == "1",
           response.value(forHTTPHeaderField: "X-Cache")?.uppercased() != "HIT" {
            onSyncMetadataAccepted?()
        }
        let body = String(data: data, encoding: .utf8) ?? ""
        let freshMs = answerKey.isEmpty ? 0 : Self.freshnessMs(response)
        if freshMs > 0 { spotifyAnswers.insert((nowMs() + freshMs, body), forKey: answerKey) }
        return body
    }

    /// How long a response may be used again, by its Cache-Control and Age.
    private static func freshnessMs(_ response: HTTPURLResponse) -> Int64 {
        let control = (response.value(forHTTPHeaderField: "Cache-Control") ?? "").lowercased()
        guard !control.contains("no-store"), !control.contains("no-cache"),
              let maxAge = control.range(of: #"max-age=\d{1,9}"#, options: .regularExpression).flatMap({ Int64(control[$0].dropFirst(8)) }) else { return 0 }
        return max(0, maxAge - (Int64(response.value(forHTTPHeaderField: "Age") ?? "") ?? 0)) * 1_000
    }

    private func isCancellationError(_ error: Error) -> Bool {
        if error is CancellationError {
            return true
        }
        return (error as? URLError)?.code == .cancelled
    }

    private func postForm(_ url: String, params: [String: String], headers: [String: String]) async throws -> String {
        guard let parsed = URL(string: url) else { throw URLError(.badURL) }
        var request = URLRequest(url: parsed, timeoutInterval: networkRequestTimeout)
        request.httpMethod = "POST"
        let body = IvLyricsUtilities.encodeParams(params).data(using: .utf8) ?? Data()
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue("ivLyrics-iOS/0.1", forHTTPHeaderField: "User-Agent")
        request.setValue(String(body.count), forHTTPHeaderField: "Content-Length")
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.keepOutOfURLCache()
        let (data, _) = try await URLSession.shared.ivLyricsData(for: request)
        return String(data: data, encoding: .utf8) ?? ""
    }

    private func jsonObject(_ text: String) throws -> [String: Any] {
        let data = Data(text.utf8)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.coderInvalidValue)
        }
        return object
    }

    private func jsonArray(_ text: String) throws -> [Any] {
        let data = Data(text.utf8)
        guard let array = try JSONSerialization.jsonObject(with: data) as? [Any] else {
            throw CocoaError(.coderInvalidValue)
        }
        return array
    }

    private func parseSyncContributors(data: [String: Any], syncData: [String: Any]) -> [LyricsResult.SyncContributor] {
        var combined: [Any] = []
        for key in ["contributors", "creators", "authors"] {
            appendContributorEntries(&combined, object: data, key: key)
            appendContributorEntries(&combined, object: syncData, key: key)
        }
        if let creator = data["creator"] { combined.append(creator) }
        if let creator = syncData["creator"] { combined.append(creator) }
        return parseSyncContributors(combined)
    }

    private func redactedSyncDataResponseForPersistence(_ response: String) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(response.utf8)),
              let redacted = redactContributorIdentityContainers(object),
              JSONSerialization.isValidJSONObject(redacted),
              let data = try? JSONSerialization.data(withJSONObject: redacted),
              let serialized = String(data: data, encoding: .utf8),
              !serialized.isEmpty else {
            // Never persist a response we could not safely inspect.
            return nil
        }
        return serialized
    }

    private func redactContributorIdentityContainers(_ value: Any) -> Any? {
        if let array = value as? [Any] {
            return array.compactMap { redactContributorIdentityContainers($0) }
        }
        guard let object = value as? [String: Any] else {
            return value
        }

        var redacted: [String: Any] = [:]
        for (key, nestedValue) in object {
            switch key {
            case "contributors", "creators", "authors":
                if let contributors = nestedValue as? [Any] {
                    redacted[key] = contributors.map(redactedContributorForPersistence)
                } else {
                    redacted[key] = redactedContributorForPersistence(nestedValue)
                }
            case "creator":
                redacted[key] = redactedContributorForPersistence(nestedValue)
            default:
                redacted[key] = redactContributorIdentityContainers(nestedValue) ?? NSNull()
            }
        }
        return redacted
    }

    private func redactedContributorForPersistence(_ raw: Any) -> [String: Any] {
        let object = raw as? [String: Any] ?? [:]
        let isPrivate = boolValue(object["isPrivate"], fallback: false)
            || boolValue(object["private"], fallback: false)
            || (object.keys.contains("profilePublic")
                && !boolValue(object["profilePublic"], fallback: true))
        return [
            "name": "Anonymous",
            "displayName": "Anonymous",
            "userHash": NSNull(),
            "avatarUrl": NSNull(),
            "linked": false,
            "profileAvailable": false,
            "spotifyUserId": NSNull(),
            "spotifyDisplayName": NSNull(),
            "spotifyProfileUrl": NSNull(),
            "profileUrl": NSNull(),
            "identifier": NSNull(),
            "anonymous": true,
            "isPrivate": isPrivate,
            "identityRedacted": true,
            "syncType": stringValue(object["syncType"], fallback: "unknown"),
            "syncPoints": max(0, (object["syncPoints"] as? NSNumber)?.intValue ?? Int(stringValue(object["syncPoints"])) ?? 0)
        ]
    }

    private func appendContributorEntries(_ target: inout [Any], object: [String: Any], key: String) {
        if let array = object[key] as? [Any] {
            target.append(contentsOf: array)
        } else if let entry = object[key] {
            target.append(entry)
        }
    }

    private func parseSyncContributors(_ array: [Any]) -> [LyricsResult.SyncContributor] {
        var result: [LyricsResult.SyncContributor] = []
        var seen = Set<String>()
        var anonymousAdded = false
        for raw in array {
            var name = ""
            var userHash = ""
            var profileAvailable = false
            var anonymous = false
            var isPrivate = false
            var syncType = "unknown"
            var syncPoints = 0
            var decoration: LyricsResult.SyncContributor.Decoration?
            if let string = raw as? String {
                name = string.trimmed
            } else if let object = raw as? [String: Any] {
                isPrivate = boolValue(object["isPrivate"], fallback: false)
                    || boolValue(object["private"], fallback: false)
                    || (object.keys.contains("profilePublic")
                        && !boolValue(object["profilePublic"], fallback: true))
                anonymous = boolValue(object["anonymous"], fallback: false) || isPrivate
                name = IvLyricsUtilities.firstNonEmpty(
                    IvLyricsUtilities.firstNonEmpty(
                        IvLyricsUtilities.firstNonEmpty(stringValue(object["name"]), stringValue(object["nickname"])),
                        stringValue(object["displayName"])
                    ),
                    IvLyricsUtilities.firstNonEmpty(stringValue(object["username"]), stringValue(object["spotifyDisplayName"]))
                )
                userHash = IvLyricsUtilities.firstNonEmpty(IvLyricsUtilities.firstNonEmpty(stringValue(object["userHash"]), stringValue(object["hash"])), stringValue(object["id"]))
                profileAvailable = boolValue(object["profileAvailable"], fallback: !userHash.isEmpty)
                if object.keys.contains("linked"), !boolValue(object["linked"], fallback: false) {
                    profileAvailable = false
                }
                syncType = stringValue(object["syncType"], fallback: "unknown")
                syncPoints = max(0, (object["syncPoints"] as? NSNumber)?.intValue ?? Int(stringValue(object["syncPoints"])) ?? 0)
                if let value = object["decoration"] as? [String: Any] {
                    decoration = LyricsResult.SyncContributor.Decoration(
                        mode: stringValue(value["mode"]),
                        solidColor: stringValue(value["solidColor"]),
                        gradientStartColor: stringValue(value["gradientStartColor"]),
                        gradientEndColor: stringValue(value["gradientEndColor"]),
                        gradientAngle: (value["gradientAngle"] as? NSNumber)?.intValue
                            ?? Int(stringValue(value["gradientAngle"]))
                            ?? 90
                    )
                }
            }
            let identityHidden = anonymous || isPrivate
            if identityHidden {
                name = "Anonymous"
                userHash = ""
                profileAvailable = false
            } else if name.trimmed.isEmpty {
                name = "Anonymous"
            }
            let key = userHash.isEmpty ? "name:\(name.lowercased())" : userHash
            let legacyAnonymous = !identityHidden && name.caseInsensitiveCompare("anonymous") == .orderedSame && userHash.isEmpty
            if legacyAnonymous {
                if anonymousAdded { continue }
                anonymousAdded = true
            } else if !identityHidden && seen.contains(key) {
                continue
            }
            if !identityHidden {
                seen.insert(key)
            }
            result.append(LyricsResult.SyncContributor(
                name: name,
                userHash: userHash,
                profileAvailable: profileAvailable,
                anonymous: anonymous,
                isPrivate: isPrivate,
                decoration: decoration,
                syncType: syncType,
                syncPoints: syncPoints
            ))
        }
        return result
    }

    private func describeParams(_ params: [String: String]) -> String {
        "{" + params.keys.sorted().map { "\($0)=\(params[$0] ?? "")" }.joined(separator: ", ") + "}"
    }

    private func describeSpotifyMatch(_ match: SpotifyTrackMatch) -> String {
        "id=\(match.spotifyId) / isrc=\(match.isrc) / title=\"\(match.title)\" / artist=\"\(match.artist)\" / album=\"\(match.album)\" / duration=\(match.durationMs)ms" + (match.artworkURL == nil ? "" : " / artwork=\(match.artworkWidth)x\(match.artworkHeight)")
    }

    private func describeLrclibCandidate(_ candidate: LrclibCandidate) -> String {
        "id=\(candidate.id) / title=\"\(candidate.trackName)\" / artist=\"\(candidate.artistName)\" / album=\"\(candidate.albumName)\" / duration=\(fmt(candidate.durationSeconds))s / synced=\(candidate.syncedLyrics != nil) / plain=\(candidate.plainLyrics != nil)" + (candidate.syncSourceMatchScore > 0 ? " / sourceMatch[id=\(candidate.syncSourceIdMatch),text=\(candidate.syncSourceTextMatch),shape=\(candidate.syncSourceLineCountMatch)]" : "")
    }

    private func fmt(_ value: Double) -> String {
        String(format: "%.2f", value)
    }

    private func secondsToMs(_ seconds: Double, fallbackDurationMs: Int64) -> Int64 {
        seconds > 0 ? Int64((seconds * 1000).rounded()) : max(0, fallbackDurationMs)
    }

    private func extractSpotifyToken(_ object: [String: Any]) -> String {
        let token = IvLyricsUtilities.firstNonEmpty(stringValue(object["access_token"]), stringValue(object["accessToken"]), stringValue(object["token"]), stringValue(object["spotifyAccessToken"]))
        if !token.isEmpty {
            return stripBearer(token)
        }
        if let data = object["data"] as? [String: Any] {
            let nested = extractSpotifyToken(data)
            if !nested.isEmpty { return nested }
        }
        if let session = object["session"] as? [String: Any] {
            return extractSpotifyToken(session)
        }
        return ""
    }

    private func stripBearer(_ value: String) -> String {
        value.replacingOccurrences(of: #"(?i)^Bearer\s+"#, with: "", options: .regularExpression).trimmed
    }

    private func stringValue(_ value: Any?, fallback: String = "") -> String {
        if let value = value as? String { return value.trimmed.isEmpty ? fallback : value.trimmed }
        if let value = value { return String(describing: value).trimmed }
        return fallback
    }

    private func int64Value(_ value: Any?, fallback: Int64 = 0) -> Int64 {
        if let value = value as? Int64 { return value }
        if let value = value as? Int { return Int64(value) }
        if let value = value as? NSNumber { return value.int64Value }
        if let value = value as? String, let parsed = Int64(value.trimmed) { return parsed }
        return fallback
    }

    private func boolValue(_ value: Any?, fallback: Bool = false) -> Bool {
        if let value = value as? Bool { return value }
        if let value = value as? NSNumber { return value.boolValue }
        return fallback
    }

    private func nowMs() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000)
    }
}

private extension ManualLrclibCandidate {
    init(candidate: LrclibCandidate) {
        self.init(
            id: candidate.id,
            trackName: candidate.trackName,
            artistName: candidate.artistName,
            albumName: candidate.albumName,
            durationSeconds: max(0, candidate.durationSeconds),
            synced: candidate.syncedLyrics != nil,
            plain: candidate.plainLyrics != nil,
            instrumental: candidate.instrumental,
            isrc: candidate.isrc,
            score: candidate.score
        )
    }
}

private final class LrclibCandidate {
    let id: Int64
    var canonicalLrclibId: Int64 = 0
    var validatedLyricsSource = ""
    let trackName: String
    let artistName: String
    let albumName: String
    let durationSeconds: Double
    let instrumental: Bool
    let plainLyrics: String?
    let syncedLyrics: String?
    let isrc: String
    var score = 0.0
    var preferredLyricsSource = ""
    var syncLineExactMatch = false
    var exactSyncedLineMatch = false
    var exactPlainLineMatch = false
    var syncSourceMatchScore = 0
    var syncSourceIdMatch = false
    var syncSourceTextMatch = false
    var syncSourceLineCountMatch = false
    var hasOriginalLyricsScript = false
    var albumMatchScore = 0.0

    init(json: [String: Any]) {
        if let number = json["id"] as? NSNumber {
            id = number.int64Value
        } else if let value = json["id"] as? Int64 {
            id = value
        } else if let value = json["id"] as? Int {
            id = Int64(value)
        } else {
            id = Int64((json["id"] as? String)?.trimmed ?? "") ?? 0
        }
        trackName = IvLyricsUtilities.firstNonEmpty(json["trackName"] as? String, json["name"] as? String)
        artistName = (json["artistName"] as? String) ?? ""
        albumName = (json["albumName"] as? String) ?? ""
        // Publishers choose this number. A day keeps an impossible one unlikely to match and safe to convert.
        let duration: Double
        if let number = json["duration"] as? NSNumber {
            duration = number.doubleValue
        } else {
            duration = Double((json["duration"] as? String) ?? "") ?? 0
        }
        durationSeconds = min(duration, 86_400)
        if let value = json["instrumental"] as? Bool {
            instrumental = value
        } else if let value = json["instrumental"] as? NSNumber {
            instrumental = value.boolValue
        } else {
            instrumental = (json["instrumental"] as? String)?.caseInsensitiveCompare("true") == .orderedSame
        }
        plainLyrics = Self.emptyToNil(json["plainLyrics"] as? String)
        syncedLyrics = Self.emptyToNil(json["syncedLyrics"] as? String)
        isrc = TrackSnapshot.normalizeIsrc(IvLyricsUtilities.firstNonEmpty(json["isrc"] as? String, json["ISRC"] as? String))
    }

    var hasLyrics: Bool {
        instrumental || plainLyrics != nil || syncedLyrics != nil
    }

    func useSyncedLyrics() -> Bool {
        if preferredLyricsSource == "plain", plainLyrics != nil {
            return false
        }
        return syncedLyrics?.trimmed.isEmpty == false
    }

    private static func emptyToNil(_ value: String?) -> String? {
        guard let value, !value.trimmed.isEmpty else { return nil }
        return value
    }
}

private struct SyncDataResult {
    var syncBody: [String: Any]
    var provider: String
    var contributors: [LyricsResult.SyncContributor]
    var syncType: String = "unknown"
    var syncPoints: Int = 0

    var source: [String: Any]? {
        syncBody["source"] as? [String: Any]
    }

    var hasLrclibSource: Bool {
        guard let source else { return false }
        let provider = ((source["provider"] as? String) ?? "").trimmed.lowercased()
        return provider.isEmpty || provider == "lrclib"
    }

    var lrclibId: Int64 {
        guard let source else { return 0 }
        let rawId = source["lrclibId"] ?? source["id"]
        if let number = rawId as? NSNumber {
            return max(0, number.int64Value)
        }
        if let string = rawId as? String, let value = Int64(string.trimmed) {
            return max(0, value)
        }
        return 0
    }

    var preferredLyricsSource: String {
        guard let value = source?["preferredLyricsSource"] as? String else { return "" }
        return value == "plain" || value == "synced" ? value : ""
    }

    var sourceLyricsFingerprint: String {
        (source?["lyricsFingerprint"] as? String)?.trimmed ?? ""
    }

    var sourceLineCharCounts: [Int] {
        if let values = source?["lineCharCounts"] as? [Int] { return values }
        if let values = source?["lineCharCounts"] as? [NSNumber] { return values.map { $0.intValue } }
        return []
    }

    var lineCharCounts: [Int] {
        guard let lines = syncBody["lines"] as? [[String: Any]], !lines.isEmpty else { return [] }
        return lines.map { line in
            if let chars = line["chars"] as? [Any] { return chars.count }
            let length: Int
            if (syncBody["version"] as? NSNumber)?.intValue == 6 {
                length = (line["length"] as? NSNumber)?.intValue ?? 0
            } else {
                length = ((line["end"] as? NSNumber)?.intValue ?? -1) - ((line["start"] as? NSNumber)?.intValue ?? 0) + 1
            }
            return (1...2000).contains(length) ? length : 0
        }
    }

    var shouldNormalizeParentheticalLines: Bool {
        let version: Int
        if let value = syncBody["version"] as? NSNumber {
            version = value.intValue
        } else if let value = syncBody["version"] as? String {
            version = Int(value.trimmed) ?? 1
        } else {
            version = syncBody["version"] as? Int ?? 1
        }
        return version >= 2 || !sourceLineCharCounts.isEmpty
    }
}

private struct SyncDataCandidateContext {
    let lineCharCounts: [Int]
    let shouldNormalizeParentheticalLines: Bool
    let hasLrclibSource: Bool
    let lrclibId: Int64
    let preferredLyricsSource: String
    let sourceLyricsFingerprint: String
    let sourceLineCharCounts: [Int]

    init(_ syncData: SyncDataResult) {
        lineCharCounts = syncData.lineCharCounts
        shouldNormalizeParentheticalLines = syncData.shouldNormalizeParentheticalLines
        hasLrclibSource = syncData.hasLrclibSource
        lrclibId = syncData.lrclibId
        preferredLyricsSource = syncData.preferredLyricsSource
        sourceLyricsFingerprint = syncData.sourceLyricsFingerprint
        sourceLineCharCounts = syncData.sourceLineCharCounts
    }
}

private struct SpotifyTrackMatch: Sendable {
    var spotifyId: String
    var title: String
    var artist: String
    var album: String
    var durationMs: Int64
    var isrc: String
    var artworkURL: URL?
    var artworkWidth: Int
    var artworkHeight: Int
    var englishTitle: String
    var englishArtist: String
    var englishAlbum: String

    init?(json: [String: Any], requireIsrc: Bool) {
        let externalIds = json["external_ids"] as? [String: Any]
        let isrc = TrackSnapshot.normalizeIsrc(externalIds?["isrc"] as? String)
        if requireIsrc, isrc.isEmpty {
            return nil
        }
        let albumObject = json["album"] as? [String: Any]
        let artwork = Self.bestAlbumArtwork(albumObject)
        spotifyId = (json["id"] as? String) ?? ""
        title = (json["name"] as? String) ?? ""
        artist = Self.artistText(json["artists"] as? [[String: Any]])
        album = (albumObject?["name"] as? String) ?? ""
        if let number = json["duration_ms"] as? NSNumber {
            durationMs = number.int64Value
        } else {
            durationMs = Int64(json["duration_ms"] as? Int ?? 0)
        }
        self.isrc = isrc
        artworkURL = URL(string: artwork.url)
        artworkWidth = artwork.width
        artworkHeight = artwork.height
        englishTitle = ""
        englishArtist = ""
        englishAlbum = ""
    }

    var hasEnglishMetadata: Bool {
        (!englishTitle.isEmpty && !IvLyricsUtilities.sameSearchMetadata(title, englishTitle))
            || (!englishArtist.isEmpty && !IvLyricsUtilities.sameSearchMetadata(artist, englishArtist))
    }

    func withEnglishMetadata(_ english: SpotifyTrackMatch) -> SpotifyTrackMatch {
        guard !english.title.trimmed.isEmpty, !english.artist.trimmed.isEmpty else { return self }
        let nextTitle = IvLyricsUtilities.sameSearchMetadata(title, english.title) ? "" : english.title
        let nextArtist = IvLyricsUtilities.sameSearchMetadata(artist, english.artist) ? "" : english.artist
        let nextAlbum = IvLyricsUtilities.sameSearchMetadata(album, english.album) ? "" : english.album
        guard !nextTitle.isEmpty || !nextArtist.isEmpty else { return self }
        var copy = self
        copy.englishTitle = IvLyricsUtilities.firstNonEmpty(nextTitle, title)
        copy.englishArtist = IvLyricsUtilities.firstNonEmpty(nextArtist, artist)
        copy.englishAlbum = nextAlbum
        return copy
    }

    private static func artistText(_ artists: [[String: Any]]?) -> String {
        artists?.compactMap { ($0["name"] as? String)?.trimmed }.filter { !$0.isEmpty }.joined(separator: ", ") ?? ""
    }

    private static func bestAlbumArtwork(_ album: [String: Any]?) -> (url: String, width: Int, height: Int) {
        guard let images = album?["images"] as? [[String: Any]], !images.isEmpty else {
            return ("", 0, 0)
        }
        var best = ("", 0, 0)
        var bestArea: Int64 = -1
        for image in images {
            let url = (image["url"] as? String)?.trimmed ?? ""
            guard !url.isEmpty else { continue }
            let width = (image["width"] as? NSNumber)?.intValue ?? image["width"] as? Int ?? 0
            let height = (image["height"] as? NSNumber)?.intValue ?? image["height"] as? Int ?? 0
            let area = width > 0 && height > 0 ? Int64(width * height) : 0
            if best.0.isEmpty || area > bestArea {
                best = (url, width, height)
                bestArea = area
            }
        }
        return best
    }
}

private struct SpotifyTokenResponse {
    var accessToken: String
    var expiresInSeconds: Int64
}

private struct SpotifyCredentials {
    var clientId: String
    var clientSecret: String

    init(clientId: String, clientSecret: String) {
        self.clientId = clientId.trimmed
        self.clientSecret = clientSecret.trimmed
    }

    var configured: Bool {
        !clientId.isEmpty && !clientSecret.isEmpty
    }

    var partial: Bool {
        clientId.isEmpty != clientSecret.isEmpty
    }

    var sourceKey: String {
        guard configured else { return "spotify-client:missing" }
        let secretHash = String(UInt32(bitPattern: Self.javaStringHash(clientId + "\n" + clientSecret)), radix: 16)
        return "spotify-client:\(clientId):\(secretHash)"
    }

    var sourceLabel: String {
        "Spotify API credentials"
    }

    private static func javaStringHash(_ value: String) -> Int32 {
        value.utf16.reduce(Int32(0)) { hash, codeUnit in
            hash &* 31 &+ Int32(codeUnit)
        }
    }
}

// Provider lookup concurrency and lrc.red word timing for the repository above.
extension LyricsRepository {
    /// A rolling window of independent provider lookups within one lyrics load. Only the
    /// repository actor touches it.
    private final class ProviderLookupWindow {
        var launch: ((String) -> Task<ProviderVariants?, Error>)?
        private let limit: Int
        private var waiting: [String]
        private var running = 0
        private var tasks: [String: Task<ProviderVariants?, Error>] = [:]

        init(providerIds: [String], limit: Int) {
            waiting = providerIds
            self.limit = limit
        }

        /// The lookup for a source in the window, started now if it was still waiting.
        func task(for providerId: String) -> Task<ProviderVariants?, Error>? {
            if let task = tasks[providerId] { return task }
            guard let launch, let index = waiting.firstIndex(of: providerId) else { return nil }
            waiting.remove(at: index)
            running += 1
            let task = launch(providerId)
            tasks[providerId] = task
            return task
        }

        func fill() {
            while running < limit, let next = waiting.first {
                _ = task(for: next)
            }
        }

        func finished() {
            running = max(0, running - 1)
            fill()
        }

        func cancel() {
            // The launcher refers back to this window; releasing it ends the load's cycle.
            launch = nil
            waiting.removeAll()
            for task in tasks.values { task.cancel() }
        }
    }

    private func finishProviderLookup(_ window: ProviderLookupWindow) {
        window.finished()
    }

    struct WordTimingOutcome: Sendable {
        /// The displayed lyrics with generated word timing, when it applies.
        var upgraded: LyricsResult?
        /// Whether the caller was told that a generation started.
        var announced = false
        var logs: [String] = []

        static let skipped = WordTimingOutcome()
    }

    private final class WordSyncJob {
        let track: TrackSnapshot
        let base: LyricsResult
        let cacheKey: String
        var onStarted: (@MainActor @Sendable () -> Void)?
        var task: Task<WordTimingOutcome, Never>?
        var generating = false
        var finished = false
        var retryAtMs = Int64.max

        init(track: TrackSnapshot, base: LyricsResult, cacheKey: String,
             onStarted: @escaping @MainActor @Sendable () -> Void) {
            self.track = track
            self.base = base
            self.cacheKey = cacheKey
            self.onStarted = onStarted
        }
    }

    /// Generates lrc.red word timing for line-timed lrc.red lyrics that were chosen because no
    /// enabled source had karaoke lyrics. The lyrics stay displayed; only timing is added. A
    /// generation under way for the track is joined, and it still finishes and updates the
    /// cache when the caller stops waiting.
    func generateWordTiming(
        track: TrackSnapshot,
        base: LyricsResult,
        settings: AppSettings.Snapshot,
        onStarted: @escaping @MainActor @Sendable () -> Void
    ) async -> WordTimingOutcome {
        guard track.hasUsableMetadata, LyricsTimingUpgrade.canUpgrade(base),
              settings.automaticWordSyncFallback,
              settings.isLyricsTypeEnabled(providerId: LrcRedLyricsProvider.providerId, type: AppSettings.lyricsTypeSynced),
              !(await LrcRedLyricsProvider.transport.isCoolingDown) else { return .skipped }
        let key = track.stableKey
        let now = nowMs()
        if let existing = wordSyncJobs[key] {
            if !existing.finished, let task = existing.task {
                // A reopened page receives the result of the generation already under way.
                existing.onStarted = onStarted
                if existing.generating { await onStarted() }
                return await task.value
            }
            if now < existing.retryAtMs { return .skipped }
        }
        guard pendingWordSyncs < Self.maxPendingWordSyncs else { return .skipped }
        let job = WordSyncJob(
            track: track,
            base: base,
            cacheKey: lyricsCacheKey(trackKey: key, settings: settings),
            onStarted: onStarted
        )
        wordSyncJobs[key] = job
        for (jobKey, value) in wordSyncJobs where value.finished && wordSyncJobs.count > 32 {
            wordSyncJobs.removeValue(forKey: jobKey)
        }
        pendingWordSyncs += 1
        let previous = wordSyncTail
        let task = Task { [self] () async -> WordTimingOutcome in
            await previous?.value
            return await self.runWordSync(job)
        }
        job.task = task
        wordSyncTail = Task { _ = await task.value }
        return await task.value
    }

    private func runWordSync(_ job: WordSyncJob) async -> WordTimingOutcome {
        var logs: [String] = []
        var upgraded: LyricsResult?
        do {
            guard !(await LrcRedLyricsProvider.transport.isCoolingDown) else {
                throw LrcRedLyricsProvider.Failure(message: "server cooling down")
            }
            // Consume the fresh recording once. A later retry must check whether
            // another client has already supplied timing for these lines.
            var recordIsrc = lrcRedRecordIsrcs.removeValue(forKey: job.track.stableKey) ?? ""
            var timedLines: [LyricsLine]?
            if recordIsrc.isEmpty, let fresh = try await LrcRedLyricsProvider.fetch(track: job.track, isrc: job.base.isrc) {
                if fresh.karaoke, !fresh.lines.isEmpty {
                    timedLines = fresh.lines
                } else if fresh.hasLineTiming, LrcRedLyricsProvider.sameLineTexts(job.base.lines, fresh.lines) {
                    recordIsrc = fresh.recordIsrc
                }
            }
            if timedLines == nil {
                guard !recordIsrc.isEmpty else { throw LrcRedLyricsProvider.Failure(message: "no lrc.red recording") }
                job.generating = true
                if let onStarted = job.onStarted { await onStarted() }
                logs.append("lrc.red word timing: generating for \(recordIsrc)")
                timedLines = try await LrcRedLyricsProvider.requestWordSync(recordIsrc: recordIsrc)
            }
            guard let result = LyricsTimingUpgrade.upgradedBase(job.base, timedLines: timedLines ?? []) else {
                throw LrcRedLyricsProvider.Failure(message: "generated text differs from the displayed lyrics")
            }
            upgraded = result
            persistWordSync(cacheKey: job.cacheKey, upgraded: result)
            logs.append("lrc.red word timing: applied lines=\(result.lines.count)")
        } catch {
            logs.append("lrc.red word timing unavailable: \(error.localizedDescription)")
        }
        job.finished = true
        job.retryAtMs = nowMs() + (upgraded != nil ? Self.wordSyncSuccessRetryMs : Self.wordSyncRetryMs)
        pendingWordSyncs = max(0, pendingWordSyncs - 1)
        return WordTimingOutcome(upgraded: upgraded, announced: job.generating, logs: logs)
    }

    /// Stores generated timing only where the same line-timed lrc.red lyrics are still cached.
    private func persistWordSync(cacheKey: String, upgraded: LyricsResult) {
        if let memory = getMemoryCachedLyrics(cacheKey), !LyricsTimingUpgrade.upgrades(memory, to: upgraded) {
            // Different lyrics replaced them meanwhile.
        } else {
            putMemoryCachedLyrics(cacheKey, result: upgraded)
        }
        if let disk = diskCache.get(cacheKey), !LyricsTimingUpgrade.upgrades(disk, to: upgraded) {
            return
        }
        diskCache.put(cacheKey, result: upgraded)
    }
}
