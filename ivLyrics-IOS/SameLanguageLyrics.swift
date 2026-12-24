import Foundation

/// What is left to translate in lyrics that already are in the translation language.
///
/// A Korean song read in Korean still has foreign lines ("I can't stop"). Only those are worth a
/// request: a translator that gets the whole song takes it for translated text and returns every
/// line untouched. The rules are the ones of ivLyrics for PC (sameLanguageLyrics.mjs), and
/// scripts/test-same-language-lyrics.py compares them with its output.
///
/// Only Korean is handled: no other language writes Hangul, so any other letter marks a foreign
/// word. Scripts shared by several languages cannot tell a borrowed line from the song's own.
struct SameLanguageLyrics: Sendable {
    /// Added to the cache keys of these songs: results from before lack the translation.
    static let cacheKeySuffix = "|sameLanguage=1"

    private struct Line {
        let index: Int
        let text: String
        /// The parts to translate in UTF-16 units. Each one is a row.
        let ranges: [NSRange]
        let firstRow: Int
    }

    /// The texts to translate, in order.
    private(set) var rows: [String] = []
    private var lines: [Line] = []
    /// The position in lines of each row.
    private var lineByRow: [Int] = []
    private let textCount: Int

    /// The positions of the requested texts.
    var indices: [Int] { lines.map(\.index) }

    /// Nil when the lyrics are translated as usual or no text has foreign words. With phrases,
    /// mixed texts contribute only their foreign phrases, because plain-text translators leave a
    /// mostly Korean line untouched.
    init?(texts: [String], sourceLang: String, targetLang: String, phrases: Bool = false) {
        guard Self.isKorean(sourceLang), Self.isKorean(targetLang) else { return nil }
        textCount = texts.count
        for (index, text) in texts.enumerated() {
            let ranges = Self.foreignRanges(text as NSString, phrases: phrases)
            guard !ranges.isEmpty else { continue }
            lineByRow += ranges.map { _ in lines.count }
            lines.append(Line(index: index, text: text, ranges: ranges, firstRow: rows.count))
            rows += ranges.map { (text as NSString).substring(with: $0) }
        }
        guard !rows.isEmpty else { return nil }
    }

    /// Puts the translated rows back into their texts. Texts that were not requested stay empty.
    func restore(_ results: [String]) -> [String] {
        let received = Dictionary(uniqueKeysWithValues: zip(results.indices, results))
        var values = Array(repeating: "", count: textCount)
        for line in lines { values[line.index] = Self.render(line, received: received) }
        return values
    }

    /// The text a streamed row belongs to, translated with the rows received so far. It stays
    /// empty until all of its rows have arrived.
    func text(ofRow row: Int, received: [Int: String]) -> (index: Int, value: String)? {
        guard lineByRow.indices.contains(row) else { return nil }
        let line = lines[lineByRow[row]]
        return (line.index, Self.render(line, received: received))
    }

    private static func render(_ line: Line, received: [Int: String]) -> String {
        let text = NSMutableString(string: line.text)
        for (offset, range) in line.ranges.enumerated().reversed() {
            guard let value = received[line.firstRow + offset], !value.isEmpty else { return "" }
            text.replaceCharacters(in: range, with: value)
        }
        return text as String
    }

    // MARK: - Rules

    private static let vocalSeparator = " / "
    private static let hangul = regex(#"\p{Script=Hangul}"#)
    /// From a foreign letter to the last foreign letter or number before the next Hangul.
    private static let foreignPhrase = regex(
        #"(?!\p{Script=Hangul})\p{L}(?:[^\p{Script=Hangul}]*(?!\p{Script=Hangul})[\p{L}\p{M}\p{N}])?"#
    )
    private static let word = regex(#"[\p{L}\p{M}]+"#)
    private static let interjection = regex(
        "^(?:a+h*|o+h*|o+o+h+|u+h+|e+h+|h+m+|m+h*m*|ye+a+h*|ya+h*|yo+|he+y+|ha+|la+|na+|da+|du+|do+o+|wo+a*h*|who+a+h*|wo+w+|u+m+)$",
        options: .caseInsensitive
    )

    private static func regex(_ pattern: String, options: NSRegularExpression.Options = []) -> NSRegularExpression {
        // Constant patterns, all of them used by the script test.
        try! NSRegularExpression(pattern: pattern, options: options)
    }

    private static func isKorean(_ language: String) -> Bool {
        language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "_", with: "-")
            .split(separator: "-", omittingEmptySubsequences: false).first == "ko"
    }

    private static func matches(_ regex: NSRegularExpression, _ text: NSString, _ range: NSRange) -> [NSRange] {
        regex.matches(in: text as String, range: range).map(\.range)
    }

    private static func foreignRanges(_ text: NSString, phrases: Bool) -> [NSRange] {
        let whole = NSRange(location: 0, length: text.length)
        guard matches(foreignPhrase, text, whole).contains(where: { needsTranslation(text, $0) }) else { return [] }
        guard phrases else { return [whole] }
        // Simultaneous voices are translated separately.
        var ranges: [NSRange] = []
        var start = 0
        while true {
            let rest = NSRange(location: start, length: text.length - start)
            let separator = text.range(of: vocalSeparator, options: .literal, range: rest)
            let end = separator.location == NSNotFound ? text.length : separator.location
            let voice = NSRange(location: start, length: end - start)
            let parts = matches(hangul, text, voice).isEmpty ? [voice] : matches(foreignPhrase, text, voice)
            ranges += parts.filter { needsTranslation(text, $0) }
            guard separator.location != NSNotFound else { return ranges }
            start = NSMaxRange(separator)
        }
    }

    /// Interjections such as "oh yeah" are not worth a request.
    private static func needsTranslation(_ text: NSString, _ range: NSRange) -> Bool {
        matches(word, text, range).contains { matches(interjection, text, $0).isEmpty }
    }
}
