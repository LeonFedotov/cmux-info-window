#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Draws the README's pictures from the invented world in make_world.py. Needs ./build.sh first.
#   demo/picture.sh            every picture, into docs/
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
APP=$ROOT/InfoWindow.app/Contents/MacOS/InfoWindow
draw() { # NAME WIDTH HEIGHT [options]
  name=$1 width=$2 height=$3; shift 3
  WORLD=$(mktemp -d)/world
  python3 "$ROOT/demo/make_world.py" "$WORLD"
  "$APP" --render "$ROOT/docs/$name.png" "$width" "$height" scale=2 "$@" home="$WORLD/home" temp="$WORLD/temp" "$WORLD/cmux"
  echo "docs/$name.png"
}
draw overview-dark 1600 980 dark &
draw overview-light 1600 980 &
draw session-dark 1600 980 dark "select=Add offline sync" &
draw session-light 1600 980 "select=Add offline sync" &
draw past-dark 1600 980 dark from=111600 to=86400 &
draw past-light 1600 980 from=111600 to=86400 &
draw narrow-dark 480 900 dark &
draw narrow-light 480 900 &
wait
