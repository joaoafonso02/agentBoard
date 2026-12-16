import AppKit
import SwiftUI

// "+" in the header: start claude in a folder, in a new Terminal tab, with an optional first message.
struct NewAgentView: View {
    let suggestedFolder: String
    let done: () -> Void

    @AppStorage("newAgentFolder") private var lastFolder = ""
    @State private var folder = ""
    @State private var message = ""
    @State private var failed = false
    @FocusState private var messageFocused: Bool

    private var folderExists: Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: (folder as NSString).expandingTildeInPath, isDirectory: &isDir) && isDir.boolValue
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("NEW AGENT")
                .font(.board(size: 10.5, weight: .heavy, design: .rounded))
                .tracking(0.6)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 10) {
                Text("Folder").font(.board(size: 12, weight: .semibold))
                HStack(spacing: 8) {
                    TextField("~/project", text: $folder)
                        .textFieldStyle(.roundedBorder)
                        .font(.board(size: 12.5, design: .monospaced))
                    Button("Choose…", action: choose)
                }
                if !folder.isEmpty, !folderExists {
                    Text("No such folder").font(.board(size: 11)).foregroundStyle(.red.opacity(0.85))
                }
                Text("First message (optional)").font(.board(size: 12, weight: .semibold)).padding(.top, 4)
                TextField("What should it work on?", text: $message, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.board(size: 13.5))
                    .lineLimit(2...6)
                    .focused($messageFocused)
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(0.06)))
                    // multi-line field: Return would insert a newline, so Return starts and Shift+Return breaks the line
                    .onKeyPress(.return, phases: .down) { press in
                        if press.modifiers.contains(.shift) { return .ignored }
                        start()
                        return .handled
                    }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Huddle.card))

            HStack {
                if failed {
                    Text("Could not open a Terminal tab — turn on AgentBoard in Privacy & Security → Accessibility, then try again.")
                        .font(.board(size: 11)).foregroundStyle(.red.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Cancel", action: done).keyboardShortcut(.cancelAction)
                Button(action: start) {
                    Label("Start agent", systemImage: "plus")
                        .font(.board(size: 12.5, weight: .bold, design: .rounded))
                }
                .buttonStyle(.borderedProminent)
                .tint(Huddle.lime)
                .foregroundStyle(.black)
                .disabled(!folderExists)
            }
            Text("Opens a new Terminal tab running claude. Enter starts it, Shift+Enter adds a new line.")
                .font(.board(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear {
            // the xtobox checkout first; the last used or most recent folder only when it is gone
            let xtobox = NSHomeDirectory() + "/Downloads/xtobox"
            folder = FileManager.default.fileExists(atPath: xtobox) ? xtobox
                : lastFolder.isEmpty ? suggestedFolder : lastFolder
            // the board is a non-activating panel: while another app is in front, clicks and keys can go to
            // that app instead, so bring the board's app forward before focusing the message
            NSApp.activate(ignoringOtherApps: true)
            DispatchQueue.main.async { messageFocused = true }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: (folder as NSString).expandingTildeInPath)
        if panel.runModal() == .OK, let url = panel.url { folder = url.path }
    }

    private func start() {
        guard folderExists else { return }
        let path = (folder as NSString).expandingTildeInPath
        if Board.startAgent(folder: path, message: message) {
            lastFolder = path
            done()
        } else {
            failed = true
        }
    }
}
