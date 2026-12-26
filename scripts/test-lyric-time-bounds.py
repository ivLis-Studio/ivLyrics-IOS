#!/usr/bin/env python3
"""Parse impossible times from shared lyrics databases with the production parsers.

Anyone can publish to LRCLIB and Unison, so a number may be anything JSON or LRC can hold. Every case runs in its
own process because the failure is a trap.
"""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "ivLyrics-IOS"
models = (SRC / "Models.swift").read_text()
repository = (SRC / "LyricsRepository.swift").read_text()


def section(source, start, end):
    first = source.index(start)
    return source[first:source.index(end, first + len(start))]


production = models[:models.index("enum AppStatus:")]
candidates = "import Foundation\n" + section(repository, "private final class LrclibCandidate", "private struct SyncDataResult").replace("private final class", "final class")
candidates += "enum Repository {\n" + section(repository, "    private func secondsToMs(", "    private func extractSpotifyToken(").replace("private func", "static func") + "}\n"
checks = r'''
import Foundation
func check(_ value: Bool, _ message: String) {
    if !value { print(message); exit(1) }
}
func ordered(_ lines: [LyricsLine], _ texts: [String]) {
    check(lines.map(\.text) == texts, "Lines \(lines.map(\.text))")
    check(lines.allSatisfy { $0.startTimeMs >= 0 && $0.endTimeMs > $0.startTimeMs && $0.endTimeMs <= 300_000_000 }, "Times \(lines.map { [$0.startTimeMs, $0.endTimeMs] })")
}
let track = TrackSnapshot(title: "Song", artist: "Artist", durationMs: 200_000)
func open(_ timestamp: Any, _ endtime: Any) throws -> [LyricsLine] {
    let word: [String: Any] = ["timestamp": timestamp, "endtime": endtime, "text": "word", "part": false]
    let row: [String: Any] = ["timestamp": timestamp, "endtime": endtime, "text": [word]]
    let payload: [String: Any] = ["provider": "kugou", "syncType": "syllable", "metadata": ["duration": 1e300], "lyrics": [row]]
    return try OpenLyricsProvider.parsePayload(payload, durationMs: 0, track: track)?.karaoke ?? []
}
func plus(_ time: Any, _ duration: Any) throws -> [LyricsLine] {
    let word: [String: Any] = ["time": time, "duration": duration, "text": "word"]
    let root: [String: Any] = ["type": "Word", "lyrics": [["time": time, "duration": duration, "text": "word", "syllabus": [word]]]]
    return try LyricsPlusProvider.parse(data: JSONSerialization.data(withJSONObject: root), durationMs: 200_000).karaoke ?? []
}
func wordSync(_ begin: String, _ end: String) throws -> [LyricsLine] {
    let body = #"{"id":"GBARL1901205","lyrics":{"timing":"word","lines":[{"text":"word","begin":\#(begin),"end":\#(end),"words":[[{"text":"word","begin":\#(begin),"end":\#(end)}]]}]}}"#
    return try LrcRedLyricsProvider.parseWordSyncResponse(body, expectedIsrc: "GBARL1901205")
}
func ttml(_ begin: String, _ end: String) throws -> [LyricsLine] {
    let body = #"<tt xmlns="http://www.w3.org/ns/ttml"><body><div><p begin="\#(begin)" end="\#(end)">a</p></div></body></tt>"#
    return try UnisonLyricsProvider.parseExternalLyrics(body, format: "ttml", durationMs: 0).lines
}
let cases: [(String, () throws -> Void)] = [
    ("LRCLIB minutes", { ordered(LrcParser.parseSynced("[00:01.00]first\n[999999999999999:00.00]last", durationMs: 200_000), ["first", "last"]) }),
    ("LRCLIB seconds", { ordered(LrcParser.parseSynced("[00:01.00]first\n[00:9999999999999999.00]last", durationMs: 200_000), ["first", "last"]) }),
    ("LRCLIB times that were fine", {
        let lines = LrcParser.parseSynced("[00:01.5]a\n[03:20.123]b\n[75:00,01]c", durationMs: 0)
        check(lines.map(\.startTimeMs) == [1_500, 200_123, 4_500_010], "Times \(lines.map(\.startTimeMs))")
    }),
    ("LRCLIB duration", {
        let candidate = LrclibCandidate(json: ["id": 1, "trackName": "Song", "artistName": "Artist", "duration": 1e300, "syncedLyrics": "[00:01.00]x"])
        check(Repository.secondsToMs(candidate.durationSeconds, fallbackDurationMs: 200_000) == 86_400_000, "Duration \(candidate.durationSeconds)")
        check(LrclibCandidate(json: ["duration": 212.4]).durationSeconds == 212.4 && LrclibCandidate(json: ["duration": "-1"]).durationSeconds == -1, "Usual durations are kept")
    }),
    ("Unison offset", { ordered(try UnisonLyricsProvider.parseExternalLyrics("[offset:9223372036854775807]\n[00:01.00]a", format: "lrc", durationMs: 0).lines, ["a"]) }),
    ("Unison negative offset", { ordered(try UnisonLyricsProvider.parseExternalLyrics("[offset:-9223372036854775808]\n[00:01.00]a", format: "lrc", durationMs: 0).lines, ["a"]) }),
    ("Unison usual offset", {
        check(try UnisonLyricsProvider.parseExternalLyrics("[offset:-250]\n[00:01.00]a", format: "lrc", durationMs: 0).lines[0].startTimeMs == 750, "Offset applied")
    }),
    ("TTML time", { ordered(try ttml("99999999999s", "199999999999s"), ["a"]) }),
    ("TTML clock time", { ordered(try ttml("1:00.5", "99999999999999999:00:00"), ["a"]) }),
    ("TTML usual time", {
        let line = try ttml("1:00.5", "61.75s")[0]
        check(line.startTimeMs == 60_500 && line.endTimeMs == 61_750, "Times \(line.startTimeMs) \(line.endTimeMs)")
    }),
    ("Open Lyrics time", { ordered(try open(1e20, 1e21), ["word"]) }),
    ("Open Lyrics end", { ordered(try open(1000, 9223372036854775807), ["word"]) }),
    ("LyricsPlus time", { ordered(try plus(9223372036854775808.0, 1000), ["word"]) }),
    ("LyricsPlus sum", { ordered(try plus(9e18, 9e18), ["word"]) }),
    ("LrcRed time", { ordered(try wordSync("1", "1e17"), ["word"]) }),
]
if CommandLine.arguments.count > 1 {
    let (_, run) = cases.first { $0.0 == CommandLine.arguments[1] }!
    do { try run() } catch { check(false, "\(error)") }
} else {
    print(cases.map(\.0).joined(separator: "\n"))
}
'''
with tempfile.TemporaryDirectory(prefix="ivlyrics-time-bounds-") as directory:
    directory = Path(directory)
    (directory / "Models.swift").write_text(production)
    (directory / "Candidates.swift").write_text(candidates)
    (directory / "OpenLyricsProvider.swift").write_text((SRC / "OpenLyricsProvider.swift").read_text().replace("private struct ParsedVariants", "struct ParsedVariants").replace("private static func parsePayload(", "static func parsePayload("))
    (directory / "main.swift").write_text(checks)
    executable = directory / "regression"
    names = ["Utilities", "TinySegmenter", "LrcParser", "UnisonLyricsProvider", "LrcRedLyricsProvider", "LyricsPlusProvider"]
    subprocess.run(["swiftc", *(str(directory / f"{name}.swift") for name in ["Models", "Candidates", "OpenLyricsProvider", "main"]),
                    *(str(SRC / f"{name}.swift") for name in names), "-o", str(executable)], check=True)
    cases = subprocess.run([str(executable)], check=True, capture_output=True, text=True).stdout.splitlines()
    results = {case: subprocess.run([str(executable), case], capture_output=True, text=True) for case in cases}
failed = {case: result.stdout.strip() or f"crashed (exit {result.returncode})" for case, result in results.items() if result.returncode}
assert not failed, failed
print(f"Lyric time bounds regression: {len(cases)} cases passed")
