import Foundation

enum SyncDataApplier {
    private typealias Timing = SyncDataV6Codec.Timing
    private static let durationOffsetMinDiffMs: Int64 = 500
    private static let durationFrontOffsetRatio = 0.3
    private static let maxStyleRangesPerLine = 256
    private static let validStyleKinds: Set<String> = [
        "vocal", "effect", "adlib", "pulse", "wave", "sparkle", "echo", "whisper",
        "bounce", "sway", "glow", "glitch", "flicker", "float", "blur", "pop"
    ]

    struct ApplyResult: Sendable {
        var lines: [LyricsLine]
        var diagnostics: [String]

        static func empty(_ reason: String) -> ApplyResult {
            ApplyResult(lines: [], diagnostics: reason.trimmed.isEmpty ? [] : [reason])
        }
    }

    static func applyWithDiagnostics(
        baseLyrics: [LyricsLine],
        syncBody originalSyncBody: [String: Any],
        track: TrackSnapshot?,
        currentProvider: String = "",
        currentLrclibId: Int64 = 0
    ) -> ApplyResult {
        guard !baseLyrics.isEmpty else {
            return .empty("missing base lyrics or sync body")
        }
        let syncBody: [String: Any]
        do { syncBody = try SyncDataV6Codec.playbackBody(originalSyncBody) }
        catch { return .empty(String(describing: error)) }
        guard let rawLines = syncBody["lines"] as? [Any], !rawLines.isEmpty else {
            return .empty("sync body has no lines")
        }

        let source = syncBody["source"] as? [String: Any]
        let hasSourceLineShape = !(readIntArray(source?["lineCharCounts"]).isEmpty)
        let version = intValue(syncBody["version"], fallback: 1)
        let normalizeParentheticalLines = version >= 2 || hasSourceLineShape
        let baseLines = getBaseLyricLines(baseLyrics.map(\.syncSourceText), normalizeParentheticalLines: normalizeParentheticalLines)
        guard !baseLines.isEmpty else {
            return .empty("base lyrics became empty after normalization")
        }

        var diagnostics: [String] = [
            "shape: baseLines=\(baseLines.count) / rawSyncLines=\(rawLines.count) / sourceLineShape=\(hasSourceLineShape) / version=\(version)"
        ]

        var syncLines = parseSyncLines(rawLines)
        guard !syncLines.isEmpty else {
            return .empty("no valid sync lines parsed from JSON")
        }

        let sourceResolution = resolveSourcePrefix(source: source, normalizedBaseLines: baseLines)
        let sourcePrefix = sourceResolution.prefix
        if sourcePrefix < 0 {
            return .empty("source line shape mismatch: expected=\(previewIntegers(readIntArray(source?["lineCharCounts"]))) actual=\(previewIntegers(sourceResolution.actualCounts))")
        }
        if sourcePrefix > 0 {
            let charOffset = leadingCharOffset(readIntArray(source?["lineCharCounts"]), prefixLength: sourcePrefix)
            syncLines = shiftSyncLines(syncLines, charOffset: charOffset)
            diagnostics.append("source prefix trimmed: lines=\(sourcePrefix) / charOffset=\(charOffset)")
        } else if let source {
            let expectedFingerprint = stringValue(source["lyricsFingerprint"])
            if !expectedFingerprint.isEmpty {
                let actual = IvLyricsUtilities.lyricsFingerprint(IvLyricsUtilities.joinLinesForFingerprint(baseLines))
                if expectedFingerprint != actual {
                    guard canApplyLrclibFingerprintFallback(
                        source: source,
                        currentProvider: currentProvider,
                        currentLrclibId: currentLrclibId,
                        hasExactLineShape: hasSourceLineShape
                    ) else {
                        return .empty("source fingerprint mismatch: expected=\(expectedFingerprint) actual=\(actual)")
                    }
                    diagnostics.append("source fingerprint compatibility fallback: provider=lrclib / lrclibId=\(currentLrclibId) / exactLineShape=true")
                } else {
                    diagnostics.append("source fingerprint matched: \(actual)")
                }
            }
        }

        let durationAdjustment = computeDurationAdjustment(syncBody: syncBody, track: track)
        if durationAdjustment.offsetMs != 0 {
            syncLines = shiftSyncTimes(syncLines, offsetSeconds: Double(durationAdjustment.offsetMs) / 1000.0)
            diagnostics.append("duration offset applied: frontOffset=\(durationAdjustment.offsetMs)ms / registered=\(durationAdjustment.registeredDurationMs)ms / current=\(durationAdjustment.currentDurationMs)ms / diff=\(durationAdjustment.diffMs)ms / rearRemainder=\(durationAdjustment.diffMs - durationAdjustment.offsetMs)ms / frontRatio=\(durationFrontOffsetRatio)")
        } else if durationAdjustment.registeredDurationMs > 0, durationAdjustment.currentDurationMs > 0, durationAdjustment.diffMs != 0 {
            diagnostics.append("duration offset skipped: registered=\(durationAdjustment.registeredDurationMs)ms / current=\(durationAdjustment.currentDurationMs)ms / diff=\(durationAdjustment.diffMs)ms")
        }

        let fullChars = IvLyricsUtilities.splitChars(baseLines.joined())
        syncLines = normalizeParallelParts(syncLines, fullChars: fullChars)
        // Rendered text shows these gaps and folded radicals, one character for one,
        // while every index still refers to fullChars.
        let gaps = sourceGaps(
            sourceLines: baseLines,
            displayLines: getBaseLyricLines(baseLyrics.map(\.text), normalizeParentheticalLines: normalizeParentheticalLines),
            charCount: fullChars.count
        )
        let displayChars = fullChars.map(LyricRadicals.fold)
        diagnostics.append("char map: fullChars=\(fullChars.count)")

        var result: [LyricsLine] = []
        var skippedLines = 0
        for index in syncLines.indices {
            let line = syncLines[index]
            guard line.isUsable(fullCharCount: fullChars.count) else {
                skippedLines += 1
                continue
            }

            let nextLine = nextUsableLine(syncLines, startIndex: index + 1, fullCharCount: fullChars.count)
            let lineText = joinDisplayChars(displayChars, gaps: gaps, start: line.start, end: line.end)
            var lineStartMs = secondsToMs(line.chars[0])
            var lineEndMs = nextLine?.chars.first.map(secondsToMs) ?? (secondsToMs(line.chars[line.chars.count - 1]) + 2_000)
            let lineDurationSec = Double(lineEndMs - lineStartMs) / 1000.0
            let avgCharDuration = max(0.2, lineDurationSec / Double(max(1, line.chars.count)))
            let lastCharMaxDuration = max(0.5, min(1.5, avgCharDuration * 2.5))

            let timedLine = buildLineSyllables(line: line, fullChars: displayChars, gaps: gaps, lineEndMs: lineEndMs, lastCharMaxDuration: lastCharMaxDuration)
            guard !timedLine.syllables.isEmpty else { continue }
            lineEndMs = timedLine.endTimeMs

            let vocalParts = buildVocalParts(line: line, fullChars: displayChars, gaps: gaps, fallbackEndMs: lineEndMs, lastCharMaxDuration: lastCharMaxDuration)
            if vocalParts.count > 1 {
                let leadPart = vocalParts.first { $0.role == "lead" } ?? vocalParts[0]
                for part in vocalParts {
                    lineStartMs = min(lineStartMs, part.startTimeMs)
                    lineEndMs = max(lineEndMs, part.endTimeMs)
                }
                result.append(LyricsLine(
                    startTimeMs: lineStartMs,
                    endTimeMs: lineEndMs,
                    text: lineText,
                    syllables: timedLine.syllables,
                    speaker: IvLyricsUtilities.firstNonEmpty(line.speaker, leadPart.speaker),
                    speakerColor: IvLyricsUtilities.firstNonEmpty(line.speakerColor, leadPart.speakerColor),
                    speakerFallback: IvLyricsUtilities.firstNonEmpty(line.speakerFallback, leadPart.speakerFallback),
                    kind: IvLyricsUtilities.firstNonEmpty(line.kind, leadPart.kind),
                    vocalParts: vocalParts
                ))
            } else if let part = vocalParts.first {
                result.append(LyricsLine(
                    startTimeMs: lineStartMs,
                    endTimeMs: lineEndMs,
                    text: lineText,
                    syllables: timedLine.syllables,
                    speaker: IvLyricsUtilities.firstNonEmpty(line.speaker, part.speaker),
                    speakerColor: IvLyricsUtilities.firstNonEmpty(line.speakerColor, part.speakerColor),
                    speakerFallback: IvLyricsUtilities.firstNonEmpty(line.speakerFallback, part.speakerFallback),
                    kind: IvLyricsUtilities.firstNonEmpty(line.kind, part.kind)
                ))
            } else {
                result.append(LyricsLine(
                    startTimeMs: lineStartMs,
                    endTimeMs: lineEndMs,
                    text: lineText,
                    syllables: timedLine.syllables,
                    speaker: line.speaker,
                    speakerColor: line.speakerColor,
                    speakerFallback: line.speakerFallback,
                    kind: line.kind
                ))
            }
        }

        guard !result.isEmpty else {
            return .empty("rendered 0 karaoke lines; skippedSyncLines=\(skippedLines) / fullChars=\(fullChars.count)")
        }
        if skippedLines > 0 {
            diagnostics.append("skipped unusable sync lines=\(skippedLines)")
        }
        return ApplyResult(lines: result, diagnostics: diagnostics)
    }

    private static func canApplyLrclibFingerprintFallback(
        source: [String: Any],
        currentProvider: String,
        currentLrclibId: Int64,
        hasExactLineShape: Bool
    ) -> Bool {
        guard hasExactLineShape, currentLrclibId > 0 else { return false }
        guard stringValue(source["provider"]).trimmed.lowercased() == "lrclib" else { return false }
        guard currentProvider.trimmed.lowercased() == "lrclib" else { return false }
        return sourceLrclibId(source) == currentLrclibId
    }

    private static func sourceLrclibId(_ source: [String: Any]) -> Int64 {
        let value = source["lrclibId"] ?? source["id"]
        if let value = value as? Int64 { return value }
        if let value = value as? Int { return Int64(value) }
        if let value = value as? NSNumber, !isJSONBoolean(value) { return value.int64Value }
        if let value = value as? String { return Int64(value.trimmed) ?? 0 }
        return 0
    }

    private static func buildLineSyllables(line: SyncLine, fullChars: [String], gaps: [String], lineEndMs: Int64, lastCharMaxDuration: Double) -> TimedSyllables {
        let charCount = min(line.chars.count, line.end - line.start + 1)
        guard charCount > 0 else {
            return TimedSyllables(syllables: [], endTimeMs: lineEndMs)
        }

        var syllables: [LyricsLine.Syllable] = []
        var adjustedEndMs = lineEndMs
        for charIndex in 0..<charCount {
            let charStartMs = secondsToMs(line.chars[charIndex])
            let charEndMs: Int64
            if charIndex < charCount - 1 {
                charEndMs = secondsToMs(line.chars[charIndex + 1])
            } else if line.chars.isV6, let heldEnd = line.chars.endSeconds {
                charEndMs = secondsToMs(heldEnd)
                adjustedEndMs = charEndMs
            } else if line.granularity == "line" {
                charEndMs = lineEndMs
                adjustedEndMs = lineEndMs
            } else {
                let naturalEndMs = secondsToMs(line.chars[charIndex] + lastCharMaxDuration)
                charEndMs = min(lineEndMs, naturalEndMs)
                adjustedEndMs = charEndMs
            }
            syllables.append(styledSyllable(
                // A shown gap stays with the character before it, so it ends that word.
                text: fullChars[line.start + charIndex] + (charIndex < charCount - 1 ? gaps[line.start + charIndex] : ""),
                startTimeMs: charStartMs,
                endTimeMs: charEndMs,
                absoluteIndex: line.start + charIndex,
                styleRanges: line.styleRanges
            ))
        }
        return TimedSyllables(
            syllables: collapseSyllables(syllables, granularity: line.granularity, endTimeMs: adjustedEndMs, timing: line.chars),
            endTimeMs: adjustedEndMs
        )
    }

    private static func collapseSyllables(_ source: [LyricsLine.Syllable], granularity: String, endTimeMs: Int64, timing: Timing? = nil, indices: [Int?]? = nil) -> [LyricsLine.Syllable] {
        if let timing, timing.isV6 { return collapseV6Syllables(source, timing: timing, endTimeMs: endTimeMs, indices: indices) }
        let normalized = normalizeGranularity(granularity)
        guard !source.isEmpty, normalized != "character" else { return source }
        var grouped: [LyricsLine.Syllable] = []
        for syllable in source {
            let startTimeMs = normalized == "line" ? source[0].startTimeMs : syllable.startTimeMs
            if let previous = grouped.last,
               (normalized == "line" || previous.startTimeMs == startTimeMs),
               previous.styleKey == syllable.styleKey {
                grouped[grouped.count - 1] = previous.copying(
                    text: previous.text + syllable.text,
                    endTimeMs: max(previous.endTimeMs, syllable.endTimeMs),
                    sourceGranularity: normalized == "word" ? "word" : previous.sourceGranularity
                )
            } else {
                grouped.append(syllable.copying(
                    startTimeMs: startTimeMs,
                    sourceGranularity: normalized == "word" ? "word" : syllable.sourceGranularity
                ))
            }
        }
        for index in grouped.indices {
            let syllable = grouped[index]
            var groupEndMs = endTimeMs
            if normalized == "word" {
                var nextIndex = index + 1
                while nextIndex < grouped.count,
                      grouped[nextIndex].startTimeMs <= syllable.startTimeMs {
                    nextIndex += 1
                }
                if nextIndex < grouped.count {
                    groupEndMs = grouped[nextIndex].startTimeMs
                }
            }
            grouped[index] = syllable.copying(endTimeMs: max(syllable.startTimeMs, groupEndMs))
        }
        return grouped
    }

    private static func collapseV6Syllables(_ source: [LyricsLine.Syllable], timing: Timing, endTimeMs: Int64, indices: [Int?]?) -> [LyricsLine.Syllable] {
        var grouped: [LyricsLine.Syllable] = []
        var groups: [Int] = [], units: [String] = []
        for (position, syllable) in source.enumerated() {
            let index: Int? = indices == nil ? position : indices![position]
            let unit = index.map { timing.unit(at: $0, fallback: "character") } ?? "character"
            let group = index.map { timing.group(at: $0) } ?? Int.min
            if unit != "character", let previous = grouped.last, groups.last == group,
               units.last == unit, previous.styleKey == syllable.styleKey {
                grouped[grouped.count - 1] = previous.copying(text: previous.text + syllable.text,
                    endTimeMs: max(previous.endTimeMs, syllable.endTimeMs))
            } else {
                grouped.append(syllable.copying(sourceGranularity: unit == "word" ? "word" : nil))
                groups.append(group); units.append(unit)
            }
        }
        var nextDistinctStart = endTimeMs
        for index in grouped.indices.reversed() {
            let start = grouped[index].startTimeMs
            if index + 1 < grouped.count, grouped[index + 1].startTimeMs > start { nextDistinctStart = grouped[index + 1].startTimeMs }
            if units[index] != "character" { grouped[index] = grouped[index].copying(endTimeMs: max(start, nextDistinctStart)) }
        }
        return grouped
    }

    private static func styledSyllable(
        text: String,
        startTimeMs: Int64,
        endTimeMs: Int64,
        absoluteIndex: Int,
        styleRanges: [StyleRange]
    ) -> LyricsLine.Syllable {
        guard !styleRanges.isEmpty else {
            return LyricsLine.Syllable(text: text, startTimeMs: startTimeMs, endTimeMs: endTimeMs)
        }
        guard let style = findStyleRange(styleRanges, absoluteIndex: absoluteIndex) else {
            return LyricsLine.Syllable(text: text, startTimeMs: startTimeMs, endTimeMs: endTimeMs)
        }
        return LyricsLine.Syllable(
            text: text,
            startTimeMs: startTimeMs,
            endTimeMs: endTimeMs,
            inlineStyle: true,
            styleKind: style.kind,
            styleSpeaker: style.speaker,
            styleSpeakerColor: style.speakerColor,
            styleSpeakerFallback: style.speakerFallback
        )
    }

    private static func findStyleRange(_ ranges: [StyleRange], absoluteIndex: Int) -> StyleRange? {
        var low = 0
        var high = ranges.count - 1
        while low <= high {
            let middle = (low + high) / 2
            let range = ranges[middle]
            if absoluteIndex < range.start {
                high = middle - 1
            } else if absoluteIndex > range.end {
                low = middle + 1
            } else {
                return range
            }
        }
        return nil
    }

    private static func buildVocalParts(line: SyncLine, fullChars: [String], gaps: [String], fallbackEndMs: Int64, lastCharMaxDuration: Double) -> [LyricsLine.VocalPart] {
        line.parts.compactMap { buildVocalPart(part: $0, line: line, fullChars: fullChars, gaps: gaps, fallbackEndMs: fallbackEndMs, lastCharMaxDuration: lastCharMaxDuration) }
    }

    private static func buildVocalPart(part: ParallelPart, line: SyncLine, fullChars: [String], gaps: [String], fallbackEndMs: Int64, lastCharMaxDuration: Double) -> LyricsLine.VocalPart? {
        guard !part.ranges.isEmpty, !part.chars.isEmpty else { return nil }
        var syllables: [LyricsLine.Syllable] = []
        var partCharIndex = 0
        var timingIndices: [Int?] = []
        for rangeIndex in part.ranges.indices {
            let range = part.ranges[rangeIndex]
            if rangeIndex > 0 {
                let joinMode = rangeIndex - 1 < part.join.count ? part.join[rangeIndex - 1] : 1
                if joinMode == 1 || joinMode == 2 {
                    let previousTime = syllables.last?.endTimeMs ?? secondsToMs(part.chars[min(max(0, partCharIndex), part.chars.count - 1)])
                    syllables.append(LyricsLine.Syllable(
                        text: " ",
                        startTimeMs: previousTime,
                        endTimeMs: previousTime
                    ))
                    timingIndices.append(nil)
                }
            }

            for sourceIndex in range.start...range.end {
                guard sourceIndex >= 0, sourceIndex < fullChars.count else {
                    partCharIndex += 1
                    continue
                }
                let startSeconds = partCharIndex < part.chars.count ? part.chars[partCharIndex] : (line.chars.first ?? 0)
                let charStartMs = secondsToMs(startSeconds)
                let charEndMs: Int64
                if partCharIndex + 1 < part.chars.count {
                    charEndMs = secondsToMs(part.chars[partCharIndex + 1])
                } else if part.chars.isV6, let heldEnd = part.chars.endSeconds {
                    charEndMs = secondsToMs(heldEnd)
                } else if part.granularity == "line" {
                    charEndMs = fallbackEndMs
                } else {
                    charEndMs = min(fallbackEndMs, charStartMs + Int64((lastCharMaxDuration * 1000).rounded()))
                }
                syllables.append(styledSyllable(
                    // Range joins add their own space, so no gap follows a range's last character.
                    text: fullChars[sourceIndex] + (sourceIndex < range.end ? gaps[sourceIndex] : ""),
                    startTimeMs: charStartMs,
                    endTimeMs: charEndMs,
                    absoluteIndex: sourceIndex,
                    styleRanges: line.styleRanges
                ))
                timingIndices.append(partCharIndex)
                partCharIndex += 1
            }
        }
        let trimmed = trimWhitespaceSyllables(collapseSyllables(syllables, granularity: part.granularity, endTimeMs: part.chars.isV6 ? part.chars.endSeconds.map(secondsToMs) ?? fallbackEndMs : fallbackEndMs, timing: part.chars, indices: timingIndices))
        guard !trimmed.isEmpty else { return nil }
        let text = trimmed.map(\.text).joined()
        return LyricsLine.VocalPart(
            id: part.id,
            role: part.role,
            speaker: part.speaker,
            speakerColor: part.speakerColor,
            speakerFallback: part.speakerFallback,
            kind: part.kind,
            text: text,
            syllables: trimmed
        )
    }

    private static func parseSyncLines(_ rawLines: [Any]) -> [SyncLine] {
        rawLines.compactMap { rawValue in
            guard let rawLine = rawValue as? [String: Any] else { return nil }
            let parallel = parseParallel(rawLine["parallel"] as? [String: Any])
            let start = intValue(rawLine["start"], fallback: -1)
            let end = intValue(rawLine["end"], fallback: -1)
            let granularity = normalizeGranularity(stringValue(rawLine["granularity"]))
            return SyncLine(
                start: start,
                end: end,
                chars: readCompactTiming(rawLine, expectedLength: end - start + 1, granularity: granularity),
                granularity: granularity,
                speaker: stringValue(rawLine["speaker"]),
                speakerColor: speakerMetadataValue(rawLine, wireKey: "speaker-color", legacyKey: "speakerColor"),
                speakerFallback: speakerMetadataValue(rawLine, wireKey: "speaker-fallback", legacyKey: "speakerFallback"),
                kind: IvLyricsUtilities.firstNonEmpty(stringValue(rawLine["kind"]), "vocal"),
                styleRanges: readStyleRanges(rawLine["styleRanges"], lineStart: start, lineEnd: end),
                parts: parallel.parts,
                hiddenRanges: parallel.hiddenRanges
            )
        }
    }

    private static func parseParallel(_ object: [String: Any]?) -> Parallel {
        guard let object else {
            return Parallel(parts: [], hiddenRanges: [])
        }
        let hiddenRanges = readRanges(object["hiddenRanges"])
        guard let rawParts = object["parts"] as? [Any], !rawParts.isEmpty else {
            return Parallel(parts: [], hiddenRanges: hiddenRanges)
        }
        let parts = rawParts.compactMap { rawValue -> ParallelPart? in
            guard let rawPart = rawValue as? [String: Any] else { return nil }
            let ranges = readRanges(rawPart["ranges"])
            let granularity = normalizeGranularity(stringValue(rawPart["granularity"]))
            let chars = readCompactTiming(rawPart, expectedLength: countRangeChars(ranges), granularity: granularity)
            guard !ranges.isEmpty, !chars.isEmpty else { return nil }
            return ParallelPart(
                id: stringValue(rawPart["id"]),
                role: stringValue(rawPart["role"]),
                speaker: stringValue(rawPart["speaker"]),
                speakerColor: speakerMetadataValue(rawPart, wireKey: "speaker-color", legacyKey: "speakerColor"),
                speakerFallback: speakerMetadataValue(rawPart, wireKey: "speaker-fallback", legacyKey: "speakerFallback"),
                kind: IvLyricsUtilities.firstNonEmpty(stringValue(rawPart["kind"]), "vocal"),
                granularity: granularity,
                ranges: ranges,
                join: readIntArray(rawPart["join"]),
                chars: chars
            )
        }
        return Parallel(parts: parts, hiddenRanges: hiddenRanges)
    }

    private static func normalizeGranularity(_ value: String) -> String {
        let normalized = value.trimmed.lowercased()
        return normalized == "line" || normalized == "word" ? normalized : "character"
    }

    private static func readStyleRanges(_ raw: Any?, lineStart: Int, lineEnd: Int) -> [StyleRange] {
        guard let values = raw as? [Any] else { return [] }
        var result: [StyleRange] = []
        var previousEnd = lineStart - 1
        for rawValue in values {
            if result.count >= maxStyleRangesPerLine { break }
            guard let value = rawValue as? [String: Any] else { continue }
            let start = intValue(value["start"], fallback: -1)
            let end = intValue(value["end"], fallback: -1)
            let rawKind = stringValue(value["kind"]).trimmed.lowercased()
            let kind = validStyleKinds.contains(rawKind) ? rawKind : ""
            var speaker = normalizeStyleSpeaker(stringValue(value["speaker"]))
            let speakerColor = normalizeStyleSpeakerColor(
                speakerMetadataValue(value, wireKey: "speaker-color", legacyKey: "speakerColor")
            )
            let speakerFallback = normalizeStyleSpeakerFallback(
                speakerMetadataValue(value, wireKey: "speaker-fallback", legacyKey: "speakerFallback")
            )
            if isCustomStyleSpeaker(speaker), speakerColor.isEmpty { speaker = "" }
            guard start >= lineStart,
                  end <= lineEnd,
                  end >= start,
                  start > previousEnd,
                  !kind.isEmpty || !speaker.isEmpty else { continue }
            result.append(StyleRange(
                start: start,
                end: end,
                kind: kind,
                speaker: speaker,
                speakerColor: speaker.isEmpty ? "" : speakerColor,
                speakerFallback: speaker.isEmpty ? "" : speakerFallback
            ))
            previousEnd = end
        }
        return result
    }

    private static func normalizeStyleSpeaker(_ value: String) -> String {
        let speaker = value
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .uppercased()
        if speaker == "NORMAL" || speaker == "CUSTOM" { return speaker }
        let components = speaker.split(separator: " ").map(String.init)
        guard components.count == 2, ["MALE", "FEMALE", "DUET"].contains(components[0]) else { return "" }
        if components[1] == "CUSTOM" { return speaker }
        return Int(components[1]).map { (1...5).contains($0) } == true ? speaker : ""
    }

    private static func isCustomStyleSpeaker(_ speaker: String) -> Bool {
        speaker == "CUSTOM" || speaker.hasSuffix(" CUSTOM")
    }

    private static func normalizeStyleSpeakerColor(_ value: String) -> String {
        let color = value.trimmed.lowercased()
        guard color.count == 7, color.first == "#" else { return "" }
        return color.dropFirst().allSatisfy { $0.isHexDigit } ? color : ""
    }

    private static func normalizeStyleSpeakerFallback(_ value: String) -> String {
        let fallback = value
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .uppercased()
        return ["MALE 1", "FEMALE 1", "DUET 1"].contains(fallback) ? fallback : ""
    }

    private static func readCompactTiming(_ object: [String: Any], expectedLength: Int, granularity: String) -> Timing {
        if let timing = object[SyncDataV6Codec.timingKey] as? Timing { return timing }
        let chars = readDoubleArray(object["chars"])
        guard chars.isEmpty, expectedLength > 0 else { return Timing(chars) }
        if granularity == "line", let time = doubleValue(object["timing"]) {
            return Timing(Array(repeating: time, count: expectedLength))
        }
        guard granularity == "word", let rawTiming = object["timing"] as? [Any], !rawTiming.isEmpty else { return Timing() }
        var expanded = Array<Double?>(repeating: nil, count: expectedLength)
        var start = 0
        for rawMark in rawTiming {
            guard let mark = rawMark as? [Any], mark.count == 2,
                  let time = doubleValue(mark[1]) else { return Timing() }
            let end = intValue(mark[0], fallback: -1)
            guard doubleValue(mark[0]).map({ $0 == Double(end) }) == true,
                  end >= start, end < expectedLength else { return Timing() }
            for index in start...end { expanded[index] = time }
            start = end + 1
        }
        guard start == expectedLength else { return Timing() }
        return Timing(expanded.compactMap { $0 })
    }

    private static func normalizeParallelParts(_ lines: [SyncLine], fullChars: [String]) -> [SyncLine] {
        guard !lines.isEmpty, !fullChars.isEmpty else { return lines }
        return lines.map { line in
            guard !line.parts.isEmpty else { return line }
            var parts = line.parts.map { stripParentheticalPartRange($0, fullChars: fullChars) }
            parts = splitHiddenDelimitedParallelParts(parts, hiddenRanges: line.hiddenRanges)
            return line.withParts(parts)
        }
    }

    private static func stripParentheticalPartRange(_ part: ParallelPart, fullChars: [String]) -> ParallelPart {
        guard part.ranges.count == 1 else { return part }
        let range = part.ranges[0]
        guard range.start >= 0, range.end < fullChars.count, part.chars.count == range.count else { return part }
        let stripped = stripStandaloneParentheticalCharRange(fullChars, start: range.start, end: range.end)
        guard stripped.changed, stripped.start <= stripped.end else { return part }
        let charOffset = stripped.start - range.start
        let charEnd = charOffset + (stripped.end - stripped.start + 1)
        guard charOffset >= 0, charEnd <= part.chars.count else { return part }
        return part.withRangesAndChars([RangeValue(start: stripped.start, end: stripped.end)], part.chars.sliced(charOffset..<charEnd))
    }

    private static func splitHiddenDelimitedParallelParts(_ parts: [ParallelPart], hiddenRanges: [RangeValue]) -> [ParallelPart] {
        guard !hiddenRanges.isEmpty else { return parts }
        var usedIds = Set(parts.map(\.id).filter { !$0.isEmpty })
        var split: [ParallelPart] = []
        var changed = false
        for part in parts {
            if let splitPart = splitHiddenDelimitedParallelPart(part, hiddenRanges: hiddenRanges, usedIds: &usedIds) {
                changed = true
                split.append(contentsOf: splitPart)
            } else {
                split.append(part)
            }
        }
        return changed && split.count <= 16 ? split : parts
    }

    private static func splitHiddenDelimitedParallelPart(_ part: ParallelPart, hiddenRanges: [RangeValue], usedIds: inout Set<String>) -> [ParallelPart]? {
        guard part.role == "background",
              !part.id.isEmpty,
              part.ranges.count >= 2,
              part.join.count == part.ranges.count - 1,
              part.chars.count == countRangeChars(part.ranges) else {
            return nil
        }
        for joinMode in part.join where joinMode < 0 || joinMode > 2 || joinMode == 2 {
            return nil
        }
        for index in part.ranges.indices where index > 0 {
            let range = part.ranges[index]
            let previous = part.ranges[index - 1]
            if range.start <= previous.end || !isRangeGapFullyHidden(hiddenRanges, gapStart: previous.end + 1, gapEnd: range.start - 1) {
                return nil
            }
        }

        var splitParts: [ParallelPart] = []
        var charOffset = 0
        for index in part.ranges.indices {
            let range = part.ranges[index]
            let charCount = range.count
            guard let id = index == 0 ? part.id : nextPartId(usedIds: &usedIds) else { return nil }
            splitParts.append(ParallelPart(
                id: id,
                role: part.role,
                speaker: part.speaker,
                speakerColor: part.speakerColor,
                speakerFallback: part.speakerFallback,
                kind: part.kind,
                granularity: part.granularity,
                ranges: [range],
                join: [],
                chars: part.chars.sliced(charOffset..<(charOffset + charCount))
            ))
            charOffset += charCount
        }
        return splitParts
    }

    private static func nextUsableLine(_ lines: [SyncLine], startIndex: Int, fullCharCount: Int) -> SyncLine? {
        guard startIndex < lines.count else { return nil }
        for index in startIndex..<lines.count where lines[index].isUsable(fullCharCount: fullCharCount) {
            return lines[index]
        }
        return nil
    }

    private static func resolveSourcePrefix(
        source: [String: Any]?,
        normalizedBaseLines: [String]
    ) -> (prefix: Int, actualCounts: [Int]) {
        guard let source else { return (0, []) }
        let expectedCounts = readIntArray(source["lineCharCounts"])
        guard !expectedCounts.isEmpty else { return (0, []) }
        let actualCounts = normalizedBaseLines.map { $0.unicodeScalars.count }
        if sameShape(expectedCounts, actualCounts, expectedOffset: 0) {
            return (0, actualCounts)
        }
        guard expectedCounts.count > actualCounts.count else { return (-1, actualCounts) }
        let maxPrefix = expectedCounts.count - actualCounts.count
        for prefix in 1...maxPrefix where sameShape(expectedCounts, actualCounts, expectedOffset: prefix) {
            return (prefix, actualCounts)
        }
        return (-1, actualCounts)
    }

    private static func sameShape(_ expected: [Int], _ actual: [Int], expectedOffset: Int) -> Bool {
        guard expected.count - expectedOffset == actual.count else { return false }
        for index in actual.indices where expected[expectedOffset + index] != actual[index] {
            return false
        }
        return true
    }

    private static func leadingCharOffset(_ lineCounts: [Int], prefixLength: Int) -> Int {
        lineCounts.prefix(prefixLength).reduce(0) { $0 + max(0, $1) }
    }

    private static func shiftSyncLines(_ lines: [SyncLine], charOffset: Int) -> [SyncLine] {
        guard charOffset > 0 else { return lines }
        return lines.compactMap { line in
            guard line.end >= charOffset else { return nil }
            let parts = line.parts.compactMap { shiftPartRanges($0, charOffset: charOffset) }
            return SyncLine(
                start: max(0, line.start - charOffset),
                end: max(0, line.end - charOffset),
                chars: line.chars,
                granularity: line.granularity,
                speaker: line.speaker,
                speakerColor: line.speakerColor,
                speakerFallback: line.speakerFallback,
                kind: line.kind,
                styleRanges: shiftStyleRanges(line.styleRanges, charOffset: charOffset),
                parts: parts,
                hiddenRanges: shiftRanges(line.hiddenRanges, charOffset: charOffset).ranges
            )
        }
    }

    private static func shiftPartRanges(_ part: ParallelPart, charOffset: Int) -> ParallelPart? {
        let shifted = shiftRanges(part.ranges, charOffset: charOffset)
        guard !shifted.ranges.isEmpty else { return nil }
        let nextCharCount = countRangeChars(shifted.ranges)
        let from = min(max(0, shifted.removedLeadingChars), part.chars.count)
        let to = min(part.chars.count, from + nextCharCount)
        guard to - from == nextCharCount else { return nil }
        return part.withRangesAndChars(shifted.ranges, part.chars.sliced(from..<to))
    }

    private static func shiftRanges(_ ranges: [RangeValue], charOffset: Int) -> ShiftedRanges {
        var shifted: [RangeValue] = []
        var removedLeadingChars = 0
        for range in ranges {
            if range.end < charOffset {
                removedLeadingChars += range.count
                continue
            }
            if range.start < charOffset {
                removedLeadingChars += charOffset - range.start
            }
            shifted.append(RangeValue(start: max(0, range.start - charOffset), end: max(0, range.end - charOffset)))
        }
        return ShiftedRanges(ranges: shifted, removedLeadingChars: removedLeadingChars)
    }

    private static func shiftStyleRanges(_ ranges: [StyleRange], charOffset: Int) -> [StyleRange] {
        ranges.compactMap { range in
            guard range.end >= charOffset else { return nil }
            return StyleRange(
                start: max(0, range.start - charOffset),
                end: max(0, range.end - charOffset),
                kind: range.kind,
                speaker: range.speaker,
                speakerColor: range.speakerColor,
                speakerFallback: range.speakerFallback
            )
        }
    }

    private static func shiftSyncTimes(_ lines: [SyncLine], offsetSeconds: Double) -> [SyncLine] {
        lines.map { line in
            SyncLine(
                start: line.start,
                end: line.end,
                chars: shiftTimes(line.chars, offsetSeconds: offsetSeconds),
                granularity: line.granularity,
                speaker: line.speaker,
                speakerColor: line.speakerColor,
                speakerFallback: line.speakerFallback,
                kind: line.kind,
                styleRanges: line.styleRanges,
                parts: line.parts.map { $0.withChars(shiftTimes($0.chars, offsetSeconds: offsetSeconds)) },
                hiddenRanges: line.hiddenRanges
            )
        }
    }

    private static func shiftTimes(_ values: Timing, offsetSeconds: Double) -> Timing {
        values.shifted(by: offsetSeconds)
    }

    private static func computeDurationAdjustment(syncBody: [String: Any], track: TrackSnapshot?) -> DurationAdjustment {
        let currentDurationMs = track?.durationMs ?? 0
        guard currentDurationMs > 0 else {
            return DurationAdjustment(registeredDurationMs: 0, currentDurationMs: currentDurationMs, diffMs: 0, offsetMs: 0)
        }
        let registeredDurationMs = normalizeDurationMs(syncBody["trackDurationMs"], syncBody["durationMs"], syncBody["duration_ms"])
        guard registeredDurationMs > 0 else {
            return DurationAdjustment(registeredDurationMs: 0, currentDurationMs: currentDurationMs, diffMs: 0, offsetMs: 0)
        }
        let diffMs = currentDurationMs - registeredDurationMs
        if abs(diffMs) < durationOffsetMinDiffMs {
            return DurationAdjustment(registeredDurationMs: registeredDurationMs, currentDurationMs: currentDurationMs, diffMs: diffMs, offsetMs: 0)
        }
        return DurationAdjustment(registeredDurationMs: registeredDurationMs, currentDurationMs: currentDurationMs, diffMs: diffMs, offsetMs: Int64((Double(diffMs) * durationFrontOffsetRatio).rounded()))
    }

    static func normalizeDurationMs(_ values: Any?...) -> Int64 {
        for value in values {
            guard let value, !(value is NSNull) else { continue }
            let numeric = doubleValue(value)
            if let numeric, numeric.isFinite, numeric > 0, numeric <= 86_400_000 {
                return Int64(numeric.rounded())
            }
        }
        return 0
    }

    private static func getBaseLyricLines(_ texts: [String], normalizeParentheticalLines: Bool) -> [String] {
        var result = texts.map { $0.nfc().trimmed }
            .filter { !$0.isEmpty }
            .map { normalizeParentheticalLines ? IvLyricsUtilities.stripStandaloneParentheticalLine($0) : $0 }
        if normalizeParentheticalLines {
            result = IvLyricsUtilities.normalizeStandaloneParentheticalBlocks(result)
        }
        return result.map { $0.nfc().trimmed }.filter { !$0.isEmpty }
    }

    // A line can show more whitespace than its sync source text. For each source
    // character, this keeps the whitespace shown after it.
    private static func sourceGaps(sourceLines: [String], displayLines: [String], charCount: Int) -> [String] {
        var gaps = Array(repeating: "", count: charCount)
        guard sourceLines.count == displayLines.count else { return gaps }
        var offset = 0
        // Radicals compare folded, since a shown line folds them and its source keeps them.
        for (source, display) in zip(sourceLines.map(LyricRadicals.fold), displayLines.map(LyricRadicals.fold)) {
            let added = source == display ? [] : LrcParser.addedWhitespace(source: source, display: display)
            for (index, gap) in added.enumerated() where offset + index < charCount {
                gaps[offset + index] = gap
            }
            offset += source.unicodeScalars.count
        }
        return gaps
    }

    private static func trimWhitespaceSyllables(_ syllables: [LyricsLine.Syllable]) -> [LyricsLine.Syllable] {
        var start = 0
        var end = syllables.count
        while start < end && isWhitespace(syllables[start].text) { start += 1 }
        while end > start && isWhitespace(syllables[end - 1].text) { end -= 1 }
        return start >= end ? [] : Array(syllables[start..<end])
    }

    private static func readRanges(_ raw: Any?) -> [RangeValue] {
        guard let array = raw as? [Any] else { return [] }
        return array.compactMap { rawValue in
            guard let value = rawValue as? [String: Any] else { return nil }
            let start = intValue(value["start"], fallback: -1)
            let end = intValue(value["end"], fallback: -1)
            return start >= 0 && end >= start ? RangeValue(start: start, end: end) : nil
        }
    }

    private static func readIntArray(_ raw: Any?) -> [Int] {
        guard let values = raw as? [Any] else { return [] }
        return values.map { intValue($0, fallback: 0) }
    }

    private static func readDoubleArray(_ raw: Any?) -> [Double] {
        guard let values = raw as? [Any] else { return [] }
        return values.compactMap(doubleValue).filter(\.isFinite)
    }

    private static func intValue(_ value: Any?, fallback: Int) -> Int {
        if let value = value as? Int { return value }
        if let value = value as? NSNumber, !isJSONBoolean(value) { return value.intValue }
        if let value = value as? String,
           let numeric = Double(value.trimmed),
           numeric.isFinite,
           numeric >= Double(Int.min),
           numeric <= Double(Int.max) {
            return Int(numeric)
        }
        return fallback
    }

    private static func stringValue(_ value: Any?) -> String {
        guard let value, !(value is NSNull) else { return "" }
        if let value = value as? String { return value }
        if let value = value as? Bool { return value ? "true" : "false" }
        if let value = value as? NSNumber { return value.stringValue }
        return String(describing: value)
    }

    private static func speakerMetadataValue(
        _ object: [String: Any],
        wireKey: String,
        legacyKey: String
    ) -> String {
        IvLyricsUtilities.firstNonEmpty(
            stringValue(object[wireKey]),
            stringValue(object[legacyKey])
        )
    }

    private static func doubleValue(_ value: Any?) -> Double? {
        guard let value, !(value is NSNull) else { return nil }
        if let value = value as? NSNumber, !isJSONBoolean(value) {
            return value.doubleValue
        }
        if let value = value as? String {
            return Double(value.trimmed)
        }
        return nil
    }

    private static func isJSONBoolean(_ value: NSNumber) -> Bool {
        CFGetTypeID(value) == CFBooleanGetTypeID()
    }

    private static func joinChars(_ chars: [String], start: Int, end: Int) -> String {
        guard !chars.isEmpty, start <= end else { return "" }
        let safeStart = max(0, start)
        let safeEnd = min(chars.count - 1, end)
        guard safeStart <= safeEnd else { return "" }
        return chars[safeStart...safeEnd].joined()
    }

    // Source characters start..end with the whitespace shown between them.
    private static func joinDisplayChars(_ chars: [String], gaps: [String], start: Int, end: Int) -> String {
        guard !chars.isEmpty, start <= end else { return "" }
        let safeStart = max(0, start)
        let safeEnd = min(chars.count - 1, end)
        guard safeStart <= safeEnd else { return "" }
        return (safeStart...safeEnd).map { $0 < safeEnd ? chars[$0] + gaps[$0] : chars[$0] }.joined()
    }

    private static func countRangeChars(_ ranges: [RangeValue]) -> Int {
        ranges.reduce(0) { $0 + $1.count }
    }

    private static func isRangeGapFullyHidden(_ hiddenRanges: [RangeValue], gapStart: Int, gapEnd: Int) -> Bool {
        guard gapStart <= gapEnd, !hiddenRanges.isEmpty else { return false }
        var cursor = gapStart
        for range in hiddenRanges {
            if range.end < cursor { continue }
            if range.start > cursor { return false }
            cursor = max(cursor, range.end + 1)
            if cursor > gapEnd { return true }
        }
        return false
    }

    private static func nextPartId(usedIds: inout Set<String>) -> String? {
        for scalar in UnicodeScalar("a").value...UnicodeScalar("z").value {
            let id = String(UnicodeScalar(scalar)!)
            if !usedIds.contains(id) {
                usedIds.insert(id)
                return id
            }
        }
        for index in 1...16 {
            let id = "p\(index)"
            if !usedIds.contains(id) {
                usedIds.insert(id)
                return id
            }
        }
        return nil
    }

    private static func stripStandaloneParentheticalCharRange(_ chars: [String], start: Int, end: Int) -> StripResult {
        var nextStart = start
        var nextEnd = end
        var changed = false
        var trimmed = trimWhitespaceRange(chars, start: nextStart, end: nextEnd)
        nextStart = trimmed.start
        nextEnd = trimmed.end
        while nextStart < nextEnd && isStandaloneParentheticalLine(joinChars(chars, start: nextStart, end: nextEnd)) {
            nextStart += 1
            nextEnd -= 1
            changed = true
            trimmed = trimWhitespaceRange(chars, start: nextStart, end: nextEnd)
            nextStart = trimmed.start
            nextEnd = trimmed.end
        }
        return StripResult(start: nextStart, end: nextEnd, changed: changed)
    }

    private static func trimWhitespaceRange(_ chars: [String], start: Int, end: Int) -> RangeValue {
        var nextStart = start
        var nextEnd = end
        while nextStart <= nextEnd, nextStart < chars.count, isWhitespace(chars[nextStart]) { nextStart += 1 }
        while nextEnd >= nextStart, nextEnd >= 0, isWhitespace(chars[nextEnd]) { nextEnd -= 1 }
        return RangeValue(start: nextStart, end: nextEnd)
    }

    private static func isStandaloneParentheticalLine(_ text: String) -> Bool {
        let chars = IvLyricsUtilities.splitChars(text.nfc().trimmed)
        guard chars.count >= 2 else { return false }
        let close = parenthesisClose(chars[0])
        return !close.isEmpty && close == chars[chars.count - 1]
    }

    private static func parenthesisClose(_ open: String) -> String {
        if open == "(" { return ")" }
        if open == "（" { return "）" }
        return ""
    }

    private static func isWhitespace(_ value: String) -> Bool {
        value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func secondsToMs(_ seconds: Double) -> Int64 {
        Int64((max(0, seconds) * 1000).rounded())
    }

    private static func previewIntegers(_ values: [Int]) -> String {
        guard !values.isEmpty else { return "[]" }
        let preview = values.prefix(12).map(String.init).joined(separator: ",")
        return "[\(preview)\(values.count > 12 ? ",..." : "")] len=\(values.count)"
    }

    private struct TimedSyllables {
        var syllables: [LyricsLine.Syllable]
        var endTimeMs: Int64
    }

    private struct Parallel {
        var parts: [ParallelPart]
        var hiddenRanges: [RangeValue]
    }

    private struct SyncLine {
        var start: Int
        var end: Int
        var chars: Timing
        var granularity: String
        var speaker: String
        var speakerColor: String
        var speakerFallback: String
        var kind: String
        var styleRanges: [StyleRange]
        var parts: [ParallelPart]
        var hiddenRanges: [RangeValue]

        func withParts(_ nextParts: [ParallelPart]) -> SyncLine {
            SyncLine(
                start: start,
                end: end,
                chars: chars,
                granularity: granularity,
                speaker: speaker,
                speakerColor: speakerColor,
                speakerFallback: speakerFallback,
                kind: kind,
                styleRanges: styleRanges,
                parts: nextParts,
                hiddenRanges: hiddenRanges
            )
        }

        func isUsable(fullCharCount: Int) -> Bool {
            let expected = end - start + 1
            return start >= 0 && end >= start && end < fullCharCount && expected > 0 && chars.count == expected
        }
    }

    private struct ParallelPart {
        var id: String
        var role: String
        var speaker: String
        var speakerColor: String
        var speakerFallback: String
        var kind: String
        var granularity: String
        var ranges: [RangeValue]
        var join: [Int]
        var chars: Timing

        func withRangesAndChars(_ nextRanges: [RangeValue], _ nextChars: Timing) -> ParallelPart {
            ParallelPart(
                id: id,
                role: role,
                speaker: speaker,
                speakerColor: speakerColor,
                speakerFallback: speakerFallback,
                kind: kind,
                granularity: granularity,
                ranges: nextRanges,
                join: join,
                chars: nextChars
            )
        }

        func withChars(_ nextChars: Timing) -> ParallelPart {
            ParallelPart(
                id: id,
                role: role,
                speaker: speaker,
                speakerColor: speakerColor,
                speakerFallback: speakerFallback,
                kind: kind,
                granularity: granularity,
                ranges: ranges,
                join: join,
                chars: nextChars
            )
        }
    }

    private struct RangeValue {
        var start: Int
        var end: Int
        var count: Int { max(0, end - start + 1) }
    }

    private struct StyleRange {
        var start: Int
        var end: Int
        var kind: String
        var speaker: String
        var speakerColor: String
        var speakerFallback: String
    }

    private struct ShiftedRanges {
        var ranges: [RangeValue]
        var removedLeadingChars: Int
    }

    private struct DurationAdjustment {
        var registeredDurationMs: Int64
        var currentDurationMs: Int64
        var diffMs: Int64
        var offsetMs: Int64
    }

    private struct StripResult {
        var start: Int
        var end: Int
        var changed: Bool
    }
}
