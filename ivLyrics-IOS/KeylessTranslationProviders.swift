import Foundation

actor KeylessTranslationProviders {
    static let bingId = "bing-translate"
    static let googleId = "google-translate"
    static let bingLabel = "Bing Translate"
    static let googleLabel = "Google Translate"

    struct TranslationResult: Sendable {
        let values: [String]
        let providerId: String
        let providerLabel: String
    }

    private struct BingConfiguration: Sendable {
        let ig: String
        let iid: String
        let key: Int64
        let token: String
        let expiresAt: Date
        let origin: String
        var sequence: Int
    }

    private enum TranslationError: LocalizedError {
        case noProvider
        case invalidResponse(String)
        case httpStatus(String, Int)

        var errorDescription: String? {
            switch self {
            case .noProvider:
                return "No keyless translation provider is enabled."
            case let .invalidResponse(provider):
                return "Invalid response from \(provider)."
            case let .httpStatus(provider, status):
                return "\(provider) request failed (\(status))."
            }
        }
    }

    private static let googleEndpoint = unpack(seed: 0x47, length: 51, words: [
        0x728b, 0x2045, 0xed59, 0xef8e, 0x6685, 0xcd63, 0x9527,
        0x49fd, 0x2fc1, 0xe34a, 0xa1f4, 0x5cb4, 0x0377, 0xd52e,
        0xd8f8, 0x57b4, 0xd52b, 0xc674, 0x10b0, 0x4ce0, 0x8632,
        0xd38c, 0x69d8, 0x6107, 0x8d63, 0xc100
    ])
    private static let bingOrigin = unpack(seed: 0x6d, length: 20, words: [
        0x58a1, 0x0a6f, 0xc773, 0xc5a4, 0x4faa,
        0xf109, 0xae08, 0x6cc4, 0x4ea6, 0xc162
    ])
    private static let bingTranslatorPath = unpack(seed: 0x31, length: 11, words: [
        0x43fd, 0x5022, 0x8666, 0xdab6, 0x10ee, 0xa800
    ])
    private static let bingTranslatePath = unpack(seed: 0x52, length: 27, words: [
        0x209e, 0x3552, 0xea18, 0xa6d8, 0x6696, 0xdc6e, 0xc061,
        0x54ef, 0x099f, 0xe344, 0xb2e5, 0x44a8, 0x4a23, 0x8f00
    ])
    private static let userAgent = "ivLyrics-iOS/1"

    private let session: URLSession
    private var bingConfiguration: BingConfiguration?

    init(configuration: URLSessionConfiguration = .default) {
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 20
        configuration.httpShouldSetCookies = true
        session = URLSession(configuration: configuration)
    }

    func translate(
        texts: [String],
        targetLanguage: String,
        bingEnabled: Bool,
        googleEnabled: Bool
    ) async throws -> TranslationResult {
        var lastError: Error?
        let enabled = [(Self.bingId, bingEnabled), (Self.googleId, googleEnabled)]
        for (providerId, isEnabled) in enabled where isEnabled {
            do {
                return try await translate(providerId: providerId, texts: texts, targetLanguage: targetLanguage)
            } catch {
                lastError = error
            }
        }
        if let lastError { throw lastError }
        throw TranslationError.noProvider
    }

    func translate(
        providerId: String,
        texts: [String],
        targetLanguage: String,
        preserveLyricsStructure: Bool = true
    ) async throws -> TranslationResult {
        switch providerId {
        case Self.bingId:
            let values = try await translateBatched(
                texts,
                targetLanguage: targetLanguage,
                provider: Self.bingLabel,
                maxCharacters: 1_000,
                // Bing answers with an empty body after about 10 seconds. 40 Japanese lines take over 8.
                maxLines: 25,
                preserveLyricsStructure: preserveLyricsStructure,
                separateScripts: false
            ) { text, language in
                try await self.translateBing(text, targetLanguage: language)
            }
            return TranslationResult(values: values, providerId: Self.bingId, providerLabel: Self.bingLabel)
        case Self.googleId:
            let values = try await translateBatched(
                texts,
                targetLanguage: targetLanguage,
                provider: Self.googleLabel,
                maxCharacters: 3_500,
                maxLines: 40,
                preserveLyricsStructure: preserveLyricsStructure,
                separateScripts: preserveLyricsStructure
            ) { text, language in
                try await self.translateGoogle(text, targetLanguage: language)
            }
            return TranslationResult(values: values, providerId: Self.googleId, providerLabel: Self.googleLabel)
        default:
            throw TranslationError.noProvider
        }
    }

    private func translateBatched(
        _ source: [String],
        targetLanguage: String,
        provider: String,
        maxCharacters: Int,
        maxLines: Int,
        preserveLyricsStructure: Bool,
        separateScripts: Bool,
        translator: (String, String) async throws -> String
    ) async throws -> [String] {
        // Keep blank rows, section labels and the separators between simultaneous voices local.
        // Only nonempty fields are sent, so an empty translated field is always a missing line.
        var rows = source.map { line -> (range: Range<String.Index>?, parts: [String]) in
            guard let range = Self.translatableRange(line, lyrics: preserveLyricsStructure) else { return (nil, []) }
            let text = String(line[range])
            return (range, preserveLyricsStructure ? text.components(separatedBy: " / ") : [text])
        }
        var pending: [(text: String, row: Int, part: Int, range: Range<String.Index>)] = []
        for (row, line) in rows.enumerated() {
            for (part, vocal) in line.parts.enumerated() {
                guard let range = Self.translatableRange(vocal, lyrics: preserveLyricsStructure) else { continue }
                pending.append((String(vocal[range]), row, part, range))
            }
        }

        // Google detects one language per request and leaves lines in another script untranslated.
        var groups = [pending]
        if separateScripts {
            let latin = pending.filter { !Self.hasNonLatinLetter($0.text) }
            // Lines without letters, such as "1, 2, 3", do not need a request of their own.
            if latin.contains(where: { $0.text.range(of: #"\p{L}"#, options: .regularExpression) != nil }) {
                groups = [latin, pending.filter { Self.hasNonLatinLetter($0.text) }]
            }
        }

        for group in groups {
            var start = 0
            while start < group.count {
                var end = start
                var characters = 0
                while end < group.count, end - start < maxLines {
                    // Bing counts UTF-16 units and rejects a request above 1,000 of them.
                    let next = group[end].text.utf16.count + (end > start ? 1 : 0)
                    if end > start, characters + next > maxCharacters { break }
                    characters += next
                    end += 1
                }
                let translated = try await translateAligned(
                    group[start..<end].map { $0.text }[...],
                    targetLanguage: targetLanguage,
                    provider: provider,
                    maxCharacters: maxCharacters,
                    translator: translator
                )
                for (offset, value) in translated.enumerated() {
                    let (_, row, part, range) = group[start + offset]
                    rows[row].parts[part].replaceSubrange(range, with: value)
                }
                start = end
            }
        }
        return zip(source, rows).map { line, row in
            guard let range = row.range else { return line }
            return line.replacingCharacters(in: range, with: row.parts.joined(separator: " / "))
        }
    }

    private static func translatableRange(_ source: String, lyrics: Bool) -> Range<String.Index>? {
        var text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        guard lyrics else { return source.range(of: text) }
        // Parentheses often contain sung backing vocals. Keep the original delimiters and spaces.
        if (text.first == "(" && text.last == ")") || (text.first == "（" && text.last == "）") {
            let inner = text.dropFirst().dropLast()
            if inner.rangeOfCharacter(from: CharacterSet(charactersIn: "()（）")) == nil {
                text = inner.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        guard text.rangeOfCharacter(from: .alphanumerics) != nil,
              text.range(of: #"^\[[^\]\r\n]+\]$"#, options: .regularExpression) == nil else { return nil }
        return source.range(of: text)
    }

    private static func hasNonLatinLetter(_ text: String) -> Bool {
        text.range(of: #"(?!\p{Script=Latin})\p{L}"#, options: .regularExpression) != nil
    }

    /// Cuts a line above the limit, after whitespace when some lies in the second half of a piece.
    private static func pieces(of line: String, maxCharacters: Int) -> [String] {
        var pieces: [String] = []
        var remaining = line[...]
        while !remaining.isEmpty {
            var characters = 0
            var piece = remaining.prefix { character in
                characters += character.utf16.count
                return characters <= maxCharacters
            }
            // Never split a character, even one that exceeds the limit by itself.
            if piece.isEmpty { piece = remaining.prefix(1) }
            if piece.endIndex < remaining.endIndex,
               let space = piece.lastIndex(where: { $0.isWhitespace }),
               piece[..<space].utf16.count * 2 >= piece.utf16.count {
                piece = piece[...space]
            }
            remaining = remaining[piece.endIndex...]
            let text = piece.trimmingCharacters(in: .whitespaces)
            if !text.isEmpty { pieces.append(text) }
        }
        return pieces
    }

    private func translateAligned(
        _ lines: ArraySlice<String>,
        targetLanguage: String,
        provider: String,
        maxCharacters: Int,
        translator: (String, String) async throws -> String
    ) async throws -> [String] {
        try Task.checkCancellation()
        // Only a line sent on its own can exceed the limit.
        if lines.count == 1, let line = lines.first {
            let pieces = Self.pieces(of: line, maxCharacters: maxCharacters)
            if pieces.count > 1 {
                var translated: [String] = []
                for piece in pieces {
                    translated += try await translateAligned(
                        [piece], targetLanguage: targetLanguage, provider: provider,
                        maxCharacters: maxCharacters, translator: translator
                    )
                }
                return [translated.joined(separator: " ")]
            }
        }
        let translatedText = try await translator(lines.joined(separator: "\n"), targetLanguage)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        // A completely blank response cannot be repaired by splitting the batch.
        guard !translatedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TranslationError.invalidResponse(provider)
        }
        var split = translatedText.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        if split.count == lines.count + 1, split.last?.isEmpty == true {
            split.removeLast()
        }
        if split.count == lines.count, !split.contains("") { return split }
        guard lines.count > 1 else { throw TranslationError.invalidResponse(provider) }

        // A missing row can shift every subsequent line. Re-align both halves independently.
        let middle = (lines.count + 1) / 2
        let first = try await translateAligned(
            lines.prefix(middle), targetLanguage: targetLanguage, provider: provider,
            maxCharacters: maxCharacters, translator: translator
        )
        let second = try await translateAligned(
            lines.dropFirst(middle), targetLanguage: targetLanguage, provider: provider,
            maxCharacters: maxCharacters, translator: translator
        )
        return first + second
    }

    private func translateGoogle(_ text: String, targetLanguage: String) async throws -> String {
        guard let url = URL(string: Self.googleEndpoint) else { throw TranslationError.invalidResponse("Google Translate") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.form([
            ("client", "gtx"), ("sl", "auto"), ("tl", Self.normalizeGoogleLanguage(targetLanguage)),
            ("dt", "t"), ("q", text)
        ])
        let (data, response) = try await session.data(for: request)
        try Self.validate(response, provider: "Google Translate")
        guard let root = try JSONSerialization.jsonObject(with: data) as? [Any],
              let segments = root.first as? [[Any]], !segments.isEmpty else {
            throw TranslationError.invalidResponse(Self.googleLabel)
        }
        return try segments.map { segment in
            guard let text = segment.first as? String, !text.isEmpty else {
                throw TranslationError.invalidResponse(Self.googleLabel)
            }
            return text
        }.joined()
    }

    private func translateBing(_ text: String, targetLanguage: String) async throws -> String {
        let language = Self.normalizeBingLanguage(targetLanguage)
        for attempt in 0...1 {
            var configuration = try await ensureBingConfiguration()
            configuration.sequence += 1
            bingConfiguration = configuration
            do {
                return try await postBing(configuration, text: text, targetLanguage: language)
            } catch TranslationError.httpStatus(_, let status) where status == 401 || status == 403 {
                // Other calls may have already replaced the rejected session while this one awaited a response.
                if bingConfiguration?.token == configuration.token { bingConfiguration = nil }
                if attempt == 1 { throw TranslationError.httpStatus(Self.bingLabel, status) }
            }
        }
        throw TranslationError.invalidResponse(Self.bingLabel)
    }

    private func ensureBingConfiguration() async throws -> BingConfiguration {
        if let cached = bingConfiguration, cached.expiresAt > Date().addingTimeInterval(30) {
            return cached
        }
        guard let url = URL(string: Self.bingOrigin + Self.bingTranslatorPath) else {
            throw TranslationError.invalidResponse("Bing Translate")
        }
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        try Self.validate(response, provider: "Bing Translate")
        guard let html = String(data: data, encoding: .utf8),
              let ig = Self.firstMatch(in: html, pattern: #"IG:\s*\"([^\"]+)\""#),
              let iid = Self.firstMatch(in: html, pattern: #"data-iid=\"([^\"]+)\""#),
              let tupleText = Self.firstMatch(in: html, pattern: #"params_AbusePreventionHelper\s*=\s*(\[[^\]]+\])"#),
              let tupleData = tupleText.data(using: .utf8),
              let tuple = try JSONSerialization.jsonObject(with: tupleData) as? [Any],
              tuple.count >= 2,
              let key = (tuple[0] as? NSNumber)?.int64Value,
              let token = tuple[1] as? String,
              !token.isEmpty else {
            throw TranslationError.invalidResponse("Bing Translate")
        }
        let expiryMilliseconds = (tuple.count > 2 ? (tuple[2] as? NSNumber)?.doubleValue : nil) ?? 600_000
        let finalOrigin: String
        if let finalURL = response.url,
           finalURL.scheme?.lowercased() == "https",
           let host = finalURL.host,
           let canonicalHost = URL(string: Self.bingOrigin)?.host,
           host == canonicalHost || host.hasSuffix("." + canonicalHost) {
            finalOrigin = "https://" + (finalURL.host ?? canonicalHost)
        } else {
            finalOrigin = Self.bingOrigin
        }
        let configuration = BingConfiguration(
            ig: ig,
            iid: iid,
            key: key,
            token: token,
            expiresAt: Date().addingTimeInterval(max(60, expiryMilliseconds / 1_000)),
            origin: finalOrigin,
            sequence: 0
        )
        bingConfiguration = configuration
        return configuration
    }

    private func postBing(_ configuration: BingConfiguration, text: String, targetLanguage: String) async throws -> String {
        // bingTranslatePath already ends with the query separator.
        let endpoint = configuration.origin + Self.bingTranslatePath
            + "IG=" + Self.percentEncode(configuration.ig)
            + "&IID=" + Self.percentEncode(configuration.iid)
            + "&SFX=\(configuration.sequence)"
        guard let url = URL(string: endpoint) else { throw TranslationError.invalidResponse("Bing Translate") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue(configuration.origin, forHTTPHeaderField: "Origin")
        request.setValue(configuration.origin + Self.bingTranslatorPath, forHTTPHeaderField: "Referer")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.httpBody = Self.form([
            ("fromLang", "auto-detect"), ("text", text), ("token", configuration.token),
            ("key", String(configuration.key)), ("to", targetLanguage),
            ("tryFetchingGenderDebiasedTranslations", "false")
        ])
        let (data, response) = try await session.data(for: request)
        // Bing can return an error object with HTTP 200. Challenges and rate limits take
        // precedence over authentication errors and must never trigger a session refresh.
        let payload = try? JSONSerialization.jsonObject(with: data)
        let error = payload as? [String: Any]
        if error?["ShowCaptcha"] as? Bool == true || error?["showCaptcha"] as? Bool == true {
            throw TranslationError.invalidResponse(Self.bingLabel)
        }
        let code = error?["StatusCode"] ?? error?["statusCode"]
        let status = (code as? Int) ?? Int(code as? String ?? "")
        if status == 429 { throw TranslationError.httpStatus(Self.bingLabel, 429) }
        try Self.validate(response, provider: Self.bingLabel)
        if let status, status >= 400 { throw TranslationError.httpStatus(Self.bingLabel, status) }
        guard let root = payload as? [Any],
              let first = root.first as? [String: Any],
              let translations = first["translations"] as? [[String: Any]],
              let value = translations.first?["text"] as? String,
              !value.isEmpty || text.isEmpty else {
            throw TranslationError.invalidResponse("Bing Translate")
        }
        return value
    }

    private static func validate(_ response: URLResponse, provider: String) throws {
        guard let http = response as? HTTPURLResponse else { throw TranslationError.invalidResponse(provider) }
        guard (200..<300).contains(http.statusCode) else { throw TranslationError.httpStatus(provider, http.statusCode) }
    }

    private static func form(_ values: [(String, String)]) -> Data {
        values.map { percentEncode($0.0) + "=" + percentEncode($0.1) }
            .joined(separator: "&")
            .data(using: .utf8) ?? Data()
    }

    private static func percentEncode(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    private static func firstMatch(in source: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: source) else { return nil }
        return String(source[range])
    }

    private static func normalizeGoogleLanguage(_ language: String) -> String {
        let normalized = language.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "_", with: "-")
        return normalized.isEmpty ? "en" : normalized
    }

    private static func normalizeBingLanguage(_ language: String) -> String {
        let normalized = normalizeGoogleLanguage(language)
        if ["zh-cn", "zh-hans"].contains(normalized.lowercased()) { return "zh-Hans" }
        if ["zh-tw", "zh-hant"].contains(normalized.lowercased()) { return "zh-Hant" }
        if normalized.caseInsensitiveCompare("pt-PT") == .orderedSame { return "pt-PT" }
        return normalized.split(separator: "-").first.map { String($0).lowercased() } ?? "en"
    }

    private static func unpack(seed: Int, length: Int, words: [Int]) -> String {
        let scalars = (0..<length).compactMap { index -> UnicodeScalar? in
            let packed = words[index >> 1]
            let masked = (packed >> (index.isMultiple(of: 2) ? 8 : 0)) & 0xff
            let lane = (seed ^ ((index + 1) * 0x5d) ^ (index << 1)) & 0xff
            return UnicodeScalar(masked ^ lane)
        }
        return String(String.UnicodeScalarView(scalars))
    }
}
