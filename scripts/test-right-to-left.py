#!/usr/bin/env python3
"""Check the reading order of right-to-left lyrics with the production text rules."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "ivLyrics-IOS"
models = (SRC / "Models.swift").read_text()
checks = r'''
import Foundation
@main struct Regression {
    static func main() {
        var count = 0
        func check(_ value: Bool, _ message: String) {
            count += 1
            if !value { print("FAIL \(message)"); exit(1) }
        }
        func letters(_ text: String) -> [LyricsLine.Syllable] {
            text.enumerated().map { LyricsLine.Syllable(text: String($1), startTimeMs: Int64($0 * 100), endTimeMs: Int64($0 * 100 + 100)) }
        }
        // Units on their own are placed from left to right, so these scripts are drawn as one text, word by word.
        for (text, words) in [("אני הולך לבד", ["אני", " ", "הולך", " ", "לבד"]), ("שָׁלוֹם world", ["שָׁלוֹם", " ", "world"]), ("مرحبا بك", ["مرحبا", " ", "بك"]), ("سلام دنیا", ["سلام", " ", "دنیا"])] {
            check(LyricsTextShaping.requiresContinuousShaping(text), "\(text) is drawn as one text")
            let units = KaraokeSyllableTimingNormalizer.expandTimedChunks(letters(text))
            check(units.map(\.text) == words, "\(text) is timed by word: \(units.map(\.text))")
            check(units.first?.startTimeMs == 0 && units.last?.endTimeMs == Int64(text.count * 100), "\(text) keeps its timing")
        }
        for text in ["I walk alone", "나는 혼자", "ひとりで歩く", "Я иду один", "Περπατώ μόνος", "ฉันเดิน", "मैं चलता हूँ", "♪ 🎵 123"] {
            check(!LyricsTextShaping.requiresContinuousShaping(text), "\(text) keeps its own units")
            check(KaraokeSyllableTimingNormalizer.expandTimedChunks(letters(text)).map(\.text) == text.map(String.init), "\(text) is timed by letter")
        }
        print("Right-to-left regression: \(count) checks passed")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="ivlyrics-right-to-left-") as directory:
    directory = Path(directory)
    (directory / "Models.swift").write_text(models[:models.index("enum AppStatus:")])
    (directory / "Regression.swift").write_text(checks)
    executable = directory / "regression"
    subprocess.run(["swiftc", str(directory / "Models.swift"), str(directory / "Regression.swift"),
                    *(str(SRC / f"{name}.swift") for name in ["Utilities", "TinySegmenter"]), "-o", str(executable)], check=True)
    subprocess.run([str(executable)], check=True, timeout=30)
