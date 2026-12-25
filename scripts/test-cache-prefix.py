#!/usr/bin/env python3
"""Clear one song from the production disk caches, among other songs and with keys that need escaping."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "ivLyrics-IOS"
models = (SRC / "Models.swift").read_text()
furigana = (SRC / "FuriganaRepository.swift").read_text()
# The furigana cache belongs to the main actor, which must not wait for the files.
for call in ["diskCache.removeByKeyPrefix(prefix)", "diskCache.clear()"]:
    assert f"Task.detached {{ [diskCache] in {call} }}" in furigana, call
checks = r'''
import Foundation
var count = 0
func check(_ value: Bool, _ message: String) {
    count += 1
    if !value { print("FAIL \(message)"); exit(1) }
}
let root = URL(fileURLWithPath: CommandLine.arguments[1])
let lyrics = LyricsDiskCache(namespace: "lyrics", maxEntries: 1, rootDirectory: root)
let raw = RawResponseDiskCache(namespace: "raw", maxEntries: 1, rootDirectory: root)
func result(_ text: String) -> LyricsResult {
    LyricsResult(lines: [LyricsLine(startTimeMs: 0, endTimeMs: 1, text: text)], providerLabel: "", detail: "", karaoke: false)
}
let songs = ["spotify:track1", "spotify:track12", #"ac/dc "live" \ 夢 🎵|artist|1000"#, "a\u{301}|b\n\t|0"]
for song in songs {
    for variant in ["|one", "|two"] {
        // Text that looks like the key of another song.
        lyrics.put(song + variant, result: result(#""cacheKey":"\#(songs[0])|"#))
        raw.put(song + variant, body: #"{"cacheKey":"\#(songs[0])|one"}"#)
    }
}
func stored(_ song: String) -> [Bool] {
    ["|one", "|two"].flatMap { [lyrics.get(song + $0) != nil, !raw.get(song + $0).isEmpty] }
}
for (index, song) in songs.enumerated() {
    lyrics.removeByKeyPrefix(song + "|")
    raw.removeByKeyPrefix(song + "|")
    check(stored(song) == [false, false, false, false], "\(song) is cleared")
    for other in songs[(index + 1)...] { check(stored(other) == [true, true, true, true], "\(other) stays when \(song) is cleared") }
}
// A cut-off file of another song: decoding it would fail and delete it.
for folder in ["lyrics", "raw"] {
    let file = root.appendingPathComponent(folder).appendingPathComponent("cut-off.json")
    try Data(#"{"version":1,"cacheKey":"spotify:other|one","savedAtMs":1,"#.utf8).write(to: file)
    if folder == "lyrics" { lyrics.removeByKeyPrefix("spotify:track1|") } else { raw.removeByKeyPrefix("spotify:track1|") }
    check(FileManager.default.fileExists(atPath: file.path), "Files of other songs in \(folder) are not decoded")
}
print("Cache prefix regression: \(count) checks passed")
'''
with tempfile.TemporaryDirectory(prefix="ivlyrics-cache-prefix-") as directory:
    directory = Path(directory)
    (directory / "Models.swift").write_text(models[:models.index("enum AppStatus:")])
    (directory / "main.swift").write_text(checks)
    executable = directory / "regression"
    subprocess.run(["swiftc", str(directory / "Models.swift"), str(directory / "main.swift"),
                    *(str(SRC / f"{name}.swift") for name in ["DiskCaches", "Utilities", "TinySegmenter"]), "-o", str(executable)], check=True)
    subprocess.run([str(executable), str(directory / "caches")], check=True, timeout=60)
