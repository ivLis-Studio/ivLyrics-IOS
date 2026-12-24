#!/usr/bin/env python3
"""Translate the foreign lines of a Korean song that is read in Korean.

Compares SameLanguageLyrics with the rows, results and stream order of the PC module
(scripts/fixtures/same-language-lyrics.json). Then runs the production repository, settings, caches
and DeepL transport with fake providers, and checks the view model's loading state against the
requests the repository really makes. No network, credentials or device: the layout of the lyrics
page still needs a visual check.
"""
from pathlib import Path
import os
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "ivLyrics-IOS"
model = (SRC / "AppViewModel.swift").read_text()
view = (SRC / "ContentView.swift").read_text()


def declaration(source, marker):
    start = source.index(marker)
    end = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end].replace("private ", "") + "\n"


# The lyrics page reserves a row, and the preview says a translation is coming, only where one is.
assert "translatedVoices = loading.voices\n        setLyricsSupplementLoading(" in model
assert "generating: model.translationLoading(line: lineIndex)," in view
assert "translationLoading: model.translationLoading(line: index),\n            translatedVoices: model.translatedVoices?[index]," in view
assert "translationLoading: translationLoading && translatedVoices?.contains(index) != false" in view
assert "&& lhs.translatedVoices == rhs.translatedVoices" in view, "a row must notice a change of its voices"

rules = r'''
import Foundation

@main private struct RuleChecks {
    static func main() throws {
        func same(_ left: [String], _ right: [String]) -> Bool {
            left.count == right.count && zip(left, right).allSatisfy { $0.utf16.elementsEqual($1.utf16) }
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        let cases = (try JSONSerialization.jsonObject(with: data) as! [String: Any])["cases"] as! [[String: Any]]
        for song in cases {
            let name = song["name"] as! String, lines = song["lines"] as! [String]
            for (key, phrases) in [("whole", false), ("phrases", true)] {
                let expected = song[key] as! [String: Any]
                let rows = expected["rows"] as! [String], restored = (expected["restored"] as! [Any]).map { $0 as? String }
                guard let plan = SameLanguageLyrics(texts: lines, sourceLang: "ko", targetLang: "ko", phrases: phrases) else {
                    precondition(rows.isEmpty, "\(name) \(key): nothing requested")
                    continue
                }
                precondition(!rows.isEmpty && same(plan.rows, rows), "\(name) \(key) rows: \(plan.rows)")
                let results = rows.map { "<\($0)>" }
                precondition(same(plan.restore(results), restored.map { $0 ?? "" }), "\(name) \(key): \(plan.restore(results))")
                precondition(plan.indices == restored.indices.filter { restored[$0] != nil }, "\(name) \(key) lines")
                var received: [Int: String] = [:]
                var stream: [(Int, String)] = []
                for row in rows.indices {
                    received[row] = results[row]
                    if let line = plan.text(ofRow: row, received: received), !line.value.isEmpty { stream.append(line) }
                }
                let order = (expected["stream"] as! [[Any]]).map { ($0[0] as! Int, $0[1] as! String) }
                precondition(stream.map(\.0) == order.map(\.0) && same(stream.map(\.1), order.map(\.1)), "\(name) \(key) stream")
            }
        }

        // Only a Korean song read in Korean is planned.
        let lines = ["너를 사랑해", "I love you"]
        for (source, target) in [("en", "ko"), ("auto", "ko"), ("ko", "en"), ("en", "en"), ("ja", "ja"), ("zh-CN", "zh-CN"), ("ru", "ru")] {
            precondition(SameLanguageLyrics(texts: lines, sourceLang: source, targetLang: target) == nil, "\(source) to \(target)")
        }
        precondition(SameLanguageLyrics(texts: lines, sourceLang: "ko-KR", targetLang: "ko_KR")?.rows == ["I love you"])

        // A line stays empty while a phrase is missing, in any order, and is emptied when a stream starts over.
        let plan = SameLanguageLyrics(texts: ["Stay 너와 forever"], sourceLang: "ko", targetLang: "ko", phrases: true)!
        precondition(plan.text(ofRow: 1, received: [1: "영원히"])! == (0, "") && plan.text(ofRow: 2, received: [:]) == nil)
        precondition(plan.text(ofRow: 0, received: [0: "머물러", 1: "영원히"])! == (0, "머물러 너와 영원히"))
        precondition(plan.text(ofRow: 0, received: [0: "", 1: "영원히"])! == (0, "") && plan.restore(["머물러", ""]) == [""])
        print("SAME_LANGUAGE_RULES_PASSED songs=\(cases.count)")
    }
}
'''

fakes = r'''
import Foundation

/// Answers "옮긴 text" for every row and records what each provider was asked for.
enum Service {
    struct Request { var provider: String, rows: [String], prompt: String }
    static let lock = NSLock()
    static var requests: [Request] = []
    static var failing: Set<String> = []
    /// When set, the failing AI provider streams its rows and breaks off once they are shown.
    static var shown: DispatchSemaphore?

    static func start(failing providers: Set<String> = []) {
        lock.lock(); defer { lock.unlock() }
        requests = []; failing = providers
    }
    static func answer(_ provider: String, _ rows: [String], prompt: String = "") -> [String]? {
        lock.lock(); defer { lock.unlock() }
        requests.append(Request(provider: provider, rows: rows, prompt: prompt))
        return failing.contains(provider) ? nil : rows.map(translated)
    }
    static func translated(_ text: String) -> String { "옮긴 " + text }
    static var asked: [String] { requests.map(\.provider) }
    static func rows(_ provider: String) -> [String]? { requests.first { $0.provider == provider }?.rows }
}
struct Offline: Error {}

actor KeylessTranslationProviders {
    static let bingId = "bing-translate", googleId = "google-translate"
    static let bingLabel = "Bing Translate", googleLabel = "Google Translate"
    struct TranslationResult: Sendable { let values: [String], providerId: String, providerLabel: String }
    func translate(providerId: String, texts: [String], targetLanguage: String,
                   preserveLyricsStructure: Bool = true) async throws -> TranslationResult {
        guard let values = Service.answer(providerId, texts) else { throw Offline() }
        return TranslationResult(values: values, providerId: providerId, providerLabel: providerId)
    }
}
/// Streams its rows from the last to the first.
actor LocalAIService {
    enum Priority: Sendable { case interactive, background }
    static let shared = LocalAIService()
    func translate(lines: [String], targetLanguage: String, configuration: LocalAI.Configuration, priority: Priority,
                   messages: LocalAI.Messages, onLine: (@Sendable (Int, String) async -> Void)? = nil) async throws -> [String] {
        let values = Service.answer("local-ai", lines)
        for row in lines.indices.reversed() { await onLine?(row, Service.translated(lines[row])) }
        guard let values else { throw Offline() }
        return values
    }
}
extension LocalAI.Messages {
    static func app(uiLanguage: String) -> LocalAI.Messages {
        .init(notReady: "", downloadBusy: "", unsupportedLanguage: "", uiLanguage: uiLanguage)
    }
}
struct PronunciationLabError: Error {
    var code = ""
    func message(uiLanguage: String) -> String { code }
}
@MainActor final class PronunciationLabRepository {
    nonisolated static let providerId = "pronunciation-lab"
    nonisolated static let label = "Pronunciation Lab"
    static let shared = PronunciationLabRepository()
    func convert(lines: [String], sourceLang: String, lang: String, notation: String) async throws -> (lines: [String], version: String) {
        (Service.answer("pronunciation-lab", lines)!.map { "sound " + $0 }, "fixture")
    }
}
final class SecureStringStore: @unchecked Sendable {
    static let shared = SecureStringStore()
    func string(forKey key: String) -> String? { nil }
    func migratedString(forKey key: String, legacyDefaults: UserDefaults) -> String? { nil }
    @discardableResult func set(_ value: String?, forKey key: String) -> Bool { true }
    @discardableResult func remove(forKey key: String) -> Bool { true }
}
// Constants that the settings read from files this test does not need.
enum SettingsTheme { static func normalized(_ value: String?) -> String { value ?? "" } }
enum OpenLyricsProvider { static let projectURL = "" }
enum LyricsPlusProvider { static let projectURL = "" }
enum LrcRedLyricsProvider { static let providerId = "lrcred", projectURL = "" }

/// The AI provider (OpenAI-compatible, streamed row by row) and DeepL.
final class FixtureHTTP: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(contentsOf: buffer[0..<count]) }
        }
        let body = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        func respond(_ status: Int, _ type: String, _ chunks: [Data], breakOff: DispatchSemaphore? = nil) {
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": type])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            for chunk in chunks { client?.urlProtocol(self, didLoad: chunk) }
            guard let breakOff else { client?.urlProtocolDidFinishLoading(self); return }
            _ = breakOff.wait(timeout: .now() + 10)
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
        }
        func json(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object) }
        if request.url!.host == "api-free.deepl.com" {
            let values = Service.answer("deepl", body["text"] as! [String])!
            return respond(200, "application/json", [json(["translations": values.map { ["text": $0] }])])
        }
        let prompt = (body["messages"] as! [[String: Any]]).compactMap { $0["content"] as? String }.joined()
        let input = prompt.components(separatedBy: "source text):\n")[1].components(separatedBy: "\n\nID alignment")[0]
        let rows = input.components(separatedBy: "\n").map { $0.components(separatedBy: "\t") }
        let events = rows.map { row in
            Data("data: ".utf8) + json(["choices": [["delta": ["content": "\(row[0])\t\(Service.translated(row[1]))\n"]]]]) + Data("\n\n".utf8)
        }
        if Service.answer("chatgpt", rows.map { $0[1] }, prompt: prompt) != nil {
            respond(200, "text/event-stream", events + [Data("data: [DONE]\n\n".utf8)])
        } else if let shown = Service.shown {
            Service.shown = nil
            respond(200, "text/event-stream", events, breakOff: shown)
        } else {
            respond(401, "application/json", [json([:])])
        }
    }
}
'''

probe = "import Foundation\n" + view[view.index("enum LyricsTimelineDisplayItem:"):view.index("struct LyricsInterludeView:")] + '''
@MainActor final class LoadingProbe {
    let aiRepository = AiLyricsRepository()
    var lyricsSupplementTranslationLoading = false
    var translatedVoices: [Int: Set<Int>]?
''' + "".join(declaration(model, marker) for marker in [
    "func translationLoading(line", "private func aiSupplementLoadingState(", "private func supplementDetectionPayload(",
]) + "}\n"

checks = r'''
import Foundation

private func line(_ index: Int, _ text: String, voices: [(role: String, text: String)] = []) -> LyricsLine {
    LyricsLine(startTimeMs: Int64(index * 4000), endTimeMs: Int64(index * 4000 + 3500), text: text, vocalParts: voices.enumerated().map {
        .init(id: "\($0)", role: $1.role, speaker: "", kind: "vocal", text: $1.text, syllables: [])
    })
}
private func lyrics(_ lines: [LyricsLine]) -> LyricsResult {
    LyricsResult(lines: lines, providerLabel: "fixture", detail: "", karaoke: false)
}
private func check(_ value: @autoclosure () -> Bool, _ message: String) {
    guard value() else { fatalError("\(message)\nrequests: \(Service.requests)") }
}

@main private struct RepositoryChecks {
    static let song = lyrics([
        line(0, "눈을 감으면 네가 보여"),
        line(1, "I can't stop thinking about you"),
        line(2, "오늘 밤 baby come closer, 내게 와"),
        line(3, "Oh yeah 너와 나"),
        line(4, "이 밤이 지나면 Dance with me 그리고 hold me tight"),
        line(5, "♪"),
        // The second voice comes first in the source, the lead is shown first.
        line(6, "Stay with me 내 곁에 있어 줘", voices: [("background", "Stay with me"), ("lead", "내 곁에 있어 줘")]),
        line(7, "끝없이 펼쳐진 바다 위로 별빛이 내려와 우리를 비추고"),
        line(8, "멀어진 계절 끝에서 너의 이름을 다시 한번 불러 볼게"),
    ])
    static let whole = ["I can't stop thinking about you", "오늘 밤 baby come closer, 내게 와",
                        "이 밤이 지나면 Dance with me 그리고 hold me tight", "Stay with me"]
    static let phrases = ["I can't stop thinking about you", "baby come closer", "Dance with me", "hold me tight", "Stay with me"]
    static let wholeResult = ["", "옮긴 I can't stop thinking about you", "옮긴 오늘 밤 baby come closer, 내게 와", "",
                              "옮긴 이 밤이 지나면 Dance with me 그리고 hold me tight", "", "옮긴 Stay with me", "", ""]
    static let phraseResult = ["", "옮긴 I can't stop thinking about you", "오늘 밤 옮긴 baby come closer, 내게 와", "",
                               "이 밤이 지나면 옮긴 Dance with me 그리고 옮긴 hold me tight", "", "옮긴 Stay with me", "", ""]
    static let koreanOnly = lyrics([line(0, "눈을 감으면 네가 보여"), line(1, "Oh yeah 너와 나"), line(2, "너를 사랑해"), line(3, "♪")])

    @MainActor static func main() async throws {
        let cache = LyricsDiskCachePolicy.rootDirectory
        check(cache.pathComponents.contains(CommandLine.arguments[1]), "The test must not use this Mac's caches: \(cache.path)")
        URLProtocol.registerClass(FixtureHTTP.self)
        let suite = "ivlyrics-same-language-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults).snapshot
        func snapshot(_ providers: [String], target: String = "ko", translation: Bool = true, pronunciation: Bool = false,
                      deeplKey: String = "key:fx") -> AppSettings.Snapshot {
            var value = settings
            value.uiLang = "en"
            value.languageRules = [:]
            value.defaultRule = .init(sourceLang: AppSettings.defaultSourceLang, translationEnabled: translation,
                                      pronunciationEnabled: pronunciation, targetLang: target)
            value.aiProviderOrder = providers
            value.aiProviderEnabled = Dictionary(uniqueKeysWithValues: AppSettings.allAIProviders.map { ($0.id, providers.contains($0.id)) })
            value.aiProviderProfiles = [
                "chatgpt": .init(apiKeys: "key", baseUrl: "https://fixture.test/v1", model: "fixture", maxTokens: 4096, temperature: 0.3),
                "deepl": .init(apiKeys: deeplKey, baseUrl: "", model: "", maxTokens: 0, temperature: 0),
            ]
            return value
        }
        let repository = AiLyricsRepository()
        var track = 0
        /// Loads a song that was never loaded before.
        func load(_ song: LyricsResult, _ settings: AppSettings.Snapshot, failing: Set<String> = [],
                  partialUpdate: ((AiLyricsRepository.SupplementResponse) async -> Void)? = nil) async -> AiLyricsRepository.SupplementResponse {
            track += 1
            Service.start(failing: failing)
            return await repository.loadSupplements(track: TrackSnapshot(title: "Song \(track)", artist: "Artist"), baseResult: song,
                                                    settings: settings, partialUpdate: partialUpdate)
        }
        func translations(_ response: AiLyricsRepository.SupplementResponse) -> [String] { response.result.lines.map(\.translationText) }
        func cacheKeys(track: Int) throws -> [String] {
            let directory = cache.appendingPathComponent("ai_lyrics")
            let prefix = TrackSnapshot(title: "Song \(track)", artist: "Artist").stableKey + "|"
            return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).compactMap {
                let entry = try JSONSerialization.jsonObject(with: Data(contentsOf: $0)) as? [String: Any]
                return (entry?["cacheKey"] as? String).flatMap { $0.hasPrefix(prefix) ? $0 : nil }
            }
        }

        // An AI provider gets the foreign lines whole, with the instruction for mixed languages.
        var response = await load(song, snapshot(["chatgpt"]))
        check(!response.hadError && Service.asked == ["chatgpt"] && Service.rows("chatgpt") == whole, "Whole lines for AI")
        check(translations(response) == wholeResult, "AI results: \(translations(response))")
        check(response.result.lines[6].vocalParts.map(\.translationText) == ["옮긴 Stay with me", ""], "Only the foreign voice is translated")
        let instruction = "MIXED-LANGUAGE LYRICS:\n- These lines come from a song that is mostly in Korean. Every line contains words in another language.\n"
            + "- Translate only the words that are not in Korean, and keep the existing Korean words as written. Change only the particles or endings needed to join them.\n\nCRITICAL RULES:"
        check(Service.requests[0].prompt.contains("(한국어).\n\n" + instruction) && Service.requests[0].prompt.contains("EXACTLY 4 rows"), "Prompt")

        // Plain-text translators get only the foreign phrases.
        for provider in ["google-translate", "bing-translate", "local-ai", "deepl"] {
            response = await load(song, snapshot([provider]))
            check(Service.asked == [provider] && Service.rows(provider) == phrases, "Phrases for \(provider)")
            check(!response.hadError && translations(response) == phraseResult, "\(provider) results: \(translations(response))")
        }

        // The next provider gets the rows for its own kind.
        for (order, rows, result) in [(["google-translate", "chatgpt"], [phrases, whole], wholeResult),
                                      (["local-ai", "chatgpt"], [phrases, whole], wholeResult),
                                      (["chatgpt", "google-translate"], [whole, phrases], phraseResult)] {
            response = await load(song, snapshot(order), failing: [order[0]])
            check(order.map(Service.rows) == rows, "Fallback rows \(order)")
            check(!response.hadError && translations(response) == result, "Fallback \(order): \(translations(response))")
        }
        response = await load(song, snapshot(["chatgpt", "google-translate"]), failing: ["chatgpt", "google-translate"])
        check(response.hadError && translations(response).allSatisfy(\.isEmpty), "Failure shows no translation")

        // Streamed rows land on their lines. A line waits for all of its phrases and starts over with the next provider.
        for (order, failing, steps) in [
            (["chatgpt"], [], [[1], [1, 2], [1, 2, 4], [1, 2, 4, 6]]),
            (["local-ai"], [], [[6], [4, 6], [2, 4, 6], [1, 2, 4, 6]]),
            (["local-ai", "chatgpt"], ["local-ai"], [[6], [4, 6], [2, 4, 6], [1, 2, 4, 6], [1], [1, 2], [1, 2, 4], [1, 2, 4, 6]]),
            (["chatgpt", "local-ai"], ["chatgpt"], [[1], [1, 2], [1, 2, 4], [1, 2, 4, 6], [6], [4, 6], [2, 4, 6], [1, 2, 4, 6]]),
        ] as [([String], Set<String>, [[Int]])] {
            var updates: [[String]] = []
            let shown = DispatchSemaphore(value: 0)
            Service.shown = failing == ["chatgpt"] ? shown : nil
            response = await load(song, snapshot(order), failing: failing) { partial in
                let texts = translations(partial)
                if updates.last != texts { updates.append(texts) }
                if texts == wholeResult { shown.signal() }
            }
            check(updates.map { texts in texts.indices.filter { !texts[$0].isEmpty } } == steps, "Stream \(order): \(updates)")
            for update in updates {
                for (index, text) in update.enumerated() where !text.isEmpty {
                    check([wholeResult[index], phraseResult[index]].contains(text), "Incomplete line: \(text)")
                }
            }
            check(updates.last == translations(response), "The last update is the result")
        }

        // Cached under keys of their own, so results from before are not reused. Pronunciation keeps its key.
        let both = snapshot(["google-translate", "pronunciation-lab"], pronunciation: true)
        let lines = song.lines.count + 1
        _ = await load(song, both)
        check(Set(Service.asked) == ["google-translate", "pronunciation-lab"] && Service.rows("pronunciation-lab")?.count == lines, "Pronunciation of every line")
        let keys = try cacheKeys(track: track), suffix = "|sameLanguage=1"
        check(keys.count == 3 && keys.filter { $0.hasSuffix(suffix) }.count == 2, "Keys: \(keys)")
        check(keys.allSatisfy { $0.contains("|task=pronunciation|") != $0.hasSuffix(suffix) }, "The pronunciation key has no suffix")
        func reload(_ repository: AiLyricsRepository) async -> AiLyricsRepository.SupplementResponse {
            Service.start()
            return await repository.loadSupplements(track: TrackSnapshot(title: "Song \(track)", artist: "Artist"), baseResult: song, settings: both)
        }
        response = await reload(AiLyricsRepository())
        check(Service.asked.isEmpty && translations(response) == phraseResult, "Reused from disk")
        let disk = LyricsDiskCache(namespace: "ai_lyrics", maxEntries: 500)
        for key in keys where key.hasSuffix(suffix) {
            disk.put(String(key.dropLast(suffix.count)), result: disk.get(keys.first { $0.contains("|task=pronunciation|") }!)!)
            disk.remove(key)
        }
        response = await reload(AiLyricsRepository())
        check(Service.asked == ["google-translate"] && translations(response) == phraseResult, "Earlier results are not reused, their pronunciation is")

        // Every other song is requested as before.
        response = await load(koreanOnly, both)
        check(Service.asked == ["pronunciation-lab"] && translations(response).allSatisfy(\.isEmpty) && !response.hadError, "Korean only")
        check(response.logs.contains("ai translation skipped: source language matches target (ko -> ko)"), "Skip is logged: \(response.logs)")
        var others = try cacheKeys(track: track)
        for provider in ["chatgpt", "google-translate"] {
            response = await load(song, snapshot([provider], target: "en"))
            check(Service.asked == [provider] && Service.rows(provider)?.count == lines, "Every line for an English reader")
            check(!Service.requests[0].prompt.contains("MIXED-LANGUAGE") && translations(response)[0] == "옮긴 눈을 감으면 네가 보여", "Whole song")
            others += try cacheKeys(track: track)
        }
        check(others.count == 6 && !others.contains { $0.contains("sameLanguage") }, "Other keys: \(others)")

        // The lyrics page expects a translation exactly when the repository requests one.
        let view = LoadingProbe()
        let english = lyrics([line(0, "I can't stop thinking about you"), line(1, "And the night is young")])
        let providers = [[], ["google-translate"], ["chatgpt"], ["deepl"], ["local-ai"], ["pronunciation-lab"], ["chatgpt", "pronunciation-lab"]]
        var requested = 0
        for song in [song, koreanOnly, english] {
            for (target, translation, pronunciation, order) in ["ko", "en"].flatMap({ target in
                [(true, false), (true, true), (false, true)].flatMap { rule in providers.map { (target, rule.0, rule.1, $0) } }
            }) {
                for key in order == ["deepl"] ? ["key:fx", ""] : ["key:fx"] {
                    let settings = snapshot(order, target: target, translation: translation, pronunciation: pronunciation, deeplKey: key)
                    let source = AiLyricsRepository.detectLanguage(view.supplementDetectionPayload(lines: song.lines))
                    let loading = view.aiSupplementLoadingState(track: TrackSnapshot(title: "Song", artist: "Artist"), base: song,
                                                                snapshot: settings, sourceLang: source)
                    response = await load(song, settings)
                    let translated = Service.requests.contains { $0.provider != "pronunciation-lab" && !$0.prompt.contains("pronunciation converter") }
                    check(loading.translation == translated, "Loading \(source) to \(target): \(order) \(loading)")
                    requested += translated ? 1 : 0
                    guard translated else { continue }
                    view.translatedVoices = loading.voices
                    view.lyricsSupplementTranslationLoading = true
                    let waiting = song.lines.indices.filter(view.translationLoading)
                    let received = response.result.lines.indices.filter { !response.result.lines[$0].translationText.isEmpty }
                    check(waiting == received, "Lines waiting \(waiting), translated \(received): \(order)")
                    view.lyricsSupplementTranslationLoading = false
                    check(!song.lines.indices.contains(where: view.translationLoading), "Nothing waits after loading")
                }
            }
        }
        check(requested == 40, "Songs with a translation request: \(requested)")
        // The foreign voice is the second one on the page.
        check(view.aiRepository.translatedVoices(in: song.lines, settings: snapshot([]), sourceLang: "ko", targetLang: "ko")
                == [1: [0], 2: [0], 4: [0], 6: [1]], "Voices")
        print("SAME_LANGUAGE_REPOSITORY_PASSED songs=\(track)")
    }
}
'''

production = [
    "SameLanguageLyrics", "AppSettings", "AppI18n", "Models", "Utilities", "DiskCaches", "BoundedLRUCache", "TimelineIntervalCache",
    "LyricsLanguageDetector", "PronunciationSlots", "PronunciationFirst", "TinySegmenter", "ResearchDocument", "PerplexityAgentAPI",
    "OpenAIConnection", "PaxsenixAIProvider", "LocalAI", "DeepLTranslationProvider", "CulturalAnnotation", "CulturalAnnotationI18n",
    "AppearancePolicy", "LrclibEndpoint", "VinylMotionPolicy",
]
repository = (SRC / "AiLyricsRepository.swift").read_text()
interval = "private let partialEmitMinInterval: TimeInterval = 0.6"
assert interval in repository
with tempfile.TemporaryDirectory(prefix="ivlyrics-same-language-") as directory:
    # The caches are written to the home directory of the checks, never to this Mac's.
    work = Path(directory)
    (work / "Rules.swift").write_text(rules)
    subprocess.run(["xcrun", "swiftc", "-parse-as-library", str(SRC / "SameLanguageLyrics.swift"), str(work / "Rules.swift"),
                    "-o", str(work / "rules")], check=True)
    subprocess.run([str(work / "rules"), str(ROOT / "scripts/fixtures/same-language-lyrics.json")], check=True, timeout=30)
    # Every streamed row is reported, also those that the app would combine into one update.
    (work / "AiLyricsRepository.swift").write_text(repository.replace(interval, interval.replace("0.6", "0")))
    for name, source in [("Fakes", fakes), ("Probe", probe), ("Checks", checks)]:
        (work / f"{name}.swift").write_text(source)
    subprocess.run(["xcrun", "swiftc", "-parse-as-library", *(str(SRC / f"{name}.swift") for name in production),
                    *(str(work / f"{name}.swift") for name in ["AiLyricsRepository", "Fakes", "Probe", "Checks"]),
                    "-o", str(work / "checks")], check=True)
    subprocess.run([str(work / "checks"), work.name], check=True, timeout=120, env={**os.environ, "CFFIXED_USER_HOME": str(work)})
