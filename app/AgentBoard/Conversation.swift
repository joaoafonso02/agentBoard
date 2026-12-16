import AppKit
import SwiftUI

// The tab's conversation as the terminal shows it, newest at the bottom.
struct Conversation: View {
    let rows: [TranscriptRow]
    // nil: take the room the box has left
    let height: Double?
    var sentTick = 0

    // Each tool call is a message of its own; fold a run of them into the reply that follows.
    private var folded: [TranscriptRow] {
        var out: [TranscriptRow] = []
        var steps: [String] = []
        for row in rows {
            if row.role == "user" || row.role == "pending" {
                if !steps.isEmpty { out.append(TranscriptRow(role: "assistant", text: "", tools: steps)); steps = [] }
                out.append(row)
            } else {
                steps += row.tools ?? []
                if !row.text.isEmpty {
                    out.append(TranscriptRow(role: "assistant", text: row.text, tools: steps.isEmpty ? nil : steps))
                    steps = []
                }
            }
        }
        if !steps.isEmpty { out.append(TranscriptRow(role: "assistant", text: "", tools: steps)) }
        return out
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(Array(folded.enumerated()), id: \.offset) { i, row in
                        Group {
                            if row.role == "user" || row.role == "pending" {
                                UserLine(text: row.text).opacity(row.role == "pending" ? 0.55 : 1)
                            } else {
                                ReplyBlock(row: row)
                            }
                        }
                        .id(i)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 14)
                // the very bottom, below the padding: scrolling to the last message stopped short of it
                Color.clear.frame(height: 1).id(Self.bottom)
            }
            .scrollIndicators(.never)
            // after the first layout pass, or it stops short of the newest message
            // after layout: scrolling in the same pass as the change stops one message short
            .onAppear { toBottom(proxy, after: 0.15, animated: false) }
            .onChange(of: rows) { _, _ in if Prefs.autoScroll { toBottom(proxy, after: 0.05, animated: true) } }
            .onChange(of: sentTick) { _, _ in toBottom(proxy, after: 0.05, animated: true) }
        }
        .frame(height: height.map { CGFloat($0) })
        .frame(maxHeight: height == nil ? .infinity : nil)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.black.opacity(0.18)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.05)))
    }
}

extension Conversation {
    static let bottom = "conversation-bottom"

    // Once after layout, and again when a long reply has finished measuring its height.
    fileprivate func toBottom(_ proxy: ScrollViewProxy, after delay: Double, animated: Bool) {
        for wait in [delay, delay + 0.35] {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
                if animated {
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(Self.bottom, anchor: .bottom) }
                } else {
                    proxy.scrollTo(Self.bottom, anchor: .bottom)
                }
            }
        }
    }
}

private func markdown(_ text: String) -> AttributedString {
    (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
        ?? AttributedString(text)
}

// Prose with a few key words softly lifted so a reply can be skimmed: **bold** goes full white,
// `code` and file:line refs a muted blue, a "Fix:"-style line label a faded accent. No chips, no extra bold.
private func prose(_ text: String) -> AttributedString {
    let soft = Highlight.key.opacity(0.75)
    var out = markdown(text)
    for run in out.runs {
        guard let intent = run.inlinePresentationIntent else { continue }
        if intent.contains(.code) {
            out[run.range].foregroundColor = soft
        } else if intent.contains(.stronglyEmphasized) {
            out[run.range].foregroundColor = .white
        }
    }
    let plain = String(out.characters)
    let ns = plain as NSString
    func paint(_ pattern: String, _ color: Color, options: NSRegularExpression.Options = []) {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return }
        for m in re.matches(in: plain, range: NSRange(location: 0, length: ns.length)) {
            guard let range = Range(m.range, in: plain),
                  let lo = AttributedString.Index(range.lowerBound, within: out),
                  let hi = AttributedString.Index(range.upperBound, within: out) else { continue }
            if out[lo..<hi].runs.contains(where: { $0.inlinePresentationIntent != nil }) { continue }
            out[lo..<hi].foregroundColor = color
        }
    }
    paint(#"(?<![\w/])(?:[~.]?/)?(?:[\w.-]+/)*[\w-]+\.(?:java|kt|swift|ts|tsx|js|json|ftl|xml|yaml|yml|md|py|sh|sql|properties|html|css)(?::\d+(?:-\d+)?)?\b"#, soft)
    paint(#"^\s*(?:[-*•]\s+)?(?:Fix|Cause|Root cause|Next|Bug|Why|Note|Result|Problem|Done|Todo|Warning):(?=\s)"#, Huddle.lime.opacity(0.7), options: .anchorsMatchLines)
    return out
}

// A reply with ``` fences: prose stays markdown, each fenced block is monospaced in its own box
// that scrolls sideways instead of wrapping (JSON, code, logs).
struct RichText: View {
    let text: String
    var size: CGFloat = 13.5
    @State private var copied: Int?
    @State private var copiedTable: [[String]]?

    fileprivate enum Kind { case prose, code, table }

    // Each cell is its own Text, and selection can't span views, so tables get a Copy button.
    // Copies are Slack-ready plain text (see SlackText); no HTML, or Slack would paste that instead.
    private static func copyPlain(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    private func copyTableButton(_ rows: [[String]]) -> some View {
        HStack {
            Spacer(minLength: 0)
            Button {
                Self.copyPlain(SlackText.table(rows))
                copiedTable = rows
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { if copiedTable == rows { copiedTable = nil } }
            } label: {
                Label(copiedTable == rows ? "Copied" : "Copy table",
                      systemImage: copiedTable == rows ? "checkmark" : "doc.on.doc")
                    .font(.board(size: 10.5, weight: .semibold))
                    .foregroundStyle(copiedTable == rows ? Huddle.lime : .secondary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Copy table")
        }
    }
    fileprivate struct Part: Identifiable { let id: Int; let kind: Kind; let lang: String; let body: String; var rows: [[String]] = []; var fence: String = "```" }

    // Jira keeps bold, code and lists only from raw Markdown, so this never goes through SlackText.
    private var jiraText: String {
        parts.first(where: { $0.kind == .code && $0.fence == "~~~" })?.body ?? text
    }

    private static func isTableLine(_ t: String) -> Bool { t.hasPrefix("|") && t.count > 1 }
    private static func isDivider(_ t: String) -> Bool {
        t.allSatisfy { "|-: ".contains($0) } && t.contains("-")
    }
    private static func cells(_ t: String) -> [String] {
        var line = t
        if line.hasPrefix("|") { line.removeFirst() }
        if line.hasSuffix("|") { line.removeLast() }
        return line.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private var parts: [Part] {
        var out: [Part] = []
        var prose: [String] = [], code: [String] = [], table: [String] = []
        var inCode = false, lang = "", fence = "```"
        func flushProse() {
            let body = prose.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !body.trimmingCharacters(in: .whitespaces).isEmpty { out.append(Part(id: out.count, kind: .prose, lang: "", body: body)) }
            prose = []
        }
        func flushTable() {
            guard !table.isEmpty else { return }
            // a lone "|" line is not a table; keep it as text
            if table.count < 2 { prose += table; table = []; return }
            let rows = table.filter { !Self.isDivider($0) }.map(Self.cells)
            out.append(Part(id: out.count, kind: .table, lang: "", body: "", rows: rows))
            table = []
        }
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            // a ~~~ fence (a Jira comment as raw Markdown) is closed only by ~~~, so ``` inside it stays text
            if inCode ? trimmed.hasPrefix(fence) : (trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~")) {
                if inCode {
                    out.append(Part(id: out.count, kind: .code, lang: lang, body: code.joined(separator: "\n"), fence: fence))
                    code = []; inCode = false
                } else { flushTable(); flushProse(); fence = String(trimmed.prefix(3)); lang = String(trimmed.dropFirst(3)); inCode = true }
            } else if inCode {
                code.append(line)
            } else if Self.isTableLine(trimmed) {
                if table.isEmpty { flushProse() }
                table.append(trimmed)
            } else {
                flushTable()
                prose.append(line)
            }
        }
        // an unclosed fence (still streaming) still shows as code
        if inCode { out.append(Part(id: out.count, kind: .code, lang: lang, body: code.joined(separator: "\n"), fence: fence)) }
        flushTable(); flushProse()
        return out
    }

    private func tableView(_ rows: [[String]]) -> some View {
        let columns = rows.map(\.count).max() ?? 0
        return Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                GridRow {
                    ForEach(0..<columns, id: \.self) { c in
                        Text(markdown(c < row.count ? row[c] : ""))
                            .font(.board(size: size - 1, weight: i == 0 ? .bold : .regular))
                            .foregroundStyle(.primary.opacity(i == 0 ? 0.95 : 0.85))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 6)
                    }
                }
                if i < rows.count - 1 {
                    Rectangle().fill(.white.opacity(i == 0 ? 0.2 : 0.08)).frame(height: 1).gridCellUnsizedAxes(.horizontal)
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.white.opacity(0.1)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(parts) { part in
                if part.kind == .table {
                    VStack(alignment: .leading, spacing: 4) {
                        copyTableButton(part.rows)
                        tableView(part.rows)
                    }
                } else if part.kind == .code {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(part.lang).font(.board(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                            // copies the block exactly as written, so a mongosh command or JSON pastes intact
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(part.body, forType: .string)
                                copied = part.id
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { if copied == part.id { copied = nil } }
                            } label: {
                                Label(copied == part.id ? "Copied" : "Copy",
                                      systemImage: copied == part.id ? "checkmark" : "doc.on.doc")
                                    .font(.board(size: 10.5, weight: .semibold))
                                    .foregroundStyle(copied == part.id ? Huddle.lime : .secondary)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Copy")
                        }
                        // one Text for the whole block: selection cannot cross from one Text to the next, so a text per line made a drag stop at the line end
                        Text(codeAttributed(part))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        .font(.board(size: size - 1.5, design: .monospaced))
                        .foregroundStyle(.primary.opacity(0.9))
                        .textSelection(.enabled)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.black.opacity(0.35)))
                } else {
                    ForEach(Array(MarkdownTable.split(part.body).enumerated()), id: \.offset) { _, block in
                        switch block {
                        case .text(let body):
                            Text(prose(body))
                                .font(.board(size: size))
                                .lineSpacing(3.5)
                                .foregroundStyle(.primary.opacity(0.88))
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        case .table(let rows):
                            VStack(alignment: .leading, spacing: 4) {
                                copyTableButton(rows)
                                table(rows)
                            }
                        }
                    }
                }
            }
            // the whole reply, tables and all, as one Slack-ready paste
            HStack(spacing: 14) {
                Spacer(minLength: 0)
                Button {
                    Self.copyPlain(jiraText)
                    copied = -2
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { if copied == -2 { copied = nil } }
                } label: {
                    Label(copied == -2 ? "Copied" : "Copy for Jira",
                          systemImage: copied == -2 ? "checkmark" : "doc.on.doc")
                        .font(.board(size: 10.5, weight: .semibold))
                        .foregroundStyle(copied == -2 ? Huddle.lime : .secondary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Copy the Jira comment as raw Markdown (the ~~~ block if there is one, else the whole reply)")
                Button {
                    Self.copyPlain(SlackText.convert(text))
                    copied = -1
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { if copied == -1 { copied = nil } }
                } label: {
                    Label(copied == -1 ? "Copied" : "Copy for Slack",
                          systemImage: copied == -1 ? "checkmark" : "doc.on.doc")
                        .font(.board(size: 10.5, weight: .semibold))
                        .foregroundStyle(copied == -1 ? Huddle.lime : .secondary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Copy the whole reply, formatted for Slack")
            }
        }
    }

    // A pipe table as a grid: bold header, a hairline under each row, sideways scroll when too wide.
    private func table(_ rows: [[String]]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 6) {
                ForEach(Array(rows.enumerated()), id: \.offset) { r, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            Text(markdown(cell))
                                .font(.board(size: size - 1, weight: r == 0 ? .semibold : .regular))
                                .foregroundStyle(.primary.opacity(r == 0 ? 0.95 : 0.85))
                                .textSelection(.enabled)
                                .frame(maxWidth: 260, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if r < rows.count - 1 {
                        Divider().opacity(r == 0 ? 0.6 : 0.25).gridCellUnsizedAxes(.horizontal)
                    }
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(0.04)))
    }
}

// Markdown -> Slack. Slack has no tables, so a table becomes an aligned ``` block;
// **bold** -> *bold*, headings -> bold line, "- " -> "• ", [t](u) -> t (u). Code fences stay.
enum SlackText {
    static func table(_ rows: [[String]]) -> String {
        let plain = rows.map { $0.map { $0.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "") } }
        let cols = plain.map(\.count).max() ?? 0
        let widths = (0..<cols).map { c in plain.map { c < $0.count ? $0[c].count : 0 }.max() ?? 0 }
        func line(_ r: [String]) -> String {
            (0..<cols).map { c in
                let s = c < r.count ? r[c] : ""
                return s + String(repeating: " ", count: widths[c] - s.count)
            }.joined(separator: "  ").replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        }
        var out = plain.prefix(1).map(line)
        if !plain.isEmpty { out.append(widths.map { String(repeating: "-", count: $0) }.joined(separator: "  ")) }
        out += plain.dropFirst().map(line)
        return "```\n" + out.joined(separator: "\n") + "\n```"
    }

    static func convert(_ text: String) -> String {
        var out: [String] = []
        var prose: [String] = []
        var inCode = false
        func flushProse() {
            for block in MarkdownTable.split(prose.joined(separator: "\n")) {
                switch block {
                case .text(let t): out.append(t.components(separatedBy: "\n").map(line).joined(separator: "\n"))
                case .table(let rows): out += ["", table(rows), ""]
                }
            }
            prose = []
        }
        for raw in text.components(separatedBy: "\n") {
            let t = raw.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("```") {
                if !inCode { flushProse(); out.append("") }
                out.append("```")      // Slack would show a language tag as the first code line
                if inCode { out.append("") }
                inCode.toggle()
            } else if inCode {
                out.append(raw)
            } else {
                prose.append(raw)
            }
        }
        if inCode { out.append("```") }
        flushProse()
        return out.joined(separator: "\n")
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func line(_ s: String) -> String {
        var l = s
        if let r = l.range(of: #"^#{1,6}\s+(.*)$"#, options: .regularExpression) {
            let h = l[r].replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "**", with: "")
            return "*\(h)*"
        }
        l = l.replacingOccurrences(of: #"^(\s*)[-*]\s+"#, with: "$1• ", options: .regularExpression)
        l = l.replacingOccurrences(of: #"\*\*(.+?)\*\*"#, with: "*$1*", options: .regularExpression)
        l = l.replacingOccurrences(of: #"\[([^\]]+)\]\(([^)]+)\)"#, with: "$1 ($2)", options: .regularExpression)
        return l
    }
}

// What the person typed: a lime bubble on the right, labelled "You", so it never reads like a reply.
private struct UserLine: View {
    let text: String

    var body: some View {
        HStack {
            Spacer(minLength: 48)
            VStack(alignment: .trailing, spacing: 4) {
                Text("You")
                    .font(.board(size: 10.5, weight: .bold))
                    .foregroundStyle(Huddle.lime)
                Text(markdown(text))
                    .font(.board(size: 13.5, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.95))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 11).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Huddle.lime.opacity(0.13)))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Huddle.lime.opacity(0.35)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

// Claude's reply. Its tool calls fold into one line ("3 steps") that opens on a click.
private struct ReplyBlock: View {
    let row: TranscriptRow
    @State private var showSteps = Prefs.stepsExpanded

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Claude")
                .font(.board(size: 10.5, weight: .bold))
                .foregroundStyle(.secondary)
            if let tools = row.tools, !tools.isEmpty {
                Button { withAnimation(.easeOut(duration: 0.12)) { showSteps.toggle() } } label: {
                    HStack(spacing: 5) {
                        Image(systemName: showSteps ? "chevron.down" : "chevron.right")
                            .font(.board(size: 8, weight: .bold))
                        Text(tools.count == 1 ? tools[0] : "\(tools.count) steps · \(tools.last ?? "")")
                            .lineLimit(1)
                    }
                    .font(.board(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if showSteps, tools.count > 1 {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(tools.enumerated()), id: \.offset) { _, tool in
                            Text(tool).lineLimit(1)
                        }
                    }
                    .font(.board(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary.opacity(0.8))
                    .padding(.leading, 13)
                }
            }
            if !row.text.isEmpty {
                RichText(text: row.text)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}


// Colours for a fenced block. JSON: keys, strings, numbers, true/false/null; a one-line JSON blob
// is indented first. Other languages: strings, numbers, comments and common keywords.
enum Highlight {
    static let key = Color(red: 0.55, green: 0.78, blue: 1.0)
    static let string = Color(red: 0.72, green: 0.90, blue: 0.45)
    static let number = Color(red: 1.0, green: 0.68, blue: 0.40)
    static let literal = Color(red: 0.85, green: 0.62, blue: 1.0)
    static let keyword = Color(red: 1.0, green: 0.48, blue: 0.62)
    static let comment = Color.white.opacity(0.4)
    static let punctuation = Color.white.opacity(0.55)

    static func code(_ text: String, lang: String) -> AttributedString {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let isJSON = lang.lowercased() == "json"
            || (lang.isEmpty && (trimmed.hasPrefix("{") || trimmed.hasPrefix("[")) && (trimmed.hasSuffix("}") || trimmed.hasSuffix("]")))
        let source = isJSON && !trimmed.contains("\n") && trimmed.count > 60 ? indentJSON(trimmed) : text
        var out = AttributedString(source)
        let ns = source as NSString
        func paint(_ pattern: String, _ color: Color, group: Int = 0, options: NSRegularExpression.Options = []) {
            guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return }
            for m in re.matches(in: source, range: NSRange(location: 0, length: ns.length)) {
                let r = m.range(at: group)
                guard r.location != NSNotFound, let range = Range(r, in: source),
                      let lo = AttributedString.Index(range.lowerBound, within: out),
                      let hi = AttributedString.Index(range.upperBound, within: out) else { continue }
                out[lo..<hi].foregroundColor = color
            }
        }
        if isJSON {
            paint(#"[{}\[\]:,]"#, punctuation)
            paint(#"-?\b\d+(\.\d+)?([eE][+-]?\d+)?\b"#, number)
            paint(#"\b(true|false|null)\b"#, literal)
            paint(#""(?:[^"\\]|\\.)*""#, string)
            paint(#"("(?:[^"\\]|\\.)*")\s*:"#, key, group: 1)
        } else {
            paint(#"\b\d+(\.\d+)?\b"#, number)
            paint(#"\b(public|private|protected|static|final|class|interface|enum|struct|func|function|def|return|if|else|for|while|switch|case|break|continue|new|import|package|let|var|val|const|try|catch|throw|throws|async|await|void|null|nil|true|false|this|self|extends|implements|in|guard)\b"#, keyword)
            paint(#""(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*'"#, string)
            paint(#"(//|#(?!!)).*$"#, comment, options: .anchorsMatchLines)
        }
        return out
    }

    // Highlighted block split into lines; the block's common indent is dropped (fences inside list items)
    // and each line's own indent is returned separately so wrapped text stays under it.
    static func lines(_ text: String, lang: String) -> [(indent: Int, text: AttributedString)] {
        var raw = text.replacingOccurrences(of: "\t", with: "    ").replacingOccurrences(of: "\r", with: "")
            .components(separatedBy: "\n")
        while raw.first?.trimmingCharacters(in: .whitespaces).isEmpty == true { raw.removeFirst() }
        while raw.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { raw.removeLast() }
        let common = raw.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { $0.prefix { $0 == " " }.count }.min() ?? 0
        let full = code(raw.map { String($0.dropFirst(min(common, $0.prefix { $0 == " " }.count))) }.joined(separator: "\n"), lang: lang)
        var out: [(indent: Int, text: AttributedString)] = []
        func add(_ slice: AttributedSubstring) {
            var line = AttributedString(slice)
            let n = line.characters.prefix { $0 == " " }.count
            line.characters.removeFirst(n)
            out.append((n, line.characters.isEmpty ? AttributedString(" ") : line))
        }
        var start = full.startIndex, i = full.startIndex
        while i < full.endIndex {
            if full.characters[i] == "\n" { add(full[start..<i]); start = full.characters.index(after: i) }
            i = full.characters.index(after: i)
        }
        add(full[start..<full.endIndex])
        return out
    }

    // Re-indents minified JSON by walking it, so key order and number formatting stay as written.
    static func indentJSON(_ text: String) -> String {
        var out = "", depth = 0, inString = false, escaped = false
        func newline() { out += "\n" + String(repeating: "  ", count: max(0, depth)) }
        for c in text {
            if inString {
                out.append(c)
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
                continue
            }
            switch c {
            case "\"": inString = true; out.append(c)
            case "{", "[": out.append(c); depth += 1; newline()
            case "}", "]": depth -= 1; newline(); out.append(c)
            case ",": out.append(c); newline()
            case ":": out += ": "
            case " ", "\n", "\t", "\r": break
            default: out.append(c)
            }
        }
        // empty {} and [] collapse back onto one line
        return out.replacingOccurrences(of: #"([\[{])\s*\n\s*([\]}])"#, with: "$1$2", options: .regularExpression)
    }
}


extension RichText {
    // all lines of a fenced block joined into one string, indent kept as leading spaces
    fileprivate func codeAttributed(_ part: Part) -> AttributedString {
        var out = AttributedString()
        let lines = Highlight.lines(part.body, lang: part.lang)
        for (i, line) in lines.enumerated() {
            if i > 0 { out += AttributedString("\n") }
            out += AttributedString(String(repeating: " ", count: line.indent))
            out += line.text
        }
        return out
    }
}
