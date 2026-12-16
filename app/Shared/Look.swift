import SwiftUI

enum Mood {
    case working, idle, waiting

    init(_ status: String) {
        switch status {
        case "waiting": self = .waiting
        case "working": self = .working
        default: self = .idle
        }
    }

    var colors: [Color] {
        switch self {
        case .working: return [Color(red: 0.42, green: 0.86, blue: 0.62), Color(red: 0.20, green: 0.66, blue: 0.56)]
        case .idle: return [Color(red: 0.70, green: 0.72, blue: 0.82), Color(red: 0.50, green: 0.52, blue: 0.64)]
        case .waiting: return [Color(red: 1.00, green: 0.80, blue: 0.36), Color(red: 1.00, green: 0.55, blue: 0.30)]
        }
    }

    var face: String {
        switch self {
        case .working: return "•ᴗ•"
        case .idle: return "-‿-"
        case .waiting: return "°o°"
        }
    }

    var badge: String {
        switch self {
        case .working: return "⌨︎"
        case .idle: return "z"
        case .waiting: return "?"
        }
    }

    var label: String {
        switch self {
        case .working: return "working"
        case .idle: return "idle"
        case .waiting: return "needs you"
        }
    }
}

// The old round creature; the widget extension still draws it. The board itself uses Bot.
struct Creature: View {
    let mood: Mood
    var size: CGFloat = 34
    var tint: [Color]? = nil

    var body: some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: size * 0.42, style: .continuous)
                .fill(LinearGradient(colors: tint ?? mood.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: size, height: size * 0.9)
                .overlay(
                    Text(mood.face)
                        .font(.system(size: size * 0.30, weight: .heavy, design: .rounded))
                        .foregroundStyle(.black.opacity(0.75))
                )
                .shadow(color: (tint ?? mood.colors)[1].opacity(0.45), radius: 4, y: 2)
            Text(mood.badge)
                .font(.system(size: size * 0.26, weight: .black, design: .rounded))
                .foregroundStyle(mood == .waiting ? .white : .primary.opacity(0.7))
                .frame(width: size * 0.42, height: size * 0.42)
                .background(Circle().fill(mood == .waiting ? Color.red : Color.primary.opacity(0.12)))
                .offset(x: size * 0.16, y: -size * 0.14)
        }
        .frame(width: size + 6, height: size)
    }
}

// Agent Huddle look: flat bot tiles, a lime accent for progress.
enum Huddle {
    // the accent (lime unless changed in Settings)
    static var lime: Color { Prefs.accent }
    static let card = Color.white.opacity(0.05)
    // the bots' colours come from the Settings theme
    static var tiles: [Color] { Prefs.theme.tiles }

    static func tile(for sessionId: String) -> Color { tiles[preferred(sessionId)] }

    private static func preferred(_ sessionId: String) -> Int {
        var hash: UInt32 = 2_166_136_261
        for byte in sessionId.utf8 { hash = (hash ^ UInt32(byte)) &* 16_777_619 }
        return Int(hash % UInt32(tiles.count))
    }

    // One colour per card on screen: each keeps its hashed colour unless another card already holds it,
    // then takes the next free one. Decided in session-id order, so it only changes when the set of cards does.
    static func tiles(for ids: [String]) -> [String: Color] {
        var taken = Set<Int>()
        var out: [String: Color] = [:]
        for id in ids.sorted() {
            var i = preferred(id)
            for step in 0..<tiles.count where !taken.contains((i + step) % tiles.count) {
                i = (i + step) % tiles.count
                break
            }
            taken.insert(i)
            out[id] = tiles[i]
        }
        return out
    }
}

// How the bot feels on top of its mood, from how long it has sat there and how far it got.
enum Vibe {
    case plain
    case sleepy     // idle for 10+ minutes
    case proud      // idle with every task ticked off
    case impatient  // waiting on you for 2+ minutes
}

extension Card {
    func vibe(at now: Date = Date()) -> Vibe {
        let nowMs = now.timeIntervalSince1970 * 1000
        switch Mood(status) {
        case .waiting:
            return nowMs - lastActive > 120_000 ? .impatient : .plain
        case .idle:
            if answered { return .proud }
            if let since = idleSince, nowMs - since > 600_000 { return .sleepy }
            if let done, let total, total > 0, done >= total { return .proud }
            return .plain
        case .working:
            return .plain
        }
    }
}

// A curve from the top corners down through the bottom middle.
struct Smile: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.midX, y: rect.maxY * 2))
        return path
    }
}

// A tall flat bot: two eyes and a mouth on a rounded block, with a darker foot.
struct Bot: View {
    let mood: Mood
    let color: Color
    var width: CGFloat = 30
    var vibe: Vibe = .plain

    var body: some View {
        let h = width * 1.3
        let ink = Color.black.opacity(0.78)
        TimelineView(.animation(paused: vibe != .sleepy && vibe != .impatient)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            ZStack {
                RoundedRectangle(cornerRadius: width * 0.18, style: .continuous).fill(color)
                VStack(spacing: 0) {
                    Spacer()
                    Rectangle().fill(.black.opacity(0.22)).frame(height: h * 0.16)
                }
                .clipShape(RoundedRectangle(cornerRadius: width * 0.18, style: .continuous))
                VStack(spacing: h * 0.12) {
                    HStack(spacing: width * 0.26) { eye(ink); eye(ink) }
                    mouth(ink)
                }
                .offset(y: -h * 0.06)
            }
            .frame(width: width, height: h)
            .saturation(vibe == .sleepy ? 0.45 : 1)
            // impatient: a short hop every two seconds
            .offset(y: vibe == .impatient ? -abs(sin(min(t.truncatingRemainder(dividingBy: 2), 0.4) / 0.4 * .pi)) * width * 0.12 : 0)
            .overlay(alignment: .topTrailing) {
                if mood == .waiting {
                    Circle().fill(Color.red).frame(width: 9, height: 9)
                        .overlay(Circle().strokeBorder(.black.opacity(0.4), lineWidth: 1))
                        .offset(x: 3, y: -3)
                } else if vibe == .sleepy {
                    // a "z" drifting up and fading, once every three seconds
                    let p = t.truncatingRemainder(dividingBy: 3) / 3
                    Text("z")
                        .font(.system(size: max(7, width * 0.32), weight: .heavy, design: .rounded))
                        .foregroundStyle(.white.opacity(0.85 * (1 - p)))
                        .offset(x: width * 0.12 + width * 0.1 * p, y: -width * 0.1 - width * 0.3 * p)
                }
            }
        }
    }

    @ViewBuilder private func eye(_ ink: Color) -> some View {
        switch (mood, vibe) {
        case (_, .proud):
            // happy eyes: a little upward arc
            Circle().trim(from: 0.5, to: 1).stroke(ink, style: StrokeStyle(lineWidth: width * 0.06, lineCap: .round))
                .frame(width: width * 0.2, height: width * 0.2)
                .offset(y: width * 0.05)
        case (_, .sleepy): Capsule().fill(ink.opacity(0.7)).frame(width: width * 0.2, height: width * 0.04)
        case (.working, _): Capsule().fill(ink).frame(width: width * 0.1, height: width * 0.22)
        case (.idle, _): Capsule().fill(ink).frame(width: width * 0.2, height: width * 0.07)
        case (.waiting, _): Circle().fill(ink).frame(width: width * 0.18, height: width * 0.18)
        }
    }

    @ViewBuilder private func mouth(_ ink: Color) -> some View {
        if vibe == .proud {
            Smile().stroke(ink, style: StrokeStyle(lineWidth: width * 0.06, lineCap: .round))
                .frame(width: width * 0.32, height: width * 0.1)
        } else {
            Capsule().fill(ink).frame(width: mood == .waiting ? width * 0.14 : width * 0.3, height: width * 0.07)
        }
    }
}

// Lime progress: a fill when done/total is known, a sliding segment while working without one.
struct HuddleBar: View {
    let fraction: Double?
    let isWorking: Bool

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.1))
                if let fraction {
                    Capsule().fill(Huddle.lime).frame(width: max(4, geo.size.width * min(1, max(0, fraction))))
                        .animation(.easeInOut(duration: 0.6), value: fraction)
                } else if isWorking {
                    // Fixed segment size and constant speed (pt/s), so a wide board is not a fast,
                    // flashing sweep. Soft faded edges instead of a hard-edged bright block.
                    TimelineView(.animation) { ctx in
                        let seg: CGFloat = 90
                        let speed: Double = 70
                        let travel = Double(geo.size.width + seg)
                        let x = (ctx.date.timeIntervalSinceReferenceDate * speed)
                            .truncatingRemainder(dividingBy: travel)
                        Capsule()
                            .fill(LinearGradient(colors: [Huddle.lime.opacity(0), Huddle.lime.opacity(0.75), Huddle.lime.opacity(0)],
                                                 startPoint: .leading, endPoint: .trailing))
                            .frame(width: seg)
                            .offset(x: -seg + CGFloat(x))
                    }
                    .clipShape(Capsule())
                }
            }
        }
        .frame(height: 4)
    }
}

// The board's settings (⚙ in its header), kept in UserDefaults so every view reads the same values.
enum Prefs {
    static let defaults = UserDefaults.standard

    static let accents: [(name: String, color: Color)] = [
        ("Lime", Color(red: 0.83, green: 0.88, blue: 0.34)),
        ("Blue", Color(red: 0.42, green: 0.62, blue: 1.00)),
        ("Pink", Color(red: 0.98, green: 0.52, blue: 0.72)),
        ("Orange", Color(red: 1.00, green: 0.68, blue: 0.30)),
        ("Purple", Color(red: 0.72, green: 0.60, blue: 1.00)),
        ("Mint", Color(red: 0.45, green: 0.90, blue: 0.70)),
        ("Teal", Color(red: 0.30, green: 0.85, blue: 0.85)),
        ("Coral", Color(red: 1.00, green: 0.50, blue: 0.42)),
        ("Gold", Color(red: 1.00, green: 0.82, blue: 0.36)),
        ("Silver", Color(red: 0.86, green: 0.88, blue: 0.92)),
    ]

    // A theme sets the board's background tint, its accent and the bots' colours in one go.
    struct Theme {
        let name: String
        let background: Color   // the solid fill, and the tint laid over the frosted glass
        let accent: String      // one of `accents`
        let tiles: [Color]
    }

    private static func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r, green: g, blue: b) }

    static let themes: [Theme] = [
        Theme(name: "Huddle", background: rgb(0.105, 0.11, 0.125), accent: "Lime", tiles: [
            rgb(0.36, 0.55, 0.94), rgb(0.96, 0.56, 0.69), rgb(1.00, 0.72, 0.30),
            rgb(0.70, 0.62, 0.86), rgb(0.51, 0.78, 0.52), rgb(0.30, 0.82, 0.88)]),
        Theme(name: "Midnight", background: rgb(0.06, 0.08, 0.17), accent: "Blue", tiles: [
            rgb(0.40, 0.58, 1.00), rgb(0.55, 0.45, 0.95), rgb(0.30, 0.78, 0.95),
            rgb(0.85, 0.55, 0.95), rgb(0.45, 0.85, 0.80), rgb(0.95, 0.75, 0.45)]),
        Theme(name: "Forest", background: rgb(0.06, 0.12, 0.09), accent: "Mint", tiles: [
            rgb(0.45, 0.80, 0.50), rgb(0.80, 0.85, 0.45), rgb(0.35, 0.70, 0.65),
            rgb(0.90, 0.70, 0.40), rgb(0.60, 0.75, 0.90), rgb(0.85, 0.55, 0.50)]),
        Theme(name: "Ember", background: rgb(0.15, 0.08, 0.06), accent: "Orange", tiles: [
            rgb(1.00, 0.60, 0.30), rgb(0.95, 0.42, 0.40), rgb(1.00, 0.80, 0.40),
            rgb(0.85, 0.50, 0.65), rgb(0.70, 0.75, 0.45), rgb(0.55, 0.70, 0.90)]),
        Theme(name: "Sakura", background: rgb(0.15, 0.07, 0.12), accent: "Pink", tiles: [
            rgb(0.98, 0.60, 0.75), rgb(0.85, 0.55, 0.95), rgb(1.00, 0.75, 0.70),
            rgb(0.60, 0.70, 1.00), rgb(0.95, 0.85, 0.55), rgb(0.55, 0.85, 0.80)]),
        Theme(name: "Grape", background: rgb(0.10, 0.07, 0.17), accent: "Purple", tiles: [
            rgb(0.72, 0.58, 1.00), rgb(0.95, 0.55, 0.80), rgb(0.45, 0.65, 1.00),
            rgb(0.55, 0.90, 0.80), rgb(1.00, 0.75, 0.45), rgb(0.85, 0.85, 0.50)]),
        Theme(name: "Ocean", background: rgb(0.04, 0.12, 0.15), accent: "Teal", tiles: [
            rgb(0.30, 0.82, 0.88), rgb(0.35, 0.60, 0.95), rgb(0.55, 0.90, 0.70),
            rgb(1.00, 0.55, 0.45), rgb(0.80, 0.70, 0.95), rgb(1.00, 0.85, 0.50)]),
        Theme(name: "Sunset", background: rgb(0.14, 0.07, 0.10), accent: "Coral", tiles: [
            rgb(1.00, 0.50, 0.42), rgb(1.00, 0.75, 0.35), rgb(0.90, 0.45, 0.70),
            rgb(0.65, 0.50, 0.95), rgb(0.40, 0.75, 0.95), rgb(0.60, 0.85, 0.55)]),
        Theme(name: "Espresso", background: rgb(0.12, 0.09, 0.07), accent: "Gold", tiles: [
            rgb(0.95, 0.78, 0.45), rgb(0.80, 0.60, 0.45), rgb(0.65, 0.78, 0.55),
            rgb(0.90, 0.55, 0.45), rgb(0.60, 0.70, 0.85), rgb(0.85, 0.70, 0.80)]),
        Theme(name: "Graphite", background: rgb(0.09, 0.09, 0.09), accent: "Silver", tiles: [
            rgb(0.80, 0.82, 0.86), rgb(0.62, 0.65, 0.70), rgb(0.95, 0.95, 0.95),
            rgb(0.50, 0.55, 0.62), rgb(0.72, 0.74, 0.78), rgb(0.88, 0.88, 0.85)]),
    ]

    static var theme: Theme { themes.first { $0.name == defaults.string(forKey: "theme") } ?? themes[0] }

    static var fontScale: Double { let v = defaults.double(forKey: "fontScale"); return v > 0 ? v : 1 }
    // "system", "rounded", "serif", "mono", or an installed font family's name
    static var fontFamily: String { defaults.string(forKey: "fontFamily") ?? "system" }
    static var accent: Color { accents.first { $0.name == defaults.string(forKey: "accent") }?.color ?? accents[0].color }
    static var solidBackground: Bool { defaults.bool(forKey: "solidBackground") }
    static var backgroundOpacity: Double { let v = defaults.double(forKey: "backgroundOpacity"); return v > 0 ? v : 0.92 }
    static var maxAgents: Int { let v = defaults.integer(forKey: "maxAgents"); return v > 0 ? v : 4 }
    static var stepsExpanded: Bool { defaults.bool(forKey: "stepsExpanded") }
    static var autoScroll: Bool { defaults.object(forKey: "autoScroll") as? Bool ?? true }
    // hide agents idle longer than this many minutes; 0 = never (off unless switched on in Settings)
    static var hideIdleAfter: Double {
        guard defaults.bool(forKey: "hideIdleEnabled") else { return 0 }
        let v = defaults.integer(forKey: "hideIdleMinutes")
        return Double(v > 0 ? v : 30)
    }
    // send permission requests to the board while it is open (else they always go to the terminal)
    static var permissionsOnBoard: Bool { defaults.object(forKey: "permissionsOnBoard") as? Bool ?? true }
    static var notifyNeedsYou: Bool { defaults.object(forKey: "notifyNeedsYou") as? Bool ?? true }
    static var notifyFinished: Bool { defaults.object(forKey: "notifyFinished") as? Bool ?? true }
    // a turn must have run at least this long for "finished" to notify
    static var notifyFinishedAfter: Double { let v = defaults.double(forKey: "notifyFinishedAfter"); return v > 0 ? v : 60 }
    static var replyMinutes: Double { let v = defaults.double(forKey: "replyMinutes"); return v > 0 ? v : 3 }
}

extension Font {
    // Every text on the board: the Settings size and font. Monospaced text (commands, tool steps) stays monospaced.
    static func board(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        let scaled = size * CGFloat(Prefs.fontScale)
        if design == .monospaced { return .system(size: scaled, weight: weight, design: .monospaced) }
        switch Prefs.fontFamily {
        case "system": return .system(size: scaled, weight: weight, design: design)
        case "rounded": return .system(size: scaled, weight: weight, design: .rounded)
        case "serif": return .system(size: scaled, weight: weight, design: .serif)
        case "mono": return .system(size: scaled, weight: weight, design: .monospaced)
        default: return .custom(Prefs.fontFamily, size: scaled).weight(weight)
        }
    }
}
