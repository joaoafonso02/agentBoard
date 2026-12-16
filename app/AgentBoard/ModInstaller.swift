import AppKit

// The Claude Code mod that feeds the board ships inside the app (Contents/Resources/agent-board).
// On launch it is copied to ~/.claude/mods/agent-board and registered in ~/.claude/settings.json
// (env.CLAUDE_CODE_PLUGIN_DIRS), so a downloaded app works without any manual setup.
enum ModInstaller {
    private static let home = URL(fileURLWithPath: ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory())
    private static var bundled: URL? { Bundle.main.resourceURL?.appendingPathComponent("agent-board") }
    private static var dest: URL { home.appendingPathComponent(".claude/mods/agent-board") }
    private static var settings: URL { home.appendingPathComponent(".claude/settings.json") }

    // The mod version is the content of its plugin.json plus every hook file, so any change re-installs.
    private static func stamp(_ dir: URL) -> String {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: dir, includingPropertiesForKeys: nil) else { return "" }
        var parts: [String] = []
        for case let url as URL in e where ["json", "tsx", "ts"].contains(url.pathExtension) && !url.path.contains("/types/") && !url.lastPathComponent.hasSuffix(".test.ts") {
            let data = (try? Data(contentsOf: url)) ?? Data()
            parts.append("\(url.path.dropFirst(dir.path.count)):\(data.count):\(data.hashValue)")
        }
        return parts.sorted().joined(separator: "|")
    }

    static var needsInstall: Bool {
        guard let src = bundled, FileManager.default.fileExists(atPath: src.path) else { return false }
        let registered = registeredDirs().contains(dest.path)
        return !registered || !FileManager.default.fileExists(atPath: dest.path) || stamp(src) != stamp(dest)
    }

    private static func registeredDirs() -> [String] {
        guard let data = try? Data(contentsOf: settings),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let env = json["env"] as? [String: Any],
              let dirs = env["CLAUDE_CODE_PLUGIN_DIRS"] as? String else { return [] }
        return dirs.split(separator: ":").map(String.init)
    }

    // Runs once per new mod version. Asks before it touches the user's Claude settings.
    static func installIfNeeded(prompt: Bool = true) {
        guard needsInstall, let src = bundled else { return }
        let alreadyThere = FileManager.default.fileExists(atPath: dest.path)
        if prompt && !alreadyThere {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Set up Agent Board for Claude Code?"
            alert.informativeText = "Agent Board needs a small Claude Code mod to see your tabs. This copies it to ~/.claude/mods/agent-board and adds it to CLAUDE_CODE_PLUGIN_DIRS in ~/.claude/settings.json (a backup is kept). Restart your open Claude tabs afterwards."
            alert.addButton(withTitle: "Set up")
            alert.addButton(withTitle: "Not now")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        do {
            try install(from: src)
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Agent Board setup failed"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    private static func install(from src: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
        try fm.copyItem(at: src, to: dest)

        var json: [String: Any] = [:]
        if let data = try? Data(contentsOf: settings) {
            guard let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw NSError(domain: "AgentBoard", code: 1, userInfo: [NSLocalizedDescriptionKey: "~/.claude/settings.json is not a JSON object"])
            }
            json = parsed
            let backup = settings.appendingPathExtension("bak-agentboard")
            if !fm.fileExists(atPath: backup.path) { try? data.write(to: backup) }
        }
        var env = json["env"] as? [String: Any] ?? [:]
        var dirs = (env["CLAUDE_CODE_PLUGIN_DIRS"] as? String).map { $0.split(separator: ":").map(String.init) } ?? []
        if !dirs.contains(dest.path) { dirs.append(dest.path) }
        env["CLAUDE_CODE_PLUGIN_DIRS"] = dirs.joined(separator: ":")
        json["env"] = env
        try fm.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]).write(to: settings)
    }
}
