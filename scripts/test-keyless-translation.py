#!/usr/bin/env python3
"""Run Bing and Google through URLSession with local fixtures only."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
PROVIDER = ROOT / "ivLyrics-IOS/KeylessTranslationProviders.swift"
checks = r'''
import Foundation

private final class Fixture: URLProtocol {
    typealias Service = (String) throws -> (Int, String)
    static var replies: [(Int, String)] = []
    static var service: Service?
    static var requests: [String] = []
    static var sessions = 0

    static func reset(_ next: [(Int, String)] = [], service answer: Service? = nil) -> KeylessTranslationProviders {
        replies = next
        service = answer
        sessions = 0
        requests = []
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Fixture.self]
        return KeylessTranslationProviders(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        precondition(request.value(forHTTPHeaderField: "User-Agent") == "ivLyrics-iOS/1")
        let status: Int, body: String
        if request.httpMethod == "GET" {
            Self.sessions += 1
            status = 200
            body = #"<div data-iid="test"></div><script>IG:"fixture";params_AbusePreventionHelper=[123,"token-\#(Self.sessions)",600000]</script>"#
        } else {
            precondition(request.value(forHTTPHeaderField: "Accept") == "application/json")
            var data = request.httpBody ?? Data()
            if let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var bytes = [UInt8](repeating: 0, count: 4096)
                while stream.hasBytesAvailable {
                    let count = stream.read(&bytes, maxLength: bytes.count)
                    if count <= 0 { break }
                    data.append(contentsOf: bytes.prefix(count))
                }
            }
            var form = URLComponents()
            form.percentEncodedQuery = String(decoding: data, as: UTF8.self)
            let fields = Dictionary(uniqueKeysWithValues: form.queryItems!.map { ($0.name, $0.value ?? "") })
            if let text = fields["text"] {
                let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems
                precondition(query?.map(\.name) == ["isVertical", "IG", "IID", "SFX"], "Bing query")
                precondition(fields["token"] == "token-\(Self.sessions)", "Stale Bing token")
                Self.requests.append("B:\(text)")
            } else {
                Self.requests.append("G:\(fields["q"]!)")
            }
            if let service = Self.service {
                (status, body) = try! service(String(Self.requests.last!.dropFirst(2)))
            } else {
                precondition(!Self.replies.isEmpty, "Unexpected extra request: \(Self.requests)")
                (status, body) = Self.replies.removeFirst()
            }
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private typealias P = KeylessTranslationProviders
private func reply(_ id: String, _ text: String) throws -> (Int, String) {
    let object: Any = id == P.googleId ? [[[text]]] as Any : [["translations": [["text": text]]]] as Any
    return (200, String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self))
}

@main private struct Regression {
    static func main() async throws {
        for id in [P.bingId, P.googleId] {
            let prefix = id == P.googleId ? "G:" : "B:"
            func translate(_ lines: [String], _ replies: [(Int, String)], lyrics: Bool = true) async throws -> [String] {
                let provider = Fixture.reset(replies)
                return try await provider.translate(providerId: id, texts: lines, targetLanguage: "ko",
                                                    preserveLyricsStructure: lyrics).values
            }

            let rows = ["[Verse]", "", "( Hello )", "♪", "Lead / （Echo）", "(...)", "  "]
            let result = try await translate(rows, [reply(id, "안녕\r\n주선율\n메아리\n")])
            precondition(result == ["[Verse]", "", "( 안녕 )", "♪", "주선율 / （메아리）", "(...)", "  "])
            precondition(Fixture.requests == [prefix + "Hello\nLead\nEcho"])
            let pair = try await translate(["（Lead / Echo）"], [reply(id, "주선율\n메아리")])
            precondition(pair == ["（주선율 / 메아리）"] && Fixture.requests == [prefix + "Lead\nEcho"])
            let markers = ["", "[Chorus]", "[Verse / Intro]", "♪", "(...)"]
            let untouched = try await translate(markers, [])
            precondition(untouched == markers && Fixture.sessions == 0 && Fixture.requests.isEmpty)

            let metadata = try await translate(["[Title]", "A / B"], [reply(id, "제목\nA / B")], lyrics: false)
            precondition(metadata == ["제목", "A / B"] && Fixture.requests == [prefix + "[Title]\nA / B"])
            for incomplete in ["merged", "안녕\n", "안녕\n   "] {
                let repaired = try await translate(["Hello","Bye"], [reply(id, incomplete), reply(id, "안녕"), reply(id, "잘 가")])
                precondition(repaired == ["안녕","잘 가"] && Fixture.requests == [prefix + "Hello\nBye", prefix + "Hello", prefix + "Bye"])
            }
            let maxLines = id == P.googleId ? 40 : 25
            let many = Array(repeating: "Hello", count: maxLines + 1)
            let batched = try await translate(many, [reply(id, many.prefix(maxLines).joined(separator: "\n")), reply(id, "Hello")])
            precondition(batched == many && Fixture.requests.count == 2)
            for bad in [try reply(id, " \n \t"), (200, "[[]]"), (200, "not json")] {
                do {
                    _ = try await translate(many, [bad])
                    fatalError("Empty or malformed result accepted")
                } catch { precondition(Fixture.requests.count == 1) }
            }

            // The service returns every line as it is and rejects a request above its limit, like Bing.
            let limit = id == P.googleId ? 3_500 : 1_000
            func echo(_ lines: [String]) async throws -> (values: [String], requests: [String]) {
                let provider = Fixture.reset { $0.utf16.count > limit ? (400, "") : try reply(id, $0) }
                let values = try await provider.translate(providerId: id, texts: lines, targetLanguage: "ko").values
                return (values, Fixture.requests.map { String($0.dropFirst(2)) })
            }
            // The line break between two lines counts too.
            let half = String(repeating: "a", count: limit / 2)
            let fitting = try await echo([half, String(half.dropLast())])
            precondition(fitting.requests.map(\.utf16.count) == [limit])
            let exceeding = try await echo([half, half])
            precondition(exceeding.requests == [half, half] && exceeding.values == [half, half])
            let song = (1...40).map { "Line \($0) keeps the light on until you are home" }
            let whole = try await echo(song)
            precondition(whole.values == song && whole.requests.count == (id == P.googleId ? 1 : 2))
            // Short lines are limited by their number.
            let short = (1...40).map { "君の声が聞こえる\($0)" }
            let counted = try await echo(short)
            precondition(counted.values == short)
            precondition(counted.requests.map { $0.split(separator: "\n").count } == (id == P.googleId ? [40] : [25, 15]))

            // A line above the limit is cut after a space in the second half of the request, or else at the limit.
            let words = Array(repeating: "lantern", count: limit / 5).joined(separator: " ")
            let long = try await echo(["Hello", "(\(words)) / Echo", "Bye"])
            precondition(long.values == ["Hello", "(\(words)) / Echo", "Bye"] && long.requests.count == 4)
            precondition(long.requests[1...2].joined(separator: " ") == words)
            for (space, first) in [(limit / 2, limit / 2), (limit / 2 - 1, limit)] {
                let line = String(repeating: "b", count: space) + " " + String(repeating: "c", count: limit)
                let cut = try await echo([line])
                precondition(cut.requests.map(\.utf16.count) == [first, line.utf16.count - first - (first == space ? 1 : 0)])
                precondition(cut.values == [cut.requests.joined(separator: " ")])
            }

            // Limits count UTF-16 units, while a cut never separates the parts of one visible character.
            for character in ["👨‍👩‍👧‍👦", "🇰🇷", "e\u{301}"] {
                let units = character.utf16.count
                let row = "a" + String(repeating: character, count: limit / 2 / units + 1)
                let rows = try await echo([row, row])
                precondition(row.count * 2 < limit && rows.requests == [row, row] && rows.values == [row, row])
                let line = "a" + String(repeating: character, count: (limit - 1) / units + 1)
                let cut = try await echo([line])
                precondition(line.count < limit && cut.requests == [String(line.dropLast()), character])
                precondition(cut.values == [cut.requests.joined(separator: " ")])
            }
        }

        // Stands in for Google, which leaves a request untranslated once it contains a script other than Latin.
        let mixed = ["[Verse]", "Like this", "창문에 비친", "Stay / 내게 와", "", "(Come back)", "( 이 밤이 / baby )", "너와 dance", "1, 2, 3"]
        func translateMixed(_ id: String, _ lines: [String], to language: String = "ko", lyrics: Bool = true) async throws -> [String] {
            let provider = Fixture.reset { text in
                let other = text.unicodeScalars.contains { $0.properties.isAlphabetic && $0.value > 0x24F }
                return try reply(id, other ? text : text.split(separator: "\n").map { "T(\($0))" }.joined(separator: "\n"))
            }
            return try await provider.translate(providerId: id, texts: lines, targetLanguage: language,
                                                preserveLyricsStructure: lyrics).values
        }
        let separated = try await translateMixed(P.googleId, mixed)
        precondition(separated == ["[Verse]", "T(Like this)", "창문에 비친", "T(Stay) / 내게 와", "", "(T(Come back))",
                                   "( 이 밤이 / T(baby) )", "너와 dance", "T(1, 2, 3)"])
        precondition(Fixture.requests == ["G:Like this\nStay\nCome back\nbaby\n1, 2, 3", "G:창문에 비친\n내게 와\n이 밤이\n너와 dance"])
        for (language, native) in [("ko", "君が好き"), ("ja", "君が好き"), ("zh-CN", "我爱你"), ("ru", "Я люблю тебя"), ("en", "사랑해")] {
            let result = try await translateMixed(P.googleId, [native, "Like this"], to: language)
            precondition(result == [native, "T(Like this)"] && Fixture.requests == ["G:Like this", "G:\(native)"])
        }
        // Bing translates mixed requests, and a title stays with its artist.
        _ = try await translateMixed(P.bingId, mixed)
        precondition(Fixture.requests.count == 1)
        _ = try await translateMixed(P.googleId, ["밤의 창문", "Lantern"], lyrics: false)
        precondition(Fixture.requests == ["G:밤의 창문\nLantern"])
        // Lyrics in one script keep their single request, also around lines without letters.
        for lines in [["Like this", "Te quiero, bébé", "1, 2, 3"], ["1, 2, 3", "사랑해", "❤️", "너를"], ["Я люблю", "тебя"]] {
            _ = try await translateMixed(P.googleId, lines)
            precondition(Fixture.requests == ["G:" + lines.joined(separator: "\n")])
        }

        for malformed in [#"[[["valid"],[42]]]"#, #"[[["valid"],[""]]]"#] {
            let broken = Fixture.reset([(200, malformed)])
            do {
                _ = try await broken.translate(providerId: P.googleId, texts: ["Hello"], targetLanguage: "ko")
                fatalError("Invalid Google segment silently dropped")
            } catch { precondition(Fixture.requests.count == 1) }
        }

        let fallback = try Fixture.reset([reply(P.bingId, "\n"), reply(P.googleId, "안녕\n잘 가")])
        let output = try await fallback.translate(texts: ["Hello","Bye"], targetLanguage: "ko", bingEnabled: true, googleEnabled: true)
        precondition(output.providerId == P.googleId && output.values == ["안녕", "잘 가"])
        precondition(Fixture.requests == ["B:Hello\nBye", "G:Hello\nBye"])

        for rejected in [(401, ""), (403, ""), (200, #"{"statusCode":401}"#), (200, #"{"StatusCode":"403"}"#)] {
            let provider = try Fixture.reset([rejected, reply(P.bingId, "안녕")])
            let result = try await provider.translate(providerId: P.bingId, texts: ["Hello"], targetLanguage: "ko")
            precondition(result.values == ["안녕"] && Fixture.sessions == 2 && Fixture.requests.count == 2)
        }
        let rejected = (200, #"{"StatusCode":401}"#)
        for failures in [[rejected, rejected], [(429, rejected.1)], [(200, #"{"StatusCode":429}"#)],
                         [(200, #"{"ShowCaptcha":true,"StatusCode":401}"#)], [(403, #"{"showCaptcha":true}"#)]] {
            let provider = Fixture.reset(failures)
            do {
                _ = try await provider.translate(providerId: P.bingId, texts: ["Hello"], targetLanguage: "ko")
                fatalError("Bing failure accepted")
            } catch { precondition(Fixture.sessions == failures.count && Fixture.requests.count == failures.count) }
        }
        print("KEYLESS_TRANSLATION_PASSED")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="ivlyrics-keyless-") as directory:
    work = Path(directory)
    source = work / "Regression.swift"
    source.write_text(checks)
    binary = work / "checks"
    subprocess.run(["xcrun", "swiftc", "-O", "-parse-as-library", str(PROVIDER), str(source), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True, timeout=15)
