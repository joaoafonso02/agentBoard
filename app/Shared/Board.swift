import AppKit
import ApplicationServices
import Foundation

// Mirrors what the agent-board Claude Code mod writes to ~/.claude/agent-board/sessions/<id>.json
struct Option: Codable, Hashable {
    let label: String
    let description: String?
}

struct Question: Codable, Hashable {
    let question: String
    let header: String
    let options: [Option]
    let multiSelect: Bool

    // header and multiSelect are optional in what the model sends: a card must not vanish from the board without them
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        question = try c.decode(String.self, forKey: .question)
        header = try c.decodeIfPresent(String.self, forKey: .header) ?? ""
        options = try c.decodeIfPresent([Option].self, forKey: .options) ?? []
        multiSelect = try c.decodeIfPresent(Bool.self, forKey: .multiSelect) ?? false
    }

    init(question: String, header: String, options: [Option], multiSelect: Bool) {
        self.question = question; self.header = header; self.options = options; self.multiSelect = multiSelect
    }
}

struct Card: Codable, Identifiable, Hashable {
    let sessionId: String
    let title: String
    let task: String
    let status: String
    let lastActive: Double
    let toolUseId: String?
    let questions: [Question]?
    let lastReply: String?
    let summary: String?
    let done: Int?
    let total: Int?
    let step: String?
    let activity: String?
    let tty: String?
    let idleSince: Double?
    let cwd: String?
    let permission: PermissionAsk?
    let subagents: [SubAgent]?

    var id: String { sessionId }
    // The topic title from the mod (cards without one are not shown, see loadCards).
    var displayTitle: String { (summary?.isEmpty == false ? summary : nil) ?? task }
    var hasTitle: Bool { summary?.isEmpty == false }
    // Finished its turn with a reply in the last 10 minutes: shown as "Answered", then as idle.
    var answered: Bool {
        guard status == "idle", lastReply?.isEmpty == false, let since = idleSince else { return false }
        return Date().timeIntervalSince1970 * 1000 - since < Board.answeredWindow
    }
    var isWaiting: Bool { status == "waiting" && ((toolUseId != nil && !(questions ?? []).isEmpty) || permission != nil) }
}

// A permission the agent asks for while the board is open.
struct PermissionAsk: Codable, Hashable {
    let id: String
    let tool: String
    let detail: String
}

// One of the main loop's subagents this turn.
struct SubAgent: Codable, Hashable {
    let id: String
    let title: String
    let status: String
    let activity: String
}

// One line of the conversation the mod mirrors to transcripts/<id>.json.
struct TranscriptRow: Codable, Hashable {
    let role: String
    let text: String
    let tools: [String]?
}

// A slash command the tab can run, from commands/<id>.json.
struct SlashCommand: Codable, Hashable {
    let name: String
    let description: String
}

enum Board {
    // A live tab rewrites its card every 30s; one quiet for 2 minutes is a closed or reloaded tab.
    static let staleAfter: Double = 2 * 60 * 1000
    static let answeredWindow: Double = 10 * 60 * 1000

    // The real home, not the sandbox container the widget extension gets from NSHomeDirectory().
    static var root: URL {
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home).appendingPathComponent(".claude/agent-board", isDirectory: true)
    }

    static var sessionsDir: URL { root.appendingPathComponent("sessions", isDirectory: true) }
    static var answersDir: URL { root.appendingPathComponent("answers", isDirectory: true) }

    static func rank(_ status: String) -> Int {
        switch status {
        case "waiting": return 0
        case "working": return 1
        default: return 2
        }
    }

    private static var removed: [String: Double] {
        UserDefaults.standard.dictionary(forKey: "removedCards") as? [String: Double] ?? [:]
    }

    static func removeCard(_ card: Card) {
        var all = removed
        all[card.sessionId] = card.lastActive
        UserDefaults.standard.set(all, forKey: "removedCards")
    }

    // nil puts every removed card back
    static func restoreCards(_ sessionId: String? = nil) {
        var all = removed
        if let sessionId { all[sessionId] = nil } else { all = [:] }
        UserDefaults.standard.set(all, forKey: "removedCards")
    }

    static func loadCards(now: Date = Date(), includeRemoved: Bool = false) -> [Card] {
        let removed = includeRemoved ? [:] : removed
        let nowMs = now.timeIntervalSince1970 * 1000
        let files = (try? FileManager.default.contentsOfDirectory(at: sessionsDir, includingPropertiesForKeys: nil)) ?? []
        let cards = files
            .filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(Card.self, from: Data(contentsOf: $0)) }
            .filter { nowMs - $0.lastActive <= staleAfter }
            // a tab joins the board once it has a topic: its first prompt, or the history it resumed
            .filter(\.hasTitle)
            // Settings can hide agents that have sat idle too long (one waiting on you is never hidden)
            .filter { card in
                guard Prefs.hideIdleAfter > 0, card.status == "idle", let since = card.idleSince else { return true }
                return nowMs - since <= Prefs.hideIdleAfter * 60_000
            }
            // removed with "−" on its card; it comes back only once it does something new
            .filter { (card: Card) -> Bool in
                guard let at = removed[card.sessionId] else { return true }
                return card.lastActive > at
            }
        return cards.sorted {
            rank($0.status) != rank($1.status) ? rank($0.status) < rank($1.status) : $0.lastActive > $1.lastActive
        }
    }

    static func loadTranscript(_ sessionId: String) -> [TranscriptRow] {
        let file = root.appendingPathComponent("transcripts/\(sessionId).json")
        return (try? JSONDecoder().decode([TranscriptRow].self, from: Data(contentsOf: file))) ?? []
    }

    static func loadCommands(_ sessionId: String) -> [SlashCommand] {
        let file = root.appendingPathComponent("commands/\(sessionId).json")
        return (try? JSONDecoder().decode([SlashCommand].self, from: Data(contentsOf: file))) ?? []
    }

    static func pickKey(_ sessionId: String, _ index: Int) -> String { "\(sessionId)|\(index)" }

    // The mod polls answers/<sessionId>-<toolUseId>.json and hands { answers } to the waiting question.
    static func writeAnswer(card: Card, picks: [String: [String]]) {
        guard let toolUseId = card.toolUseId, let questions = card.questions else { return }
        var answers: [String: String] = [:]
        for (i, q) in questions.enumerated() {
            answers[q.question] = (picks[pickKey(card.sessionId, i)] ?? []).joined(separator: ", ")
        }
        try? FileManager.default.createDirectory(at: answersDir, withIntermediateDirectories: true)
        let file = answersDir.appendingPathComponent("\(card.sessionId)-\(toolUseId).json")
        try? JSONSerialization.data(withJSONObject: ["answers": answers]).write(to: file, options: .atomic)
    }

    // The mod polls inbox/<sessionId>-<ts>.json and submits { text } as a prompt in that tab.
    static func sendMessage(sessionId: String, text: String) {
        let dir = root.appendingPathComponent("inbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        let file = dir.appendingPathComponent("\(sessionId)-\(stamp).json")
        try? JSONSerialization.data(withJSONObject: ["text": text]).write(to: file, options: .atomic)
    }

    // The stop button: the mod reads inbox/<sessionId>-<ts>.json { stop: true } and ends the running turn.
    static func stopAgent(sessionId: String) {
        let dir = root.appendingPathComponent("inbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        let file = dir.appendingPathComponent("\(sessionId)-\(stamp).json")
        try? JSONSerialization.data(withJSONObject: ["stop": true]).write(to: file, options: .atomic)
    }

    // Allow / Deny / In terminal for a permission the card shows; the mod reads answers/<session>-<id>.json.
    static func answerPermission(card: Card, decision: String) {
        guard let ask = card.permission else { return }
        try? FileManager.default.createDirectory(at: answersDir, withIntermediateDirectories: true)
        let file = answersDir.appendingPathComponent("\(card.sessionId)-\(ask.id).json")
        try? JSONSerialization.data(withJSONObject: ["decision": decision]).write(to: file, options: .atomic)
    }

    // While the sidebar is open this file is kept fresh; the mod sends permission requests here only then.
    static var boardOpenFile: URL { root.appendingPathComponent("board-open") }

    static func markBoardOpen(_ open: Bool) {
        if open && Prefs.permissionsOnBoard {
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try? Data().write(to: boardOpenFile)
        } else {
            try? FileManager.default.removeItem(at: boardOpenFile)
        }
    }

    // Brings the Terminal tab running this card's session to the front (the ↗ button).
    @discardableResult
    static func focusTerminal(tty: String?) -> Bool { focusTerminalProblem(tty: tty) == nil }

    // nil when the tab was brought forward, else why not (shown on the card, so a click never fails silently)
    static func focusTerminalProblem(tty: String?) -> String? {
        guard let tty, tty.hasPrefix("/dev/tty") else { return "No terminal known for this agent" }
        let source = """
        tell application "Terminal"
            repeat with w in windows
                repeat with t in tabs of w
                    if tty of t is "\(tty)" then
                        set selected of t to true
                        set index of w to 1
                        activate
                        return true
                    end if
                end repeat
            end repeat
        end tell
        return false
        """
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            // -1743: macOS blocked AgentBoard from controlling Terminal (an ad-hoc rebuild drops the grant)
            if (error[NSAppleScript.errorNumber] as? Int) == -1743 {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
                return "Allow AgentBoard → Terminal in Automation"
            }
            return "Terminal: \(error[NSAppleScript.errorMessage] as? String ?? "error")"
        }
        if result?.booleanValue == true { return nil }
        return runsInScreen(tty) ? "Runs in a detached screen, no tab" : "Its Terminal tab is gone"
    }

    // True when a process on this tty was started by SCREEN (a detached session, no Terminal tab).
    private static func runsInScreen(_ tty: String) -> Bool {
        func ps(_ args: [String]) -> String {
            let p = Process(), pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: "/bin/ps")
            p.arguments = args
            p.standardOutput = pipe
            guard (try? p.run()) != nil else { return "" }
            p.waitUntilExit()
            return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        }
        let parents = ps(["-o", "ppid=", "-t", String(tty.dropFirst("/dev/".count))])
            .split(whereSeparator: \.isWhitespace).joined(separator: ",")
        return !parents.isEmpty && ps(["-o", "comm=", "-p", parents]).contains("SCREEN")
    }

    // A reply is shown until 3 minutes after it was first seen on the board (opened card or popup).
    static var replyShownFor: TimeInterval { Prefs.replyMinutes * 60 }

    private static func seenKey(_ sessionId: String, _ reply: String) -> String {
        var hash: UInt64 = 5381
        for byte in reply.utf8 { hash = (hash &* 33) ^ UInt64(byte) }
        return "seen.\(sessionId).\(hash)"
    }

    static func markSeen(_ sessionId: String, _ reply: String, now: Date = Date()) {
        let key = seenKey(sessionId, reply)
        if UserDefaults.standard.object(forKey: key) == nil { UserDefaults.standard.set(now.timeIntervalSince1970, forKey: key) }
    }

    static func replyExpired(_ sessionId: String, _ reply: String, now: Date = Date()) -> Bool {
        guard let seen = UserDefaults.standard.object(forKey: seenKey(sessionId, reply)) as? Double else { return false }
        return now.timeIntervalSince1970 - seen >= replyShownFor
    }

    // Starts claude in `folder` with an optional first message, in a new TAB of the front Terminal window.
    // Never opens an extra window: ⌘T needs Accessibility, so without it we open that settings page and fail instead.
    @discardableResult
    static func startAgent(folder: String, message: String) -> Bool {
        // shell: single-quote everything; AppleScript: escape backslashes and double quotes
        func sh(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        var command = "cd \(sh(folder)) && claude"
        let first = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if !first.isEmpty { command += " " + sh(first) }
        let script = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        guard AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) else {
            log("tab failed: no Accessibility")
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            return false
        }
        // only when Terminal has no window at all does the first one get created
        // The new tab opens in the background: the tab that was selected is selected again and the app
        // that was in front comes back to the front, so the person is not pulled over to the new agent.
        let tab = """
        tell application "Terminal"
            if (count of windows) is 0 then
                set t to do script "\(script)"
                return tty of t
            end if
            set w to front window
            set oldTab to selected tab of w
            activate
        end tell
        tell application "System Events" to keystroke "t" using command down
        delay 0.3
        tell application "Terminal"
            set t to do script "\(script)" in selected tab of front window
            set r to tty of t
            try
                set selected tab of w to oldTab
            end try
            return r
        end tell
        """
        let previous = NSWorkspace.shared.frontmostApplication
        var error: NSDictionary?
        let result = NSAppleScript(source: tab)?.executeAndReturnError(&error)
        previous?.activate(options: [.activateIgnoringOtherApps])
        if let error { log("tab failed: \(error)") }
        if error == nil, let tty = result?.stringValue, tty.hasPrefix("/dev/tty") { recordSpawned(tty: tty) }
        return error == nil
    }

    // Tabs this app opened (tty -> epoch seconds), so only those are ever closed by closeExpiredSpawned.
    static let spawnedMaxAge: TimeInterval = 60 * 60
    private static var spawnedFile: URL { root.appendingPathComponent("spawned.json") }

    private static func loadSpawned() -> [String: Double] {
        guard let data = try? Data(contentsOf: spawnedFile) else { return [:] }
        return (try? JSONDecoder().decode([String: Double].self, from: data)) ?? [:]
    }

    private static func saveSpawned(_ map: [String: Double]) {
        if let data = try? JSONEncoder().encode(map) { try? data.write(to: spawnedFile, options: .atomic) }
    }

    private static func recordSpawned(tty: String, now: Date = Date()) {
        var map = loadSpawned()
        map[tty] = now.timeIntervalSince1970
        saveSpawned(map)
    }

    // Closes tabs opened by "New agent" that are over an hour old. A tab whose agent is working or waiting for an
    // answer is left alone and retried next call; a tab already gone is forgotten (a reused tty must not match).
    static func closeExpiredSpawned(now: Date = Date()) {
        var map = loadSpawned()
        guard !map.isEmpty else { return }
        let live = Set(openTerminalTtys())
        // raw session files: a card hidden from the board (untitled, removed, idle-hidden) can still be working
        let nowMs = now.timeIntervalSince1970 * 1000
        let files = (try? FileManager.default.contentsOfDirectory(at: sessionsDir, includingPropertiesForKeys: nil)) ?? []
        let busy = Set(files.filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(Card.self, from: Data(contentsOf: $0)) }
            .filter { $0.status != "idle" && nowMs - $0.lastActive <= staleAfter }
            .compactMap(\.tty))
        var changed = false
        for (tty, created) in map {
            if !live.contains(tty) { map[tty] = nil; changed = true; continue }
            guard now.timeIntervalSince1970 - created >= spawnedMaxAge, !busy.contains(tty) else { continue }
            // /exit is only typed where claude runs: in a bare shell it is a command that fails, once a minute
            if claudeRunning(tty: tty), closeTab(tty: tty) { log("closed expired tab \(tty)") }
            map[tty] = nil; changed = true // one attempt per tab, a tab that would not close is not retried
        }
        if changed { saveSpawned(map) }
    }

    private static func openTerminalTtys() -> [String] {
        let source = """
        tell application "Terminal"
            set out to {}
            repeat with w in windows
                repeat with t in tabs of w
                    set end of out to tty of t
                end repeat
            end repeat
            return out
        end tell
        """
        guard NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == "com.apple.Terminal" }),
              let list = NSAppleScript(source: source)?.executeAndReturnError(nil) else { return [] }
        return (1...max(1, list.numberOfItems)).compactMap { list.atIndex($0)?.stringValue }
    }

    private static func claudeRunning(tty: String) -> Bool {
        let ps = Process()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-t", String(tty.dropFirst("/dev/".count)), "-o", "comm="]
        let pipe = Pipe()
        ps.standardOutput = pipe
        ps.standardError = Pipe()
        guard (try? ps.run()) != nil else { return false }
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        ps.waitUntilExit()
        return out.split(separator: "\n").contains { $0.hasSuffix("claude") }
    }

    // Quits claude with /exit first: closing a tab with a running process makes Terminal ask for confirmation.
    private static func closeTab(tty: String) -> Bool {
        let source = """
        tell application "Terminal"
            repeat with w in windows
                repeat with t in tabs of w
                    if tty of t is "\(tty)" then
                        do script "/exit" in t
                        repeat 20 times
                            delay 0.5
                            if not busy of t then exit repeat
                        end repeat
                        if busy of t then return false
                        close t
                        return true
                    end if
                end repeat
            end repeat
        end tell
        return false
        """
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        return error == nil && result?.booleanValue == true
    }

    private static func log(_ line: String) {
        let note = "\(Date()) \(line)\n"
        let log = root.appendingPathComponent("new-agent.log")
        if let h = try? FileHandle(forWritingTo: log) { h.seekToEndOfFile(); h.write(Data(note.utf8)); try? h.close() }
        else { try? Data(note.utf8).write(to: log) }
    }

    static func openURL(_ sessionId: String) -> URL {
        URL(string: "agentboard://open?id=\(sessionId)")!
    }

    // "Idle · 12m", "Idle · 1h 5m"
    static func idleFor(_ since: Double, now: Date = Date()) -> String { "Idle · " + since_(since, now: now) }
    // "Answered · just now", "Answered · 12m"
    static func answeredFor(_ since: Double, now: Date = Date()) -> String { "Answered · " + since_(since, now: now) }
    private static func since_(_ since: Double, now: Date) -> String {
        let m = max(0, Int((now.timeIntervalSince1970 * 1000 - since) / 60_000))
        if m < 1 { return "just now" }
        if m < 60 { return "\(m)m" }
        return m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m"
    }

    static func ago(_ lastActive: Double, now: Date = Date()) -> String {
        let s = max(0, Int((now.timeIntervalSince1970 * 1000 - lastActive) / 1000))
        if s < 60 { return "now" }
        if s < 3600 { return "\(s / 60)m ago" }
        return "\(s / 3600)h ago"
    }
}
