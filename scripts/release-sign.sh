#!/usr/bin/env bash
# Signs a published release so the in-app updater will accept it.
#   scripts/release-sign.sh v1.8.0
# Waits for CI to publish the release, then uploads Birkin-*.zip.sig.
# The private key lives outside the repo (BIRKIN_SIGNING_KEY, default
# ~/.config/birkin-widget/release-signing.key). Keep a backup of it.
set -euo pipefail
tag="${1:?usage: release-sign.sh <tag>}"
key="${BIRKIN_SIGNING_KEY:-$HOME/.config/birkin-widget/release-signing.key}"
[ -f "$key" ] || { echo "No signing key at $key"; exit 1; }
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
until gh release view "$tag" >/dev/null 2>&1; do sleep 15; done
gh release download "$tag" --pattern 'Birkin-*.zip' --dir "$work"
for zip in "$work"/Birkin-*.zip; do
  swift scripts/sign.swift "$key" "$zip"
  gh release upload "$tag" "$zip.sig" --clobber
done
