#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
app_dir="$(cd "$script_dir/.." && pwd)"
dist_dir="${1:-$app_dir/build/dist}"
server_log="${TMPDIR:-/tmp}/manymath-web-smoke-$$.log"
download_dir="${TMPDIR:-/tmp}/manymath-web-smoke-$$"
server_pid=""

cleanup() {
  if [[ -n "$server_pid" ]]; then
    kill "$server_pid" 2>/dev/null || true
    wait "$server_pid" 2>/dev/null || true
  fi
  rm -rf "$download_dir" "$server_log"
}
trap cleanup EXIT

for command in curl python3; do
  command -v "$command" >/dev/null 2>&1 || {
    echo "$command is required to verify the ManyMath web distribution" >&2
    exit 1
  }
done

port="${MANYMATH_SMOKE_PORT:-$(python3 -c '
import socket

with socket.socket() as server:
    server.bind(("127.0.0.1", 0))
    print(server.getsockname()[1])
')}"

required_files=(
  index.html
  404.html
  about/index.html
  assets/site.css
  assets/company.css
  assets/brand/fonts/manrope/OFL.txt
  assets/brand/fonts/manrope/PROVENANCE.json
  assets/brand/fonts/jetbrains-mono/OFL.txt
  assets/brand/fonts/jetbrains-mono/PROVENANCE.json
  assets/brand/tokens/manymath-brand.css
  assets/brand/tokens/fonts.css
  assets/brand/tokens/fallbacks.css
  assets/brand/fonts/latinmodern/lmroman10-bold.woff2
  assets/brand/fonts/manrope/manrope-var.woff2
  assets/brand/marks/manymath.svg
  assets/brand/og.png
  assets/shots/desktop-light.png
  assets/shots/desktop-dark.png
  assets/shots/phone-light.png
  assets/shots/phone-dark.png
  edit/index.html
  edit/flutter_bootstrap.js
  edit/main.dart.js
  edit/ratex_ffi.wasm
)
for relative_path in "${required_files[@]}"; do
  test -s "$dist_dir/$relative_path" || {
    echo "missing distribution artifact: $dist_dir/$relative_path" >&2
    exit 1
  }
done

python3 "$script_dir/verify_font_notices.py" "$dist_dir/assets/brand/fonts" manrope jetbrains-mono

# The showcase markup matches site/showcase.json and its shots, and every
# shot the page names is in the distribution.
python3 "$script_dir/showcase.py" "$app_dir/site" --check
while read -r shot; do
  test -s "$dist_dir$shot" || {
    echo "index.html names $shot, which is not in the distribution" >&2
    exit 1
  }
done < <(grep -o '/assets/shots/[a-z0-9-]*\.png' "$dist_dir/index.html" | sort -u)

grep -Fq '<meta name="robots" content="noindex">' "$dist_dir/404.html" || {
  echo "distribution 404 page must be excluded from indexing" >&2
  exit 1
}
if cmp -s "$dist_dir/404.html" "$dist_dir/index.html"; then
  echo "distribution 404 page must not be the site entry point" >&2
  exit 1
fi

grep -Fq '<base href="/edit/">' "$dist_dir/edit/index.html" || {
  echo "composed editor does not have the required /edit/ base href" >&2
  exit 1
}
if [[ -s "$dist_dir/edit/flutter_service_worker.js" ]]; then
  echo "composed editor unexpectedly contains an active service worker" >&2
  exit 1
fi

for url in \
  'https://manymatrix.com/' \
  'https://manykee.com/' \
  'https://manytype.com/' \
  'https://manytier.com/'; do
  grep -Fq "href=\"$url\"" "$dist_dir/index.html" || {
    echo "landing page is missing product link: $url" >&2
    exit 1
  }
done

mkdir -p "$download_dir"
python3 -m http.server "$port" \
  --bind 127.0.0.1 \
  --directory "$dist_dir" >"$server_log" 2>&1 &
server_pid=$!

for _ in $(seq 1 50); do
  if curl --fail --silent --show-error "http://127.0.0.1:$port/" \
    --output "$download_dir/site.html" 2>/dev/null; then
    break
  fi
  sleep 0.1
done
if ! kill -0 "$server_pid" 2>/dev/null; then
  cat "$server_log" >&2
  echo "ManyMath distribution server failed to start" >&2
  exit 1
fi

curl --fail --silent --show-error "http://127.0.0.1:$port/edit/" \
  --output "$download_dir/editor.html"
curl --fail --silent --show-error "http://127.0.0.1:$port/about/" \
  --output "$download_dir/about.html"
curl --fail --silent --show-error "http://127.0.0.1:$port/assets/site.css" \
  --output "$download_dir/styles.css"
curl --fail --silent --show-error "http://127.0.0.1:$port/assets/brand/marks/manymath.svg" \
  --output "$download_dir/manymath-mark.svg"
curl --fail --silent --show-error "http://127.0.0.1:$port/assets/shots/desktop-light.png" \
  --output "$download_dir/editor-preview.png"
curl --fail --silent --show-error "http://127.0.0.1:$port/edit/main.dart.js" \
  --output "$download_dir/main.dart.js"
curl --fail --silent --show-error \
  --dump-header "$download_dir/wasm.headers" \
  "http://127.0.0.1:$port/edit/ratex_ffi.wasm" \
  --output "$download_dir/ratex_ffi.wasm"

grep -Fq '<base href="/edit/">' "$download_dir/editor.html"
grep -Fq '<link rel="canonical" href="https://manymath.com/about/">' "$download_dir/about.html" || {
  echo "/about/ did not serve the company page" >&2
  exit 1
}
if grep -Eiq '<!doctype html|<html' "$download_dir/styles.css"; then
  echo "/assets/site.css returned HTML" >&2
  exit 1
fi
if ! grep -Fq '<svg' "$download_dir/manymath-mark.svg"; then
  echo "/assets/brand/marks/manymath.svg is not an SVG image" >&2
  exit 1
fi
preview_magic="$(od -An -tx1 -N8 "$download_dir/editor-preview.png" | tr -d '[:space:]')"
if [[ "$preview_magic" != "89504e470d0a1a0a" ]]; then
  echo "served assets/shots/desktop-light.png is not a valid PNG image" >&2
  exit 1
fi
# The bundle legitimately embeds HTML template strings (the print
# document), so only the response head can be checked for a served HTML
# fallback.
if head -c 256 "$download_dir/main.dart.js" | grep -Eiq '<!doctype html|<html'; then
  echo "/edit/main.dart.js returned HTML" >&2
  exit 1
fi
wasm_magic="$(od -An -tx1 -N4 "$download_dir/ratex_ffi.wasm" | tr -d '[:space:]')"
if [[ "$wasm_magic" != "0061736d" ]]; then
  echo "served ratex_ffi.wasm is not a valid WebAssembly binary" >&2
  exit 1
fi
grep -Eiq '^Content-Type: application/wasm([[:space:]]*;|[[:space:]]*$)' \
  "$download_dir/wasm.headers" || {
  echo "served RaTeX WebAssembly does not use the application/wasm content type" >&2
  exit 1
}

for missing_path in edit/missing.js edit/missing.wasm; do
  status="$({ curl --silent --show-error \
    --output "$download_dir/missing" \
    --write-out '%{http_code}' \
    "http://127.0.0.1:$port/$missing_path"; } || true)"
  if [[ "$status" != "404" ]]; then
    echo "/$missing_path returned $status instead of 404" >&2
    exit 1
  fi
  if cmp -s "$download_dir/missing" "$download_dir/site.html" || \
    cmp -s "$download_dir/missing" "$download_dir/editor.html"; then
    echo "/$missing_path fell back to an application entry point" >&2
    exit 1
  fi
done

echo "Verified ManyMath site at /, company page at /about/ and editor at /edit/."
