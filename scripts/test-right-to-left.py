#!/usr/bin/env python3
"""Check the reading order of lyrics in right-to-left scripts, and of every lyric while the app runs right to left.

Text rules run on their own. The karaoke layout is drawn by SwiftUI into an image, with coloured boxes as its units.
"""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "ivLyrics-IOS"
models = (SRC / "Models.swift").read_text()
view = (SRC / "ContentView.swift").read_text()


def section(start, end):
    first = view.index(start)
    return view[first:view.index(end, first + len(start))]


# The timeline and the button symbols are drawn from left to right, so their labels and order have to stay as well.
for start, end in [("private struct PortraitPlayerProgressSection", "/// Re-renders its content whenever the playback position"),
                   ("    private var androidTransportControls", "    private func performMainMetaHaptic"),
                   ("private struct LandscapeTransportControls", "private struct PlayerProgressBar")]:
    assert ".environment(\\.layoutDirection, .leftToRight)" in section(start, end), start

# The production layout with its modifiers, up to the line motion that follows them.
row = section("                KaraokeSegmentFlowLayout(alignment: ", "                .modifier(LyricLineMotionModifier(kind: hasInlineEffects")
drawing = "import SwiftUI\n" + "\n".join([
    section("private struct KaraokeWhitespaceLayoutKey", "private struct KaraokeSyllableSegmentView"),
    section("private struct KaraokeFillMask", "private struct KaraokeSegmentLayoutRow"),
    section("private struct KaraokeSegmentLayoutRow", "\n}\n") + "\n}\n",
    section("private struct MainLyricPreviewSlideLayout", "private struct MainLyricPreviewRowView"),
    "struct Title {\n    var text: String, layoutDirection: LayoutDirection, animationStart = Date(timeIntervalSinceReferenceDate: 0)",
    section("    private static let edgeHoldSeconds", "    let text: String\n    let typography"),
    section("    private func horizontalOffset(", "\n}\n\n@main").replace("private func horizontalOffset", "func horizontalOffset") + "\n}\n",
]).replace("private struct", "struct") + '''
struct Unit: Identifiable { var id: Int, color: Color, fill: CGFloat, kind = "" }
struct KaraokeSyllableSegmentView: View {
    var segment: Unit, kind: String, active: Bool, nowMs: Double, textSize: CGFloat, rowSeed: Int
    var body: some View {
        Color.white.frame(width: 20, height: 10)
            .overlay(alignment: .leading) { segment.color.mask(KaraokeFillMask(fill: segment.fill)) }
            .layoutValue(key: KaraokeWhitespaceLayoutKey.self, value: false)
    }
}
struct Row: View {
    @Environment(\\.layoutDirection) private var layoutDirection
    var alignment: TextAlignment
    let segments = [Unit(id: 0, color: .red, fill: 1), Unit(id: 1, color: .green, fill: 0.5), Unit(id: 2, color: .blue, fill: 0)]
    let singleLine = false, active = true, nowMs = 0.0, bounceTextSize: CGFloat = 20, effectRowSeed = 0
    var body: some View {
// ROW
    }
// ALIGNMENT
}
'''.replace("// ROW", row).replace("// ALIGNMENT", section("    private var flowAlignment:", "    private func continuouslyShapedText("))
checks = r'''
import SwiftUI
@main struct Regression {
    /// The colour of each point along the middle of a view that is 120 points wide.
    @MainActor static func columns(_ view: some View) -> [String] {
        let renderer = ImageRenderer(content: view.frame(width: 120, height: 10))
        renderer.scale = 1
        let image = renderer.cgImage!
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = CGContext(data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return (0..<image.width).map { x in
            let pixel = pixels[((image.height / 2) * image.width + x) * 4..<((image.height / 2) * image.width + x) * 4 + 4].map(Int.init)
            guard pixel[3] > 200 else { return "-" }
            if pixel[..<3].min()! > 200 { return "white" }
            return pixel[0] > pixel[1] && pixel[0] > pixel[2] ? "red" : (pixel[1] > pixel[2] ? "green" : "blue")
        }
    }
    @MainActor static func main() {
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
        // Red is sung, green is half sung and blue comes next.
        for direction in [LayoutDirection.leftToRight, .rightToLeft] {
            for (alignment, left) in [(TextAlignment.leading, direction == .leftToRight ? 0 : 60), (.center, 30), (.trailing, direction == .leftToRight ? 60 : 0)] {
                let colors = columns(Row(alignment: alignment).environment(\.layoutDirection, direction))
                let units = colors.enumerated().filter { $0.element != "-" }
                check(units.first?.offset == left && units.count == 60, "\(alignment) in \(direction) starts at \(left): \(units.first?.offset ?? -1)")
                let order = [2, 22, 38, 50].map { colors[left + $0] }
                check(order == ["red", "green", "white", "white"], "\(alignment) in \(direction) reads and fills from left to right: \(order)")
            }
        }
        // Titles and preview lines that are too long begin with their first word, whichever side that is on.
        for (text, rightToLeft) in [("Long title", false), ("“עברית” title", true), ("1. عنوان", true), ("歌 שיר", false), ("♪ 123", false), ("", false)] {
            check(LyricsTextShaping.startsRightToLeft(text) == rightToLeft, "\(text) begins on the \(rightToLeft ? "right" : "left")")
        }
        for direction in [LayoutDirection.leftToRight, .rightToLeft] {
            for (text, rightToLeft) in [("Long title", false), ("عنوان طويل", true)] {
                // A 200 point line in 120 points: red is its left end, blue its right end.
                func edges(_ progress: CGFloat) -> [String] {
                    let line = HStack(spacing: 0) { Color.red.frame(width: 100, height: 10); Color.blue.frame(width: 100, height: 10) }.environment(\.layoutDirection, .leftToRight)
                    let colors = columns(MainLyricPreviewSlideLayout(lineProgress: progress, startsRightToLeft: rightToLeft) { line }.environment(\.layoutDirection, direction))
                    return [colors[60], colors[2], colors[117]]
                }
                let left = ["red", "-", "red"], right = ["blue", "blue", "-"]
                check(edges(0) == (rightToLeft ? right : left) && edges(1) == (rightToLeft ? left : right), "\(text) in \(direction) slides from its first word: \(edges(0)) to \(edges(1))")
                // The offset is mirrored in a right-to-left app: 0 is the leading end there as well.
                let title = Title(text: text, layoutDirection: direction)
                let offsets = stride(from: 0.0, to: 12.0, by: 0.01).map { title.horizontalOffset(at: Date(timeIntervalSinceReferenceDate: $0), textWidth: 200, availableWidth: 120) }
                let leading = rightToLeft == (direction == .rightToLeft)
                check(offsets.first == (leading ? 0 : -80) && offsets.min() == -80 && offsets.max() == 0, "\(text) in \(direction) scrolls from its first word: \(offsets.first!)")
                check(title.horizontalOffset(at: Date(), textWidth: 100, availableWidth: 120) == 0, "\(text) in \(direction) stays where it fits")
            }
        }
        print("Right-to-left regression: \(count) checks passed")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="ivlyrics-right-to-left-") as directory:
    directory = Path(directory)
    (directory / "Models.swift").write_text(models[:models.index("enum AppStatus:")])
    (directory / "Drawing.swift").write_text(drawing)
    (directory / "Regression.swift").write_text(checks)
    executable = directory / "regression"
    subprocess.run(["swiftc", *(str(directory / f"{name}.swift") for name in ["Models", "Drawing", "Regression"]),
                    *(str(SRC / f"{name}.swift") for name in ["Utilities", "TinySegmenter"]), "-o", str(executable)], check=True)
    subprocess.run([str(executable)], check=True, timeout=30)
