import AppKit
import SwiftUI
import UniformTypeIdentifiers

// The ask box: type a message or a /command (Tab completes, ↑↓ pick), drop files or images on it.
struct Composer: View {
    @ObservedObject var model: AgentModel
    let card: Card
    var focused: FocusState<Bool>.Binding
    @State private var dropHover = false
    @State private var textHeight: CGFloat = 26
    // a height the person dragged the box to (0 = follow the text); remembered between launches
    @AppStorage("composerHeight") private var dragHeight = 0.0
    @State private var dragFrom: CGFloat?

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if !model.suggestions.isEmpty { suggestions }
            if !model.attachments.isEmpty { attachments }
            field
            if let flash = model.flash {
                Text(flash)
                    .font(.board(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(Huddle.lime)
            }
        }
    }

    private static let maxTextHeight: CGFloat = 160

    // dragged: that height; otherwise grow with the text up to maxTextHeight, then scroll
    private var boxHeight: CGFloat {
        dragHeight > 0 ? CGFloat(dragHeight) : min(max(textHeight, 26), Self.maxTextHeight)
    }

    // Drag the box's top edge up to make it taller, down to shrink it; double-click to follow the text again.
    private var resizeGrip: some View {
        Color.clear.frame(height: 8).contentShape(Rectangle())
            .onHover { NSCursor.hover($0, .resizeUpDown) }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { drag in
                    let from = dragFrom ?? boxHeight
                    if dragFrom == nil { dragFrom = from }
                    dragHeight = Double(min(600, max(26, from - drag.translation.height)))
                }
                .onEnded { _ in dragFrom = nil })
            .onTapGesture(count: 2) { dragHeight = 0 }
            .help("Drag to resize · double-click to fit the text")
    }

    private var canSend: Bool { !model.draft.trimmingCharacters(in: .whitespaces).isEmpty || !model.attachments.isEmpty }

    private var field: some View {
        HStack(alignment: .bottom, spacing: 8) {
            // native text view: grows with the text up to maxTextHeight, then scrolls
            ComposerTextView(text: $model.draft, height: $textHeight,
                             onSubmit: {
                                 // Enter on a half-typed command runs the highlighted one, as the terminal does
                                 if !model.suggestions.isEmpty { model.complete() }
                                 model.submitDraft()
                             },
                             onTab: { handled { model.complete() } },
                             onArrow: { by in
                                 if !model.suggestions.isEmpty { model.movePick(by); return true }
                                 return model.recall(by)
                             },
                             onStop: card.status == "working" ? { Board.stopAgent(sessionId: card.sessionId) } : nil,
                             onDropFile: { url in model.attach(file: url) },
                             onDropImage: { data in model.attach(imageData: data) },
                             onDropTargeted: { dropHover = $0 })
                // one line is as tall as the send button, so the text sits centred next to it
                .frame(height: boxHeight)
                // top-left, level with the first line of text, so a tall box does not leave the hint far from the cursor
                .overlay(alignment: .topLeading) {
                    if model.draft.isEmpty {
                        Text(model.questions.isEmpty ? "Ask \(card.displayTitle)…" : "Or type your own answer…")
                            .font(.board(size: 14)).foregroundStyle(.secondary).lineLimit(1)
                            .padding(.top, 4)
                            .allowsHitTesting(false)
                    }
                }
                .onChange(of: model.draft) { _, _ in if model.pick >= model.suggestions.count { model.pick = 0 } }
            // while it works, a stop button next to send ends what it is doing (Esc in the terminal),
            // whether or not anything is typed
            if card.status == "working" {
                Button { Board.stopAgent(sessionId: card.sessionId) } label: {
                    Image(systemName: "stop.circle.fill")
                        .font(.board(size: 22))
                        .foregroundStyle(.white, .red)
                }
                .buttonStyle(.plain)
                .help("Stop what it is doing (⌘C in the ask box)")
            }
            Button { model.submitDraft() } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.board(size: 22))
                    .foregroundStyle(canSend ? Huddle.lime : Color.secondary)
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(dropHover ? 0.12 : 0.06)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(Huddle.lime.opacity(dropHover ? 0.8 : 0), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
        .onDrop(of: [.fileURL, .image], isTargeted: $dropHover, perform: drop)
        .overlay(alignment: .top) { resizeGrip.offset(y: -4) }
    }

    // Keys only act while the / list is up; otherwise they keep their normal meaning.
    private func handled(_ action: () -> Void) -> Bool {
        guard !model.suggestions.isEmpty else { return false }
        action()
        return true
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            if provider.canLoadObject(ofClass: URL.self) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url, url.isFileURL { DispatchQueue.main.async { model.attach(file: url) } }
                }
            } else {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    if let data { DispatchQueue.main.async { model.attach(imageData: data) } }
                }
            }
        }
        return true
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(model.suggestions.enumerated()), id: \.element) { i, cmd in
                Button { model.pick = i; model.complete() } label: {
                    HStack(spacing: 8) {
                        Text("/" + cmd.name)
                            .font(.board(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundStyle(i == model.pick ? Huddle.lime : .primary)
                        Text(cmd.description).font(.board(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(i == model.pick ? Color.white.opacity(0.09) : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.black.opacity(0.35)))
    }

    private var attachments: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(model.attachments, id: \.self) { url in chip(url) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chip(_ url: URL) -> some View {
        let isImage = UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
        return HStack(spacing: 5) {
            if isImage, let image = NSImage(contentsOf: url) {
                Image(nsImage: image).resizable().scaledToFill().frame(width: 18, height: 18)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            } else {
                Image(systemName: "doc").font(.board(size: 11))
            }
            // the copy is named "<timestamp>-<name>"; show the name
            Text(url.lastPathComponent.replacingOccurrences(of: #"^\d{13}-"#, with: "", options: .regularExpression))
                .font(.board(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle).frame(maxWidth: 140)
            Button { model.detach(url) } label: {
                Image(systemName: "xmark").font(.board(size: 8, weight: .bold)).foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Capsule().fill(.primary.opacity(0.1)))
    }
}

