# Agent Board

A small macOS board for your live Claude Code tabs. Each tab is a card: see what it is doing, read its chat, answer its questions and permission prompts, and start new agents, all from one place.

## Install

1. Download **AgentBoard.dmg** from the [latest release](../../releases/latest).
2. Open it and drag **Agent Board** into **Applications**.
3. First launch: macOS warns that the app is from an unidentified developer (it is not notarized). Right-click the app → **Open** → **Open**.
   If that does not offer the button: `xattr -cr /Applications/AgentBoard.app`, then open it again.
4. Agent Board asks once to set up the Claude Code mod. Click **Set up**. It copies the mod to `~/.claude/mods/agent-board` and adds that folder to `CLAUDE_CODE_PLUGIN_DIRS` in `~/.claude/settings.json` (existing entries are kept, a backup is saved as `settings.json.bak-agentboard`).
5. **Restart your open Claude Code tabs** so they load the mod. The cards appear as tabs become active.

Requires macOS 14+ on Apple Silicon and Claude Code.

## Optional

- **Notifications with click-through:** `brew install terminal-notifier`. Without it you get plain notifications.
- **+ New agent:** opens a Terminal tab. Grant Agent Board access in System Settings → Privacy & Security → Accessibility. The grant is dropped on every update, so toggle it again after updating.
- **Start at login:** System Settings → General → Login Items → add Agent Board. The app never adds itself.

## Update

Install the new DMG over the old app and start it. If the bundled mod changed, it is copied again automatically.

## Uninstall

Delete the app, `~/.claude/mods/agent-board` and `~/.claude/agent-board`, and remove that path from `CLAUDE_CODE_PLUGIN_DIRS` in `~/.claude/settings.json`.

## Build from source

```bash
git clone git@github.com:joaoafonso02/agentBoard.git
cd agentBoard
./scripts/build-dmg.sh      # writes dist/AgentBoard.dmg (app with the mod bundled)
```

- `app/` is the Swift app. After adding a Swift file, add it to `app/genproj.py` and run `python3 app/genproj.py`.
- `mod/` is the Claude Code mod that writes `~/.claude/agent-board/sessions/<id>.json`.
- `AgentBoard --install-mod` installs the bundled mod without the prompt, then quits.

## Release

```bash
./scripts/build-dmg.sh
gh release create v1.0.0 dist/AgentBoard.dmg --title "Agent Board 1.0.0" --notes "First release"
```
