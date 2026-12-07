#!/usr/bin/env bash
# Re-exports the bags from the Mac app (run on a Mac after changing a bag's
# shape or the catalogue): builds the app, runs its BIRKIN_EXPORT mode, then
# compresses the models with gltfpack into windows/public.
set -euo pipefail
cd "$(dirname "$0")/../.."

swift build -c release
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
BIRKIN_EXPORT="$tmp" .build/release/Birkin

out=windows/public
mkdir -p "$out/models"
rm -f "$out"/models/*.glb
for f in "$tmp"/*.glb; do
  # Meshopt-compressed and quantised. UVs are kept as floats (-kv -vtf: the
  # file has no textures to carry their scale), as are materials and their
  # extras (role, grain scale), so the app can recolour them.
  npx --prefix windows gltfpack -i "$f" -o "$out/models/$(basename "$f")" -cc -km -ke -kv -vtf
done
cp "$tmp/catalog.json" "$tmp/environment.png" "$out/"
ls -l "$out/models"
