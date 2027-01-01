#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds InfoWindow.app beside this script against the pane SDK of the running cmux, and signs it
# ad hoc with the hardened runtime. Run it again after a cmux update or a change to the source.
# It deletes nothing: the previous app is moved to a temporary folder.
set -eu
ACCESS=control  # opens previews in the pane beside it and renames sessions and workspaces, each from a click
DIR=$(cd "$(dirname "$0")" && pwd)
NAME=InfoWindow
CMUX=${CMUX:-${CMUX_TUI_CLI:-cmux}}
COMMIT=$("$CMUX" --version | awk '$1 == "app" { print $2 }')
[ -n "$COMMIT" ] || { echo "build.sh: cannot tell which commit this cmux was built from" >&2; exit 1; }
if [ "${#COMMIT}" -lt 40 ]; then
  COMMIT=$(curl -fsSL -H 'Accept: application/vnd.github.sha' "https://api.github.com/repos/manaflow-ai/cmux/commits/$COMMIT")
fi
CACHE=$HOME/Library/Caches/cmux-pane-sdk/$COMMIT
SDK=$CACHE/Packages/Shared/CmuxRemoteLayerKit
if [ ! -f "$SDK/Package.swift" ]; then
  TMP=$(mktemp -d)
  git -C "$TMP" init -q
  git -C "$TMP" remote add origin https://github.com/manaflow-ai/cmux.git
  git -C "$TMP" sparse-checkout set --no-cone /Packages/Shared/CmuxRemoteLayerKit/
  git -C "$TMP" fetch -q --depth 1 --filter=blob:none origin "$COMMIT"
  git -C "$TMP" checkout -q FETCH_HEAD
  mkdir -p "$(dirname "$CACHE")"
  mv "$TMP" "$CACHE"
fi
ln -sfn "$SDK" "$DIR/CmuxRemoteLayerKit"
# The package looks for that link, so its description must be read again and never from a cache.
swift build --manifest-cache none -c release --package-path "$DIR"
BIN=$(swift build --manifest-cache none -c release --package-path "$DIR" --show-bin-path)/$NAME
WORK=$(mktemp -d)
STAGE=$WORK/new/$NAME.app
mkdir -p "$STAGE/Contents/MacOS" "$WORK/old"
cp "$BIN" "$STAGE/Contents/MacOS/$NAME"
mkdir -p "$STAGE/Contents/Resources/viewers"
cp "$DIR"/Viewers/dist/*.js "$STAGE/Contents/Resources/viewers/"
cat > "$STAGE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>local.helper.$NAME</string>
  <key>CFBundleName</key><string>Info window</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>CMUXHelperAccess</key><string>$ACCESS</string>
</dict></plist>
PLIST
codesign --force --sign - --options runtime "$STAGE"
if [ -d "$DIR/$NAME.app" ]; then mv "$DIR/$NAME.app" "$WORK/old/"; fi
mv "$STAGE" "$DIR/$NAME.app"
echo "$DIR/$NAME.app"
