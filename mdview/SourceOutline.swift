// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright © 2026 Lava Goat Software
import Foundation

/// A heading located in Markdown source text, for outline navigation in Source mode.
struct SourceHeading: Equatable {
    let title: String
    let level: Int
    /// The heading's line(s) in the source string, in UTF-16 units.
    let range: NSRange
}

/// Finds ATX (`## Title`) and setext (`Title` underlined with `===` or `---`) headings
/// outside fenced code blocks and front matter. It serves navigation, so it favors
/// being predictable over covering every CommonMark corner.
enum SourceOutline {
    static func headings(in source: String) -> [SourceHeading] {
        let text = source as NSString
        var result: [SourceHeading] = []
        var fence: (marker: Character, length: Int)?
        var paragraph: NSRange?
        var index = 0
        while index < text.length {
            var start = 0, next = 0, contentsEnd = 0
            text.getLineStart(&start, end: &next, contentsEnd: &contentsEnd, for: NSRange(location: index, length: 0))
            index = next > index ? next : text.length
            let range = NSRange(location: start, length: contentsEnd - start)
            let line = text.substring(with: range)
            let indent = line.prefix(4).prefix(while: { $0 == " " }).count
            // Four or more leading spaces make indented code, which can hold no heading.
            let body = indent == 0 ? line : indent <= 3 ? String(line.dropFirst(indent)) : ""
            // Match the editor. Without a closing delimiter the first line is a thematic break.
            if start == 0, line.trimmingCharacters(in: .whitespaces) == "---",
               let end = source.range(of: #"(?m)^(?:---|\.\.\.)[ \t]*$"#, options: .regularExpression,
                                      range: String.Index(utf16Offset: index, in: source)..<source.endIndex) {
                index = NSMaxRange(text.lineRange(for: NSRange(end, in: source)))
                continue
            }
            if let open = fence {
                let run = body.prefix(while: { $0 == open.marker }).count
                if run >= open.length, body.dropFirst(run).allSatisfy({ $0 == " " || $0 == "\t" }) { fence = nil }
                paragraph = nil
                continue
            }
            if let marker = body.first, marker == "`" || marker == "~" {
                let run = body.prefix(while: { $0 == marker }).count
                if run >= 3, marker == "~" || !body.dropFirst(run).contains("`") { fence = (marker, run); paragraph = nil; continue }
            }
            if body.hasPrefix("#"), let heading = atxHeading(body, range: range) { result.append(heading); paragraph = nil; continue }
            // Only classify the preceding paragraph if this line could underline it.
            if let previous = paragraph, let level = setextLevel(body) {
                let title = text.substring(with: previous).trimmingCharacters(in: .whitespaces)
                if isParagraphLine(title) {
                    result.append(SourceHeading(title: title, level: level, range: NSUnionRange(previous, range)))
                    paragraph = nil
                    continue
                }
            }
            paragraph = body.isEmpty || body.first == "\t" ? nil : range
        }
        return result
    }

    private static func atxHeading(_ body: String, range: NSRange) -> SourceHeading? {
        let hashes = body.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(hashes) else { return nil }
        let rest = body.dropFirst(hashes)
        guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
        var title = rest.trimmingCharacters(in: .whitespaces)
        // An optional closing sequence of hashes, as in `## Title ##`, is not part of the title.
        let trailing = title.reversed().prefix(while: { $0 == "#" }).count
        if trailing > 0 {
            let before = title.dropLast(trailing)
            if before.isEmpty { title = "" }
            else if before.last == " " || before.last == "\t" { title = before.trimmingCharacters(in: .whitespaces) }
        }
        return SourceHeading(title: title.isEmpty ? "Untitled section" : title, level: hashes, range: range)
    }

    private static func setextLevel(_ body: String) -> Int? {
        guard let first = body.first, first == "=" || first == "-",
              body.drop(while: { $0 == first }).allSatisfy({ $0 == " " || $0 == "\t" }) else { return nil }
        return first == "=" ? 1 : 2
    }

    /// Whether a line could be the paragraph text a setext underline turns into a heading.
    private static func isParagraphLine(_ trimmed: String) -> Bool {
        guard !trimmed.isEmpty, !"#>|<".contains(trimmed.first!) else { return false }
        if trimmed.range(of: #"^([-+*]|\d{1,9}[.)])(\s|$)"#, options: .regularExpression) != nil { return false }
        if trimmed.range(of: #"^([-*_])(\s*\1){2,}\s*$"#, options: .regularExpression) != nil { return false }
        return true
    }
}
