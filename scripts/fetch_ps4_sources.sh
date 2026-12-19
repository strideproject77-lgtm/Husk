#!/bin/bash
# Fetch pinned AetherPS4 revisions used by Husk's iOS console module.
set -euo pipefail
HUSK_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CORE_URL="https://github.com/Leviidev/AetherPS4.git"
CORE_BRANCH="husk"
CORE_REV="03c2deba16f6450f651a51b0e6ae45b66305022b"
FEX_BRANCH="fex-snapshot"
FEX_REV="220ab1e6d5aec14e43428f97c75530fc0113ce08"
BACHATA_DIR="$(printenv BACHATA_DIR || true)"
HUSK_FEX_DIR="$(printenv HUSK_FEX_DIR || true)"
[ -n "$BACHATA_DIR" ] || BACHATA_DIR="$HUSK_ROOT/third_party/sources/aetherps4-husk"
[ -n "$HUSK_FEX_DIR" ] || HUSK_FEX_DIR="$HUSK_ROOT/third_party/sources/aetherps4-fex-snapshot"
export BACHATA_DIR HUSK_FEX_DIR
checkout_pinned() {
    local url="$1" branch="$2" revision="$3" directory="$4" submodules="$5"
    mkdir -p "$(dirname "$directory")"
    if [ ! -d "$directory/.git" ]; then
        echo "[git ] $url ($branch)"
        git clone --depth 1 --branch "$branch" "$url" "$directory"
    fi
    local remote
    remote="$(git -C "$directory" remote get-url origin)"
    [ "$remote" = "$url" ] || { echo "wrong origin in $directory: $remote" >&2; exit 1; }
    if [ "$(git -C "$directory" branch --show-current)" != "$branch" ] || [ "$(git -C "$directory" rev-parse HEAD)" != "$revision" ]; then
        git -C "$directory" fetch --depth 1 origin "$revision"
        git -C "$directory" checkout -B "$branch" "$revision"
    fi
    [ "$(git -C "$directory" branch --show-current)" = "$branch" ] || { echo "wrong branch in $directory" >&2; exit 1; }
    [ "$(git -C "$directory" rev-parse HEAD)" = "$revision" ] || { echo "wrong revision in $directory" >&2; exit 1; }
    if [ "$submodules" = yes ]; then
        git -C "$directory" submodule sync --recursive
        git -C "$directory" submodule update --init --recursive --depth 1
        if git -C "$directory" submodule status --recursive | grep -q '^-'; then
            echo "AetherPS4 has uninitialized submodules" >&2
            exit 1
        fi
    fi
}
checkout_pinned "$CORE_URL" "$CORE_BRANCH" "$CORE_REV" "$BACHATA_DIR" yes
checkout_pinned "$CORE_URL" "$FEX_BRANCH" "$FEX_REV" "$HUSK_FEX_DIR" no
[ -s "$HUSK_FEX_DIR/runtime/sources/fexcore-darwin/CMakeLists.txt" ] || { echo "FEXCore Darwin source missing" >&2; exit 1; }
[ -s "$BACHATA_DIR/externals/dear_imgui/misc/fonts/binary_to_compressed_c.cpp" ] || { echo "Dear ImGui host tool source missing" >&2; exit 1; }
echo "AetherPS4: $(git -C "$BACHATA_DIR" rev-parse HEAD)"
echo "FEXCore snapshot: $(git -C "$HUSK_FEX_DIR" rev-parse HEAD)"
