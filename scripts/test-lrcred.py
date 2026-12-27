#!/usr/bin/env python3
"""Exercise the production lrc.red provider helpers, word timing and provider wiring.

No network or device required: a URL protocol supplies synthetic HTTP responses.
"""
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "ivLyrics-IOS"
models = (SRC / "Models.swift").read_text()
production = models[models.index("enum InstrumentalBreakMarker {"):models.index("enum LyricsTextShaping {")]
production += models[models.index("struct LyricsResult:"):models.index("struct ManualLrclibCandidate:")]
unison = (SRC / "UnisonLyricsProvider.swift").read_text()
unison = unison[:unison.index("    struct FetchOutcome:")] + unison[unison.index("    struct ExternalParsedLyrics:"):]
unison = unison[:unison.index("    static func fetch(")] + unison[unison.index("    private static func parseTtmlLyrics("):]
unison = unison[:unison.index("    private static func isExactMetadataMatch(")] + unison[unison.index("    private static func normalizeMetadata("):]
lrcred = (SRC / "LrcRedLyricsProvider.swift").read_text()
utilities = (SRC / "Utilities.swift").read_text()
settings = (SRC / "AppSettings.swift").read_text()
repository = (SRC / "LyricsRepository.swift").read_text()
model = (SRC / "AppViewModel.swift").read_text()


def declaration(text, marker):
    start = text.index(marker)
    end = text.index("{", start) + 1
    depth = 1
    while depth:
        depth += (text[end] == "{") - (text[end] == "}")
        end += 1
    return text[start:end]


# Default order: Open Lyrics, then lrc.red, enabled by default.
providers = settings[settings.index("static let lyricsProviders"):settings.index("static let defaultLyricsProviderOrder")]
ids = re.findall(r'id: (?:"([^"]+)"|LrcRedLyricsProvider\.providerId)', providers)
ids = [value or "lrcred" for value in ids]
assert ids[:2] == ["open-lyrics", "lrcred"], ids
lrcred_entry = providers[providers.index("LrcRedLyricsProvider.providerId"):]
lrcred_entry = lrcred_entry[:lrcred_entry.index(")")]
assert "defaultEnabled: false" not in lrcred_entry
fallback = declaration(settings, "var automaticWordSyncFallback: Bool")
assert "lyricsTypeKaraoke" in fallback and "enabledLyricsProviderOrder.count > 1" in fallback
# Repository: three concurrent lookups in priority order, and the lrc.red fallback before synced lyrics.
assert "private static let maxConcurrentProviderLookups = 3" in repository
assert '"open-lyrics", LrcRedLyricsProvider.providerId, "lyricsplus", "unison"' in repository
assert "break typeSearch" in repository and "settings.preferLyricsTypeOverProviderOrder || wordSyncFallback" in repository
assert "lookup.cancel()" in repository and "defer { lookups.cancel() }" in repository
assert "Self.hasCurrentProviderTiming" in declaration(repository, "private func getMemoryCachedLyrics(")
assert "Self.hasCurrentProviderTiming" in declaration(repository, "private func reusableDiskCachedLyrics(")
fresh_lookup = declaration(repository, "private func runWordSync(")
assert "else if fresh.hasLineTiming" in fresh_lookup
assert fresh_lookup.index("else if fresh.hasLineTiming") < fresh_lookup.index("recordIsrc = fresh.recordIsrc") < fresh_lookup.index("requestWordSync(")
assert "type: AppSettings.lyricsTypeSynced" in declaration(repository, "func generateWordTiming(")
persist = declaration(repository, "private func persistWordSync(")
assert persist.count("LyricsTimingUpgrade.upgrades(") == 2
# The view model requests timing once the base shows, and drops it on every reload or track change.
pipeline = declaration(model, "private func runLyricsPipeline(")
assert pipeline.index("startWordTimingIfNeeded(track: resolvedTrack, base: baseResult)") < pipeline.index("applyLyricsSupplements(")
assert "resetWordTiming()" in declaration(model, "private func cancelLyricsLoadTask()")
did_set = model[model.index("@Published private(set) var lyricsResult"):model.index("@Published private(set) var baseLyricsResult")]
assert "LyricsTimingUpgrade.retime(lyricsResult, with: timed)" in did_set

order = declaration(settings, "static func normalizedLyricsProviderOrder(")
window = declaration(repository, "private final class ProviderLookupWindow")

prelude = r'''
import Foundation
extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    func nfkc() -> String { precomposedStringWithCompatibilityMapping }
    func regexReplacing(_ pattern: String, with replacement: String) -> String { replacingOccurrences(of: pattern, with: replacement, options: .regularExpression) }
}
struct HTTPStatusError: Error { var statusCode: Int; var message: String }
enum IvLyricsUtilities { static func firstNonEmpty(_ values: String...) -> String { values.first(where: { !$0.isEmpty }) ?? "" } }
'''
prelude += declaration(utilities, "struct IncompleteLyricsLookup") + "\n"
prelude += "enum OrderProbe {\n    static let defaultLyricsProviderOrder = " + str(ids).replace("'", '"') + "\n" + order + "\n}\n"
prelude += window.replace("private final class", "final class") + "\n"
cache_revision = re.search(r"private static let providerTimingCacheRevision = .*", repository).group()
cache_check = declaration(repository, "private static func hasCurrentProviderTiming(")
prelude += "enum CacheProbe {\n" + cache_revision + "\n" + cache_check.replace("private ", "") + "\n}\n"
variants = declaration(repository, "private struct ProviderVariants").replace("private ", "")
selection = repository.split("        var selected: LyricsResult?", 1)[1].split("        try checkSyncDataLoad(syncDataLoad)", 1)[0]
prelude += variants + r'''
enum AppSettings {
    static let lyricsTypeKaraoke = "karaoke", lyricsTypeSynced = "synced", lyricsTypePlain = "plain"
    struct Snapshot {
        var automaticWordSyncFallback = true, preferLyricsTypeOverProviderOrder = false
        var lrcRedSyncedEnabled: Bool
        func isLyricsTypeEnabled(providerId: String, type: String) -> Bool {
            providerId != "lrcred" || type != "synced" || lrcRedSyncedEnabled
        }
    }
}
func select(_ variants: [ProviderVariants], lrcRedSyncedEnabled: Bool = true) async throws -> String {
    let providerOrder = variants.map(\.providerId)
    let settings = AppSettings.Snapshot(lrcRedSyncedEnabled: lrcRedSyncedEnabled)
    let syncDataProviders = Set<String>()
    func log(_ message: String) {}
    func loadOnce(_ providerId: String) async throws -> ProviderVariants? { variants.first { $0.providerId == providerId } }
    func canProviderParticipate(providerId: String, type: String, syncDataAvailable: Bool) -> Bool { true }
    var selected: LyricsResult?''' + selection + '''
    return "\\(selectedProvider)/\\(selectedType)"
}
'''

checks = r'''
var assertions = 0
func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    assertions += 1
    if !condition() { fatalError(message) }
}
typealias P = LrcRedLyricsProvider

check(P.normalizeIsrc("jps-600600052") == "JPS600600052", "ISRC separators and case are normalized")
check(P.normalizeIsrc("NOT-AN-ISRC") == "", "Invalid ISRCs are rejected")
check(P.stripEnhancedLrcTags("[00:01.00]<00:01.00>Hello <00:01.50>world") == "[00:01.00]Hello world", "Enhanced LRC tags are removed")
check(P.titleMatchScore(actual: "Song", expected: "Song") == 1, "Exact titles match")
check(P.titleMatchScore(actual: "Song (Remastered 2011)", expected: "Song") == 0.9, "Version labels may differ")
check(P.titleMatchScore(actual: "Song (Part II)", expected: "Song") == 0, "Other parts are different songs")
check(P.titleMatchScore(actual: "Song - Live", expected: "Song") == 0.9, "A live suffix is a version label")
check(P.sameArtist(actual: "Artist feat. Other", expected: "Artist"), "Featured artists may be listed")
check(!P.sameArtist(actual: "Other", expected: "Artist"), "Different artists never match")
check(P.normalizeString("Beyoncé") == "beyonce", "Latin accents fold")
check(P.normalizeString("ガッツ") == "ガッツ", "Japanese voicing marks stay")
check(P.buildSearchQueries(title: "Song (feat. X)", artist: "Artist") == ["Song (feat. X) Artist", "Song (feat. X)", "Song Artist", "Song"], "Search queries")
let exact = P.scoreSearchHit(["title": "Song", "artist": "Artist", "isrc": "GBARL1901205", "duration": 200], title: "Song", artist: "Artist", durationSeconds: 200)
let far = P.scoreSearchHit(["title": "Song", "artist": "Artist", "isrc": "GBARL1901206", "duration": 260], title: "Song", artist: "Artist", durationSeconds: 200)
check(exact != nil && far != nil && exact! > far!, "Duration ranks matching hits")
check(P.scoreSearchHit(["title": "Song", "artist": "Other", "isrc": "GBARL1901205"], title: "Song", artist: "Artist", durationSeconds: 0) == nil, "Wrong artist is rejected")
check(P.parseRetryAfterMs("120") == 120_000 && P.parseRetryAfterMs(nil) == 0, "Retry-After seconds")
let epoch = Date(timeIntervalSince1970: 0)
check(P.parseRetryAfterMs("Thu, 01 Jan 1970 00:20:00 GMT", now: epoch) == 1_200_000, "Retry-After HTTP date")
check(P.parseRetryAfterMs("infinity") == 0, "Invalid Retry-After safely falls back")

let response = """
{"id":"GBARL1901205","lyrics":{"timing":"word","lines":[
 {"text":"Hello world","begin":1.0,"end":2.5,"words":[[{"text":"Hello","begin":1.0,"end":1.4}],[{"text":"wor","begin":1.6,"end":1.9},{"text":"ld","begin":1.9,"end":2.2}]]},
 {"text":"日本 語","begin":3,"end":4,"words":[[{"text":"日本","begin":3,"end":3.5}],[{"text":"語","begin":3.6,"end":3.9}]]}
]}}
"""
let timed = try! P.parseWordSyncResponse(response, expectedIsrc: "GBARL1901205")
check(timed.count == 2, "Every response line is parsed")
check(timed[0].syllables.map(\.text) == ["Hello ", "world"], "Spaces stay with the previous word")
check(timed[0].syllables.map(\.startTimeMs) == [1000, 1600] && timed[0].syllables.map(\.endTimeMs) == [1400, 2200], "Word timing")
check(timed[1].syllables.map(\.text) == ["日本 ", "語"] && timed[1].startTimeMs == 3000, "CJK words and line timing")
check(timed[0].syllables.allSatisfy { $0.sourceGranularity == "word" }, "Generated timing is word granular")
check((try? P.parseWordSyncResponse(response, expectedIsrc: "GBARL1901206")) == nil, "Another recording is rejected")
check((try? P.parseWordSyncResponse(response.replacingOccurrences(of: "\"word\"", with: "\"line\""), expectedIsrc: "GBARL1901205")) == nil, "Line timing is not word timing")
check((try? P.parseWordSyncResponse(response.replacingOccurrences(of: "\"wor\"", with: "\"war\""), expectedIsrc: "GBARL1901205")) == nil, "Words must match their line")

let ttml = """
<tt xmlns="http://www.w3.org/ns/ttml" xmlns:lrc="http://lrc.red/lyric-ttml-internal" xmlns:ttm="http://www.w3.org/ns/ttml#metadata" lrc:timing="Line" xml:lang="ja"><body dur="3:57.373"><div begin="14.570" end="27.741"><p begin="14.570" end="20.428" lrc:key="L1" ttm:agent="v1">Hello world</p><p begin="20.728" end="27.741" lrc:key="L2" ttm:agent="v1">日本 語</p></div></body></tt>
"""
let parsed = try! UnisonLyricsProvider.parseExternalLyrics(ttml, format: "ttml", durationMs: 237_373)
check(parsed.synced && !parsed.karaoke && parsed.lines.map(\.text) == ["Hello world", "日本 語"], "lrc.red line TTML is synced lyrics")

func parseTTML(_ body: String, rootAttributes: String = "") -> UnisonLyricsProvider.ExternalParsedLyrics {
    try! UnisonLyricsProvider.parseExternalLyrics(
        "<tt \(rootAttributes)><body><div>\(body)</div></body></tt>", format: "ttml", durationMs: 30_000
    )
}
let plain = parseTTML("<p>First</p><p>Second</p>")
check(!plain.synced && !plain.karaoke && plain.lines.map(\.text) == ["First", "Second"], "TTML with no starts stays plain")
check(plain.lines.allSatisfy { !$0.isTimed }, "Untimed paragraphs have no playback range")
for rootAttributes in [#"timing="None""#, #"xmlns:lrc="urn:lrcred" lrc:timing=" nOnE ""#] {
    let declaredPlain = parseTTML(#"<p begin="0s"><span begin="5s" dur="1s">First</span></p><p begin="10s">Second</p>"#,
                                  rootAttributes: rootAttributes)
    check(!declaredPlain.synced && !declaredPlain.karaoke && declaredPlain.lines.map(\.text) == ["First", "Second"],
          "Timing None overrides authored timestamps")
    check(declaredPlain.lines.allSatisfy { !$0.isTimed }, "Timing None produces plain playback rows")
}
let inferred = parseTTML("""
<p><span><span begin="5s" dur="1s">First</span></span></p>
<p>Untimed aside</p>
<p><span begin="10s" end="11.5s">Second</span></p>
""")
check(inferred.synced && inferred.karaoke && inferred.lines.map(\.text) == ["First", "Second"],
      "Timed playback skips untimed paragraphs and keeps descendant word timing")
check(inferred.lines.map(\.startTimeMs) == [5000, 10000] && inferred.lines.map(\.endTimeMs) == [6000, 11500],
      "Nested starts and authored end/duration bound the rows")
check(inferred.lines.map { $0.syllables.first?.startTimeMs } == [5000, 10000], "Words keep their original times")
check(inferred.plainLines?.map(\.text) == ["First", "Untimed aside", "Second"], "Plain variant keeps mixed TTML text in source order")
let invalid = parseTTML(#"<p begin="NaN">First</p><p begin="infinity">Second</p>"#)
check(!invalid.synced && invalid.lines.allSatisfy { !$0.isTimed }, "Nonfinite starts leave TTML plain")
let vocals = parseTTML("""
<p begin="0s" dur="2s" ttm:agent="v1">Intro</p>
<p ttm:agent="v2"><span begin="5s" end="5.3s">A</span><span begin="5.3s" end="5.5s">B</span>
<span ttm:role="x-bg" ttm:agent="v1"><span begin="5.6s" dur="0.5s">(Echo)</span></span></p>
""", rootAttributes: #"xmlns:ttm="urn:ttm""#)
check(vocals.lines.map(\.startTimeMs) == [0, 5000] && vocals.lines.map(\.endTimeMs) == [2000, 6100],
      "Explicit zero and the background end stay valid")
check(vocals.lines[1].speaker == "CUSTOM" && vocals.lines[1].vocalParts.map(\.role) == ["lead", "background"],
      "Speakers and background parts are preserved")
check(vocals.lines[1].vocalParts[0].syllables.map(\.startTimeMs) == [5000, 5300], "Character timing is preserved")

var base = LyricsResult(lines: parsed.lines, providerLabel: "lrc.red synced", detail: P.attribution, karaoke: false,
                        providerId: "lrcred", selectionPolicyKey: "policy")
check(LyricsTimingUpgrade.canUpgrade(base), "Line-timed lrc.red lyrics can receive word timing")
let plainBase = LyricsResult(lines: plain.lines, providerLabel: "lrc.red plain", detail: P.attribution, karaoke: false,
                             providerId: "lrcred", selectionPolicyKey: "policy")
check(!LyricsTimingUpgrade.canUpgrade(plainBase), "Plain lrc.red cannot request word timing")
let reloadedPlain = try! JSONDecoder().decode(LyricsResult.self, from: JSONEncoder().encode(plainBase))
check(!LyricsTimingUpgrade.canUpgrade(reloadedPlain), "Plain lrc.red stays ineligible after cache reload")
check(!LyricsTimingUpgrade.canUpgrade(base.withSelection(providerId: "lrcred", selectionPolicyKey: "manual")),
      "Manual results keep their timing")
check(!CacheProbe.hasCurrentProviderTiming(base) && !CacheProbe.hasCurrentProviderTiming(plainBase),
      "Stale automatic lrc.red entries are invalidated")
check(!CacheProbe.hasCurrentProviderTiming(base.withSelection(providerId: "unison", selectionPolicyKey: "policy"))
      && !CacheProbe.hasCurrentProviderTiming(base.withSelection(providerId: "open-lyrics", selectionPolicyKey: "policy")),
      "Stale results from the other TTML users are invalidated")
check(CacheProbe.hasCurrentProviderTiming(base.withSelection(providerId: "lrclib", selectionPolicyKey: "manual")),
      "Manual cache entries remain current")
let otherSynced = ProviderVariants(providerId: "other", synced: base, plain: plainBase)
let redPlain = ProviderVariants(providerId: "lrcred", plain: plainBase)
let redSynced = ProviderVariants(providerId: "lrcred", synced: base, plain: plainBase)
let redMistimed = ProviderVariants(providerId: "lrcred", synced: plainBase, plain: plainBase)
let otherKaraoke = ProviderVariants(providerId: "other", karaoke: LyricsResult(
    lines: vocals.lines, providerLabel: "Other karaoke", detail: "", karaoke: true
))
let selectionResults = try await [
    select([otherSynced, redPlain]), select([otherSynced, redMistimed]), select([otherSynced, redSynced]),
    select([otherSynced, redSynced], lrcRedSyncedEnabled: false), select([redSynced, otherKaraoke]),
    select([redPlain, ProviderVariants(providerId: "other", plain: plainBase)])
]
check(selectionResults == ["other/synced", "other/synced", "lrcred/synced", "other/synced", "other/karaoke", "lrcred/plain"],
      "Karaoke wins, real lrc.red timing can preempt synced sources, and plain stays eligible in the plain phase")
let upgraded = LyricsTimingUpgrade.upgradedBase(base, timedLines: timed)!
check(upgraded.karaoke && upgraded.providerId == "lrcred" && upgraded.selectionPolicyKey == "policy", "Upgrade keeps the selection")
check(upgraded.lines.map(\.id) == base.lines.map(\.id) && upgraded.lines.map(\.text) == base.lines.map(\.text), "Upgrade keeps line identity and text")
check(upgraded.lines[0].syllables.count == 2 && upgraded.lines[0].startTimeMs == 1000, "Upgrade applies word timing")
check(LyricsTimingUpgrade.upgrades(base, to: upgraded) && !LyricsTimingUpgrade.upgrades(upgraded, to: upgraded), "Only line timing is upgraded")
var shown = base
shown.lines = base.lines.map { $0.withSupplements(pronunciation: "pron", translation: "trans") }
let retimed = LyricsTimingUpgrade.retime(shown, with: upgraded)
check(retimed.karaoke && retimed.lines.allSatisfy { $0.translationText == "trans" && $0.pronunciationText == "pron" }, "Supplements carry over")
check(retimed.lines[1].syllables.map(\.text) == ["日本 ", "語"], "Supplemented lines take the new timing")
// lrc.red text can hold radicals (U+2F9C, shown like 足). Displayed lines fold them and keep the
// provider's text as sourceText; generated timing still carries the radical.
let radicalResponse = """
{"id":"GBARL1901205","lyrics":{"timing":"word","lines":[
 {"text":"還る切符が\u{2F9C}りない","begin":1,"end":2,"words":[[{"text":"還る","begin":1,"end":1.2}],[{"text":"切符が","begin":1.2,"end":1.5}],[{"text":"\u{2F9C}りない","begin":1.5,"end":2}]]}
]}}
"""
let radicalTiming = try! P.parseWordSyncResponse(radicalResponse, expectedIsrc: "GBARL1901205")
let providerLine = LyricsLine(startTimeMs: 1000, endTimeMs: 3000, text: "還る切符が\u{2F9C}りない")
var shownLine = providerLine
shownLine.text = "還る切符が足りない"
shownLine.sourceText = providerLine.text
let shownBase = LyricsResult(lines: [shownLine], providerLabel: "lrc.red synced", detail: P.attribution, karaoke: false,
                             providerId: "lrcred", selectionPolicyKey: "policy")
let radicalUpgrade = LyricsTimingUpgrade.upgradedBase(shownBase, timedLines: radicalTiming)
check(radicalUpgrade != nil, "Generated timing reaches the folded lines on screen")
check(radicalUpgrade?.lines.map(\.text) == ["還る切符が足りない"] && radicalUpgrade?.lines.first?.id == shownLine.id,
      "The upgraded line keeps its folded text and identity")
check(radicalUpgrade?.lines.first?.syllables.map(\.text) == ["還る", "切符が", "足りない"]
      && radicalUpgrade?.lines.first?.syllables.map(\.startTimeMs) == [1000, 1200, 1500],
      "Upgraded words show the folded text at unchanged times")
let olderCache = LyricsResult(lines: [providerLine], providerLabel: "lrc.red synced", detail: P.attribution, karaoke: false,
                              providerId: "lrcred", selectionPolicyKey: "policy")
check(radicalUpgrade.map { LyricsTimingUpgrade.upgrades(olderCache, to: $0) && LyricsTimingUpgrade.upgrades(shownBase, to: $0) } == true,
      "A cache entry saved before folding still takes the timing")
var other = base
other.lines[1].text = "Different"
check(LyricsTimingUpgrade.upgradedBase(other, timedLines: timed) == nil, "Different text is never retimed")
base.providerId = "open-lyrics"
check(!LyricsTimingUpgrade.canUpgrade(base), "Other sources are never retimed")

check(OrderProbe.normalizedLyricsProviderOrder(["lyricsplus", "open-lyrics", "lrclib", "unison"])
      == ["lyricsplus", "open-lyrics", "lrcred", "lrclib", "unison"], "A saved order receives lrc.red after Open Lyrics")
check(OrderProbe.normalizedLyricsProviderOrder([]) == OrderProbe.defaultLyricsProviderOrder, "Default order")

var launched: [String] = []
let lookups = ProviderLookupWindow(providerIds: ["a", "b", "c", "d", "e"], limit: 3)
lookups.launch = { id in
    launched.append(id)
    return Task { try await Task.sleep(nanoseconds: 60_000_000_000); return nil }
}
lookups.fill()
check(launched == ["a", "b", "c"], "Three lookups start in priority order")
_ = lookups.task(for: "b")
check(launched == ["a", "b", "c"], "A running lookup is reused")
lookups.finished()
check(launched == ["a", "b", "c", "d"], "A finished lookup frees its slot for the next source")
check(lookups.task(for: "x") == nil, "Sources outside the window run on their own")
lookups.cancel()
lookups.fill()
check(launched.count == 4, "Cancelled windows start nothing more")

final class FixtureProtocol: URLProtocol {
    struct Reply {
        let status: Int
        var body: String = ""
        var retryAfter: String? = nil
    }
    private static let lock = NSLock()
    private static var replies: [Reply] = []
    private static var paths: [String] = []

    static func reset(_ replies: [Reply]) {
        lock.withLock {
            self.replies = replies
            paths = []
        }
    }

    static var requests: [String] { lock.withLock { paths } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        if request.httpMethod == "GET" && request.cachePolicy != .reloadIgnoringLocalCacheData {
            fatalError("Revalidating lyrics must bypass local HTTP caches")
        }
        let reply = Self.lock.withLock {
            Self.paths.append(request.url!.path)
            return Self.replies.isEmpty ? Reply(status: 500) : Self.replies.removeFirst()
        }
        if reply.status == -1 {
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        }
        let headers = reply.retryAfter.map { ["Retry-After": $0] }
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class FixtureClock: @unchecked Sendable {
    private let lock = NSLock()
    private var seconds: TimeInterval = 0
    func now() -> Date { lock.withLock { Date(timeIntervalSince1970: seconds) } }
    func advance(_ interval: TimeInterval) { lock.withLock { seconds += interval } }
}

let configuration = URLSessionConfiguration.ephemeral
configuration.protocolClasses = [FixtureProtocol.self]
let session = URLSession(configuration: configuration)
let recording = "GBARL1901205"
let track = TrackSnapshot(title: "Song", artist: "Artist", durationMs: 200_000)
let record = FixtureProtocol.Reply(status: 200, body: #"{"title":"Song","isrc":"GBARL1901205"}"#)
let hit = FixtureProtocol.Reply(status: 200, body: #"{"hits":[{"title":"Song","artist":"Artist","isrc":"GBARL1901205"}]}"#)
let notFound = FixtureProtocol.Reply(status: 404)
let prefix = "/s/\(recording)"
for (status, before, expectedPaths) in [
    (429, [], ["\(prefix).json"]),
    (503, [notFound], ["\(prefix).json", "/search.json"]),
    (503, [record], ["\(prefix).json", "\(prefix).ttml"]),
    (429, [record, notFound], ["\(prefix).json", "\(prefix).ttml", "\(prefix).lrc"])
] {
    let clock = FixtureClock()
    let transport = P.Transport(session: session, now: { clock.now() })
    let retryAfter = status == 429 ? "12" : "Thu, 01 Jan 1970 00:20:00 GMT"
    let retrySeconds = status == 429 ? 12 : 1200
    FixtureProtocol.reset(before + [.init(status: status, retryAfter: retryAfter), record,
                                    .init(status: 200, body: ttml)])
    do {
        _ = try await P.fetch(track: track, isrc: recording, transport: transport)
        fatalError("An overloaded read must fail")
    } catch let failure as P.Failure {
        check(failure.statusCode == status && failure.retryAfterMs == Int64(retrySeconds * 1000), "Reads expose status and Retry-After")
    }
    check(FixtureProtocol.requests == expectedPaths, "Overload stops the current lookup at \(expectedPaths.last!)")
    clock.advance(TimeInterval(retrySeconds - 1))
    let blockedRead = try? await P.fetch(track: track, isrc: recording, transport: transport)
    let blockedSync = try? await P.requestWordSync(recordIsrc: recording, transport: transport)
    check(blockedRead == nil && blockedSync == nil && FixtureProtocol.requests == expectedPaths, "Cooldown blocks reads and POSTs")
    clock.advance(1)
    let resumed = try await P.fetch(track: track, isrc: recording, transport: transport)
    check(resumed?.hasLineTiming == true, "Reads resume after Retry-After")
}
FixtureProtocol.reset([notFound, notFound, hit, notFound, .init(status: 200, body: "[00:00.00]First\n[00:10.00]Second")])
let fallbackTransport = P.Transport(session: session)
let lrcFallback = try await P.fetch(track: track, isrc: recording, transport: fallbackTransport)
check(lrcFallback?.hasLineTiming == true && lrcFallback?.lines.map(\.startTimeMs) == [0, 10000], "404 fallbacks keep real LRC timing")
check(FixtureProtocol.requests == ["\(prefix).json", "/search.json", "/search.json", "\(prefix).ttml", "\(prefix).lrc"],
      "404 still permits search variants and the LRC fallback")
FixtureProtocol.reset([record, .init(status: -1)])
do {
    _ = try await P.fetch(track: track, isrc: recording, transport: fallbackTransport)
    fatalError("Timeout should stop lookup")
} catch let error as URLError {
    check(error.code == .timedOut && FixtureProtocol.requests == ["\(prefix).json", "\(prefix).ttml"],
          "TTML timeout skips LRC")
}
FixtureProtocol.reset([record, .init(status: 200, body: #"<tt timing="None"><body><p>First</p><p>Second</p></body></tt>"#)])
let freshPlain = try await P.fetch(track: track, isrc: recording, transport: fallbackTransport)
check(freshPlain?.lines.map(\.text) == ["First", "Second"] && freshPlain?.hasLineTiming == false && freshPlain?.karaoke == false,
      "A fresh plain recording is available without becoming a POST candidate")

print("LRCRED_PASSED assertions=\(assertions)")
'''
with tempfile.TemporaryDirectory(prefix="ivlyrics-ios-lrcred-") as directory:
    work = Path(directory)
    (work / "main.swift").write_text(prelude + production + unison + lrcred + checks)
    subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-D", "DEBUG", str(SRC / "BoundedLRUCache.swift"),
                    str(work / "main.swift"), "-o", str(work / "tests")], check=True)
    subprocess.run([str(work / "tests")], check=True, timeout=60)

