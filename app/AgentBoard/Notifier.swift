import AppKit
import Foundation

// Pings when an agent needs you (a question or a permission) or finishes a long turn. Clicking opens its card.
final class Notifier {
    private var lastStatus: [String: String] = [:]
    private var workingSince: [String: Date] = [:]
    private var askedFor: [String: String] = [:]
    // set by the sidebar: no ping while you are looking at the board
    var isWatching: () -> Bool = { false }

    func update(_ cards: [Card]) {
        let now = Date()
        for card in cards {
            let id = card.sessionId
            let before = lastStatus[id]
            if card.status == "working", before != "working" { workingSince[id] = now }

            // needs you: a new question or permission, once per ask
            let ask = card.permission?.id ?? (card.isWaiting ? card.toolUseId : nil)
            if let ask, askedFor[id] != ask {
                askedFor[id] = ask
                if Prefs.notifyNeedsYou, before != nil {
                    let what = card.permission.map { "Wants to run: \($0.detail)" } ?? card.questions?.first?.question ?? "Has a question for you"
                    post(card, title: "\(card.displayTitle) needs you", body: what)
                }
            }

            // finished: working -> idle after a long enough turn
            if before == "working" || before == "waiting", card.status == "idle" {
                let took = workingSince[id].map { now.timeIntervalSince($0) } ?? 0
                if Prefs.notifyFinished, took >= Prefs.notifyFinishedAfter {
                    let reply = (card.lastReply ?? "").split(separator: "\n").first.map(String.init) ?? "Done"
                    post(card, title: "\(card.displayTitle) finished", body: reply)
                }
                workingSince[id] = nil
            }
            lastStatus[id] = card.status
        }
    }

    private func post(_ card: Card, title: String, body: String) {
        guard !isWatching() else { return }
        let open = Board.openURL(card.sessionId).absoluteString
        let tool = ["/opt/homebrew/bin/terminal-notifier", "/usr/local/bin/terminal-notifier"]
            .first { FileManager.default.isExecutableFile(atPath: $0) } ?? ""
        let task = Process()
        if FileManager.default.isExecutableFile(atPath: tool) {
            task.executableURL = URL(fileURLWithPath: tool)
            task.arguments = ["-title", "Agent Huddle", "-subtitle", title, "-message", String(body.prefix(180)),
                              "-open", open, "-group", "agentboard-\(card.sessionId)"]
        } else {
            // no terminal-notifier: a plain notification (no click-through)
            func q(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }
            task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            task.arguments = ["-e", "display notification \"\(q(String(body.prefix(180))))\" with title \"Agent Huddle\" subtitle \"\(q(title))\""]
        }
        try? task.run()
    }
}
