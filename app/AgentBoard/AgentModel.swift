import AppKit
import SwiftUI

// One tab as the board sees it: its card, conversation and slash commands, the draft and what is attached.
final class AgentModel: ObservableObject {
    let sessionId: String
    @Published var card: Card?
    @Published var picks: [Int: [String]] = [:]
    @Published var draft = ""
    @Published var flash: String?
    // Files and images dragged onto the ask box; sent as paths Claude reads.
    @Published var attachments: [URL] = []
    // The conversation as the terminal shows it, and the tab's slash commands for / autocomplete.
    @Published var transcript: [TranscriptRow] = []
    @Published var commands: [SlashCommand] = []
    @Published var pick = 0
    // bumped on send, so the conversation jumps to the bottom straight away
    @Published var sentTick = 0
    // Sent from here but not yet in the tab's conversation (the round trip takes a few seconds): shown dimmed meanwhile.
    @Published var pending: [(text: String, at: Date)] = []

    // The conversation plus what was just sent, so a message shows the moment it is sent.
    var shownRows: [TranscriptRow] {
        transcript + pending.map { TranscriptRow(role: "pending", text: $0.text, tools: nil) }
    }
    private var commandsLoaded = Date.distantPast
    var onChange: () -> Void = {}
    private var timer: Timer?

    init(sessionId: String) {
        self.sessionId = sessionId
        reload()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.reload() }
    }

    func stop() { timer?.invalidate() }

    func reload() {
        let rows = Board.loadTranscript(sessionId)
        if rows != transcript { transcript = rows }
        // a sent message is confirmed once the tab's conversation has it; give up on it after 30s
        if !pending.isEmpty {
            let said = Set(rows.suffix(12).filter { $0.role == "user" }.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) })
            let kept = pending.filter { !said.contains($0.text) && Date().timeIntervalSince($0.at) < 30 }
            if kept.count != pending.count { pending = kept }
        }
        if Date().timeIntervalSince(commandsLoaded) > 30 {
            commands = Board.loadCommands(sessionId)
            commandsLoaded = Date()
        }
        let fresh = Board.loadCards().first { $0.sessionId == sessionId }
        if fresh != card {
            // A new question (or none) resets the picks.
            if fresh?.toolUseId != card?.toolUseId { picks = [:] }
            card = fresh
            DispatchQueue.main.async { self.onChange() }
        }
    }

    // "/cl" -> commands starting with "cl", then ones containing it; nothing once there is a space
    var suggestions: [SlashCommand] {
        guard draft.hasPrefix("/"), !draft.contains(" "), !draft.contains("\n") else { return [] }
        let typed = draft.dropFirst().lowercased()
        // built-ins (no "plugin:" prefix) and shorter names first, so "/cl" offers /clear before plugin skills
        let rank: (SlashCommand) -> (Int, Int) = { ($0.name.contains(":") ? 1 : 0, $0.name.count) }
        let starts = commands.filter { $0.name.lowercased().hasPrefix(typed) }.sorted { rank($0) < rank($1) }
        let inside = typed.isEmpty ? [] : commands.filter { !$0.name.lowercased().hasPrefix(typed) && $0.name.lowercased().contains(typed) }
        let all = starts + inside
        if all.count == 1, all[0].name.lowercased() == typed { return [] }
        return Array(all.prefix(7))
    }

    func complete() {
        let list = suggestions
        guard !list.isEmpty else { return }
        draft = "/" + list[min(pick, list.count - 1)].name + " "
        pick = 0
    }

    // ↑ / ↓ in the ask box walk through what was sent in this tab, like the terminal prompt:
    // ↑ goes back, ↓ forward, and ↓ past the newest restores what was being typed.
    private var historyAt: Int?
    private var typedDraft = ""

    func recall(_ by: Int) -> Bool {
        var sent: [String] = []
        for row in shownRows where row.role == "user" || row.role == "pending" {
            let text = row.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty, sent.last != text { sent.append(text) }
        }
        if by < 0 {
            guard !sent.isEmpty else { return false }
            if let at = historyAt {
                guard at > 0 else { return true }
                historyAt = min(at, sent.count) - 1
            } else {
                typedDraft = draft
                historyAt = sent.count - 1
            }
            draft = sent[historyAt!]
            return true
        }
        guard let at = historyAt else { return false }
        if at < sent.count - 1 {
            historyAt = at + 1
            draft = sent[at + 1]
        } else {
            historyAt = nil
            draft = typedDraft
        }
        return true
    }

    func movePick(_ by: Int) {
        let n = suggestions.count
        guard n > 0 else { return }
        pick = (pick + by + n) % n
    }

    var questions: [Question] { card?.isWaiting == true ? (card?.questions ?? []) : [] }

    var needsSendButton: Bool { questions.count > 1 || questions.contains(where: \.multiSelect) }

    var allPicked: Bool { !questions.isEmpty && questions.indices.allSatisfy { !(picks[$0] ?? []).isEmpty } }

    func pick(_ index: Int, _ label: String) {
        let q = questions[index]
        var mine = picks[index] ?? []
        if q.multiSelect {
            if let at = mine.firstIndex(of: label) { mine.remove(at: at) } else { mine.append(label) }
        } else {
            mine = [label]
        }
        picks[index] = mine
        if !needsSendButton { sendAnswers() }
    }

    func sendAnswers(freeText: String? = nil) {
        guard let card else { return }
        var keyed: [String: [String]] = [:]
        for (i, labels) in picks { keyed[Board.pickKey(card.sessionId, i)] = labels }
        // Typed text answers the first question nobody picked for (or the first one).
        if let freeText, !freeText.isEmpty {
            let target = questions.indices.first { (picks[$0] ?? []).isEmpty } ?? 0
            keyed[Board.pickKey(card.sessionId, target)] = [freeText]
        }
        Board.writeAnswer(card: card, picks: keyed)
        picks = [:]
        show("answered ✓")
    }

    // A dropped file is copied next to the board's data, so a temp file (a screenshot) outlives the drop.
    func attach(file: URL) {
        let dir = Board.root.appendingPathComponent("attachments", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        let copy = dir.appendingPathComponent("\(stamp)-\(file.lastPathComponent)")
        let kept = (try? FileManager.default.copyItem(at: file, to: copy)) != nil ? copy : file
        if !attachments.contains(kept) { attachments.append(kept) }
    }

    // An image dragged from a browser or app comes as data, not a file.
    func attach(imageData: Data) {
        guard let image = NSImage(data: imageData), let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
        let dir = Board.root.appendingPathComponent("attachments", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("\(Int(Date().timeIntervalSince1970 * 1000))-image.png")
        if (try? png.write(to: file)) != nil { attachments.append(file) }
    }

    func detach(_ url: URL) { attachments.removeAll { $0 == url } }

    // Files copied in Finder, else an image (a screenshot, a copied picture). False when it is only text.
    func attachFromPasteboard() -> Bool {
        let board = NSPasteboard.general
        if let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !files.isEmpty {
            files.forEach { attach(file: $0) }
            return true
        }
        if let data = board.data(forType: .png) ?? board.data(forType: .tiff) {
            attach(imageData: data)
            return true
        }
        return false
    }

    func submitDraft() {
        var text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !attachments.isEmpty {
            let list = attachments.map { "- \($0.path)" }.joined(separator: "\n")
            text += (text.isEmpty ? "" : "\n\n") + "Attached files (open them with Read):\n" + list
        }
        guard !text.isEmpty else { return }
        attachments = []
        sentTick += 1
        if !questions.isEmpty {
            sendAnswers(freeText: text)
        } else {
            Board.sendMessage(sessionId: sessionId, text: text)
            // a /command runs in the tab rather than becoming a message, so only messages are shown ahead
            if !text.hasPrefix("/") { pending.append((text, Date())) }
            show(card?.status == "working" ? "queued, it's busy ✓" : "sent ✓")
        }
        draft = ""
        historyAt = nil
    }

    private func show(_ text: String) {
        flash = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            if self?.flash == text { self?.flash = nil }
        }
    }
}
