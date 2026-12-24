
private struct FixtureReply {
    var status = 200
    var body = "[]"
    var error: URLError?
    var headers: [String: String] = [:]
}

private final class LrclibFixtureProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var recorded: [URLRequest] = []
    private static var reply: (URLRequest) -> FixtureReply = { _ in .init(status: 404) }
    private static var clock: TimeInterval = 0

    static var now: TimeInterval { lock.lock(); defer { lock.unlock() }; return clock }
    static func advance(_ seconds: TimeInterval) { lock.lock(); defer { lock.unlock() }; clock += seconds }

    static func reset(_ handler: @escaping (URLRequest) -> FixtureReply) {
        lock.lock(); defer { lock.unlock() }
        recorded = []; reply = handler
        clock += 120
    }

    static var requests: [URLRequest] {
        lock.lock(); defer { lock.unlock() }
        return recorded
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Self.lock.lock()
        Self.recorded.append(request)
        let handler = Self.reply
        Self.lock.unlock()
        let reply = handler(request)
        if let error = reply.error {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }
        let data = Data(reply.body.utf8)
        let headers = ["Content-Type": "application/json", "Content-Length": "\(data.count)"].merging(reply.headers) { _, new in new }
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .allowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

private var assertionCount = 0
private func check(_ value: @autoclosure () -> Bool, _ description: String) {
    assertionCount += 1
    if !value() { fatalError(description) }
}

private func query(_ request: URLRequest) -> [String: String] {
    Dictionary(uniqueKeysWithValues: (URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
}

private func label(_ request: URLRequest) -> String {
    let path = request.url!.path
    if path.contains("/get/") { return "id" }
    if path.hasSuffix("/get") { return "metadata" }
    let params = query(request)
    let english = (params["track_name"] ?? params["q"] ?? "").hasPrefix("English")
    let prefix = english ? "en:" : ""
    if let q = params["q"] { return prefix + (q.contains("Artist") ? "q:both" : "q:title") }
    return prefix + (params["album_name"] == nil ? "no-album" : "structured")
}

private func candidateBody(id: Int64 = 42, plain: String = "Alpha\nBeta", synced: String? = "[00:01.00]Alpha\n[00:05.00]Beta",
                           title: String = "Song", artist: String = "Artist", duration: Double = 120) -> String {
    var body: [String: Any] = ["id": id, "trackName": title, "artistName": artist, "albumName": "Album", "duration": duration,
                               "plainLyrics": plain]
    if let synced { body["syncedLyrics"] = synced }
    return String(data: try! JSONSerialization.data(withJSONObject: body), encoding: .utf8)!
}

private func savedSource(id: Int64 = 42, text: String = "Alpha\nBeta", fingerprint: String? = nil,
                         counts: [Int]? = nil, preferred: String = "synced", includeConstraints: Bool = true) -> SyncDataResult {
    let lines = text.components(separatedBy: "\n")
    var source: [String: Any] = ["provider": "lrclib", "lrclibId": id, "preferredLyricsSource": preferred]
    if includeConstraints {
        source["lyricsFingerprint"] = fingerprint ?? IvLyricsUtilities.lyricsFingerprint(text)
        source["lineCharCounts"] = counts ?? IvLyricsUtilities.lineCharCounts(lines)
    }
    var offset = 0
    let syncLines: [[String: Any]] = includeConstraints ? lines.enumerated().map { index, line in
        let length = IvLyricsUtilities.splitChars(line).count
        defer { offset += length }
        return ["start": offset, "end": offset + length - 1, "chars": (0..<length).map { Double(index * 5 + 1) + Double($0) * 0.1 }]
    } : []
    return SyncDataResult(syncBody: ["version": 2, "source": source, "lines": syncLines], provider: "lrclib", contributors: [])
}

// The same saved source with a different second line, for record 41290393.
private func withVerse(_ saved: SyncDataResult, _ verse: [String: Any]) -> SyncDataResult {
    var sync = saved
    var lines = sync.syncBody["lines"] as! [[String: Any]]
    lines[1] = verse
    sync.syncBody["lines"] = lines
    return sync
}

private func times(_ count: Int, from first: Double) -> [Double] {
    (0..<count).map { first + Double($0) / 10 }
}

private func startsMs(_ count: Int, from first: Int64) -> [Int64] {
    (0..<count).map { first + Int64($0) * 100 }
}

private func syllableTexts(_ lines: [LyricsLine]) -> [[String]] {
    lines.map { line in line.syllables.map(\.text) }
}

@main
private struct LrclibPlaybackChecks {
    static func main() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LrclibFixtureProtocol.self]
        // Deliberately poisoned configuration: production must strip these headers.
        config.httpAdditionalHeaders = ["Authorization": "Bearer synthetic-spotify-token", "Cookie": "session=synthetic",
                                        "Origin": "https://xpui.app.spotify.com", "Referer": "https://xpui.app.spotify.com/"]
        let client = LrclibHTTPClient(configuration: config, now: { LrclibFixtureProtocol.now })
        let repo = PlaybackProbe(client: client)
        let track = TrackSnapshot(title: "Song", artist: "Artist", album: "Album", isrc: "USABC1234567", durationMs: 120_000)
        let pinned = savedSource()
        var spotify = SpotifyTrackMatch(json: ["name": "Song", "artists": [["name": "Artist"]]], requireIsrc: false)!
        spotify.englishTitle = "English Song"; spotify.englishArtist = "Artist"

        let spacingFixture = try String(contentsOfFile: CommandLine.arguments[3], encoding: .utf8)
        let payload = try JSONSerialization.jsonObject(with: Data(spacingFixture.utf8)) as! [String: Any]
        let song = TrackSnapshot(title: payload["trackName"] as! String, artist: payload["artistName"] as! String,
                                 album: payload["albumName"] as! String, durationMs: 261_500)
        LrclibFixtureProtocol.reset { _ in .init(body: spacingFixture) }
        let lyrics = try await repo.synced(track: song)
        let expected = (payload["plainLyrics"] as! String).components(separatedBy: "\n")
        check(lyrics?.lines.map(\.text) == expected, "LRCLIB 41290393 should restore spaces, got: \(lyrics?.lines.map(\.text) ?? [])")
        check(lyrics?.lines.map(\.startTimeMs) == [0, 9180], "Line timestamps unchanged")
        let manualCandidate = try await repo.candidate(track: song, custom: "")!
        let manualLyrics = try await repo.manualLyrics(candidate: manualCandidate)
        check(manualLyrics.lines.map(\.text) == expected, "Manual LRCLIB restores the same spaces")
        let savedText = (payload["syncedLyrics"] as! String).components(separatedBy: "\n")
            .map { String($0.split(separator: "]", maxSplits: 1)[1]) }.joined(separator: "\n")
        let saved = savedSource(id: 41290393, text: savedText)
        let savedKaraoke = try await repo.karaoke(track: song, sync: saved)
        check(savedKaraoke?.lines.map(\.startTimeMs) == [1000, 6000], "Saved source timing still applies")
        check(savedKaraoke?.lines.map(\.text) == expected,
              "Sync-applied lines show the restored spaces, got: \(savedKaraoke?.lines.map(\.text) ?? [])")
        let verse = savedKaraoke?.lines.last?.syllables ?? []
        check(verse.count == 40 && verse[5..<9].map(\.text) == ["'", "s ", "o", "n "] && verse.last?.text == "?",
              "Each gap stays with the character before it, got: \(verse.map(\.text))")
        check(verse.map(\.startTimeMs) == startsMs(40, from: 6000), "Character timing unchanged")

        let wordStarts = [9.18, 10.08, 10.24, 10.36, 10.84, 11.12, 11.32, 11.58, 11.84, 12.08, 12.3]
        let wordTimes = zip([7, 2, 3, 5, 3, 3, 4, 2, 3, 3, 5], wordStarts).flatMap { Array(repeating: $1, count: $0) }
        let words = try await repo.karaoke(track: song, sync: withVerse(saved,
            ["start": 15, "end": 54, "granularity": "word", "chars": wordTimes]))?.lines.last?.syllables ?? []
        check(words.map(\.text) == ["Satan's ", "on ", "our ", "side, ", "why ", "not ", "join ", "us ", "for ", "the ", "ride?"],
              "Word timing ends each word with its restored space, got: \(words.map(\.text))")
        check(words.map(\.startTimeMs) == wordStarts.map { Int64(($0 * 1000).rounded()) }, "Word timing unchanged")

        let parts: [[String: Any]] = [
            ["id": "a", "role": "lead", "ranges": [["start": 15, "end": 54]], "chars": times(40, from: 10)],
            ["id": "b", "role": "background", "ranges": [["start": 15, "end": 21], ["start": 50, "end": 54]], "join": [1],
             "chars": times(12, from: 10.5)],
            ["id": "c", "role": "background", "ranges": [["start": 22, "end": 26]], "chars": times(5, from: 11)],
        ]
        let vocal = try await repo.karaoke(track: song, sync: withVerse(saved,
            ["start": 15, "end": 54, "chars": times(40, from: 10), "parallel": ["parts": parts]]))?.lines.last
        check(vocal?.text == expected[1] && vocal?.vocalParts.map(\.text) == [expected[1], "Satan's ride?", "on our"],
              "Vocal parts show restored spaces inside ranges only, got: \(vocal?.vocalParts.map(\.text) ?? [])")
        check(vocal?.vocalParts.last?.syllables.map(\.text) == ["o", "n ", "o", "u", "r"]
              && vocal?.vocalParts.first?.syllables.map(\.startTimeMs) == startsMs(40, from: 10000),
              "Part timing unchanged and no gap after a range's last character")

        // A plain LRCLIB result cached before the sync was published still takes it after a disk round trip.
        let shown = try await repo.synced(track: song)!
        let cached = await repo.diskRoundTrip(shown)
        check(cached?.lines.map(\.text) == expected && cached?.lines.map(\.syncSourceText) == savedText.components(separatedBy: "\n"),
              "Disk cache keeps the shown and the timed text")
        let reapplied = SyncDataApplier.applyWithDiagnostics(baseLyrics: cached?.lines ?? [], syncBody: saved.syncBody, track: song)
        check(reapplied.lines.map(\.text) == expected && reapplied.lines.map(\.startTimeMs) == [1000, 6000],
              "Cached LRCLIB lines still take saved timing: \(reapplied.diagnostics)")
        let policy = shown.withSelection(providerId: "lrclib", selectionPolicyKey: "provider-policy-v2|fixture")
        let reusesCurrent = await repo.reusesDiskEntry(await repo.marked(policy))
        let reusesStale = await repo.reusesDiskEntry(policy)
        let reusesManual = await repo.reusesDiskEntry(policy.withSelection(providerId: "lrclib", selectionPolicyKey: "manual"))
        check(reusesCurrent && !reusesStale && reusesManual,
              "LRCLIB lyrics cached before their spaces were restored reload, while a manual choice stays")

        // Up to 2.0.27 community sync was shifted by 30% of the length difference between editions that
        // share an ISRC, and the shifted times are in the disk cache.
        let community = LyricsResult(lines: reapplied.lines, providerLabel: "ivLyrics sync-data + LRCLIB", detail: "", karaoke: true,
                                     providerId: "lrclib", selectionPolicyKey: "provider-policy-v2|fixture" + LrcParser.lrclibTextCacheRevision,
                                     syncType: "character", syncPoints: 26)
        let reusesShifted = await repo.reusesDiskEntry(community)
        let reusesRecorded = await repo.reusesDiskEntry(await repo.marked(community))
        let reusesManualTiming = await repo.reusesDiskEntry(community.withSelection(providerId: "lrclib", selectionPolicyKey: "manual"))
        check(!reusesShifted && reusesRecorded && reusesManualTiming,
              "Community timing cached with the old shift reloads once, while a manual choice stays")
        let unison = community.withSelection(providerId: "unison", selectionPolicyKey: "provider-policy-v2|fixture")
        let reusesUnison = await repo.reusesDiskEntry(await repo.marked(unison))
        check(reusesUnison, "Community timing on a provider with its own timing revision stays reusable")

        let edge = candidateBody(plain: "Go,  go!\n你好世界\nOther word?\nunrelated row\ntwo words",
                                 synced: "[00:01.00]Go, go!\n[00:02.00]\n[00:03.00]你好世界\n[00:04.00]Otherword!\n[00:05.00]twowords")
        LrclibFixtureProtocol.reset { _ in .init(body: edge) }
        let edgeLyrics = try await repo.synced(track: track)
        check(edgeLyrics?.lines.map(\.text) == ["Go,  go!", "", "你好世界", "Otherword!", "two words"],
              "Restore only missing whitespace on matching lines")

        // LRCLIB text with two radicals (U+2F9C and U+2F47, shown like 足 and 日). Community syncs
        // fingerprint the record as stored, radicals included.
        let rawRows = ["還る切符が\u{2F9C}りない", "\u{2F47}が暮れる"]
        let rawSources = rawRows.map(Optional.some)
        let shownRows = ["還る切符が足りない", "日が暮れる"]
        let radicalBody = candidateBody(id: 4242, plain: rawRows.joined(separator: "\n"),
                                        synced: "[00:01.00]\(rawRows[0])\n[00:05.00]\(rawRows[1])")
        LrclibFixtureProtocol.reset { _ in .init(body: radicalBody) }
        let providerRows = try await repo.synced(track: track)!
        check(providerRows.lines.map(\.text) == rawRows, "the provider keeps LRCLIB's text")
        let stored = await repo.marked(providerRows.withSelection(providerId: "lrclib", selectionPolicyKey: "provider-policy-v2|fixture"))
        check(stored.lines.map(\.text) == shownRows, "every surface reads folded ideographs, got: \(stored.lines.map(\.text))")
        check(stored.lines.map(\.sourceText) == rawSources && stored.lines.map(\.id) == providerRows.lines.map(\.id)
              && stored.lines.map(\.startTimeMs) == [1000, 5000],
              "folded lines keep LRCLIB's text for community sync, their identity and times")
        let reread = await repo.diskRead(stored)
        check(reread?.lines == stored.lines, "a cached row reads back like a fresh one")
        let olderEntry = providerRows.withSelection(providerId: "lrclib",
                                                    selectionPolicyKey: "provider-policy-v2|fixture" + LrcParser.lrclibTextCacheRevision)
        let olderRead = await repo.diskRead(olderEntry)
        check(olderRead?.lines.map(\.text) == shownRows && olderRead?.lines.map(\.sourceText) == rawSources,
              "an entry saved before folding reads back folded, got: \(olderRead?.lines.map(\.text) ?? [])")
        let manualRadicals = try await repo.manualLyrics(candidate: try await repo.candidate(track: track, custom: "")!)
        check(manualRadicals.lines.map(\.text) == shownRows && manualRadicals.lines.map(\.sourceText) == rawSources,
              "a manual LRCLIB choice is folded too, got: \(manualRadicals.lines.map(\.text))")

        // A sync made on LRCLIB's text applies to the provider's lines as the lookup does, and to the
        // cached copy when it arrives later, with an exact fingerprint match and the same result.
        let radicalSync = savedSource(id: 4242, text: rawRows.joined(separator: "\n"))
        let fromProvider = try await repo.karaoke(track: track, sync: radicalSync)
        check(fromProvider?.lines.map(\.text) == shownRows
              && fromProvider?.lines.first?.syllables.map(\.text) == ["還", "る", "切", "符", "が", "足", "り", "な", "い"],
              "karaoke from LRCLIB's lines shows folded syllables, got: \(fromProvider?.lines.first?.syllables.map(\.text) ?? [])")
        let later = SyncDataApplier.applyWithDiagnostics(baseLyrics: reread?.lines ?? [], syncBody: radicalSync.syncBody, track: track)
        check(later.diagnostics.contains { $0.hasPrefix("source fingerprint matched") }
              && !later.diagnostics.contains { $0.contains("fallback") },
              "the cached copy matches the saved fingerprint exactly: \(later.diagnostics)")
        check(later.lines.map(\.text) == fromProvider?.lines.map(\.text)
              && syllableTexts(later.lines) == fromProvider.map { syllableTexts($0.lines) }
              && later.lines.map { $0.syllables.map(\.startTimeMs) } == [startsMs(9, from: 1000), startsMs(5, from: 6000)],
              "a later sync renders the cached copy the same, at unchanged times")
        var wordSync = radicalSync
        wordSync.syncBody["lines"] = [
            ["start": 0, "end": 8, "granularity": "word", "chars": [1, 1, 1.2, 1.2, 1.2, 1.5, 1.5, 1.5, 1.5]],
            ["start": 9, "end": 13, "granularity": "word", "chars": [5, 5, 5.3, 5.3, 5.3]],
        ]
        let radicalWords = SyncDataApplier.applyWithDiagnostics(baseLyrics: reread?.lines ?? [], syncBody: wordSync.syncBody, track: track)
        check(syllableTexts(radicalWords.lines) == [["還る", "切符が", "足りない"], ["日が", "暮れる"]]
              && radicalWords.lines.first?.syllables.map(\.startTimeMs) == [1000, 1200, 1500],
              "word timing collapses into folded words, got: \(syllableTexts(radicalWords.lines))")
        var partSync = radicalSync
        var partLines = radicalSync.syncBody["lines"] as! [[String: Any]]
        partLines[1]["parallel"] = ["parts": [
            ["id": "a", "role": "lead", "ranges": [["start": 9, "end": 13]], "chars": times(5, from: 6)],
            ["id": "b", "role": "background", "ranges": [["start": 9, "end": 10]], "chars": times(2, from: 6.05)],
        ]]
        partSync.syncBody["lines"] = partLines
        let vocalLine = SyncDataApplier.applyWithDiagnostics(baseLyrics: reread?.lines ?? [], syncBody: partSync.syncBody, track: track).lines.last
        check(vocalLine?.text == "日が暮れる" && vocalLine?.vocalParts.map(\.text) == ["日が暮れる", "日が"]
              && vocalLine?.vocalParts.last?.syllables.map(\.text) == ["日", "が"]
              && vocalLine?.vocalParts.last?.syllables.map(\.startTimeMs) == [6050, 6150],
              "vocal parts show folded radicals, got: \(vocalLine?.vocalParts.map(\.text) ?? [])")

        // A timed row that lost a space and holds a radical shows both repairs.
        let spacedBody = candidateBody(id: 4243, plain: "還る切符が\u{2F9C}りない 夜明けまで", synced: "[00:01.00]還る切符が\u{2F9C}りない夜明けまで")
        LrclibFixtureProtocol.reset { _ in .init(body: spacedBody) }
        let spacedShown = await repo.marked(try await repo.synced(track: track)!)
        check(spacedShown.lines.map(\.text) == ["還る切符が足りない 夜明けまで"]
              && spacedShown.lines.map(\.sourceText) == [Optional("還る切符が\u{2F9C}りない夜明けまで")],
              "the shown row adds the space and folds the radical, got: \(spacedShown.lines.map(\.text))")
        let spacedApplied = SyncDataApplier.applyWithDiagnostics(baseLyrics: spacedShown.lines,
            syncBody: savedSource(id: 4243, text: "還る切符が\u{2F9C}りない夜明けまで").syncBody, track: track)
        let spacedLine = spacedApplied.lines.first
        check(spacedApplied.diagnostics.contains { $0.hasPrefix("source fingerprint matched") }
              && spacedLine?.text == "還る切符が足りない 夜明けまで"
              && spacedLine?.syllables.map(\.text)[5..<10] == ["足", "り", "な", "い ", "夜"]
              && spacedLine?.syllables.map(\.startTimeMs) == startsMs(14, from: 1000),
              "the gap ends its word next to a folded radical, got: \(spacedLine?.syllables.map(\.text) ?? []) \(spacedApplied.diagnostics)")

        // Every radical in both blocks shows as one BMP scalar: its ideograph, or itself.
        let block = String(String.UnicodeScalarView((0x2E80...0x2FDF).compactMap(Unicode.Scalar.init)))
        let blockCount = block.unicodeScalars.count
        let blockLine = SyncDataApplier.applyWithDiagnostics(baseLyrics: [LyricsLine(startTimeMs: 1000, endTimeMs: 90_000, text: block)],
            syncBody: ["version": 5, "lines": [["start": 0, "end": blockCount - 1, "chars": times(blockCount, from: 1)]]], track: track).lines.first
        var foldedRadicals = 0
        for (original, shown) in zip(block.unicodeScalars, blockLine?.syllables.map(\.text) ?? []) {
            let scalars = Array(shown.unicodeScalars)
            check(scalars.count == 1 && scalars[0].value <= 0xFFFF, "one BMP scalar for U+\(String(original.value, radix: 16))")
            guard scalars[0] != original else { continue }
            foldedRadicals += 1
            check(scalars[0].properties.isUnifiedIdeograph, "folds to an ideograph: U+\(String(original.value, radix: 16))")
        }
        check(blockLine?.syllables.count == blockCount && foldedRadicals == 216,
              "214 Kangxi and two supplement radicals fold, got \(foldedRadicals)")

        // Every miss in the entire custom stage precedes the first official ID GET.
        LrclibFixtureProtocol.reset { request in
            request.url!.host == "lrclib.net" ? .init(body: candidateBody()) : .init(status: 404)
        }
        let fallback = try await repo.candidate(track: track, spotify: spotify, sync: pinned)
        let ordered = LrclibFixtureProtocol.requests
        check(fallback?.canonicalLrclibId == 42, "Official fallback preserves the pinned ID")
        check(ordered.map(label) == ["id", "metadata", "structured", "no-album", "q:both", "q:title", "en:no-album", "en:q:both", "en:q:title", "id"], "Full ordered custom stage precedes official /get/{id}")
        check(ordered.prefix(9).allSatisfy { $0.url!.host == "mirror.test" } && ordered.last!.url!.host == "lrclib.net", "Hosts never interleave")
        check(ordered.prefix(9).allSatisfy { $0.timeoutInterval > 0 && $0.timeoutInterval <= 5 }, "Every custom native request is bounded to five seconds")
        for request in ordered {
            check(request.httpMethod == "GET" && request.httpBody == nil, "Playback is read-only")
            for name in ["Authorization", "Cookie", "Origin", "Referer"] {
                check(request.value(forHTTPHeaderField: name) == nil, "No credential or Spotify context forwarded: \(name)")
            }
        }

        LrclibFixtureProtocol.reset { _ in .init(body: candidateBody(id: 9001)) }
        let direct = try await repo.candidate(track: track, sync: pinned)
        check(LrclibFixtureProtocol.requests.count == 1 && label(LrclibFixtureProtocol.requests[0]) == "id", "Known source is attempted by ID first")
        check(direct?.id == 9001 && direct?.canonicalLrclibId == 42, "Content-validated saved identity survives mirror ID aliases")
        let karaoke = try await repo.karaoke(track: track, sync: pinned)
        check(karaoke?.karaoke == true && karaoke?.lines.map(\.text) == ["Alpha", "Beta"], "Real sync applier renders the validated revision")

        // Same ID and exact line counts are insufficient when the fingerprint disagrees.
        LrclibFixtureProtocol.reset { request in
            let body = candidateBody(plain: "Omega\nZeta", synced: "[00:01.00]Omega\n[00:05.00]Zeta")
            return .init(body: request.url!.host == "lrclib.net" ? candidateBody() : (request.url!.path.hasSuffix("/search") ? "[\(body)]" : body))
        }
        let corrected = try await repo.candidate(track: track, sync: pinned)
        check(corrected?.plainLyrics == "Alpha\nBeta", "Matching metadata/ID cannot override a conflicting mirror fingerprint")
        check(LrclibFixtureProtocol.requests.count == 7 && LrclibFixtureProtocol.requests.prefix(6).allSatisfy { $0.url!.host == "mirror.test" }, "Rejected revisions exhaust custom fallbacks before official")

        LrclibFixtureProtocol.reset { request in .init(body: request.url!.path.hasSuffix("/search") ? "[\(candidateBody())]" : candidateBody()) }
        let shapeMismatch = try await repo.candidate(track: track, sync: savedSource(counts: [4, 5]))
        check(shapeMismatch?.canonicalLrclibId == 42 && LrclibFixtureProtocol.requests.last!.url!.host == "lrclib.net", "Contradictory saved counts reject mirror content even when its fingerprint matches")
        LrclibFixtureProtocol.reset { _ in .init(body: candidateBody()) }
        let idOnly = try await repo.candidate(track: track, sync: savedSource(includeConstraints: false))
        check(idOnly?.canonicalLrclibId == 42 && LrclibFixtureProtocol.requests.count == 1 && LrclibFixtureProtocol.requests.last!.url!.host == "mirror.test", "A trusted legacy pinned ID is accepted from the mirror when no content constraints exist")
        LrclibFixtureProtocol.reset { request in
            let body = candidateBody(id: request.url!.host == "lrclib.net" ? 42 : 9001)
            return .init(body: request.url!.path.hasSuffix("/search") ? "[\(body)]" : body)
        }
        let legacyAlias = try await repo.candidate(track: track, sync: savedSource(includeConstraints: false))
        check(legacyAlias?.canonicalLrclibId == 42 && LrclibFixtureProtocol.requests.count == 7, "A legacy ID mismatch exhausts the mirror before official fallback")
        LrclibFixtureProtocol.reset { request in
            let body = request.url!.host == "lrclib.net" ? candidateBody() : candidateBody(id: 9001, plain: "Omega\nZeta", synced: "[00:01.00]Omega\n[00:05.00]Zeta")
            return .init(body: request.url!.path.hasSuffix("/search") ? "[\(body)]" : body)
        }
        let countsOnlyAlias = try await repo.candidate(track: track, sync: savedSource(fingerprint: ""))
        check(countsOnlyAlias?.canonicalLrclibId == 42 && countsOnlyAlias?.plainLyrics == "Alpha\nBeta" && LrclibFixtureProtocol.requests.count == 7, "Equal counts with a different private ID cannot inherit the pinned identity")
        LrclibFixtureProtocol.reset { _ in .init(body: candidateBody(id: 9001)) }
        var merged = pinned
        merged.syncBody["lines"] = [["start": 0, "end": 8, "chars": (0..<9).map { Double($0 + 1) }]]
        let sourceShape = try await repo.candidate(track: track, sync: merged)
        check(sourceShape?.canonicalLrclibId == 42 && LrclibFixtureProtocol.requests.count == 1, "Saved source row counts take precedence over merged timing/display counts")

        LrclibFixtureProtocol.reset { _ in .init(body: candidateBody(id: 777)) }
        let unpinned = try await repo.candidate(track: track)
        check(unpinned?.id == 777 && unpinned?.canonicalLrclibId == 0, "Arbitrary mirror IDs never acquire authoring identity")
        let fingerprintOnly = try await repo.candidate(track: track, sync: savedSource(id: 0))
        check(fingerprintOnly?.canonicalLrclibId == 0, "Fingerprint matching without a saved canonical ID cannot invent one")

        LrclibFixtureProtocol.reset { _ in .init(body: candidateBody(plain: "Plain\nOnly", synced: "[00:01.00]Other\n[00:05.00]Text")) }
        let plain = try await repo.candidate(track: track, sync: savedSource(text: "Plain\nOnly", preferred: "plain"))
        check(plain?.preferredLyricsSource == "plain" && plain?.useSyncedLyrics() == false, "Saved plain/synced revision preference is preserved")
        let alternate = try await repo.candidate(track: track, sync: savedSource(text: "Plain\nOnly", preferred: "synced"))
        check(alternate?.preferredLyricsSource == "plain" && alternate?.canonicalLrclibId == 42, "The other variant can satisfy the saved canonical fingerprint and shape")

        // The pre-existing official-only fingerprint compatibility path remains available.
        LrclibFixtureProtocol.reset { _ in .init(body: candidateBody()) }
        let official = try await repo.candidate(track: track, sync: pinned, custom: "")!
        let officialBase = LrcParser.parseSynced(official.syncedLyrics, durationMs: track.durationMs)
        let compatibility = SyncDataApplier.applyWithDiagnostics(baseLyrics: officialBase,
            syncBody: savedSource(fingerprint: "old-official-fingerprint").syncBody, track: track,
            currentProvider: "lrclib", currentLrclibId: official.canonicalLrclibId)
        check(!compatibility.lines.isEmpty, "Existing official ID/exact-shape compatibility is retained")
        let untrusted = SyncDataApplier.applyWithDiagnostics(baseLyrics: officialBase,
            syncBody: savedSource(fingerprint: "old-official-fingerprint").syncBody, track: track,
            currentProvider: "lrclib", currentLrclibId: unpinned!.canonicalLrclibId)
        check(untrusted.lines.isEmpty, "Untrusted mirror ID cannot enable fingerprint compatibility")

        for failure in ["empty", "malformed", "network", "rate-limit", "server"] {
            LrclibFixtureProtocol.reset { request in
                if request.url!.host == "lrclib.net" { return .init(body: candidateBody()) }
                switch failure {
                case "empty": return .init(body: request.url!.path.hasSuffix("/search") ? "[]" : "{}")
                case "malformed": return .init(body: "{broken JSON")
                case "network": return .init(error: URLError(.notConnectedToInternet))
                case "rate-limit": return .init(status: 429)
                default: return .init(status: 503)
                }
            }
            let result = try await repo.candidate(track: track)
            check(result?.canonicalLrclibId == 42, "Official fallback after \(failure)")
            let customCount = LrclibFixtureProtocol.requests.filter { $0.url!.host == "mirror.test" }.count
            check(customCount == (["empty", "malformed"].contains(failure) ? 5 : 1), "404/empty/malformed continue; fatal failures may end only their host stage")
        }

        for status in [408, 429, 503] {
            LrclibFixtureProtocol.reset { _ in .init(status: status, headers: ["Retry-After": "30"]) }
            for sync in [Optional<SyncDataResult>.none, pinned] {
                do {
                    _ = try await repo.candidate(track: track, spotify: spotify, sync: sync, custom: "")
                    fatalError("Official outage was mistaken for missing lyrics")
                } catch let error as HTTPStatusError {
                    check(error.statusCode == status, "Official transient status is preserved")
                }
            }
            check(LrclibFixtureProtocol.requests.count == (status == 408 ? 2 : 1), "Official failure never fans out into search variants; 429/503 share cooldown across loads")
            if status != 408 {
                LrclibFixtureProtocol.advance(29)
                do { _ = try await client.get(base: LrclibEndpoint.officialBase, path: "search", timeout: 5) }
                catch let error as HTTPStatusError { check(error.retryAfterSeconds == 1, "Retry-After is not shortened by a subsequent load") }
                check(LrclibFixtureProtocol.requests.count == 1, "Cooldown rejects another path without network")
                LrclibFixtureProtocol.advance(1)
                do { _ = try await client.get(base: LrclibEndpoint.officialBase, path: "get", timeout: 5) } catch {}
                check(LrclibFixtureProtocol.requests.count == 2, "Host becomes eligible when cooldown expires")
            }
        }
        LrclibFixtureProtocol.reset { _ in .init(error: URLError(.timedOut)) }
        do {
            _ = try await repo.candidate(track: track, spotify: spotify, custom: "")
            fatalError("Official timeout was mistaken for missing lyrics")
        } catch let error as URLError { check(error.code == .timedOut, "Network failures terminate the official search stage") }
        check(LrclibFixtureProtocol.requests.count == 1, "Timeout does not amplify requests")

        let retryDate = DateFormatter()
        retryDate.locale = Locale(identifier: "en_US_POSIX")
        retryDate.timeZone = TimeZone(secondsFromGMT: 0)
        retryDate.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        LrclibFixtureProtocol.reset { _ in .init(status: 503, headers: ["Retry-After": retryDate.string(from: Date().addingTimeInterval(30))]) }
        do { _ = try await client.get(base: LrclibEndpoint.officialBase, path: "get", timeout: 5) }
        catch let error as HTTPStatusError { check((error.retryAfterSeconds ?? 0) > 28, "HTTP-date Retry-After is retained") }
        do { _ = try await client.get(base: LrclibEndpoint.officialBase, path: "search", timeout: 5) } catch {}
        check(LrclibFixtureProtocol.requests.count == 1, "HTTP-date cooldown prevents immediate retries")

        for header in ["999999999999999", "invalid"] {
            LrclibFixtureProtocol.advance(300)
            LrclibFixtureProtocol.reset { _ in .init(status: 429, headers: ["Retry-After": header]) }
            do { _ = try await client.get(base: LrclibEndpoint.officialBase, path: "get", timeout: 5) } catch {}
            do {
                _ = try await client.get(base: LrclibEndpoint.officialBase, path: "search", timeout: 5)
                fatalError("Expected host cooldown")
            } catch let error as HTTPStatusError {
                check(error.retryAfterSeconds == (header == "invalid" ? 5 : 300), "Retained cooldown has a bounded duration and a default for malformed headers")
            }
            check(LrclibFixtureProtocol.requests.count == 1, "Bounded cooldown rejects network requests")
        }

        LrclibFixtureProtocol.reset { request in
            if label(request) == "no-album" { return .init(body: "[\(candidateBody(id: 77))]") }
            return .init(status: 404)
        }
        let noAlbum = try await repo.candidate(track: track)
        check(noAlbum?.id == 77 && LrclibFixtureProtocol.requests.map(label) == ["metadata", "structured", "no-album"], "No-album fallback is tried before free text")

        LrclibFixtureProtocol.reset { request in
            if label(request) == "en:q:title" { return .init(body: "[\(candidateBody(id: 88, title: "English Song"))]") }
            return .init(status: 404)
        }
        let english = try await repo.candidate(track: track, spotify: spotify)
        check(english?.id == 88 && LrclibFixtureProtocol.requests.count == 8, "English fallback runs inside the custom stage")
        check(LrclibFixtureProtocol.requests.allSatisfy { $0.url!.host == "mirror.test" }, "English custom success makes no official lyric request")

        LrclibFixtureProtocol.reset { request in
            if request.url!.host == "lrclib.net", label(request) == "q:title" { return .init(body: "[\(candidateBody())]") }
            return .init(status: 404)
        }
        let officialSearch = try await repo.candidate(track: track)
        check(officialSearch != nil && LrclibFixtureProtocol.requests.map(label) == ["metadata", "structured", "no-album", "q:both", "q:title", "metadata", "structured", "no-album", "q:both", "q:title"], "Official host repeats the full playback fallback chain")

        LrclibFixtureProtocol.reset { _ in .init(status: 404) }
        let absent = try await repo.candidate(track: track, spotify: spotify)
        check(absent == nil && LrclibFixtureProtocol.requests.count == 16, "Only after both complete stages miss can the caller try other providers")

        LrclibFixtureProtocol.reset { request in .init(body: request.url!.path.hasSuffix("/search") ? "[]" : candidateBody()) }
        try await repo.manual(); await repo.manualID()
        check(LrclibFixtureProtocol.requests.count == 4 && LrclibFixtureProtocol.requests.allSatisfy { $0.url!.host == "lrclib.net" }, "Manual/editor search and selection remain official-only")

        let stage = LrclibLookupStage(base: "https://mirror.test/api", startedAt: 100)
        let firstTimeout = try stage.timeout(default: 47, now: 100), remainingTimeout = try stage.timeout(default: 47, now: 118)
        check(firstTimeout == 5, "Custom per-request budget is five seconds")
        check(remainingTimeout == 2, "All requests share the remaining twenty-second stage budget")
        do { _ = try stage.timeout(default: 47, now: 120); fatalError("Expired stage accepted") }
        catch LrclibLookupError.stageExhausted { assertionCount += 1 }
        LrclibFixtureProtocol.reset { _ in .init(body: candidateBody()) }
        let cancelled = Task { try await repo.candidate(track: track) }
        cancelled.cancel()
        do { _ = try await cancelled.value; fatalError("Cancelled load completed") }
        catch is CancellationError { assertionCount += 1 }
        check(LrclibFixtureProtocol.requests.isEmpty, "Cancellation starts neither custom nor official requests")

        for (input, expected) in [("", ""), (" \n", ""), ("HTTPS://MIRROR.TEST:443/", "https://mirror.test/api"),
                                   ("https://mirror.test/api///", "https://mirror.test/api"),
                                   ("http://127.0.0.1:8080", "http://127.0.0.1:8080/api"),
                                   ("http://100.100.100.100:8080/api/", "http://100.100.100.100:8080/api"),
                                   ("http://server.local/api", "http://server.local/api"),
                                   ("http://[::1]:8080/lyrics/api", "http://[::1]:8080/lyrics/api"),
                                   ("https://lrclib.net/api/", "")] {
            check(LrclibEndpoint.normalized(input) == expected, "Normalize \(input)")
        }
        for input in ["mirror.test", "http://mirror.test/api", "http://8.8.8.8/api", "http://100.63.255.255/api", "http://100.128.0.1/api", "http://192.168.0.1.evil.test/api", "file:///etc/passwd", "javascript:alert(1)", "ftp://mirror.test", "https://", "https://user:pass@mirror.test/api",
                      "https://mirror.test?key=test", "https://mirror.test/api#key", "https://mirror.test/api?", "https://mirror.test/api#",
                      "https://mirror.test:0", "https://mirror.test:65536", "https://mirror.test/a/../api", "https://mirror.test/%2e%2e/api",
                      "https://mirror.test/has space", "https://mirror.test/a\\b", "https://mirror.test/%0aapi"] {
            check(LrclibEndpoint.normalized(input) == nil, "Reject invalid or credential-bearing URL")
        }

        let suite = "ivLyrics.lrclib-checks.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        check(settings.lrclibCustomEndpoint.isEmpty, "Old defaults have an empty endpoint")
        settings.importCloudSettings(["ui_lang": "ko"])
        check(settings.lrclibCustomEndpoint.isEmpty, "Old config imports decode without a new field")
        check(settings.setLrclibCustomEndpoint("HTTPS://MIRROR.TEST:443/"), "Save valid endpoint")
        let reloaded = AppSettings(defaults: defaults)
        check(reloaded.lrclibCustomEndpoint == "https://mirror.test/api", "Normalized endpoint survives reinitialization")
        let exported = reloaded.exportCloudSettings()
        check(exported[LrclibEndpoint.settingsKey] as? String == reloaded.lrclibCustomEndpoint, "Export includes normalized endpoint")
        settings.importCloudSettings(["ui_lang": "en"])
        check(settings.lrclibCustomEndpoint == reloaded.lrclibCustomEndpoint, "Old config import preserves an existing endpoint")
        for invalid: Any in [42, NSNull(), "https://user:secret@bad.test"] {
            settings.importCloudSettings([LrclibEndpoint.settingsKey: invalid])
            check(settings.lrclibCustomEndpoint == reloaded.lrclibCustomEndpoint, "Invalid imports cannot overwrite a valid endpoint")
        }
        settings.importCloudSettings([LrclibEndpoint.settingsKey: "https://second.test/"])
        check(settings.lrclibCustomEndpoint == "https://second.test/api", "Import normalizes a new endpoint")
        settings.importCloudSettings([LrclibEndpoint.settingsKey: ""])
        check(settings.lrclibCustomEndpoint.isEmpty && AppSettings(defaults: defaults).lrclibCustomEndpoint.isEmpty, "Explicit blank imports persist clearing")
        defaults.set("https://user:secret@bad.test", forKey: LrclibEndpoint.settingsKey)
        check(settings.exportCloudSettings()[LrclibEndpoint.settingsKey] == nil, "Exports cannot leak invalid legacy URL credentials")
        let migrated = AppSettings(defaults: defaults)
        check(migrated.lrclibCustomEndpoint.isEmpty && defaults.string(forKey: LrclibEndpoint.settingsKey) == "", "Unsafe old defaults migrate to official-only")

        var first = AppSettings.Snapshot(lrclibCustomEndpoint: "https://first.test/api")
        var second = first; second.lrclibCustomEndpoint = "https://second.test/api"
        let firstKey = await repo.cacheKey(first), secondKey = await repo.cacheKey(second)
        check(firstKey != secondKey, "Endpoint is part of disk and provider-selection cache identity")
        first.lrclibCustomEndpoint = ""; let emptyKey = await repo.cacheKey(first)
        check(emptyKey != firstKey && emptyKey != secondKey, "Clearing endpoint cannot resurrect another host's cached selection")
        await repo.updateLrclibEndpoint("https://first.test/api")
        await repo.seed(firstKey)
        let seeded = await repo.cached(firstKey)
        check(seeded.0 && seeded.1 && seeded.2 && seeded.3, "Real disk/memory/sync caches and active load are seeded")
        await repo.updateLrclibEndpoint("https://FIRST.test:443/api/")
        let same = await repo.cached(firstKey)
        check(same.0 && same.1 && same.2 && same.3, "Equivalent normalized URL preserves valid cache")
        await repo.updateLrclibEndpoint("https://second.test/api")
        let cleared = await repo.cached(firstKey)
        check(!cleared.0 && !cleared.1 && !cleared.2 && !cleared.3, "Endpoint changes clear real disk/memory/sync caches and invalidate in-flight loads")
        await repo.seed(secondKey); await repo.updateLrclibEndpoint("")
        let reset = await repo.cached(secondKey)
        check(!reset.0 && !reset.1 && !reset.2 && !reset.3, "Clearing endpoint invalidates every prior selection")

        // Real loopback HTTP checks the session delegate and streaming byte limit,
        // including responses without Content-Length. No URLProtocol is involved.
        let native = LrclibHTTPClient()
        let fixture = CommandLine.arguments[2]
        do {
            _ = try await native.get(base: fixture + "/redirect", path: "get", timeout: 5)
            fatalError("Redirect was accepted")
        } catch let error as HTTPStatusError {
            check(error.statusCode == 302, "Native transport refuses redirects before following them")
        }
        for path in ["length", "stream"] {
            do {
                _ = try await native.get(base: fixture + "/" + path, path: "get", timeout: 5)
                fatalError("Oversized response was accepted")
            } catch let error as URLError {
                check(error.code == .dataLengthExceedsMaximum, "Native transport bounds \(path) payloads; error=\(error.code.rawValue)")
            }
        }

        print("PASS \(assertionCount) optimized Swift LRCLIB checks: native GET order, pinned revisions, fallback, trust, budgets, cancellation, cache invalidation, URL validation, defaults/import/export")
    }
}
