import SwiftUI
import WidgetKit

struct BoardEntry: TimelineEntry {
    let date: Date
    let cards: [Card]
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> BoardEntry {
        BoardEntry(date: Date(), cards: Sample.cards)
    }

    func getSnapshot(in context: Context, completion: @escaping (BoardEntry) -> Void) {
        let cards = Board.loadCards()
        completion(BoardEntry(date: Date(), cards: cards.isEmpty ? Sample.cards : cards))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BoardEntry>) -> Void) {
        // The companion app reloads on every file change; this is only the fallback.
        let entry = BoardEntry(date: Date(), cards: Board.loadCards())
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(60))))
    }
}

// A card opens the companion app's popup for that tab (agentboard://open?id=...).
struct CardRow: View {
    let card: Card
    let date: Date
    var compact = false

    var body: some View {
        let mood = Mood(card.status)
        Link(destination: Board.openURL(card.sessionId)) {
            HStack(spacing: 10) {
                Creature(mood: mood, size: compact ? 28 : 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(card.title)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                    Text(card.task)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(compact ? 1 : 2)
                    Text("\(mood.label) · \(Board.ago(card.lastActive, now: date))")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundStyle(mood.colors[1])
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, compact ? 5 : 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.primary.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(mood == .waiting ? mood.colors[1] : .primary.opacity(0.08),
                                          lineWidth: mood == .waiting ? 1.5 : 1)
                    )
            )
        }
    }
}

struct Header: View {
    let cards: [Card]

    var body: some View {
        let waiting = cards.filter(\.isWaiting).count
        HStack {
            Text("Agents")
                .font(.system(size: 13, weight: .heavy, design: .rounded))
            Text("\(cards.count)")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(Capsule().fill(.primary.opacity(0.1)))
            Spacer()
            if waiting > 0 {
                Text("\(waiting) need you")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(Mood.waiting.colors[1]))
            }
        }
    }
}

struct BoardView: View {
    @Environment(\.widgetFamily) var family
    let entry: BoardEntry

    var body: some View {
        let cards = entry.cards
        VStack(alignment: .leading, spacing: 6) {
            Header(cards: cards)
            if cards.isEmpty {
                Spacer()
                HStack { Spacer(); Creature(mood: .idle, size: 40); Spacer() }
                Text("no Claude tabs open")
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                Spacer()
            } else if family == .systemExtraLarge {
                let columns = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]
                LazyVGrid(columns: columns, spacing: 5) {
                    ForEach(cards.prefix(10)) { CardRow(card: $0, date: entry.date) }
                }
                more(cards, limit: 10)
                Spacer(minLength: 0)
            } else {
                let limit = family == .systemMedium ? 2 : 5
                VStack(spacing: 5) {
                    ForEach(cards.prefix(limit)) { CardRow(card: $0, date: entry.date, compact: family == .systemMedium) }
                    more(cards, limit: limit)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    @ViewBuilder
    func more(_ cards: [Card], limit: Int) -> some View {
        if cards.count > limit {
            Text("+\(cards.count - limit) more")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        }
    }
}

@main
struct AgentBoardWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "AgentBoard", provider: Provider()) { entry in
            BoardView(entry: entry)
                .containerBackground(for: .widget) {
                    LinearGradient(
                        colors: [Color(red: 0.13, green: 0.12, blue: 0.20), Color(red: 0.07, green: 0.08, blue: 0.12)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    )
                }
                .environment(\.colorScheme, .dark)
        }
        .configurationDisplayName("Agent Board")
        .description("Your open Claude tabs. Click one to talk to it.")
        .supportedFamilies([.systemMedium, .systemLarge, .systemExtraLarge])
    }
}

enum Sample {
    static let cards: [Card] = {
        let now = Date().timeIntervalSince1970 * 1000
        return [
            Card(sessionId: "a", title: "xtobox · feature/SW-10400", task: "fix the rossmann recall flow",
                 status: "waiting", lastActive: now - 60_000, toolUseId: "t",
                 questions: [Question(question: "Which approach?", header: "Approach",
                                      options: [Option(label: "Minimal", description: nil),
                                                Option(label: "Refactor", description: nil)],
                                      multiSelect: false)], lastReply: nil),
            Card(sessionId: "b", title: "locker-twin · main", task: "add door animation",
                 status: "working", lastActive: now - 120_000, toolUseId: nil, questions: nil, lastReply: nil),
            Card(sessionId: "c", title: "xtobox · preview", task: "review PR 4625",
                 status: "idle", lastActive: now - 900_000, toolUseId: nil, questions: nil, lastReply: nil),
        ]
    }()
}
