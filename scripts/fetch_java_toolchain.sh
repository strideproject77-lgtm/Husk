#!/bin/bash
# Fetch the pinned R8/D8 compiler used to produce Husk's Java framework DEX files.
set -euo pipefail
HUSK_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="8.5.35"
OUT="$HUSK_ROOT/third_party/tools/r8-$VERSION.jar"
URL="https://dl.google.com/dl/android/maven2/com/android/tools/r8/$VERSION/r8-$VERSION.jar"
mkdir -p "$(dirname "$OUT")"
if [ -s "$OUT" ] && unzip -t "$OUT" >/dev/null 2>&1; then
    echo "[skip] R8 $VERSION"
    exit 0
fi
rm -f "$OUT.part"
echo "[get ] R8/D8 $VERSION"
curl -fL --retry 3 --retry-delay 5 -o "$OUT.part" "$URL"
unzip -t "$OUT.part" >/dev/null
mv "$OUT.part" "$OUT"
echo "[ok  ] $OUT"
