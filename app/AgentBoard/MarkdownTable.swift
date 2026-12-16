import Foundation

// Splits markdown prose into plain text and pipe tables (| a | b | over a |---|---| row),
// so a reply's tables can be drawn as a grid instead of raw pipes.
enum MarkdownTable {
    enum Block: Equatable {
        case text(String)
        case table([[String]])   // first row is the header
    }

    static func split(_ text: String) -> [Block] {
        let lines = text.components(separatedBy: "\n")
        var out: [Block] = []
        var prose: [String] = []
        func flushProse() {
            let body = prose.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !body.trimmingCharacters(in: .whitespaces).isEmpty { out.append(.text(body)) }
            prose = []
        }
        var i = 0
        while i < lines.count {
            // a table: a pipe row, then a separator row, then any further pipe rows
            if i + 1 < lines.count, isRow(lines[i]), isSeparator(lines[i + 1]) {
                var rows = [cells(lines[i])]
                var j = i + 2
                while j < lines.count, isRow(lines[j]) { rows.append(cells(lines[j])); j += 1 }
                let width = rows[0].count
                rows = rows.map { $0.count >= width ? Array($0.prefix(width)) : $0 + Array(repeating: "", count: width - $0.count) }
                flushProse()
                out.append(.table(rows))
                i = j
            } else {
                prose.append(lines[i])
                i += 1
            }
        }
        flushProse()
        return out
    }

    private static func isRow(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return t.hasPrefix("|") && t.count > 1
    }

    private static func isSeparator(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.contains("-"), t.contains("|") else { return false }
        return t.allSatisfy { "|-: ".contains($0) }
    }

    private static func cells(_ line: String) -> [String] {
        var t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|") && !t.hasSuffix("\\|") { t.removeLast() }
        // \| is a literal pipe inside a cell
        let marker = "\u{0}"
        return t.replacingOccurrences(of: "\\|", with: marker)
            .components(separatedBy: "|")
            .map { $0.replacingOccurrences(of: marker, with: "|").trimmingCharacters(in: .whitespaces) }
    }
}
