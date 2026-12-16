import SwiftUI

// The open part of a card: its question (if it asked one), the conversation, and the ask box.
struct AgentDetail: View {
    @ObservedObject var model: AgentModel
    // inside a box with a set height: the conversation takes whatever room is left
    var fillsHeight = false
    @FocusState private var focused: Bool
    // set by the corner grip; shared with SidebarView
    @AppStorage("transcriptHeight") private var transcriptHeight: Double = 340

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let card = model.card {
                if !model.questions.isEmpty { questions }
                if !model.shownRows.isEmpty {
                    Conversation(rows: model.shownRows, height: fillsHeight ? nil : transcriptHeight, sentTick: model.sentTick)
                } else if let reply = card.lastReply, !reply.isEmpty, model.questions.isEmpty {
                    // a tab that has not mirrored its conversation yet: its last reply, gone 3 minutes after it was read
                    TimelineView(.periodic(from: .now, by: 10)) { ctx in
                        if !Board.replyExpired(card.sessionId, reply, now: ctx.date) {
                            lastReply(reply).onAppear { Board.markSeen(card.sessionId, reply) }
                        }
                    }
                }
                Composer(model: model, card: card, focused: $focused)
            }
        }
        .frame(maxHeight: fillsHeight ? .infinity : nil, alignment: .top)
        .onAppear { DispatchQueue.main.async { focused = true } }
    }

    private var questions: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(model.questions.enumerated()), id: \.offset) { index, q in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        if !q.header.isEmpty {
                            Text(q.header.uppercased())
                                .font(.board(size: 9, weight: .heavy, design: .rounded))
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Capsule().fill(Mood.waiting.colors[1].opacity(0.25)))
                        }
                        if q.multiSelect {
                            Text("pick any").font(.board(size: 9)).foregroundStyle(.secondary)
                        }
                    }
                    Text(q.question).font(.board(size: 13.5, weight: .semibold))
                    ForEach(q.options, id: \.label) { opt in
                        option(index: index, opt: opt, isOn: (model.picks[index] ?? []).contains(opt.label))
                    }
                }
            }
            if model.needsSendButton {
                Button { model.sendAnswers() } label: {
                    Text("Send answers")
                        .font(.board(size: 12, weight: .bold, design: .rounded))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(Mood.waiting.colors[1])
                .disabled(!model.allPicked)
            }
        }
    }

    private func option(index: Int, opt: Option, isOn: Bool) -> some View {
        Button { model.pick(index, opt.label) } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: isOn ? "largecircle.fill.circle" : "circle")
                    .font(.board(size: 12))
                    .foregroundStyle(isOn ? Mood.waiting.colors[1] : .secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(opt.label).font(.board(size: 13, weight: .medium))
                    if let d = opt.description, !d.isEmpty {
                        Text(d).font(.board(size: 11.5)).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isOn ? Mood.waiting.colors[1].opacity(0.18) : .primary.opacity(0.05))
            )
        }
        .buttonStyle(.plain)
    }

    private func lastReply(_ reply: String) -> some View {
        let body = RichText(text: reply)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
        // short replies sit at their own height; long ones scroll inside the conversation's height
        return ViewThatFits(in: .vertical) {
            body
            ScrollView { body }.frame(height: transcriptHeight)
        }
        .frame(maxHeight: transcriptHeight)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.black.opacity(0.18)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.05)))
    }
}
