#!/usr/bin/env bash
# Installs (or updates) Birkin.
#
#   curl -fsSL https://raw.githubusercontent.com/isabellereks/birkin-widget/main/install.sh | bash
#
# Downloads the latest release into /Applications (or ~/Applications) and opens it.
# BIRKIN_FROM_SOURCE=1 builds the latest release from source instead (needs Xcode
# or the Command Line Tools: xcode-select --install).
set -euo pipefail

# Everything runs from main, so a download cut off halfway runs nothing.
main() {

REPO="isabellereks/birkin-widget"
DEST="${BIRKIN_DEST:-/Applications}"
[ -w "$DEST" ] || DEST="$HOME/Applications"
mkdir -p "$DEST"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

say() { printf '\033[1m%s\033[0m\n' "$*"; }

release="$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest")" \
  || { echo "Couldn't reach GitHub. Try again in a minute."; exit 1; }

if [ -z "${BIRKIN_FROM_SOURCE:-}" ]; then
  url="$(printf '%s' "$release" | grep -o '"browser_download_url": *"https://github.com/[^"]*\.zip"' \
    | head -1 | sed -E 's/.*"(https[^"]+)"/\1/')"
  [ -n "$url" ] || { echo "No release to download."; exit 1; }
  say "Downloading Birkin…"
  curl -fL --proto '=https' --progress-bar "$url" -o "$tmp/Birkin.zip"
  ditto -x -k "$tmp/Birkin.zip" "$tmp"
  app="$tmp/Birkin.app"
else
  tag="$(printf '%s' "$release" | grep -o '"tag_name": *"[^"]*"' | head -1 | sed -E 's/.*"([^"]+)"$/\1/')"
  [ -n "$tag" ] || { echo "No release to build."; exit 1; }
  say "Building Birkin $tag from source…"
  command -v swift >/dev/null || { echo "Swift isn't installed. Run: xcode-select --install"; exit 1; }
  git clone --depth 1 --branch "$tag" "https://github.com/$REPO.git" "$tmp/src"
  "$tmp/src/scripts/build-app.sh"
  app="$tmp/src/build/Birkin.app"
fi

[ -d "$app" ] && [ ! -L "$app" ] || { echo "The download didn't contain Birkin.app."; exit 1; }
osascript -e 'quit app id "com.isabellereks.birkin"' 2>/dev/null || true
rm -rf "$DEST/Birkin.app"
ditto "$app" "$DEST/Birkin.app"
xattr -dr com.apple.quarantine "$DEST/Birkin.app" 2>/dev/null || true

say "Installed to $DEST/Birkin.app"
open "$DEST/Birkin.app"
say "Look for the little bag in your menu bar. Drag files onto the Birkin to toss them in."
}

main "$@"
