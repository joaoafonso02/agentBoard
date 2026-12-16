import AppKit
import ServiceManagement
import WidgetKit

// Invisible helper (LSUIElement): starts at login, watches ~/.claude/agent-board and
// reloads the widget whenever a tab's status or the widget's own state changes.
final class Watcher {
    private var last = ""
    private var timer: Timer?

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.tick() }
        tick()
    }

    private func signature() -> String {
        let fm = FileManager.default
        let dirs = [Board.sessionsDir, Board.root]
        var parts: [String] = []
        for dir in dirs {
            let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            for file in files where file.pathExtension == "json" {
                let mtime = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?
                    .timeIntervalSince1970 ?? 0
                parts.append("\(file.lastPathComponent)@\(mtime)")
            }
        }
        // Minute bucket so "3m ago" keeps moving and stale tabs drop off.
        parts.append("min:\(Int(Date().timeIntervalSince1970 / 60))")
        return parts.sorted().joined(separator: "|")
    }

    private func tick() {
        let now = signature()
        guard now != last else { return }
        last = now
        WidgetCenter.shared.reloadAllTimelines()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static func editMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Agent Board", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        // target nil: the text field does not answer smartPaste:, so it reaches the app delegate
        edit.addItem(withTitle: "Paste", action: #selector(AppDelegate.smartPaste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        return main
    }

    let watcher = Watcher()
    var sidebar: SidebarController?

    // ⌘V: an image or copied files on the clipboard become attachments of the open agent; text pastes as usual.
    func applicationWillTerminate(_ notification: Notification) {
        // a quit board must not keep agents waiting for answers it will never give
        Board.markBoardOpen(false)
    }

    @objc func smartPaste(_ sender: Any?) {
        if sidebar?.model.expanded?.attachFromPasteboard() == true { return }
        NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: sender)
    }
    var item: NSStatusItem?

    // The widget's cards link to agentboard://open?id=<sessionId>.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "agentboard" {
            if url.host == "toggle" { sidebar?.toggle(); continue }
            if url.host == "peek-tap" { sidebar?.open(); continue }
            if url.host == "settings" { sidebar?.open(); sidebar?.model.showSettings = true; continue }
            if url.host == "cards" { sidebar?.open(); sidebar?.model.showSettings = false; sidebar?.model.showNewAgent = false; continue }
            let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "id" }?.value
            if let id { sidebar?.open(sessionId: id) }
        }
    }

    // A regular app now: ⌘Tab or a Dock click onto Agent Board opens the panel.
    func applicationDidBecomeActive(_ notification: Notification) {
        sidebar?.open()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        sidebar?.open()
        return true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A menu-bar-only app has no Edit menu, and without one ⌘V/⌘C/⌘X/⌘A/⌘Z do nothing in text fields.
        NSApp.mainMenu = Self.editMenu()
        // No self-registration: each rebuild is a new ad-hoc signed app, so registering added a Login Item per build.
        // Start at login is set once, by hand, in System Settings → General → Login Items.
        // `AgentBoard --install-mod`: install the mod without asking, then quit (for scripts)
        if CommandLine.arguments.contains("--install-mod") {
            ModInstaller.installIfNeeded(prompt: false)
            NSApp.terminate(nil)
            return
        }
        ModInstaller.installIfNeeded()
        watcher.start()
        sidebar = SidebarController()

        // A little creature in the menu bar, so it's visible the helper is alive.
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "•ᴗ•"
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        self.item = item
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.refreshTitle() }
        refreshTitle()
    }

    func refreshTitle() {
        let cards = Board.loadCards()
        let waiting = cards.filter(\.isWaiting).count
        item?.button?.title = waiting > 0 ? "°o° \(waiting)" : (cards.contains { $0.status == "working" } ? "•ᴗ•" : "-‿-")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let cards = Board.loadCards()
        let head = NSMenuItem(title: "Agent Board · \(cards.count) tab(s) open", action: nil, keyEquivalent: "")
        head.isEnabled = false
        menu.addItem(head)
        for card in cards {
            let mark = card.isWaiting ? "°o°  " : (card.status == "working" ? "•ᴗ•  " : "-‿-  ")
            let row = NSMenuItem(title: mark + card.displayTitle + " — " + card.task, action: #selector(openFromMenu(_:)), keyEquivalent: "")
            row.target = self
            row.representedObject = card.sessionId
            menu.addItem(row)
        }
        menu.addItem(.separator())
        let toggle = NSMenuItem(title: "Show / hide agents", action: #selector(toggleSidebar), keyEquivalent: "s")
        toggle.target = self
        menu.addItem(toggle)
        menu.addItem(NSMenuItem(title: "Quit Agent Board", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        for entry in menu.items where entry.action == #selector(reload) { entry.target = self }
    }

    @objc func openFromMenu(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { sidebar?.open(sessionId: id) }
    }

    @objc func toggleSidebar() {
        sidebar?.toggle()
    }

    @objc func reload() {
        WidgetCenter.shared.reloadAllTimelines()
    }
}

@main
enum Main {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        // regular, so it is in ⌘Tab and the Dock
        app.setActivationPolicy(.regular)
        app.run()
    }
}
