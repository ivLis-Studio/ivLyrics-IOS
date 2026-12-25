#!/usr/bin/env python3
"""Stream a long research answer through the production parser in small pieces, as AI providers send it."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "ivLyrics-IOS"
models = (SRC / "Models.swift").read_text()
checks = r'''
import Foundation
struct AppSettings { struct Language { var code = "en", name = "English", nativeName = "English" } }
var count = 0
func check(_ value: Bool, _ message: String) {
    count += 1
    if !value { print("FAIL \(message)"); exit(1) }
}
let ids = ["overview", "introduction", "basic_information", "listening_guide", "creation_story", "title_analysis", "lyric_analysis", "chorus_analysis",
           "ending_analysis", "music_analysis", "artist_context", "reception_and_impact", "comparative_analysis", "cultural_context", "visual_world"]
func text(_ value: Any) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self) }
/// Top-level values in the order the prompt asks for, with the characters a scanner may trip over.
func answer(paragraphs: Int) -> [String] {
    let paragraph = "그는 \"사랑, {이별}\" [그리고] 비를 노래한다, \\ 🎵 e\u{301}. " + String(repeating: "A longer sentence, with commas, about the song. ", count: 5)
    return [#""type":"music_editorial_analysis""#, #""metadata":{"title":"Song","artist":"Artist","genre":["pop","rock"]}"#,
            #""editorial_thesis":"# + text(["hook": ["surprise": "Hook, {really}"], "one_sentence": "One sentence.", "expanded": paragraph])]
        + ids.map { "\"\($0)\":" + text(["headline": $0, "paragraphs": Array(repeating: paragraph, count: paragraphs)]) }
        + [#""trivia":"# + text(["items": [["title": "Fact, one", "body": paragraph]], "timeline": [["date": "2020", "event": "Release"]]]),
           #""sources":["https://example.com/a,b"]"#]
}
func pieces(_ text: String, _ size: Int) -> [String] {
    let characters = Array(text)
    return stride(from: 0, to: characters.count, by: size).map { String(characters[$0..<min($0 + size, characters.count)]) }
}
let values = answer(paragraphs: 2)
let full = "{" + values.joined(separator: ",") + "}"
/// The documents a reader sees: one whenever a finished value adds something.
var expected: [ResearchDocument] = []
for end in 1...values.count {
    let root = try JSONSerialization.jsonObject(with: Data(("{" + values[..<end].joined(separator: ",") + "}").utf8)) as! [String: Any]
    if let document = ResearchDocument.fromProvider(root, targetLang: "en"), document != expected.last { expected.append(document) }
}
check(expected.count == 18 && expected.last?.sections.count == ids.count, "The fixture grows with every value: \(expected.count)")
for size in [1, 3, 7, 50] {
    for (before, after) in [("", ""), ("```json\n", "\n```"), ("Here it is: ", " {\"more\": 1, \"text\": []}")] {
        let parser = ResearchStreamParser()
        var seen: [ResearchDocument] = []
        for piece in pieces(before + full + after, size) {
            parser.append(piece, targetLang: "en")
            if let document = parser.takeChange() { seen.append(document) }
        }
        check(seen == expected, "Pieces of \(size) show every finished value once, \(seen.count) of \(expected.count)")
    }
}
// Updates are limited to one in 0.6 s, so a change has to wait until it is taken.
let slow = ResearchStreamParser()
for piece in pieces(full, 4) { slow.append(piece, targetLang: "en") }
check(slow.takeChange() == expected.last, "The newest document is kept until it is shown")
check(slow.takeChange() == nil, "A document that was shown is not shown again")
let whole = ResearchStreamParser()
whole.append(full, targetLang: "en")
check(whole.takeChange() == expected.last, "An answer in one piece is read")
for text in ["No JSON at all", "{\"overview\": {\"headline\": \"unfinished", "{]", "[1, 2]"] {
    let parser = ResearchStreamParser()
    for piece in pieces(text, 2) { parser.append(piece, targetLang: "en") }
    check(parser.takeChange() == nil, "Nothing to show for \(text)")
}
let long = pieces("{" + answer(paragraphs: 6).joined(separator: ",") + "}", 4)
let started = ContinuousClock().now
let parser = ResearchStreamParser()
for piece in long { parser.append(piece, targetLang: "en"); _ = parser.takeChange() }
let elapsed = ContinuousClock().now - started
// Scanning and parsing everything again for every piece took more than a minute.
check(elapsed < .seconds(3), "\(long.count) pieces are read in \(elapsed)")
print("Research stream regression: \(count) checks passed, \(long.count) pieces read in \(elapsed.formatted(.units(allowed: [.milliseconds])))")
'''
with tempfile.TemporaryDirectory(prefix="ivlyrics-research-stream-") as directory:
    directory = Path(directory)
    (directory / "Models.swift").write_text(models[:models.index("enum AppStatus:")])
    (directory / "main.swift").write_text(checks)
    executable = directory / "regression"
    subprocess.run(["swiftc", str(directory / "Models.swift"), str(directory / "main.swift"),
                    *(str(SRC / f"{name}.swift") for name in ["ResearchDocument", "Utilities", "TinySegmenter"]), "-o", str(executable)], check=True)
    subprocess.run([str(executable)], check=True, timeout=120)
