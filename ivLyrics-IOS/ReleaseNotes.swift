import Foundation

/// The part of a release's Markdown notes that a person updating wants to read: what changed, in the
/// app's language. Version numbers, installation and checksums stay on the release page.
enum ReleaseNotes {
    struct Block: Equatable {
        enum Kind { case text, heading, item }
        var kind: Kind
        /// An item's lead, or an empty string.
        var title = ""
        var text: String
    }

    private static let summary: Set<String> = ["요약", "summary"]
    private static let skipped: Set<String> = [
        "설치", "installation", "다운로드", "download", "downloads", "유지 관리", "maintenance", "ipa sha-256"
    ]

    static func parse(_ markdown: String, language: String) -> [Block] {
        let lines = markdown.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n")
        let korean = language.hasPrefix("ko")
        for name in korean ? ["한국어", "English"] : ["English", "한국어"] {
            let own = section(lines, named: name)
            if !own.isEmpty { return own }
        }
        return section(lines, named: nil)
    }

    /// The blocks under one "## name" heading, or of the whole text without a name.
    private static func section(_ lines: [String], named name: String?) -> [Block] {
        var blocks: [Block] = []
        var inside = name == nil
        var skipping = false
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            // Quotes are notices about where to get the app, not about what changed.
            if line.isEmpty || line.hasPrefix("# ") || line.hasPrefix(">") || line.hasPrefix("**Full Changelog**") { continue }
            if line.hasPrefix("## ") {
                let heading = plain(String(line.dropFirst(3)))
                if let name { inside = heading.caseInsensitiveCompare(name) == .orderedSame }
                skipping = skipped.contains(heading.lowercased())
                if name == nil && !skipping { blocks.append(Block(kind: .heading, text: heading)) }
                continue
            }
            guard inside else { continue }
            if line.hasPrefix("#") {
                let heading = plain(String(line.drop { $0 == "#" }))
                let key = heading.lowercased()
                skipping = skipped.contains(key)
                if !skipping && !summary.contains(key) { blocks.append(Block(kind: .heading, text: heading)) }
                continue
            }
            if skipping { continue }
            if line.hasPrefix("- ") || line.hasPrefix("* ") {
                let block = item(String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces))
                if !block.title.isEmpty || !block.text.isEmpty { blocks.append(block) }
                continue
            }
            blocks.append(Block(kind: .text, text: plain(line)))
        }
        // A heading with nothing under it says nothing.
        return blocks.enumerated().filter { index, block in
            block.kind != .heading || (index + 1 < blocks.count && blocks[index + 1].kind != .heading)
        }.map(\.element)
    }

    private static func item(_ text: String) -> Block {
        guard text.hasPrefix("**"), let end = text.dropFirst(2).range(of: "**") else { return Block(kind: .item, text: plain(text)) }
        var rest = text[end.upperBound...].trimmingCharacters(in: .whitespaces)
        if rest.hasPrefix(":") { rest = String(rest.dropFirst()) }
        return Block(kind: .item, title: plain(String(text.dropFirst(2)[..<end.lowerBound])).trimmingCharacters(in: CharacterSet(charactersIn: ":")),
                     text: plain(rest))
    }

    private static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: String(UnicodeScalar(96)), with: "")
            .trimmingCharacters(in: .whitespaces)
    }
}
