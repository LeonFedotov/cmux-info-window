#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Draws the README's pictures from the invented world in make_world.py. Needs ./build.sh first, and ffmpeg for the moving one.
#   demo/picture.sh            every picture, into docs/
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
APP=$ROOT/InfoWindow.app/Contents/MacOS/InfoWindow
draw() { # NAME WIDTH HEIGHT [options]
  name=$1 width=$2 height=$3; shift 3
  WORLD=$(mktemp -d)/world
  python3 "$ROOT/demo/make_world.py" "$WORLD"
  "$APP" --render "$ROOT/docs/$name.png" "$width" "$height" scale=2 "$@" home="$WORLD/home" temp="$WORLD/temp" gh="$WORLD/gh" wait=18 "$WORLD/cmux"
  echo "docs/$name.png"
}
draw overview-dark 1800 1080 dark &
draw overview-light 1800 1080 &
draw session-dark 1600 980 dark "select=Add offline sync" &
draw session-light 1600 980 "select=Add offline sync" &
draw past-dark 1600 980 dark from=111600 to=86400 &
draw past-light 1600 980 from=111600 to=86400 &
draw workspace-dark 1600 980 dark "place=Notes app" &
draw workspace-light 1600 980 "place=Notes app" &
draw words-dark 1800 1080 dark tell &
draw words-light 1800 1080 tell &
draw narrow-dark 480 900 dark &
draw narrow-light 480 900 &
wait
# The moving picture, from the last busy hours.
WORLD=$(mktemp -d)/world FRAMES=$(mktemp -d)
python3 "$ROOT/demo/make_world.py" "$WORLD"
"$APP" --render "$FRAMES/m.png" 1200 720 dark motion from=10800 to=60 wait=19 frames=150 home="$WORLD/home" temp="$WORLD/temp" gh="$WORLD/gh" "$WORLD/cmux"
ffmpeg -loglevel error -y -framerate 15 -i "$FRAMES/m-%03d.png" -vf "crop=1180:590:10:122,scale=800:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=96[p];[b][p]paletteuse=dither=none" "$ROOT/docs/motion.gif"
echo "docs/motion.gif"
