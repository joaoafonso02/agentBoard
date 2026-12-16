import AppKit
import SwiftUI

// The ask box's text: a native NSTextView in a scroll view, so a big paste stays fast, it scrolls past
// maxHeight with the cursor kept in view, Enter sends and Shift+Enter adds a line.
struct ComposerTextView: NSViewRepresentable {
    @Binding var text: String
    @Binding var height: CGFloat
    var fontSize: CGFloat = 14
    var focusOnAppear = true
    var onSubmit: () -> Void = {}
    // Tab / ↑ / ↓: return true when handled (the / list is up), false to keep the normal meaning
    var onTab: () -> Bool = { false }
    var onArrow: (_ by: Int) -> Bool = { _ in false }
    // ⌘C with nothing selected: stop the agent, like ^C in the terminal. nil while there is nothing to stop.
    var onStop: (() -> Void)? = nil
    // files and images dropped on the text: the owner attaches them (nil keeps plain text-view drops)
    var onDropFile: ((URL) -> Void)? = nil
    var onDropImage: ((Data) -> Void)? = nil
    var onDropTargeted: ((Bool) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = WidthTrackingScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true

        let view = KeyTextView()
        view.delegate = context.coordinator
        view.drawsBackground = false
        view.isRichText = false
        view.importsGraphics = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.font = Self.font(fontSize)
        view.textColor = .white
        view.insertionPointColor = .white
        view.textContainerInset = NSSize(width: 0, height: 4)
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.string = text
        // files and images dropped on the text are attachments, not their path as text
        view.registerForDraggedTypes([])
        view.owner = context.coordinator
        view.focusOnWindow = focusOnAppear
        scroll.documentView = view
        context.coordinator.view = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? KeyTextView else { return }
        // only push the model's text in when it changed elsewhere (sent, / completed), never while typing
        if view.string != text {
            view.string = text
            view.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
            context.coordinator.measure()
        }
        let font = Self.font(fontSize)
        if view.font != font { view.font = font; context.coordinator.measure() }
    }

    static func font(_ size: CGFloat) -> NSFont {
        let scaled = size * CGFloat(Prefs.fontScale)
        switch Prefs.fontFamily {
        case "system": return .systemFont(ofSize: scaled)
        case "rounded":
            let base = NSFont.systemFont(ofSize: scaled)
            return base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: scaled) } ?? base
        case "serif":
            let base = NSFont.systemFont(ofSize: scaled)
            return base.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: scaled) } ?? base
        case "mono": return .monospacedSystemFont(ofSize: scaled, weight: .regular)
        default: return NSFont(name: Prefs.fontFamily, size: scaled) ?? .systemFont(ofSize: scaled)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerTextView
        weak var view: KeyTextView?

        init(_ parent: ComposerTextView) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let view else { return }
            if parent.text != view.string { parent.text = view.string }
            measure()
        }

        // the text's own height; the SwiftUI side caps it and the scroll view takes the rest
        func measure() {
            guard let view, let manager = view.layoutManager, let container = view.textContainer else { return }
            manager.ensureLayout(for: container)
            let h = ceil(manager.usedRect(for: container).height + view.textContainerInset.height * 2)
            if abs(h - parent.height) > 0.5 {
                DispatchQueue.main.async { [weak self] in self?.parent.height = h }
            }
        }
    }

    // Keeps the text view as wide as the visible area, so long lines (and long words) wrap instead of
    // running off to the right; NSScrollView does not size its document view by itself.
    final class WidthTrackingScrollView: NSScrollView {
        override func tile() {
            super.tile()
            guard let doc = documentView else { return }
            let width = contentSize.width
            if abs(doc.frame.width - width) > 0.5 { doc.setFrameSize(NSSize(width: width, height: doc.frame.height)) }
        }
    }

    final class KeyTextView: NSTextView {
        weak var owner: Coordinator?
        var focusOnWindow = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, focusOnWindow else { return }
            DispatchQueue.main.async { window.makeFirstResponder(self) }
            owner?.measure()
        }

        override func setFrameSize(_ newSize: NSSize) {
            let widthChanged = newSize.width != frame.width
            super.setFrameSize(newSize)
            if widthChanged { owner?.measure() }
        }

        // The text view is the deepest drop target over the text, so it has to take the drop itself:
        // a file or image attaches, anything else (plain text) keeps the normal text-view behaviour.
        // AppKit re-registers its own types now and then, so ours are forced on every call.
        override func registerForDraggedTypes(_ newTypes: [NSPasteboard.PasteboardType]) {
            super.registerForDraggedTypes(newTypes + [.fileURL, .png, .tiff])
        }

        private func droppedFiles(_ pb: NSPasteboard) -> [URL] {
            (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        }

        private func droppedImage(_ pb: NSPasteboard) -> Data? {
            pb.data(forType: .png) ?? pb.data(forType: .tiff)
        }

        private func isAttachment(_ info: NSDraggingInfo) -> Bool {
            let pb = info.draggingPasteboard
            return owner?.parent.onDropFile != nil && (!droppedFiles(pb).isEmpty || droppedImage(pb) != nil)
        }

        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            if isAttachment(sender) { owner?.parent.onDropTargeted?(true); return .copy }
            return super.draggingEntered(sender)
        }

        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
            isAttachment(sender) ? .copy : super.draggingUpdated(sender)
        }

        override func draggingExited(_ sender: NSDraggingInfo?) {
            owner?.parent.onDropTargeted?(false)
            super.draggingExited(sender)
        }

        override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
            isAttachment(sender) ? true : super.prepareForDragOperation(sender)
        }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            owner?.parent.onDropTargeted?(false)
            guard isAttachment(sender), let parent = owner?.parent else { return super.performDragOperation(sender) }
            let pb = sender.draggingPasteboard
            let files = droppedFiles(pb)
            if !files.isEmpty { files.forEach { parent.onDropFile?($0) } }
            else if let data = droppedImage(pb) { parent.onDropImage?(data) }
            return true
        }

        private var stopsOnCopy: Bool { selectedRange().length == 0 && owner?.parent.onStop != nil }

        // ⌘C copies a selection as usual; with nothing selected it stops the agent instead
        override func copy(_ sender: Any?) {
            if stopsOnCopy { owner?.parent.onStop?(); return }
            super.copy(sender)
        }

        // Edit ▸ Copy is greyed out with no selection, which would swallow ⌘C before copy(_:) sees it
        override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
            if item.action == #selector(copy(_:)), stopsOnCopy { return true }
            return super.validateUserInterfaceItem(item)
        }

        override func keyDown(with event: NSEvent) {
            guard let owner, !hasMarkedText() else { return super.keyDown(with: event) }
            let shift = event.modifierFlags.contains(.shift)
            switch event.keyCode {
            case 36, 76:   // Return, keypad Enter
                if shift { insertNewlineIgnoringFieldEditor(nil) } else { owner.parent.onSubmit() }
                return
            case 48 where !shift:   // Tab: completes a / command, otherwise moves on like a text field
                if !owner.parent.onTab() { window?.selectNextKeyView(nil) }
                return
            // ↑ on the first line / ↓ on the last line go to the sent-message history (or the / list);
            // anywhere else the caret moves between the lines as usual
            case 125 where !(string as NSString).substring(from: selectedRange().upperBound).contains("\n"):   // ↓
                if owner.parent.onArrow(1) { return }
            case 126 where !(string as NSString).substring(to: selectedRange().location).contains("\n"):   // ↑
                if owner.parent.onArrow(-1) { return }
            default: break
            }
            super.keyDown(with: event)
        }
    }
}
