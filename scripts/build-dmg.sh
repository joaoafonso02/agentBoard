#!/bin/bash
# Builds dist/AgentBoard.dmg: the app with the Claude Code mod bundled inside, so a download needs no setup.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
rm -rf build dist && mkdir -p dist

xcodebuild -project app/AgentBoard.xcodeproj -scheme AgentBoard -configuration Release \
  SYMROOT="$ROOT/build" build | tail -3

APP="$ROOT/build/Release/AgentBoard.app"
mkdir -p "$APP/Contents/Resources/agent-board"
rsync -a --exclude '.claude-plugin/types' --exclude node_modules --exclude '*.test.ts' mod/ "$APP/Contents/Resources/agent-board/"
# adding the mod changed the bundle: seal it again (ad-hoc), keeping the widget's own signature
codesign --force --sign - --options runtime --entitlements app/AgentBoard/AgentBoard.entitlements "$APP"
codesign --verify --deep --strict "$APP"

STAGE="$ROOT/build/dmg"
mkdir -p "$STAGE" && cp -R "$APP" "$STAGE/" && ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Agent Board" -srcfolder "$STAGE" -ov -format UDZO dist/AgentBoard.dmg >/dev/null
echo "built dist/AgentBoard.dmg"
