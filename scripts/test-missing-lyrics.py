#!/usr/bin/env python3
"""Count what the production repository requests for a song without lyrics, at its first play and at later ones.

The complete repository with every provider is compiled as in the Spotify module. A URL protocol answers for all
servers and a movable clock stands in for the time, so nothing uses the network.
"""
from pathlib import Path
import json
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT / "spotify-tweak/Core"
manifest = json.loads((CORE / "sources.json").read_text())


def replaced(source, before, after):
    assert source.count(before) == 1, before
    return source.replace(before, after)


# LRCLIB has a session of its own, which ignores registered protocols.
changes = {
    "LyricsRepository.swift": ("Int64(Date().timeIntervalSince1970 * 1000)", "Clock.shared.nowMs"),
    "LrclibPlaybackHTTP.swift": ("configuration: URLSessionConfiguration = .ephemeral", "configuration: URLSessionConfiguration = Server.configuration"),
}
checks = r'''
import Foundation

final class Clock: @unchecked Sendable {
    static let shared = Clock()
    private let lock = NSLock()
    private var ms: Int64 = 1_800_000_000_000
    var nowMs: Int64 { lock.withLock { ms } }
    func advance(minutes: Int64) { lock.withLock { ms += minutes * 60_000 } }
}

/// Answers for every server that the providers ask. By default none of them has lyrics.
final class Server: URLProtocol {
    enum Answer { case json(String), text(String), status(Int), offline, timeout }
    static let configuration: URLSessionConfiguration = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Server.self]
        return configuration
    }()
    private static let lock = NSLock()
    nonisolated(unsafe) private static var answers: [String: Answer] = [:]
    nonisolated(unsafe) private static var log: [String] = []
    static func reset(_ answers: [String: Answer] = [:]) { lock.withLock { Self.answers = answers; log = [] } }
    static var requests: [String] { lock.withLock { log } }

    /// The addresses of Open Lyrics and LyricsPlus are known by their queries.
    static func source(of url: URL) -> String {
        let query = Set(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.map(\.name) ?? [])
        switch url.host {
        case "api.spotify.com": return url.path.contains("/tracks/") ? "spotify track" : "spotify search"
        case "ivlis.kr": return "community sync index"
        case "lyrics.api.ivl.is": return "community sync"
        case "lrc.red": return url.path.hasPrefix("/s/") ? "lrc.red recording" : "lrc.red search"
        case "unison.boidu.dev": return "unison"
        case "lrclib.net": return url.path.hasSuffix("/search") ? "lrclib search" : "lrclib record"
        case "mirror.test": return "own lrclib server"
        default:
            if url.path.hasSuffix("/v2/lyrics/get") { return "lyricsplus" }
            if query == ["isrc"] { return "open lyrics server" }
            return query.contains("term") ? "open lyrics catalog" : (query == ["q"] ? "open lyrics search" : "open lyrics song")
        }
    }

    static func track(id: String, title: String = "Song", isrc: String = "USAAA2600001") -> Answer {
        .json(#"{"id":"\#(id)","name":"\#(title)","artists":[{"name":"Artist"}],"duration_ms":180000,"external_ids":{"isrc":"\#(isrc)"},"album":{"name":"Album","images":[{"url":"https://i.scdn.co/image/cover","width":640,"height":640}]}}"#)
    }

    private static func usualAnswer(_ source: String, _ url: URL) -> Answer {
        switch source {
        case "spotify track": return track(id: url.lastPathComponent)
        case "community sync index": return .json(#"{"schema":1}"#)
        case "lrc.red search": return .json(#"{"hits":[]}"#)
        case "open lyrics search", "lrclib search": return .json("[]")
        case "open lyrics catalog": return .json(#"{"results":[]}"#)
        default: return .status(404)
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!, source = Self.source(of: url)
        let answer = Self.lock.withLock {
            Self.log.append(source)
            return Self.answers[source + url.path] ?? Self.answers[source] ?? Self.usualAnswer(source, url)
        }
        var status = 200, body = ""
        switch answer {
        case .json(let text), .text(let text): body = text
        case .status(let code): status = code
        case .offline: client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return
        case .timeout: client?.urlProtocol(self, didFailWithError: URLError(.timedOut)); return
        }
        // Some providers leave a server alone for a while after a failure. A moment is enough here.
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Retry-After": "0.001"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main struct Checks {
    static let allProviders = ["open-lyrics", "lrcred", "lyricsplus", "unison", "lrclib"]
    static let song = track("1")
    nonisolated(unsafe) static var count = 0
    static func check(_ value: Bool, _ message: String) {
        count += 1
        if !value { print("FAIL \(message)"); exit(1) }
    }
    static func track(_ id: String, title: String = "Song", album: String = "Album", isrc: String = "", durationMs: Int64 = 180_000) -> TrackSnapshot {
        TrackSnapshot(title: title, artist: "Artist", album: album, packageName: "spotify.web-api",
                      mediaId: "spotify:track:" + String(repeating: "0", count: 22 - id.count) + id, isrc: isrc, durationMs: durationMs)
    }
    static func settings(_ providers: [String] = allProviders, server: String = "") -> AppSettings.Snapshot {
        .init(enabledLyricsProviderOrder: providers, lrclibCustomEndpoint: server)
    }

    struct Play {
        var loaded: LyricsRepository.LoadedLyrics, named: [LyricsRepository.ResolvedSpotifyMetadata], requests: [String]
        var asked: Set<String> { Set(requests) }
    }
    final class Player {
        let repository: LyricsRepository
        init(_ root: URL) {
            let name = "ivlyrics.missing-lyrics." + UUID().uuidString
            suites.append(name)
            repository = LyricsRepository(localLyricsStore: LocalLyricsStore(root: root.appendingPathComponent(name)),
                                          diskCache: LyricsDiskCache(namespace: "lyrics", maxEntries: 10, rootDirectory: root.appendingPathComponent(name)),
                                          syncDataResponseCache: RawResponseDiskCache(namespace: "sync", maxEntries: 10, formatVersion: 2, rootDirectory: root.appendingPathComponent(name)),
                                          defaults: UserDefaults(suiteName: name)!, secureStore: SecureStringStore(service: name))
        }
        func play(_ track: TrackSnapshot = song, _ settings: AppSettings.Snapshot = Checks.settings(), token: String = "token") async -> Play {
            var named: [LyricsRepository.ResolvedSpotifyMetadata] = []
            let before = Server.requests.count
            let loaded = try! await repository.loadLyrics(track: track, settings: settings, spotifyUserAccessToken: token, onSpotifyMetadataResolved: { named.append($0) })
            return Play(loaded: loaded, named: named, requests: Array(Server.requests.dropFirst(before)))
        }
    }
    nonisolated(unsafe) static var suites: [String] = []

    static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        URLProtocol.registerClass(Server.self)
        defer { for name in suites { UserDefaults.standard.removePersistentDomain(forName: name) } }
        let everySource: Set<String> = ["spotify track", "lrc.red recording", "lrc.red search", "lyricsplus", "unison", "open lyrics server",
                                        "open lyrics search", "open lyrics catalog", "lrclib record", "lrclib search"]

        // The first play asks everybody. The next ones, and the look ahead in the queue, ask nobody and say the same.
        var player = Player(root)
        let first = await player.play()
        check(first.asked == everySource.union(["community sync index"]) && first.loaded.result.lines.isEmpty, "The first play asks every source: \(first.requests)")
        for _ in 0..<2 {
            let next = await player.play()
            check(next.requests.isEmpty, "A song without lyrics is looked up once, not \(next.requests.count) requests more")
            check(next.loaded.result == first.loaded.result && next.loaded.trackKey == first.loaded.trackKey && next.loaded.resolvedIsrc == "USAAA2600001"
                  && next.loaded.resolvedSpotifyTrackId == song.trackId && next.loaded.artworkURL == first.loaded.artworkURL && next.loaded.artworkURL != nil,
                  "The app shows the same as after the lookup")
            check(next.named.last?.isrc == "USAAA2600001" && next.named.last?.artworkURL == first.loaded.artworkURL, "The background video and the cover still get the song")
        }
        let polled = await player.play(track("1", isrc: "USAAA2600001"))
        check(polled.requests.isEmpty, "Whether the player names the ISRC doesn't matter")
        print("REQUESTS first=\(first.requests.count) next=0")

        // Another song, other names, another length or other providers are another question.
        for (name, other, options) in [
            ("Another song", track("2"), settings()), ("Another title", track("1", title: "Lied"), settings()), ("Another album", track("1", album: ""), settings()),
            ("Another length", track("1", durationMs: 200_000), settings()), ("Another recording", track("1", isrc: "USAAA2600002"), settings()),
            ("Another provider order", song, settings(allProviders.reversed())), ("Fewer providers", song, settings(["unison"])), ("An own LRCLIB server", song, settings(server: "https://mirror.test/api")),
        ] {
            let asked = await player.play(other, options).requests
            check(!asked.isEmpty, "\(name) is looked up")
        }
        await player.repository.updateLrclibEndpoint("")

        // Half an hour at first, then for as long as the song has been without lyrics, up to a day.
        player = Player(root)
        _ = await player.play()
        for (minutes, asks) in [(29, false), (2, true), (30, false), (2, true), (62, false), (2, true), (10 * 24 * 60, true), (23 * 60, false), (2 * 60, true)] as [(Int64, Bool)] {
            Clock.shared.advance(minutes: minutes)
            let requests = await player.play().requests
            check(requests.isEmpty != asks, "\(minutes) minutes later the song is \(asks ? "looked up again" : "remembered")")
        }
        Clock.shared.advance(minutes: -60)
        let clockSetBack = await player.play().requests
        check(!clockSetBack.isEmpty, "An answer from the future doesn't count")

        // Lyrics that somebody added meanwhile appear by themselves, and the song is then like any other.
        let record = #"{"id":7,"trackName":"Song","artistName":"Artist","albumName":"Album","duration":180,"syncedLyrics":"[00:01.00]First line\n[00:03.00]Second line"}"#
        player = Player(root)
        _ = await player.play()
        Server.reset(["lrclib record": .json(record)])
        let early = await player.play()
        check(early.requests.isEmpty, "Nobody is asked before that")
        Clock.shared.advance(minutes: 31)
        let found = await player.play()
        check(found.loaded.result.lines.map(\.text) == ["First line", "Second line"], "New lyrics are found after half an hour")
        let cached = await player.play()
        check(cached.loaded.result.lines == found.loaded.result.lines && cached.asked.isSubset(of: ["community sync index"]), "and come from the cache afterwards: \(cached.requests)")
        Server.reset()

        // What the user does by hand asks again, for the song or for all of them.
        for (name, isForOneSong, act) in [
            ("a reload", true, { await $0.forgetMissingLyrics(song.stableKey) }),
            ("clearing the cache of the song", true, { await $0.clearCacheForTrack(song.stableKey) }),
            ("clearing the cache", false, { await $0.clearCache() }),
        ] as [(String, Bool, (LyricsRepository) async -> Void)] {
            player = Player(root)
            _ = await player.play()
            _ = await player.play(track("12"))
            await act(player.repository)
            let requests = await player.play().requests, other = await player.play(track("12")).requests
            check(!requests.isEmpty && other.isEmpty == isForOneSong, "\(name) looks up \(isForOneSong ? "this song" : "every song") again")
        }

        // Only the provider that failed is asked again. Spotify names the song every time, and its names and the
        // list of community syncs matter to LRCLIB alone.
        let spotify: Set<String> = ["spotify track", "spotify search"]
        func provider(of source: String) -> Set<String> {
            let name = source.components(separatedBy: " ")[0]
            return everySource.filter { $0.hasPrefix(name) && !spotify.contains($0) || ["spotify", "community"].contains(name) && $0.hasPrefix("lrclib") }
        }
        let failures: [(String, Server.Answer)] = [("HTTP 500", .status(500)), ("HTTP 429", .status(429)), ("HTTP 403", .status(403)), ("no network", .offline),
                                                   ("a timeout", .timeout), ("a sign-in page", .text("<html>Sign in</html>")), ("another form of answer", .json(#"{"message":"later"}"#))]
        for source in everySource.sorted() + ["community sync index"] {
            for (name, failure) in failures {
                // An exact record without lyrics is followed by the search, and the index can be any object.
                if case .json = failure, ["lrclib record", "community sync index"].contains(source) { continue }
                // The player names the ISRC here. Without Spotify's answer the English title is still missing.
                let song = track("3", isrc: "USAAA2600001")
                player = Player(root)
                Server.reset([source: failure])
                let failed = await player.play(song)
                check(failed.loaded.result.lines.isEmpty, "\(source) with \(name) finds nothing")
                try await Task.sleep(nanoseconds: 2_000_000)
                let next = await player.play(song).asked.subtracting(spotify)
                check(!next.isEmpty && next.isSubset(of: provider(of: source).union(["community sync index"])), "After \(name) only the provider of \(source) is asked again: \(next)")
                try await Task.sleep(nanoseconds: 2_000_000)
                Server.reset()
                Clock.shared.advance(minutes: 6)
                let again = await player.play(song).asked.subtracting(spotify)
                check(!again.isEmpty && again.isSubset(of: provider(of: source).union(["community sync index"])), "\(source) with \(name) has not said that there are no lyrics")
                let answered = await player.play(song).requests
                check(answered.isEmpty, "The answer of \(source) counts after \(name)")
                Clock.shared.advance(minutes: 23)
                let others = await player.play(song).requests
                check(others.isEmpty, "The answers of the others still count")
                Clock.shared.advance(minutes: 2)
                let expired = await player.play(song).asked
                check(expired.isSuperset(of: everySource), "and all of them end together: \(expired)")
            }
        }
        // It then finds the lyrics.
        player = Player(root)
        Server.reset(["lrclib record": .status(500), "lrclib search": .status(500)])
        _ = await player.play()
        Server.reset(["lrclib record": .json(record)])
        try await Task.sleep(nanoseconds: 2_000_000)
        let recovered = await player.play()
        check(recovered.loaded.result.lines.count == 2 && recovered.asked == ["spotify track", "lrclib record"], "The provider that failed brings the lyrics: \(recovered.asked)")
        // Without any answer nothing is known about the song, neither now nor for how long it had no lyrics.
        player = Player(root)
        Server.reset(Dictionary(uniqueKeysWithValues: everySource.map { ($0, .offline) }))
        _ = await player.play(track("1", isrc: "USAAA2600001"))
        Server.reset()
        Clock.shared.advance(minutes: 40)
        _ = await player.play()
        Clock.shared.advance(minutes: 31)
        let afterOffline = await player.play().asked
        check(afterOffline.isSuperset(of: everySource), "A lookup without a connection doesn't count: \(afterOffline)")

        // The same for the second step of a source that knows the song.
        let recording = #"{"isrc":"USAAA2600001","title":"Song","artist":"Artist"}"#
        let catalog = #"{"results":[{"trackId":1,"trackName":"Song","artistName":"Artist","collectionName":"Album","trackTimeMillis":180000}]}"#
        let structured = #"[{"hash":"1","title":"Song","artist":"Artist","album":"Album","duration":180}]"#
        for (name, answers, isAnswer) in [
            ("A recording without lyrics", ["lrc.red recording/s/USAAA2600001.json": .json(recording)], true),
            ("A recording whose lyrics fail", ["lrc.red recording/s/USAAA2600001.json": .json(recording), "lrc.red recording/s/USAAA2600001.lrc": .status(502)], false),
            ("A catalog song without lyrics", ["open lyrics catalog": .json(catalog)], true),
            ("A catalog song whose lyrics fail", ["open lyrics catalog": .json(catalog), "open lyrics song": .status(502)], false),
            ("A structured song without lyrics", ["open lyrics search": .json(structured), "open lyrics song": .json(#"{"lyrics":[]}"#)], true),
            ("A structured song with an unknown answer", ["open lyrics search": .json(structured), "open lyrics song": .json("{}")], false),
            ("A server with an error in its answer", ["open lyrics server": .json(#"{"error":"busy"}"#)], false),
            ("A server without lyrics for the song", ["open lyrics server": .json(#"{"primary":null,"tracks":[],"lines":[]}"#)], true),
            ("A request that a server does not accept", ["open lyrics server": .status(400), "lrc.red recording": .status(422)], true),
        ] as [(String, [String: Server.Answer], Bool)] {
            player = Player(root)
            Server.reset(answers)
            _ = await player.play()
            let next = await player.play().requests
            check(next.isEmpty == isAnswer, "\(name) \(isAnswer ? "counts" : "is asked for again")")
        }

        // An own LRCLIB server that is down can still have the lyrics.
        for (name, answer, isAnswer) in [("down", .status(503), false), ("silent", .timeout, false), ("empty", .status(404), true)] as [(String, Server.Answer, Bool)] {
            player = Player(root)
            Server.reset(["own lrclib server": answer])
            let options = settings(server: "https://mirror.test/api")
            _ = await player.play(song, options)
            try await Task.sleep(nanoseconds: 2_000_000)
            let next = await player.play(song, options)
            check(next.requests.isEmpty == isAnswer, "An own server that is \(name) \(isAnswer ? "has answered" : "is asked again")")
        }

        // Without an ISRC most sources can't be asked, and Spotify can name it later.
        player = Player(root)
        Server.reset()
        for _ in 0..<2 {
            let unnamed = await player.play(song, token: "")
            check(!unnamed.requests.isEmpty && unnamed.loaded.resolvedIsrc.isEmpty, "A song is looked up again while its ISRC is unknown")
        }

        // The song was skipped while its lookup was running.
        player = Player(root)
        let skipped = Task { [player] in try await player.repository.loadLyrics(track: song, settings: settings(), spotifyUserAccessToken: "token") }
        while Server.requests.count < 4 { await Task.yield() }
        skipped.cancel()
        _ = try? await skipped.value
        let afterSkip = await player.play().requests
        check(!afterSkip.isEmpty, "A lookup that was cut short is repeated")

        // Only so many songs are remembered.
        player = Player(root)
        for index in 0...300 { _ = await player.play(track(String(1000 + index), isrc: "USAAA2600001"), settings(["unison"]), token: "") }
        let newest = await player.play(track("1300", isrc: "USAAA2600001"), settings(["unison"]), token: "").requests
        let oldest = await player.play(track("1000", isrc: "USAAA2600001"), settings(["unison"]), token: "").requests
        check(newest.isEmpty && !oldest.isEmpty, "The oldest of more than 300 songs is looked up again")

        // The Spotify module has a retry button, which loads the song that is already there.
        let storage = root.appendingPathComponent("module")
        suites.append(CoreRepository.persistenceDomain(for: storage))
        let module = CoreRepository(store: LocalLyricsStore(root: storage), storageDirectory: storage, settings: settings())
        func load(_ id: String) async throws -> Int {
            let before = Server.requests.count
            let result = try await module.load(track(id, isrc: "USAAA2600001"), onCached: { _ in })
            check(result == nil, "The module finds nothing")
            return Server.requests.count - before
        }
        for (id, asks) in [("4", true), ("5", true), ("4", false), ("5", false), ("5", true), ("4", false), ("5", false)] {
            let requests = try await load(id)
            check((requests > 0) == asks, "The module \(asks ? "asks for" : "remembers") the song: \(requests) requests")
        }
        print("MISSING_LYRICS_CHECKS_PASSED assertions=\(count)")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="ivlyrics-missing-lyrics-") as directory:
    work = Path(directory)
    sources = []
    for path in manifest["sources"]:
        source = ROOT / path
        if source.name in changes:
            copy = work / source.name
            copy.write_text(replaced(source.read_text(), *changes[source.name]))
            source = copy
        sources.append(str(source))
    (work / "Checks.swift").write_text(checks)
    binary = work / "checks"
    subprocess.run(["xcrun", "swiftc", "-swift-version", manifest["swift_version"], "-parse-as-library",
                    *sources, str(work / "Checks.swift"), "-o", str(binary)], check=True)
    subprocess.run([str(binary), str(work)], check=True, timeout=120)
