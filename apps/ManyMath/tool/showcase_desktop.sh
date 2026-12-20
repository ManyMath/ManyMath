#!/usr/bin/env bash
# Captures the desktop screenshots for the site's showcase from the native
# Linux build. Run through tool/capture_showcase.sh, which builds the app and
# starts this under xvfb-run on a 2304x1440 screen.
#
#   tool/showcase_desktop.sh <bundle-binary> <shots-dir>
#
# Each shot starts the app with a fresh data directory holding the invented
# documents from tool/showcase_seed.dart, sizes its window to the whole
# screen, clicks through the view and saves the screen. GDK_SCALE=2 draws
# the app at twice the density, so the window is 1152x720 logical pixels.
# There is no window manager, so the window has no frame and the click
# positions below are the app's own layout at 1152x720, in logical pixels.
# If a click no longer opens what it should, the shot fails instead of
# saving the wrong view.
set -euo pipefail

scale=2

binary="$1"
out="$2"
app_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
dart="${DART:-dart}"
work="$(mktemp -d)"
app_pid=""
cleanup() {
  [[ -n "$app_pid" ]] && kill "$app_pid" 2>/dev/null || true
  rm -rf "$work"
}
trap cleanup EXIT

# Starts the app seeded with <theme> and <document> and waits for its window.
launch() {
  local theme="$1" document="$2"
  rm -rf "$work/data" && mkdir -p "$work/data/com.manymath.editor" "$work/home"
  (cd "$app_dir" && "$dart" tool/showcase_seed.dart --format linux \
    --theme "$theme" --open "$document") \
    > "$work/data/com.manymath.editor/shared_preferences.json"
  GDK_SCALE=$scale XDG_DATA_HOME="$work/data" XDG_CONFIG_HOME="$work/config" \
    HOME="$work/home" "$binary" > "$work/app.log" 2>&1 &
  app_pid=$!
  local window=""
  for _ in $(seq 100); do
    window="$(xdotool search --pid "$app_pid" 2>/dev/null | tail -1 || true)"
    [[ -n "$window" ]] && break
    sleep 0.2
  done
  [[ -n "$window" ]] || { echo "the app opened no window" >&2; cat "$work/app.log" >&2; exit 1; }
  # The runner opens at 1280x720 logical pixels; at twice the density the
  # window is 2560 device pixels wide.
  local width
  width="$(xwininfo -id "$window" | awk '/Width:/ {print $2}')"
  if [[ "$width" -ne $((1280 * scale)) ]]; then
    echo "the window opened $width pixels wide, not at ${scale}x" >&2
    exit 1
  fi
  xdotool windowsize "$window" $((1152 * scale)) $((720 * scale))
  xdotool windowmove "$window" 0 0
  sleep 6 # the first render, fonts and the engine
}

quit() {
  kill "$app_pid"
  wait "$app_pid" 2>/dev/null || true
  app_pid=""
}

# Clicks at logical x,y and checks that the logical area x0 y0 w h then
# changed.
click_opens() {
  local x="$1" y="$2" what="$7"
  local area="$(($5 * scale))x$(($6 * scale))+$(($3 * scale))+$(($4 * scale))"
  import -window root -crop "$area" "$work/before.png"
  xdotool mousemove $((x * scale)) $((y * scale)) click 1
  sleep 1.5
  import -window root -crop "$area" "$work/after.png"
  local changed
  changed="$(compare -metric AE "$work/before.png" "$work/after.png" null: 2>&1 || true)"
  if [[ "${changed%% *}" -lt 2000 ]]; then
    echo "clicking at $x,$y did not open $what" >&2
    exit 1
  fi
}

# Leaves the pointer on the app title, which has no hover state.
park() {
  xdotool mousemove $((100 * scale)) $((28 * scale))
  sleep 1
}

shoot() {
  import -window root "$out/$1.png"
  echo "captured $1.png"
}

# The lecture notes with the outline open, in each theme. Light and dark
# are the hero; terminal and night fade over them.
for theme in light dark terminal night; do
  launch "$theme" lecture
  click_opens 584 78 270 95 330 280 "the outline"
  park
  shoot "desktop-$theme"
  quit
done

# The problem set with the file menu open.
for theme in light dark; do
  launch "$theme" problems
  click_opens 970 28 700 40 300 380 "the file menu"
  park
  shoot "desktop-2-$theme"
  quit
done
