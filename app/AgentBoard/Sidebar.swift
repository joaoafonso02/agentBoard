import AppKit
import SwiftUI

// The list in the sidebar, plus the one card that is open (its own AgentModel).
final class SidebarModel: ObservableObject {
    @Published var cards: [Card] = []
    @Published var expanded: AgentModel?
    // which page the board shows instead of its cards (⚙ settings, + new agent)
    @Published var showSettings = false
    @Published var showNewAgent = false
    @Published var showTickets = false
    // the card just taken off with −, for Undo; and how many are off the board in all
    @Published var lastRemoved: Card?
    @Published var removedCount = 0
    private var undoTimer: Timer?
    private var timer: Timer?

    init() {
        reload()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.reload() }
        reaper = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            DispatchQueue.global(qos: .utility).async { Board.closeExpiredSpawned() }
        }
    }

    private var reaper: Timer?
    let notifier = Notifier()

    func reload() {
        let fresh = Board.loadCards()
        notifier.update(fresh)
        settleOrder(fresh)
        if fresh != cards { cards = fresh }
        let hidden = Board.loadCards(includeRemoved: true).count - fresh.count
        if hidden != removedCount { removedCount = hidden }
    }

    func remove(_ card: Card) {
        Board.removeCard(card)
        lastRemoved = card
        undoTimer?.invalidate()
        undoTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] _ in self?.lastRemoved = nil }
        reload()
    }

    func restore(_ sessionId: String? = nil) {
        Board.restoreCards(sessionId)
        lastRemoved = nil
        reload()
    }

    // The card shows up to maxAgents tabs. Their places are fixed: a card keeps its slot for as long as it
    // stays on the board, and a freed slot is filled by the most recently active tab not shown yet.
    var recent: [Card] { order.compactMap { id in cards.first { $0.sessionId == id } } }

    private var order: [String] = []

    private func settleOrder(_ fresh: [Card]) {
        var kept = order.filter { id in fresh.contains { $0.sessionId == id } }
        if kept.count > Prefs.maxAgents { kept = Array(kept.prefix(Prefs.maxAgents)) }
        let room = Prefs.maxAgents - kept.count
        if room > 0 {
            let more = fresh.filter { !kept.contains($0.sessionId) }.sorted { $0.lastActive > $1.lastActive }.prefix(room)
            kept += more.map(\.sessionId)
        }
        if kept != order { order = kept }
    }

    // Colours of the cards on screen, never two alike.
    var tiles: [String: Color] { Huddle.tiles(for: cards.map(\.sessionId)) }

    func toggle(_ sessionId: String) {
        if expanded?.sessionId == sessionId {
            expanded?.stop()
            expanded = nil
        } else {
            expanded?.stop()
            expanded = AgentModel(sessionId: sessionId)
        }
    }

    func open(_ sessionId: String) {
        if expanded?.sessionId != sessionId { toggle(sessionId) }
    }
}

// Where the card sits on screen: its top-right corner (screen points), moved by dragging the header.
enum Placement {
    // the first display: where the card starts out
    static var home: NSRect { (NSScreen.screens.first ?? NSScreen.main).map(usable) ?? .zero }

    // The display a point is on (any monitor), else the first one.
    static func screen(at point: NSPoint) -> NSRect {
        guard let display = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) }) else { return home }
        return usable(display)
    }

    // A secondary display reports its full height as usable even though it draws a menu bar: keep below it.
    private static func usable(_ display: NSScreen) -> NSRect {
        var area = display.visibleFrame
        let belowMenuBar = display.frame.maxY - NSStatusBar.system.thickness
        if area.maxY > belowMenuBar { area.size.height -= area.maxY - belowMenuBar }
        return area
    }

    // The display the card is on now, found by its top-right corner.
    static var screen: NSRect { screen(at: NSPoint(x: right - 1, y: top - 1)) }

    // A saved spot counts only while a connected display holds its top-right corner; one left on an
    // unplugged monitor would open the card off screen, so it falls back to home.
    private static var savedSpot: (right: CGFloat, top: CGFloat)? {
        guard let r = UserDefaults.standard.object(forKey: "boardRight") as? Double,
              let t = UserDefaults.standard.object(forKey: "boardTop") as? Double else { return nil }
        let corner = NSPoint(x: r - 1, y: t - 1)
        return NSScreen.screens.contains { NSMouseInRect(corner, $0.frame, false) } ? (CGFloat(r), CGFloat(t)) : nil
    }

    static var right: CGFloat {
        get { savedSpot?.right ?? home.maxX }
        set { UserDefaults.standard.set(Double(newValue), forKey: "boardRight") }
    }

    static var top: CGFloat {
        get {
            // a saved spot is kept below its display's menu bar (an older save may sit behind it)
            guard let v = savedSpot?.top else { return home.maxY }
            let saved = CGFloat(v)
            let display = NSScreen.screens.first { NSMouseInRect(NSPoint(x: right - 1, y: saved - 1), $0.frame, false) }
            return display.map { min(saved, usable($0).maxY) } ?? saved
        }
        set { UserDefaults.standard.set(Double(newValue), forKey: "boardTop") }
    }

    // How tall the card may get from where it hangs down to the bottom of its display.
    static var room: CGFloat { top - screen.minY }

    // Follows the pointer onto any display. It may sit flush against that display's edges; within 12pt of the
    // top, right or left it snaps there. At least the header and half the width stay on the display.
    static func move(right r: CGFloat, top t: CGFloat, width: CGFloat) {
        let screen = screen(at: NSEvent.mouseLocation)
        let snap: CGFloat = 12
        var r = min(screen.maxX, max(screen.minX + width * 0.5, r))
        var t = min(screen.maxY, max(screen.minY + 120, t))
        if screen.maxX - r < snap { r = screen.maxX }
        if screen.maxY - t < snap { t = screen.maxY }
        if abs(r - width - screen.minX) < snap { r = screen.minX + width }
        right = r
        top = t
    }
}

// Height of the card content, so the window can follow it in step with the animation.
struct ContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct SidebarView: View {
    @ObservedObject var model: SidebarModel
    let close: () -> Void
    var onHeight: (CGFloat) -> Void = { _ in }
    var onMove: () -> Void = {}
    @State private var moveFrom: (mouse: NSPoint, right: CGFloat, top: CGFloat)?

    // Drag the card's left edge to resize; remembered between launches.
    static var width: CGFloat {
        let saved = UserDefaults.standard.double(forKey: "sidebarWidth")
        return saved > 0 ? CGFloat(saved) : 360
    }
    @AppStorage("sidebarWidth") private var storedWidth: Double = 360
    @AppStorage("transcriptHeight") private var transcriptHeight: Double = 340
    // The box's own height, set by the corner or bottom edge; 0 = as tall as its cards.
    @AppStorage("sidebarHeight") private var boxHeight: Double = 0
    @State private var dragFrom: (mouseY: CGFloat, box: Double, transcript: Double)?
    @State private var contentHeight: CGFloat = 0
    @State private var focusProblem: (id: String, text: String)?
    // read here so a change redraws the board; the cards are rebuilt with the new look via .id(look)
    @AppStorage("fontScale") private var fontScale = 1.0
    @AppStorage("fontFamily") private var fontFamily = "system"
    @AppStorage("accent") private var accent = "Lime"
    @AppStorage("theme") private var theme = "Huddle"
    @AppStorage("solidBackground") private var solidBackground = false
    @AppStorage("backgroundOpacity") private var backgroundOpacity = 0.92
    @AppStorage("maxAgents") private var maxAgents = 4
    @AppStorage("stepsExpanded") private var stepsExpanded = false
    private var look: String { "\(fontScale)|\(fontFamily)|\(accent)|\(theme)|\(solidBackground)|\(backgroundOpacity)|\(maxAgents)|\(stepsExpanded)" }

    // The whole card must fit between where it hangs and the bottom of the screen.
    private var screenRoom: CGFloat { Placement.room }
    var onWidth: (CGFloat) -> Void = { _ in }
    static let expand = Animation.spring(response: 0.32, dampingFraction: 0.9)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if model.showTickets {
                TicketsView(done: { model.showTickets = false })
                    .frame(maxHeight: boxHeight > 0 ? .infinity : screenRoom - 100)
            } else if model.showNewAgent {
                NewAgentView(suggestedFolder: model.cards.max { $0.lastActive < $1.lastActive }?.cwd ?? NSHomeDirectory(),
                             done: { withAnimation(.easeOut(duration: 0.15)) { model.showNewAgent = false } })
            } else if model.showSettings {
                SettingsView(done: { model.showSettings = false }, resetSize: resetSize, resetPosition: {
                    UserDefaults.standard.removeObject(forKey: "boardRight")
                    UserDefaults.standard.removeObject(forKey: "boardTop")
                    onMove()
                })
                .frame(maxHeight: boxHeight > 0 ? .infinity : min(560, screenRoom - 80))
            } else if model.cards.isEmpty {
                HStack(spacing: 10) {
                    Bot(mood: .idle, color: Huddle.tiles[0], width: 24)
                    Text("no Claude tabs open")
                        .font(.board(size: 13, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            } else if boxHeight > 0, model.expanded != nil {
                // a set height with an agent open: its conversation takes the room left, the ask box stays in view
                cards.frame(maxHeight: .infinity, alignment: .top)
            } else if boxHeight > 0 {
                // a set height: the cards scroll inside it when they need more room
                ScrollView { cards }.scrollIndicators(.never)
            } else {
                cards
            }
        }
        .id(model.showTickets ? "tickets" : model.showNewAgent ? "new" : model.showSettings ? "settings" : look)
        .padding(.horizontal, 14).padding(.top, 14)
        // a strip below the cards for the resize grip, so it never sits on a card
        .padding(.bottom, 28)
        .frame(width: CGFloat(storedWidth), height: boxHeight > 0 ? min(CGFloat(boxHeight), screenRoom) : nil, alignment: .top)
        // Resize: left edge = width, bottom edge = height, bottom-left corner = both.
        .overlay(alignment: .leading) {
            Color.clear.frame(width: 10).contentShape(Rectangle())
                .onHover { NSCursor.hover($0, .resizeLeftRight) }
                .gesture(DragGesture(minimumDistance: 0).onChanged { _ in resizeWidth() })
        }
        .overlay(alignment: .bottom) {
            Color.clear.frame(height: 10).contentShape(Rectangle())
                .onHover { NSCursor.hover($0, .resizeUpDown) }
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { _ in resizeHeight() }
                    .onEnded { _ in dragFrom = nil })
        }
        .overlay(alignment: .bottomLeading) {
            CornerGrip(isActive: dragFrom != nil)
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { _ in resizeWidth(); resizeHeight() }
                    .onEnded { _ in dragFrom = nil })
                // in from the rounded corner, inside the strip under the cards
                .padding(.leading, 9).padding(.bottom, 3)
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(BoardSurface(shape: RoundedRectangle(cornerRadius: 22, style: .continuous), solid: solidBackground, opacity: backgroundOpacity,
                                 tint: (Prefs.themes.first { $0.name == theme } ?? Prefs.themes[0]).background))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.08)))
        .background(GeometryReader { Color.clear.preference(key: ContentHeightKey.self, value: $0.size.height) })
        // Pinned to the top of a full-height window that never resizes while open.
        .frame(maxHeight: .infinity, alignment: .top)
        .onPreferenceChange(ContentHeightKey.self) { height in
            contentHeight = height
            onHeight(height)
            // a saved height, another card opening or a smaller screen pushed it past the bottom: shrink to fit
            if height > screenRoom + 1, transcriptHeight > 140 {
                transcriptHeight = max(140, transcriptHeight - Double(height - screenRoom))
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private var cards: some View {
        VStack(spacing: 8) {
            needsYou
            ForEach(model.recent) { card in row(card) }
            removedBar
        }
    }

    // Undo right after −; later "N removed · Restore" brings them all back
    @ViewBuilder private var removedBar: some View {
        if let card = model.lastRemoved {
            restoreRow("Removed \(card.displayTitle)", action: "Undo") { model.restore(card.sessionId) }
        } else if model.removedCount > 0 {
            restoreRow("\(model.removedCount) removed", action: "Restore") { model.restore() }
        }
    }

    private func restoreRow(_ text: String, action: String, _ run: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Text(text)
                .font(.board(size: 12, weight: .medium))
                .foregroundStyle(.primary.opacity(0.55))
                .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
            Button { withAnimation(Self.expand) { run() } } label: {
                Text(action).font(.board(size: 12, weight: .bold, design: .rounded)).foregroundStyle(Huddle.lime)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
    }

    // Every agent waiting on you, oldest first, also those beyond the cards shown below.
    // The open card answers its own question, so it is left out here.
    @ViewBuilder private var needsYou: some View {
        let waiting = model.cards
            .filter { $0.isWaiting && $0.sessionId != model.expanded?.sessionId }
            .sorted { $0.lastActive < $1.lastActive }
        if !waiting.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("NEEDS YOU")
                    .font(.board(size: 10.5, weight: .heavy, design: .rounded))
                    .tracking(0.6)
                    .foregroundStyle(Mood.waiting.colors[0])
                ForEach(waiting) { card in ask(card) }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Mood.waiting.colors[1].opacity(0.12)))
        }
    }

    // One waiting agent: Allow / Deny for a permission, one tap for a single-choice question,
    // else a button that opens the agent to answer there.
    private func ask(_ card: Card) -> some View {
        let tile = model.tiles[card.sessionId] ?? Huddle.tile(for: card.sessionId)
        let questions = card.questions ?? []
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TimelineView(.periodic(from: .now, by: 30)) { ctx in
                    Bot(mood: .waiting, color: tile, width: 16, vibe: card.vibe(at: ctx.date))
                }
                Text(card.displayTitle)
                    .font(.board(size: 12.5, weight: .bold, design: .rounded))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(Board.ago(card.lastActive))
                    .font(.board(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.primary.opacity(0.4))
            }
            if let permission = card.permission {
                permissionBlock(card, permission)
            } else if let first = questions.first {
                Text(first.question)
                    .font(.board(size: 12))
                    .foregroundStyle(.primary.opacity(0.85))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                if questions.count == 1 && !first.multiSelect {
                    ForEach(first.options, id: \.label) { option in
                        Button { Board.writeAnswer(card: card, picks: [Board.pickKey(card.sessionId, 0): [option.label]]) } label: {
                            Text(option.label)
                                .font(.board(size: 12, weight: .semibold))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(0.08)))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(option.description ?? option.label)
                    }
                } else {
                    Button { withAnimation(Self.expand) { model.open(card.sessionId) } } label: {
                        Text("Answer \(questions.count) question\(questions.count == 1 ? "" : "s")…")
                            .font(.board(size: 12, weight: .bold))
                    }
                    .buttonStyle(.borderedProminent).tint(Huddle.lime).foregroundStyle(.black)
                    .controlSize(.small)
                }
            }
        }
    }

    private func resetSize() {
        storedWidth = 360
        boxHeight = 0
        transcriptHeight = 340
        onWidth(360)
    }

    // Dragging the header moves the whole card.
    private func move() {
        let mouse = NSEvent.mouseLocation
        let from = moveFrom ?? (mouse, Placement.right, Placement.top)
        moveFrom = from
        Placement.move(right: from.right + (mouse.x - from.mouse.x), top: from.top + (mouse.y - from.mouse.y),
                       width: CGFloat(storedWidth))
        onMove()
    }

    // The card hangs from its top-right corner, so its width is that corner's x minus the pointer.
    private func resizeWidth() {
        let width = min(1000, max(300, Placement.right - NSEvent.mouseLocation.x))
        storedWidth = Double(width)
        onWidth(width)
    }

    // Height of the whole box; an open card's conversation grows and shrinks with it.
    // Screen y grows upward, so dragging down (mouse y falling) makes it taller.
    private func resizeHeight() {
        let mouse = NSEvent.mouseLocation
        let from = dragFrom ?? (mouse.y, boxHeight > 0 ? boxHeight : Double(contentHeight), transcriptHeight)
        dragFrom = from
        let box = min(Double(screenRoom), max(180, from.box + Double(from.mouseY - mouse.y)))
        boxHeight = box
        if model.expanded != nil { transcriptHeight = max(140, from.transcript + (box - from.box)) }
    }

    private var header: some View {
        let waiting = model.cards.filter(\.isWaiting).count
        return HStack(spacing: 7) {
            Circle().fill(Huddle.lime).frame(width: 7, height: 7)
            Text("Agent Huddle").font(.board(size: 16, weight: .heavy, design: .rounded))
            Text("\(model.cards.count)")
                .font(.board(size: 16, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            if waiting > 0 {
                Text("\(waiting) need you")
                    .font(.board(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(Mood.waiting.colors[1]))
            }
            Spacer(minLength: 0)
            Button { withAnimation(.easeOut(duration: 0.15)) { model.showTickets.toggle(); model.showSettings = false; model.showNewAgent = false } } label: {
                Image(systemName: model.showTickets ? "xmark" : "checklist")
                    .font(.board(size: 11, weight: .bold))
                    .foregroundStyle(model.showTickets ? Huddle.lime : .secondary)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(.primary.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .help(model.showTickets ? "Close tickets" : "My tickets")
            Button { withAnimation(.easeOut(duration: 0.15)) { model.showNewAgent.toggle(); model.showSettings = false; model.showTickets = false } } label: {
                Image(systemName: model.showNewAgent ? "xmark" : "plus")
                    .font(.board(size: 11, weight: .bold))
                    .foregroundStyle(model.showNewAgent ? Huddle.lime : .secondary)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(.primary.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .help(model.showNewAgent ? "Cancel" : "New agent")
            Button { withAnimation(.easeOut(duration: 0.15)) { model.showSettings.toggle(); model.showNewAgent = false; model.showTickets = false } } label: {
                Image(systemName: model.showSettings ? "xmark" : "gearshape")
                    .font(.board(size: 11, weight: .bold))
                    .foregroundStyle(model.showSettings ? Huddle.lime : .secondary)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(.primary.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .help(model.showSettings ? "Close settings" : "Settings")
            Button(action: close) {
                Image(systemName: "chevron.right")
                    .font(.board(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(.primary.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onHover { NSCursor.hover($0, .openHand) }
        .gesture(DragGesture(minimumDistance: 2)
            .onChanged { _ in move() }
            .onEnded { _ in moveFrom = nil })
    }

    private func statusPill(_ mood: Mood) -> some View {
        HStack(spacing: 5) {
            Circle().fill(mood.colors[1]).frame(width: 6, height: 6)
            Text(mood.label)
                .font(.board(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(mood == .waiting ? mood.colors[0] : .primary.opacity(0.75))
        }
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(Capsule().fill(mood == .waiting ? mood.colors[1].opacity(0.22) : .primary.opacity(0.08)))
        .fixedSize()
    }

    // Allow / Deny right on the card; "In terminal" hands it back to the terminal's own prompt.
    private func permissionBlock(_ card: Card, _ ask: PermissionAsk) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "lock.shield").foregroundStyle(Mood.waiting.colors[0])
                Text("Wants to use \(ask.tool)").font(.board(size: 12, weight: .bold))
            }
            Text(ask.detail)
                .font(.board(size: 12, design: .monospaced))
                .foregroundStyle(.primary.opacity(0.9))
                .lineLimit(3)
                .textSelection(.enabled)
                .padding(.horizontal, 8).padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.black.opacity(0.25)))
            HStack(spacing: 8) {
                Button { Board.answerPermission(card: card, decision: "allow") } label: {
                    Text("Allow").font(.board(size: 12, weight: .bold)).frame(minWidth: 54)
                }
                .buttonStyle(.borderedProminent).tint(Huddle.lime).foregroundStyle(.black)
                Button { Board.answerPermission(card: card, decision: "deny") } label: {
                    Text("Deny").font(.board(size: 12, weight: .semibold)).frame(minWidth: 54)
                }
                .buttonStyle(.bordered)
                Spacer()
                Button { Board.answerPermission(card: card, decision: "terminal"); Board.focusTerminal(tty: card.tty) } label: {
                    Text("In terminal").font(.board(size: 11.5))
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Mood.waiting.colors[1].opacity(0.14)))
        .padding(.top, 10)
    }

    // The main loop's subagents: a little bot each, lit while it runs; hover for what it does.
    private func subagentRow(_ subs: [SubAgent]) -> some View {
        let running = subs.filter { $0.status == "running" || $0.status == "pending" }.count
        return HStack(spacing: 4) {
            ForEach(subs, id: \.id) { sub in
                let live = sub.status == "running" || sub.status == "pending"
                Bot(mood: live ? .working : .idle, color: live ? Huddle.lime : .gray.opacity(0.6), width: 11)
                    .help("\(sub.title) — \(live ? sub.activity : sub.status)")
            }
            Text(running > 0 ? "\(running) of \(subs.count) subagents running" : "\(subs.count) subagent\(subs.count == 1 ? "" : "s") done")
                .font(.board(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.leading, 3)
        }
        .padding(.top, 4)
    }

    // Gray line: what it is doing now, else the request it was given.
    private func subtitle(_ card: Card, _ mood: Mood) -> String {
        if let ask = card.permission { return "Wants to run: \(ask.detail)" }
        if card.isWaiting { return card.questions?.first?.question ?? "Has a question for you" }
        if mood == .working, let a = card.activity, !a.isEmpty { return a }
        return card.task
    }

    // Bold line next to the lime count: the step in progress, else the state.
    private func stepText(_ card: Card, _ mood: Mood) -> String {
        if card.isWaiting { return "Needs you" }
        if card.answered { return card.idleSince.map { Board.answeredFor($0) } ?? "Answered" }
        if let step = card.step, !step.isEmpty { return step }
        if mood == .working { return "Working" }
        return card.idleSince.map { Board.idleFor($0) } ?? "Idle"
    }

    private func row(_ card: Card) -> some View {
        let mood = Mood(card.status)
        let tile = model.tiles[card.sessionId] ?? Huddle.tile(for: card.sessionId)
        let isOpen = model.expanded?.sessionId == card.sessionId
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            // Header row: same size open or closed, so nothing beside it moves.
            HStack(alignment: .center, spacing: 6) {
            Button { withAnimation(Self.expand) { model.toggle(card.sessionId) } } label: {
                HStack(alignment: .center, spacing: 12) {
                    TimelineView(.periodic(from: .now, by: 30)) { ctx in
                        Bot(mood: mood, color: tile, width: 30, vibe: card.vibe(at: ctx.date))
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(card.displayTitle)
                            .font(.board(size: 15, weight: .bold, design: .rounded))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Text(subtitle(card, mood))
                            .font(.board(size: 12.5, weight: .medium))
                            .foregroundStyle(.primary.opacity(0.55))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        HStack(spacing: 5) {
                            if let done = card.done, let total = card.total, total > 0 {
                                Text("\(done)/\(total)")
                                    .foregroundStyle(Huddle.lime)
                                    .monospacedDigit()
                            }
                            if card.answered {
                                // lime chip: the agent replied and the reply is ready to read
                                Label(stepText(card, mood), systemImage: "checkmark.bubble.fill")
                                    .labelStyle(.titleAndIcon)
                                    .foregroundStyle(Huddle.lime)
                                    .lineLimit(1)
                                    .padding(.horizontal, 7).padding(.vertical, 2)
                                    .background(Capsule().fill(Huddle.lime.opacity(0.14)))
                            } else {
                                Text(stepText(card, mood))
                                    .foregroundStyle(card.isWaiting ? Mood.waiting.colors[0] : .primary)
                                    .lineLimit(1)
                            }
                        }
                        .font(.board(size: 12, weight: .heavy, design: .rounded))
                        .padding(.top, 2)
                        HuddleBar(fraction: card.total.flatMap { $0 > 0 ? Double(card.done ?? 0) / Double($0) : nil },
                                  isWorking: mood == .working)
                            .padding(.top, 1)
                        if let subs = card.subagents, !subs.isEmpty { subagentRow(subs) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            VStack(alignment: .trailing, spacing: 6) {
                HStack(spacing: 2) {
                    // − takes the card off the board until the agent does something new
                    Button { withAnimation(Self.expand) { model.remove(card) } } label: {
                        Image(systemName: "minus.circle")
                            .font(.board(size: 13, weight: .semibold))
                            .foregroundStyle(.primary.opacity(0.6))
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Remove from the board")
                    // ↗ jumps to the Terminal tab this agent runs in
                    Button {
                        let problem = Board.focusTerminalProblem(tty: card.tty)
                        focusProblem = problem.map { (card.sessionId, $0) }
                        if problem != nil {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { if focusProblem?.id == card.sessionId { focusProblem = nil } }
                        }
                    } label: {
                        Image(systemName: "arrow.up.forward.square")
                            .font(.board(size: 13, weight: .semibold))
                            .foregroundStyle(.primary.opacity(card.tty == nil ? 0.25 : 0.6))
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(card.tty == nil)
                    .help(card.tty == nil ? "Restart this tab once to enable jumping to it" : "Show this tab in Terminal")
                }
                if let problem = focusProblem, problem.id == card.sessionId {
                    Text(problem.text)
                        .font(.board(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(Mood.waiting.colors[0])
                        .lineLimit(2)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 110, alignment: .trailing)
                }
                Text(Board.ago(card.lastActive))
                    .font(.board(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.primary.opacity(0.4))
            }
            }

            // the open card keeps its permission here; for the others it sits in the "needs you" strip
            if isOpen, let ask = card.permission { permissionBlock(card, ask) }
            if isOpen, let detail = model.expanded {
                VStack(alignment: .leading, spacing: 12) {
                    Divider().overlay(.white.opacity(0.08))
                    AgentDetail(model: detail, fillsHeight: boxHeight > 0)
                }
                .padding(.top, 12)
                .transition(.opacity)
            }
        }
        .frame(maxHeight: isOpen && boxHeight > 0 ? .infinity : nil, alignment: .top)
        .padding(12)
        .background(shape.fill(Huddle.card.opacity(isOpen ? 1.6 : 1)))
        .overlay(
            shape.strokeBorder(mood == .waiting ? mood.colors[1] : .white.opacity(0.05),
                               lineWidth: mood == .waiting ? 1.5 : 1)
        )
        .clipShape(shape)
    }
}

// The always-there tab on the right edge: a little arrow, with a red count when an agent needs you.
struct HandleView: View {
    @ObservedObject var model: SidebarModel
    let isOpen: Bool
    let onTap: () -> Void
    // drag it up or down the edge; the controller follows the mouse, saves on release
    let onDrag: () -> Void
    let onDragEnd: () -> Void

    var body: some View {
        let waiting = model.cards.filter(\.isWaiting).count
        let shape = UnevenRoundedRectangle(topLeadingRadius: 10, bottomLeadingRadius: 10,
                                           bottomTrailingRadius: 0, topTrailingRadius: 0, style: .continuous)
        VStack(spacing: 5) {
            Image(systemName: isOpen ? "chevron.right" : "chevron.left")
                .font(.board(size: 12, weight: .heavy))
                .foregroundStyle(.primary.opacity(0.85))
            if waiting > 0 {
                Text("\(waiting)")
                    .font(.board(size: 9, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 15, height: 15)
                    .background(Circle().fill(Color.red))
            }
        }
        .frame(width: 20, height: waiting > 0 ? 62 : 44)
        .background(BoardSurface(shape: shape))
        .overlay(shape.strokeBorder(waiting > 0 ? Mood.waiting.colors[1] : .white.opacity(0.12), lineWidth: 1))
        .environment(\.colorScheme, .dark)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { _ in onDrag() }
            .onEnded { _ in onDragEnd() })
    }
}

// Step one: a small tooltip pill at the top right with each agent's creature. Click it for the full card.
struct PeekView: View {
    @ObservedObject var model: SidebarModel
    let onTap: () -> Void

    var body: some View {
        let waiting = model.cards.filter(\.isWaiting).count
        HStack(spacing: 8) {
            if model.cards.isEmpty {
                Bot(mood: .idle, color: Huddle.tiles[0], width: 16)
                Text("no agents").font(.board(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
            } else {
                HStack(spacing: 3) {
                    ForEach(model.cards.prefix(6)) { Bot(mood: Mood($0.status), color: model.tiles[$0.sessionId] ?? Huddle.tile(for: $0.sessionId), width: 16, vibe: $0.vibe()) }
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(model.cards.count) agent\(model.cards.count == 1 ? "" : "s")")
                        .font(.board(size: 11, weight: .heavy, design: .rounded))
                    Text(waiting > 0 ? "\(waiting) need\(waiting == 1 ? "s" : "") you" : "all good")
                        .font(.board(size: 9.5, weight: .bold, design: .rounded))
                        .foregroundStyle(waiting > 0 ? Mood.waiting.colors[1] : .secondary)
                }
            }
            Image(systemName: "chevron.down")
                .font(.board(size: 9, weight: .heavy))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(BoardSurface(shape: Capsule()))
        .overlay(Capsule().strokeBorder(waiting > 0 ? Mood.waiting.colors[1] : .white.opacity(0.1), lineWidth: 1))
        .environment(\.colorScheme, .dark)
        .fixedSize()
        .contentShape(Capsule())
        .onTapGesture(perform: onTap)
    }
}

final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class SidebarController {
    enum Stage { case closed, peek, open }

    let model = SidebarModel()
    private let handle: BoardPanel
    private let handleHost: FirstClickHostingView<AnyView>
    private var panel: BoardPanel?
    private var host: NSView?
    private(set) var stage: Stage = .closed
    private var timer: Timer?
    private var cardHeight: CGFloat = 0

    private var screen: NSRect { (NSScreen.screens.first ?? NSScreen.main)?.visibleFrame ?? .zero }

    init() {
        handle = BoardPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        handleHost = FirstClickHostingView(rootView: AnyView(EmptyView()))
        style(handle)
        handle.collectionBehavior.insert(.stationary)
        handle.contentView = handleHost
        renderHandle()
        handle.orderFrontRegardless()
        model.notifier.isWatching = { [weak self] in self?.stage == .open && NSApp.isActive }
        var ticks = 0
        timer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            self?.placeHandle()
            self?.fit()
            self?.passClicksOutsideCard()
            // every ~3s while open: tell the agents the board is open (permission requests come here then)
            ticks += 1
            if ticks % 20 == 0 { Board.markBoardOpen(self?.stage == .open) }
        }
    }

    private func style(_ panel: NSPanel) {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    // Arrow: closed -> tooltip; tooltip or card -> closed.
    @objc private func handleClicked() { stage == .closed ? open() : close() }
    @objc private func peekClicked() { open() }

    private func renderHandle() {
        handleHost.rootView = AnyView(HandleView(model: model, isOpen: stage != .closed,
                                                 onTap: { [weak self] in self?.handleClicked() },
                                                 onDrag: { [weak self] in self?.dragHandle() },
                                                 onDragEnd: { [weak self] in self?.saveHandleTop() }))
        placeHandle()
        if stage == .closed { handle.orderFrontRegardless() } else { handle.orderOut(nil) }
    }

    // Distance from the top of the screen to the arrow; dragged by the user, kept across launches.
    private var handleTop: CGFloat = (UserDefaults.standard.object(forKey: "handleTop") as? Double).map { CGFloat($0) } ?? 14

    private func placeHandle() {
        let size = handleHost.fittingSize
        let top = min(max(handleTop, 0), max(screen.height - size.height, 0))
        let frame = NSRect(x: screen.maxX - size.width, y: screen.maxY - size.height - top,
                           width: size.width, height: size.height)
        if frame != handle.frame { handle.setFrame(frame, display: true) }
    }

    // The arrow's middle follows the mouse; the screen-wide position avoids the jitter of a
    // window-local drag while the window itself moves.
    private func dragHandle() {
        let size = handleHost.fittingSize
        handleTop = screen.maxY - NSEvent.mouseLocation.y - size.height / 2
        placeHandle()
    }

    private func saveHandleTop() {
        let size = handleHost.fittingSize
        handleTop = min(max(handleTop, 0), max(screen.height - size.height, 0))
        UserDefaults.standard.set(Double(handleTop), forKey: "handleTop")
    }

    // Tooltip and card both hang from the card's top-right corner (Placement).
    private func corner(_ size: NSSize) -> NSRect {
        NSRect(x: Placement.right - size.width, y: Placement.top - size.height, width: size.width, height: size.height)
    }

    private func fit() {
        guard let panel, let host, stage == .peek else { return }
        let target = corner(host.fittingSize)
        if target != panel.frame { panel.setFrame(target, display: true) }
    }

    private func present(_ view: NSView, key: Bool, size: NSSize? = nil) {
        panel?.orderOut(nil)
        let next = BoardPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        style(next)
        next.contentView = view
        let target = corner(size ?? view.fittingSize)
        var start = target
        start.origin.y += 10
        next.setFrame(start, display: false)
        next.alphaValue = 0
        panel = next
        host = view
        if key {
            NSApp.activate(ignoringOtherApps: true)
            next.makeKeyAndOrderFront(nil)
        } else {
            next.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            next.animator().setFrame(target, display: true)
            next.animator().alphaValue = 1
        }
        renderHandle()
    }

    // The card window never moves or resizes while open: it is full height, the card is pinned to its top,
    // and only its shadow is redrawn when the card grows or shrinks.
    private func cardHeightChanged(_ height: CGFloat) {
        guard height > 0, height != cardHeight else { return }
        cardHeight = height
        panel?.invalidateShadow()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.panel?.invalidateShadow() }
    }

    // The header was dragged: follow it, the window still reaching down to the bottom of the screen.
    private func moved() {
        guard let panel, stage == .open else { return }
        let target = corner(NSSize(width: panel.frame.width, height: Placement.room))
        if target != panel.frame { panel.setFrame(target, display: true) }
        panel.invalidateShadow()
    }

    private func widthChanged(_ width: CGFloat) {
        guard let panel, stage == .open else { return }
        let target = corner(NSSize(width: width, height: panel.frame.height))
        if target != panel.frame { panel.setFrame(target, display: true) }
        panel.invalidateShadow()
    }

    // Clicks on the empty part of the tall window go to whatever is behind it.
    private func passClicksOutsideCard() {
        guard stage == .open, let panel else { return }
        let card = NSRect(x: panel.frame.minX, y: panel.frame.maxY - cardHeight,
                          width: panel.frame.width, height: cardHeight)
        let outside = !NSMouseInRect(NSEvent.mouseLocation, card, false)
        if panel.ignoresMouseEvents != outside { panel.ignoresMouseEvents = outside }
    }

    func toggle() { stage == .closed ? open() : close() }

    func peek() {
        stage = .peek
        let view = FirstClickHostingView(rootView: AnyView(PeekView(model: model, onTap: { [weak self] in self?.peekClicked() })))
        present(view, key: false)
    }

    func open(sessionId: String? = nil) {
        if let sessionId { model.open(sessionId) }
        if stage == .open { NSApp.activate(ignoringOtherApps: true); panel?.makeKey(); panel?.focusComposer(); return }
        stage = .open
        Board.markBoardOpen(true)
        let view = NSHostingView(rootView: SidebarView(model: model, close: { [weak self] in self?.close() },
                                                       onHeight: { [weak self] in self?.cardHeightChanged($0) },
                                                       onMove: { [weak self] in self?.moved() },
                                                       onWidth: { [weak self] in self?.widthChanged($0) }))
        view.sizingOptions = []
        cardHeight = 0
        present(view, key: true, size: NSSize(width: SidebarView.width, height: Placement.room))
    }

    func close() {
        Board.markBoardOpen(false)
        guard let old = panel else { stage = .closed; renderHandle(); return }
        stage = .closed
        panel = nil
        host = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            old.animator().alphaValue = 0
        }, completionHandler: { old.orderOut(nil) })
        renderHandle()
    }
}

// The bottom-left resize handle: a big target with macOS-style diagonal ridges that light up on hover.
struct CornerGrip: View {
    let isActive: Bool
    @State private var isHovering = false

    var body: some View {
        let lit = isHovering || isActive
        ZStack(alignment: .bottomLeading) {
            Color.clear
            Canvas { ctx, size in
                // three ridges from the corner outward, like a window's resize corner
                for (i, inset) in [3.0, 7.5, 12.0].enumerated() {
                    var line = Path()
                    line.move(to: CGPoint(x: 4, y: size.height - inset - 4))
                    line.addLine(to: CGPoint(x: inset + 4, y: size.height - 4))
                    ctx.stroke(line, with: .color(.white.opacity(lit ? 0.9 : 0.45 - Double(i) * 0.08)),
                               style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                }
            }
            .frame(width: 20, height: 20)
            .padding(3)
            .background(Circle().fill(.white.opacity(lit ? 0.12 : 0)).frame(width: 26, height: 26).offset(x: -1, y: 1))
        }
        .frame(width: 28, height: 28)
        .contentShape(Rectangle())
        .onHover { inside in
            isHovering = inside
            NSCursor.hover(inside, .diagonalResize)
        }
        .animation(.easeOut(duration: 0.12), value: lit)
    }
}

extension NSCursor {
    // Push on enter, pop on leave, so the cursor never sticks.
    static func hover(_ inside: Bool, _ cursor: NSCursor) {
        if inside { cursor.push() } else { NSCursor.pop() }
    }

    // macOS 14 has no public diagonal resize cursor: draw ↙↗ in black with a white outline.
    static let diagonalResize: NSCursor = {
        let size = NSSize(width: 22, height: 22)
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .bold)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let symbol = NSImage(systemSymbolName: "arrow.down.left.and.arrow.up.right", accessibilityDescription: nil)?
                .withSymbolConfiguration(config) else { return false }
            let box = NSRect(x: (rect.width - symbol.size.width) / 2, y: (rect.height - symbol.size.height) / 2,
                             width: symbol.size.width, height: symbol.size.height)
            for (color, offsets) in [(NSColor.white, [(-1.0, 0.0), (1, 0), (0, -1), (0, 1)]), (NSColor.black, [(0.0, 0.0)])] {
                let tinted = symbol.copy() as! NSImage
                tinted.lockFocus()
                color.set()
                NSRect(origin: .zero, size: tinted.size).fill(using: .sourceAtop)
                tinted.unlockFocus()
                for (dx, dy) in offsets { tinted.draw(in: box.offsetBy(dx: dx, dy: dy)) }
            }
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 11, y: 11))
    }()
}
