#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
out="$PWD/.build/RecallaMuse.aar"
mkdir -p .build
cd AppleAssets/MUSE
for file in Manifest.json recalla-muse.json; do
    python3 -m json.tool "$file" >/dev/null
done
xcrun ba-package Manifest.json -o "$out"
test -s "$out"
printf '%s\n' "$out"
