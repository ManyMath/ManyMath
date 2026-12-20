#!/usr/bin/env bash
# Captures the screenshots for the site's showcase and rewrites its markup.
#
#   tool/capture_showcase.sh [--only desktop|web|phone]... [--no-build]
#
# Every platform by default; --only (repeatable) refreshes just the named
# ones and leaves the other shots alone. Writes site/assets/shots/:
#   desktop  desktop-{light,dark,terminal,night}.png  lecture notes, outline
#            desktop-2-{light,dark}.png               problem set, file menu
#            from the native Linux build under Xvfb (tool/showcase_desktop.sh)
#            at 1152x720 logical pixels and twice the density (2304x1440)
#   web      web-{light,dark}.png                     find and replace
#   phone    phone-{light,dark}.png                   typeset lecture notes
#            phone-2-{light,dark}.png                 the document list
#            from the web build in Chrome (tool/showcase_web.js): web at
#            1152x720 and phone at 390x844, both at twice the density
# then runs tool/showcase.py on the site.
#
# The documents are invented (tool/showcase_seed.dart). Nothing is fetched
# from another host: the web shots fail if the page asks for one.
#
# Needs: flutter, xvfb-run, xdotool and ImageMagick for desktop; Google
# Chrome and Playwright for Node (found through NODE_PATH) for web and phone.
# Environment: SHOWCASE_DISPLAY (Xvfb display number, default 76) and
# SHOWCASE_PORT (local port for the web build, default 8764).
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
app_dir="$(cd "$script_dir/.." && pwd)"
shots="$app_dir/site/assets/shots"
display="${SHOWCASE_DISPLAY:-76}"
port="${SHOWCASE_PORT:-8764}"
flutter="${FLUTTER:-flutter}"
export DART="${DART:-$(dirname "$(command -v "$flutter")")/dart}"

platforms=()
build=1
while [[ $# -gt 0 ]]; do
  case "$1" in
    --only)
      [[ "${2:-}" =~ ^(desktop|web|phone)$ ]] || { echo "--only takes desktop, web or phone" >&2; exit 2; }
      platforms+=("$2")
      shift 2
      ;;
    --no-build) build=0; shift ;;
    -h|--help) sed -n '2,27p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
[[ ${#platforms[@]} -gt 0 ]] || platforms=(desktop web phone)
wants() { [[ " ${platforms[*]} " == *" $1 "* ]]; }

mkdir -p "$shots"

if wants desktop; then
  binary="$app_dir/build/linux/x64/release/bundle/manymath"
  if [[ $build -eq 1 ]]; then
    (cd "$app_dir" && "$flutter" build linux --release --no-pub)
  fi
  test -x "$binary" || { echo "missing $binary; build without --no-build" >&2; exit 1; }
  xvfb-run -n "$display" -s "-screen 0 2304x1440x24" \
    "$script_dir/showcase_desktop.sh" "$binary" "$shots"
fi

web_platforms=()
wants web && web_platforms+=(web)
wants phone && web_platforms+=(phone)
if [[ ${#web_platforms[@]} -gt 0 ]]; then
  if [[ $build -eq 1 ]]; then
    "$script_dir/build_web.sh"
  fi
  test -s "$app_dir/build/dist/edit/index.html" || { echo "missing build/dist; build without --no-build" >&2; exit 1; }
  python3 -m http.server "$port" --bind 127.0.0.1 --directory "$app_dir/build/dist" \
    > /dev/null 2>&1 &
  server=$!
  trap 'kill "$server" 2>/dev/null || true' EXIT
  for _ in $(seq 50); do
    curl -fs -o /dev/null "http://127.0.0.1:$port/edit/" && break
    sleep 0.2
  done
  node "$script_dir/showcase_web.js" "http://127.0.0.1:$port" "$shots" "${web_platforms[@]}"
  kill "$server"
  trap - EXIT
fi

python3 "$script_dir/showcase.py" "$app_dir/site"

# Carry the new shots and markup into the deployable dist.
if [[ -s "$app_dir/build/web/index.html" ]]; then
  "$script_dir/assemble_web_dist.sh"
fi
