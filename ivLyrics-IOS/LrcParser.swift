import Foundation

enum LrcParser {
    private static let linePattern = #"^\[(\d+):(\d+)(?:[\.,](\d+))?\](.*)$"#
    private static let lineRegex = try? NSRegularExpression(pattern: linePattern)
    // Marks cached LRCLIB lyrics, so lyrics cached before their spaces were restored reload.
    static let lrclibTextCacheRevision = "|lrclib-spacing-1"

    static func parseSynced(_ lrc: String?, durationMs: Int64) -> [LyricsLine] {
        guard let lrc, !lrc.trimmed.isEmpty else {
            return []
        }

        guard let lineRegex else { return [] }

        var starts: [LyricsLine] = []
        for rawLine in lrc.components(separatedBy: .newlines) {
            guard let match = lineRegex.firstMatch(in: rawLine, range: NSRange(rawLine.startIndex..., in: rawLine)),
                  match.numberOfRanges >= 5 else {
                continue
            }
            // Anyone can publish to LRCLIB: a day bounds each number before the arithmetic can overflow.
            let minutes = min(intGroup(match, 1, rawLine), 1_440)
            let seconds = min(intGroup(match, 2, rawLine), 86_400)
            let fraction = stringGroup(match, 3, rawLine)
            let text = stringGroup(match, 4, rawLine).trimmed
            let startMs = Int64(minutes * 60_000 + seconds * 1_000 + fractionToMillis(fraction))
            starts.append(LyricsLine(startTimeMs: startMs, endTimeMs: startMs, text: text))
        }

        for index in starts.indices {
            let current = starts[index]
            let nextStart = index + 1 < starts.count ? starts[index + 1].startTimeMs : 0
            let fallbackEnd = durationMs > current.startTimeMs ? durationMs : current.startTimeMs + 4_000
            starts[index].endTimeMs = nextStart > current.startTimeMs ? nextStart : fallbackEnd
        }
        return starts
    }

    static func parsePlain(_ plainLyrics: String?) -> [LyricsLine] {
        guard let plainLyrics, !plainLyrics.trimmed.isEmpty else {
            return []
        }
        return plainLyrics.components(separatedBy: .newlines).compactMap { rawLine in
            let text = rawLine.trimmed
            return text.isEmpty ? nil : LyricsLine(startTimeMs: 0, endTimeMs: 0, text: text)
        }
    }

    static func restoreLrclibSpacing(_ synced: [LyricsLine], plain: [LyricsLine]) -> [LyricsLine] {
        guard !synced.isEmpty, !plain.isEmpty else { return synced }
        let references = Dictionary(grouping: plain.map(\.text), by: withoutWhitespace)
            .compactMapValues { matches -> String? in
                guard let first = matches.first,
                      matches.allSatisfy({ $0.unicodeScalars.elementsEqual(first.unicodeScalars) }) else { return nil }
                return first
            }

        let sameLineCount = synced.lazy.filter { !$0.text.isEmpty }.count == plain.count
        var position = 0
        return synced.map { line in
            guard !line.text.isEmpty else { return line }
            let key = withoutWhitespace(line.text)
            let atPosition = sameLineCount ? plain[position].text : ""
            position += 1
            let reference = withoutWhitespace(atPosition) == key ? atPosition : references[key]
            guard let reference, !line.text.unicodeScalars.elementsEqual(reference.unicodeScalars) else { return line }

            let text = restoreMissingWhitespace(line.text, from: reference)
            guard !text.unicodeScalars.elementsEqual(line.text.unicodeScalars) else { return line }
            var repaired = line
            repaired.text = text
            repaired.sourceText = line.syncSourceText
            return repaired
        }
    }

    private static func isLyricWhitespace(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isWhitespace || scalar.value == 0xFEFF
    }

    private static func withoutWhitespace(_ text: String) -> [Unicode.Scalar] {
        text.unicodeScalars.filter { !isLyricWhitespace($0) }
    }

    private static func restoreMissingWhitespace(_ text: String, from reference: String) -> String {
        let added = addedWhitespace(source: text, display: reference)
        guard !added.isEmpty else { return text }
        return zip(text.unicodeScalars, added).map { String($0) + $1 }.joined()
    }

    /// For each Unicode scalar of the trimmed line source, the whitespace that the
    /// trimmed line display adds after it. Empty when their other characters differ.
    static func addedWhitespace(source: String, display: String) -> [String] {
        let sourceScalars = Array(source.unicodeScalars)
        let displayScalars = Array(display.unicodeScalars)
        let sourceMarks = sourceScalars.indices.filter { !isLyricWhitespace(sourceScalars[$0]) }
        let displayMarks = displayScalars.indices.filter { !isLyricWhitespace(displayScalars[$0]) }
        guard sourceMarks.count == displayMarks.count,
              zip(sourceMarks, displayMarks).allSatisfy({ sourceScalars[$0] == displayScalars[$1] }) else { return [] }
        var added = Array(repeating: "", count: sourceScalars.count)
        for mark in sourceMarks.indices.dropFirst() {
            // The source keeps its own whitespace, and the display's extra follows it.
            let missingFrom = displayMarks[mark - 1] + sourceMarks[mark] - sourceMarks[mark - 1]
            if missingFrom < displayMarks[mark] {
                added[sourceMarks[mark] - 1] = displayScalars[missingFrom..<displayMarks[mark]].map { String($0) }.joined()
            }
        }
        return added
    }

    private static func stringGroup(_ match: NSTextCheckingResult, _ index: Int, _ source: String) -> String {
        guard index < match.numberOfRanges,
              let range = Range(match.range(at: index), in: source) else {
            return ""
        }
        return String(source[range])
    }

    private static func intGroup(_ match: NSTextCheckingResult, _ index: Int, _ source: String) -> Int {
        Int(stringGroup(match, index, source)) ?? 0
    }

    private static func fractionToMillis(_ fraction: String) -> Int {
        guard !fraction.isEmpty else { return 0 }
        let padded = String((fraction + "000").prefix(3))
        return Int(padded) ?? 0
    }
}
