#!/bin/bash
# Fetch the Lineage system image matching GuestImage.swift and verify its release manifest.
set -euo pipefail
HUSK_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(printenv HUSK_LINEAGE_IMAGE_VERSION || echo v12)"
TAG="lineage-v2"
BASE="https://github.com/Leviidev/Husk/releases/download/$TAG"
OUT="$HUSK_ROOT/third_party/sources"
MANIFEST="$OUT/lineage-$TAG-manifest.json"
IMAGE="$OUT/vda-$VERSION.qcow2"
mkdir -p "$OUT"
curl -fsSL --retry 3 "$BASE/manifest.json" -o "$MANIFEST.part"
mv "$MANIFEST.part" "$MANIFEST"
IMAGE_NAME="$(python3 - "$MANIFEST" "$VERSION" <<'PY'
import json, sys
manifest = json.load(open(sys.argv[1], encoding="utf-8"))
version = sys.argv[2]
image = manifest.get("image", {})
expected = "vda-" + version + ".qcow2"
if manifest.get("generation") != version or image.get("file") != expected:
    raise SystemExit("Lineage manifest generation/image mismatch")
if not image.get("sha256") or not image.get("size"):
    raise SystemExit("Lineage manifest is missing SHA-256/size")
print(image["file"])
PY
)"
EXPECTED_SHA="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["image"]["sha256"])' "$MANIFEST")"
EXPECTED_SIZE="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["image"]["size"])' "$MANIFEST")"
verify_image() {
    [ -s "$1" ] || return 1
    [ "$(python3 -c 'import os,sys; print(os.path.getsize(sys.argv[1]))' "$1")" = "$EXPECTED_SIZE" ] || return 1
    printf '%s  %s\n' "$EXPECTED_SHA" "$1" | shasum -a 256 -c - >/dev/null
}
if verify_image "$IMAGE"; then
    echo "[skip] verified $IMAGE_NAME"
    exit 0
fi
rm -f "$IMAGE.part"
echo "[get ] $IMAGE_NAME ($EXPECTED_SIZE bytes)"
curl -fL --retry 3 --retry-delay 5 -o "$IMAGE.part" "$BASE/$IMAGE_NAME"
verify_image "$IMAGE.part" || {
    echo "Lineage image failed size/SHA-256 verification" >&2
    rm -f "$IMAGE.part"
    exit 1
}
mv "$IMAGE.part" "$IMAGE"
echo "[ok  ] $IMAGE"
