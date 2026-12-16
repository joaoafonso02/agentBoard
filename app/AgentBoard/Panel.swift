import AppKit
import SwiftUI

// The frosted backdrop of the board's cards.
struct VisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

// A borderless floating window that can still take typing (the ask box).
final class BoardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    // A click anywhere on the card makes the panel key and puts the cursor back in the ask box,
    // unless the click already landed in a text field.
    override func sendEvent(_ event: NSEvent) {
        // A non-activating panel in an inactive app gets key status but keystrokes still go to the front app
        // (Terminal), so a click has to activate the app for typing to land in the ask box.
        if event.type == .leftMouseDown {
            if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
            if !isKeyWindow { makeKey() }
        }
        super.sendEvent(event)
        if event.type == .leftMouseDown {
            focusComposer()
            // A click straight on the ask box makes it first responder while the app is still inactive; activation
            // finishes after this event, so re-seat the cursor once the app is really active.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
                if !self.isKeyWindow { self.makeKey() }
                if let box = self.firstResponder as? ComposerTextView.KeyTextView {
                    self.makeFirstResponder(nil)
                    self.makeFirstResponder(box)
                } else {
                    self.focusComposer()
                }
            }
        }
    }

    func focusComposer() {
        if firstResponder is NSTextView { return }
        if let box = contentView.flatMap(Self.composer(in:)) { makeFirstResponder(box) }
    }

    private static func composer(in view: NSView) -> NSView? {
        if view is ComposerTextView.KeyTextView { return view }
        for sub in view.subviews { if let found = composer(in: sub) { return found } }
        return nil
    }
}

// The board's backdrop in a shape: frosted glass, or solid at the Settings opacity.
struct BoardSurface<S: Shape>: View {
    let shape: S
    // passed in (not read inside) so a change in Settings redraws it: SwiftUI skips a view whose inputs are unchanged
    var solid = Prefs.solidBackground
    var opacity = Prefs.backgroundOpacity
    var tint = Prefs.theme.background

    var body: some View {
        if solid {
            shape.fill(tint.opacity(opacity))
        } else {
            // the theme's colour washed over the glass, light enough that it still looks frosted
            ZStack { VisualEffect(); tint.opacity(0.45) }.clipShape(shape)
        }
    }
}
