#!/usr/bin/env bash
# Installs (or updates) Birkin.
#
#   curl -fsSL https://raw.githubusercontent.com/isabellereks/birkin-widget/main/install.sh | bash
#
# Downloads the latest release into /Applications (or ~/Applications) and opens it.
# If there is no release yet, it builds from source instead (needs Xcode or the
# Command Line Tools: xcode-select --install).
set -euo pipefail

REPO="isabellereks/birkin-widget"
DEST="${BIRKIN_DEST:-/Applications}"
[ -w "$DEST" ] || DEST="$HOME/Applications"
mkdir -p "$DEST"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

say() { printf '\033[1m%s\033[0m\n' "$*"; }

url="${BIRKIN_URL:-$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest" 2>/dev/null \
  | grep -o '"browser_download_url": *"[^"]*\.zip"' | head -1 | sed -E 's/.*"(https[^"]+)"/\1/' || true)}"

if [ -n "$url" ]; then
  say "Downloading Birkin…"
  curl -fL --progress-bar "$url" -o "$tmp/Birkin.zip"
  ditto -x -k "$tmp/Birkin.zip" "$tmp"
  app="$tmp/Birkin.app"
else
  say "No release found, building from source…"
  command -v swift >/dev/null || { echo "Swift isn't installed. Run: xcode-select --install"; exit 1; }
  git clone --depth 1 "https://github.com/$REPO.git" "$tmp/src"
  "$tmp/src/scripts/build-app.sh"
  app="$tmp/src/build/Birkin.app"
fi

pkill -x Birkin 2>/dev/null || true
rm -rf "$DEST/Birkin.app"
ditto "$app" "$DEST/Birkin.app"
xattr -dr com.apple.quarantine "$DEST/Birkin.app" 2>/dev/null || true

say "Installed to $DEST/Birkin.app"
open "$DEST/Birkin.app"
say "Look for the little bag in your menu bar. Drag files onto the Birkin to toss them in."
