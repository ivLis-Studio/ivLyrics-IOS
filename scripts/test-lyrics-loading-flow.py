#!/usr/bin/env python3
"""Run the production lyrics loading flow of AppViewModel with scripted Spotify updates and repositories.

The functions between a Spotify update and the finished lyrics are copied unchanged into a small model. Settings,
lyrics, AI and video repositories are doubles that count their requests; nothing uses the network.
"""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "ivLyrics-IOS"
model = (SRC / "AppViewModel.swift").read_text()
repository = (SRC / "LyricsRepository.swift").read_text()
settings = (SRC / "AppSettings.swift").read_text()


def declaration(source, marker):
    start = source.index(marker)
    cursor = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[start:cursor].replace("private func", "func")


flow = "\n".join(declaration(model, marker) for marker in [
    "    func reloadLyrics(",
    "    private func runLyricsPipeline(",
    "    private func applySpotifyPlayback(",
    "    private func applyCachedLyricsPreview(",
    "    private func applyLyricsProviderLoading(",
    "    private func applyEarlySpotifyLyricsMetadata(",
    "    private func isLyricsLoadCurrent(",
    "    private func cancelLyricsLoadTask(",
    "    private func finishLyricsLoad(",
    "    private func showLyricsLoadingPlaceholder(",
    "    private func scheduleYouTubeBackgroundLoad(",
    "    private func resetYouTubeBackgroundForTrack(",
    "    private func youtubeMetadataResult(",
    "    private func loadYouTubeIfNeeded(",
    "    func applyManualCandidate(",
    "    private func clearManualSearch(",
    "    private func regenerateCurrentAiSupplements(",
])
metadata = "struct SpotifyTrackMatch { var spotifyId, title, artist, album, isrc: String; var durationMs: Int64; var artworkURL: URL? }\n"
metadata += declaration(repository, "    private func hydratedTrack(") + "\n"
fixtures = '''import Foundation
@MainActor final class Settings {
    struct Background { var mode: String }
    struct Snapshot: Sendable { var enabled = true }
    let snapshot = Snapshot()
    var backgroundMode = AppSettings.backgroundVideo
    func snapshotForTrack(_ key: String) -> Snapshot { snapshot }
    func trackSyncOffsetMs(_ key: String) -> Int { 0 }
    func trackVideoSyncOffsetMs(_ key: String) -> Int { 0 }
    var ownBackgrounds: [String: Background] = [:]
    func trackBackgroundSettings(_ key: String) -> Background? { ownBackgrounds[key] }
    func setTrackBackgroundSettings(_ key: String, _ settings: Background?) { ownBackgrounds[key] = settings }
    func effectiveBackgroundSettings(trackKey: String) -> Background { ownBackgrounds[trackKey] ?? Background(mode: backgroundMode) }
// SETTINGS
    func t(_ key: String) -> String { key }
    func tf(_ key: String, _ argument: String) -> String { key }
}
enum AppSettings { static let backgroundVideo = "video" }
enum LyricsRepository {
    struct LoadedLyrics: Sendable {
        var trackKey: String, result: LyricsResult, artworkURL: URL?, logs: [String] = [], resolvedIsrc = "", resolvedSpotifyTrackId = ""
    }
    struct ResolvedSpotifyMetadata: Sendable { var trackKey: String, isrc: String, spotifyTrackId: String, artworkURL: URL? }
}
@MainActor final class Lyrics {
    var loads: [String] = [], forgotten: [String] = []
    var answer: (TrackSnapshot) -> LyricsRepository.LoadedLyrics = { _ in fatalError() }
    var manualResult: LyricsResult?
    /// The lyrics are cached, and the community sync is asked whether they are still current.
    var cached = false, recheck: UInt64 = 20_000_000
    func loadManualLrclibCandidate(track: TrackSnapshot, selected: ManualLrclibCandidate, settings: Settings.Snapshot) async throws -> LyricsResult {
        guard let manualResult else { throw URLError(.timedOut) }
        return manualResult
    }
    func hasLocalLyrics(for track: TrackSnapshot) async -> Bool { false }
    func forgetMissingLyrics(_ trackKey: String) async { forgotten.append("\(trackKey) after \(loads.count) lookups") }
    func loadLyrics(track: TrackSnapshot, settings: Settings.Snapshot, spotifyUserAccessToken: String,
                    onCachedLyricsLoaded: @escaping (LyricsRepository.LoadedLyrics) async -> Void, onProviderLoading: @escaping (String) async -> Void,
                    onSpotifyMetadataResolved: @escaping (LyricsRepository.ResolvedSpotifyMetadata) async -> Void) async throws -> LyricsRepository.LoadedLyrics {
        loads.append(track.stableKey)
        let loaded = answer(track)
        if cached { await onCachedLyricsLoaded(loaded) }
        await onSpotifyMetadataResolved(.init(trackKey: track.stableKey, isrc: loaded.resolvedIsrc, spotifyTrackId: loaded.resolvedSpotifyTrackId, artworkURL: loaded.artworkURL))
        try await Task.sleep(nanoseconds: recheck)
        return loaded
    }
}
@MainActor final class Videos {
    struct Loaded { var info: YouTubeVideoInfo, fromCache = false, logs: [String] = [] }
    var requests = 0, delay: UInt64 = 1_000_000
    func load(track: TrackSnapshot, lyricsResult: LyricsResult) async throws -> Loaded {
        requests += 1
        try await Task.sleep(nanoseconds: delay)
        return Loaded(info: YouTubeVideoInfo(isrc: lyricsResult.isrc, spotifyTrackId: "", youtubeVideoId: "Abc_123-xyz", youtubeTitle: "", hasCaptionStartTime: false,
                                             captionStartTimeSeconds: 0, autoGenerated: false, submitterId: ""))
    }
}
@MainActor final class Model {
    let settings = Settings(), lyricsRepository = Lyrics(), youtubeRepository = Videos()
    var currentTrack: TrackSnapshot?
    var baseLyricsResult = LyricsResult.empty(""), lyricsResult = LyricsResult.empty("")
    var status = AppStatus.idle
    var logs: [String] = [], loadTask: Task<Void, Never>?, lyricsLoadRequestID = UUID(), lyricsLoadingProviderName = "", lyricsLoadingText = "loading"
    var lyricsLoadingPlaceholder: LyricsResult?
    var nowPositionMs: Int64 = 0, trackOffsetMs = 0, videoOffsetMs = 0
    var inputTitle = "", inputArtist = "", inputAlbum = "", inputSpotifyId = "", inputIsrc = "", inputDuration = ""
    var currentSpotifyDJContext = false, currentSpotifyContextKnown = false, selectedRuleSourceLang = "auto", metadataTranslation: Int?
    var spotifyPlaybackInteractionGuard = SpotifyPlaybackInteractionGuard()
    var spotifyArtworkURLsByTrackId = BoundedLRUCache<String, URL>(capacity: 8), spotifyMetadataHydrationRetryAfter = BoundedLRUCache<String, Date>(capacity: 8)
    var spotifyQueuePrefetchTask: Task<Void, Never>?, spotifyQueuePrefetchSourceKey = "", spotifyQueuePrefetchedTrackKey = ""
    var youtubeInfo: YouTubeVideoInfo?, youtubeBackgroundLoadTask: Task<Void, Never>?, currentYouTubeBackgroundRequestKey = "", currentYouTubeBackgroundLoading = false
    var youTubeLookupBelongsToLoad = false
    var manualTask: Task<Void, Never>?, manualSearchRequestID = UUID(), manualCandidates: [ManualLrclibCandidate] = [], searchingManualCandidates = false
    var youTubeSelectionRevision = 0
    var culturalAnnotationTask: Task<Void, Never>?, culturalAnnotationRequestKey = "", culturalAnnotations: [Int] = [], culturalAnnotationsLoading = false
    var metadataTranslationTask: Task<Void, Never>?, metadataTranslationLoading = false, furiganaRefreshTask: Task<Void, Never>?
    func appendLog(_ text: String) { logs.append(text) }
    func appendLogs(_ values: [String]) { logs += values }
    func spotifyMetadataUserAccessToken() async -> String { "" }
    func localizedLyricsResult(_ result: LyricsResult) -> LyricsResult { result }
    func resetCurrentFurigana() {}
    func resetLyricsSupplementLoading() { aiLyricsGenerating = false }
    func resetWordTiming() {}
    func resetPronunciationTiming() {}
    func startWordTimingIfNeeded(track: TrackSnapshot, base: LyricsResult) {}
    func requestMetadataTranslation(track: TrackSnapshot, base: LyricsResult, bypassCache: Bool) {}
    var aiLyricsGenerating = false, supplementDelay: UInt64 = 0, manualLrclibStatus = ""
    func setManualLrclibStatus(_ text: (Settings) -> String) { manualLrclibStatus = text(settings) }
    func showSavedToast(_ text: String) {}
    func applyLyricsSupplements(track: TrackSnapshot, base: LyricsResult, bypassCache: Bool) async -> LyricsResult {
        aiLyricsGenerating = true
        try? await Task.sleep(nanoseconds: supplementDelay)
        guard !Task.isCancelled else { return base }
        aiLyricsGenerating = false
        var translated = base
        for index in translated.lines.indices { translated.lines[index].translationText = "translated" }
        return translated
    }
    func publishFinalSupplementResult(_ result: LyricsResult) { lyricsResult = result }
    func errorMessageText(_ error: Error) -> (Settings) -> String { { _ in error.localizedDescription } }
    func setFailedStatus(_ message: (Settings) -> String) { status = .failed(message(settings)) }
    func updateSpotifyDJLyricsTimeline(track: TrackSnapshot, playerPositionMs: Int64, spotifyDJContext: Bool, spotifyContextKnown: Bool, uptime: TimeInterval) {}
    func scheduleSpotifyQueuePrefetch(after track: TrackSnapshot) {}
    func applyManualTrack(loadImmediately: Bool) {}
    func formatDurationInput(_ value: Int64) -> String { "" }
    var savedTitle: String?
    func saveManualInputs(title: String? = nil, artist: String? = nil) { savedTitle = title }
// FLOW
}
struct Metadata {
// METADATA
}
'''.replace("// FLOW", flow).replace("// METADATA", metadata).replace("// SETTINGS", declaration(settings, "    func adoptTrackBackgroundSettings("))
checks = r'''
import Foundation
@main @MainActor struct Regression {
    static var count = 0
    static func check(_ value: Bool, _ message: String) {
        count += 1
        if !value { print("FAIL \(message)"); exit(1) }
    }
    static func update(_ track: TrackSnapshot) -> SpotifyPlaybackSnapshot {
        SpotifyPlaybackSnapshot(track: track, progressMs: 1_000, playing: true, fetchedAt: Date(), deviceName: "")
    }
    static let lines = [LyricsLine(startTimeMs: 1_000, endTimeMs: 3_000, text: "Line")]
    static let other = "1111111111111111111111", played = "0000000000000000000000", cover = URL(string: "https://i.scdn.co/image/cover")
    static func answer(_ track: TrackSnapshot) -> LyricsRepository.LoadedLyrics {
        .init(trackKey: track.stableKey, result: LyricsResult(lines: lines, providerLabel: "", detail: "", karaoke: false, isrc: "USAAA2600001", spotifyTrackId: other),
              artworkURL: cover, resolvedIsrc: "USAAA2600001", resolvedSpotifyTrackId: other)
    }
    static let translated = lines.map { line in
        var copy = line
        copy.translationText = "translated"
        return copy
    }
    static let candidate = ManualLrclibCandidate(id: 1, trackName: "Song", artistName: "Artist", albumName: "", durationSeconds: 200, synced: true, plain: true,
                                                 instrumental: false, isrc: "", score: 1)
    static func settle(_ model: Model) async {
        for _ in 0..<200 where model.loadTask != nil {
            await model.loadTask?.value
        }
        await model.youtubeBackgroundLoadTask?.value
    }
    static func main() async {
        // Spotify repeats its own id every few seconds, whatever id the lyrics search settles on.
        for (name, track) in [
            ("A local file", TrackSnapshot(title: "Song", artist: "Artist", packageName: "spotify.web-api", mediaId: "spotify:local:Artist::Song:200", durationMs: 200_000, playing: true)),
            ("A song with another id in this country", TrackSnapshot(title: "Song", artist: "Artist", packageName: "com.spotify.client", mediaId: "spotify:track:\(played)", durationMs: 200_000, playing: true)),
        ] {
            let model = Model()
            model.lyricsRepository.answer = answer
            for _ in 0..<5 {
                model.applySpotifyPlayback(update(track), loadLyricsIfNeeded: true)
                await settle(model)
            }
            check(model.lyricsRepository.loads == [track.stableKey], "\(name) loads its lyrics once, not \(model.lyricsRepository.loads.count) times")
            check(model.status == .loaded && model.lyricsResult.lines == translated, "\(name) keeps its lyrics")
            check(model.youtubeRepository.requests == 1, "\(name) asks for its video once, not \(model.youtubeRepository.requests) times")
            check(model.currentTrack?.artworkURL == cover, "\(name) keeps the cover that was found")

            // Its own background was saved under the other id when the song still took that one.
            let own = Model()
            own.lyricsRepository.answer = answer
            own.settings.ownBackgrounds = [TrackSnapshot.stableKey(spotifyTrackId: other): .init(mode: "solid")]
            own.applySpotifyPlayback(update(track), loadLyricsIfNeeded: true)
            await settle(own)
            check(own.settings.ownBackgrounds[track.stableKey]?.mode == "solid" && own.youtubeInfo == nil, "\(name) keeps its own background")
        }
        let match = Metadata.SpotifyTrackMatch(spotifyId: other, title: "Song", artist: "Artist", album: "Album", isrc: "USAAA2600001", durationMs: 200_000, artworkURL: cover)
        let hydrated = Metadata().hydratedTrack(base: TrackSnapshot(title: "Song", artist: "Artist", packageName: "com.spotify.client", mediaId: "spotify:track:\(played)"), match: match)
        check(hydrated.trackId == played && hydrated.artworkURL == cover && hydrated.isrc == "USAAA2600001", "Song details keep the id that is playing")

        // Tapping the title can open the album or the playlist.
        let linked = Model()
        linked.lyricsRepository.answer = answer
        linked.applySpotifyPlayback(update(TrackSnapshot(title: "Song", artist: "Artist", packageName: "com.spotify.client", mediaId: "spotify:track:\(played)",
                                                         albumURI: "spotify:album:\(other)", playbackContextURI: "spotify:playlist:\(other)")), loadLyricsIfNeeded: true)
        await settle(linked)
        check(linked.currentTrack?.albumURI == "spotify:album:\(other)" && linked.currentTrack?.playbackContextURI == "spotify:playlist:\(other)", "Loaded lyrics keep the album and playlist links")

        // Without a player the resolved id is the only one there is.
        let model = Model()
        model.lyricsRepository.answer = answer
        let manual = TrackSnapshot(title: "Song", artist: "Artist")
        model.currentTrack = manual
        model.status = .loading
        model.loadTask = Task { await model.runLyricsPipeline(track: manual, bypassCache: false, requestID: model.lyricsLoadRequestID) }
        await settle(model)
        check(model.currentTrack?.trackId == other && model.currentTrack?.isrc == "USAAA2600001", "A typed-in song takes the id that was found")
        // A result chosen from the LRCLIB search fails while the song is still loading, or still being translated.
        for (name, translating) in [("loading", false), ("translating", true)] {
            let model = Model()
            model.lyricsRepository.answer = answer
            model.supplementDelay = 60_000_000
            model.applySpotifyPlayback(update(TrackSnapshot(title: "Song", artist: "Artist", packageName: "com.spotify.client", mediaId: "spotify:track:\(played)")), loadLyricsIfNeeded: true)
            while translating ? !model.aiLyricsGenerating : model.lyricsRepository.loads.isEmpty { await Task.yield() }
            check(model.status == (translating ? .loaded : .loading), "The song is \(name)")
            model.applyManualCandidate(candidate)
            await settle(model)
            check(model.status == .loaded && model.lyricsResult.lines == translated, "A failed LRCLIB choice lets a song finish that was \(name), not \(model.status)")
            let loads = model.lyricsRepository.loads.count
            model.culturalAnnotations = [1]
            model.applyManualCandidate(candidate)
            await settle(model)
            check(model.status == .loaded && model.lyricsResult.lines == translated && model.lyricsRepository.loads.count == loads, "A failed LRCLIB choice leaves finished lyrics alone")
            check(model.culturalAnnotations == [1], "and their explanations")
        }
        // The same while cached lyrics are already there and are only being checked.
        let checked = Model()
        checked.lyricsRepository.answer = answer
        checked.lyricsRepository.cached = true
        checked.lyricsRepository.recheck = 200_000_000
        checked.applySpotifyPlayback(update(TrackSnapshot(title: "Song", artist: "Artist", packageName: "spotify.web-api", mediaId: other, isrc: "USAAA2600001")), loadLyricsIfNeeded: true)
        while checked.status != .loaded { await Task.yield() }
        checked.applyManualCandidate(candidate)
        await settle(checked)
        check(checked.lyricsResult.lines == translated && checked.youtubeInfo != nil, "A failed LRCLIB choice lets cached lyrics get their translation and video")

        // LRCLIB results are saved for the song they were searched for, and Spotify repeats itself while somebody types.
        let searching = Model()
        searching.lyricsRepository.answer = answer
        let first = TrackSnapshot(title: "Song", artist: "Artist", packageName: "spotify.web-api", mediaId: other, isrc: "USAAA2600001")
        searching.applySpotifyPlayback(update(first), loadLyricsIfNeeded: true)
        await settle(searching)
        searching.inputTitle = "Song (live)"
        searching.manualCandidates = [candidate]
        searching.applySpotifyPlayback(update(first), loadLyricsIfNeeded: true)
        check(searching.inputTitle == "Song (live)" && searching.inputArtist == "Artist" && searching.manualCandidates.count == 1, "A search stays as it is typed")
        check(searching.savedTitle == "Song", "and is not remembered as the song's title")
        searching.applySpotifyPlayback(update(TrackSnapshot(title: "Next", artist: "Artist", packageName: "spotify.web-api", mediaId: played)), loadLyricsIfNeeded: true)
        check(searching.inputTitle == "Next" && searching.manualCandidates.isEmpty, "The next song begins with a search of its own")
        await settle(searching)

        // A language or provider setting is changed while the song is still being translated.
        let changed = Model()
        changed.lyricsRepository.answer = answer
        changed.supplementDelay = 60_000_000
        changed.applySpotifyPlayback(update(TrackSnapshot(title: "Song", artist: "Artist", packageName: "spotify.web-api", mediaId: other, isrc: "USAAA2600001")), loadLyricsIfNeeded: true)
        while !changed.aiLyricsGenerating { await Task.yield() }
        check(changed.youtubeRepository.requests == 0, "The video is asked for after the translation")
        for _ in 0..<2 {
            changed.regenerateCurrentAiSupplements(statusKey: "saved")
            await settle(changed)
            check(changed.lyricsResult.lines == translated && changed.youtubeInfo != nil && changed.youtubeRepository.requests == 1,
                  "Changing a setting loads the video background once, not \(changed.youtubeRepository.requests) times")
        }
        // Now while the video is being looked up, which the load does itself for a song whose details were known.
        let lookup = Model()
        lookup.lyricsRepository.answer = answer
        lookup.youtubeRepository.delay = 60_000_000
        lookup.applySpotifyPlayback(update(TrackSnapshot(title: "Song", artist: "Artist", packageName: "spotify.web-api", mediaId: other, isrc: "USAAA2600001")), loadLyricsIfNeeded: true)
        while lookup.youtubeRepository.requests == 0 { await Task.yield() }
        lookup.regenerateCurrentAiSupplements(statusKey: "saved")
        await settle(lookup)
        check(lookup.youtubeInfo != nil && lookup.youtubeRepository.requests == 2, "Changing a setting during the video lookup asks for the video again")

        // A song that starts by itself may use the answer that there are no lyrics. A reload asks the providers again.
        let missing = Model()
        missing.lyricsRepository.answer = { .init(trackKey: $0.stableKey, result: .empty("nothing"), artworkURL: cover, resolvedIsrc: "USAAA2600001", resolvedSpotifyTrackId: $0.trackId) }
        let without = TrackSnapshot(title: "Song", artist: "Artist", packageName: "spotify.web-api", mediaId: other, isrc: "USAAA2600001")
        for track in [without, TrackSnapshot(title: "Next", artist: "Artist", packageName: "spotify.web-api", mediaId: played), without] {
            missing.applySpotifyPlayback(update(track), loadLyricsIfNeeded: true)
            await settle(missing)
        }
        check(missing.lyricsRepository.loads.count == 3 && missing.lyricsRepository.forgotten.isEmpty, "Playing a song forgets nothing")
        missing.reloadLyrics(bypassCache: true)
        await settle(missing)
        check(missing.lyricsRepository.forgotten == ["\(without.stableKey) after 3 lookups"] && missing.lyricsRepository.loads.count == 4, "Reloading forgets that the song had no lyrics, then looks it up")
        print("Lyrics loading flow regression: \(count) checks passed")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="ivlyrics-loading-flow-") as directory:
    directory = Path(directory)
    models = (SRC / "Models.swift").read_text().replace("func text(settings: AppSettings) -> String", "@MainActor func text(settings: Settings) -> String")
    for name, source in [("Models", models), ("Fixtures", fixtures), ("Regression", checks)]:
        (directory / f"{name}.swift").write_text(source)
    executable = directory / "regression"
    subprocess.run(["swiftc", *(str(directory / f"{name}.swift") for name in ["Models", "Fixtures", "Regression"]),
                    *(str(SRC / f"{name}.swift") for name in ["Utilities", "TinySegmenter", "BoundedLRUCache"]), "-o", str(executable)], check=True)
    subprocess.run([str(executable)], check=True, timeout=60)
