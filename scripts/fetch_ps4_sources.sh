#!/usr/bin/env bash
# Fetch the exact PS4 core/FEX source pair used by Husk's console-module ABI.
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CORE_REPO="${PS4_CORE_REPOSITORY:-https://github.com/Leviidev/AetherPS4.git}"
FEX_REPO="${PS4_FEX_REPOSITORY:-https://github.com/Leviidev/AetherPS4.git}"
CORE_REF="${BACHATA_REF:-husk}"
FEX_REF="${HUSK_FEX_REF:-fex-snapshot}"
CORE_COMMIT="${BACHATA_COMMIT:-03c2deba16f6450f651a51b0e6ae45b66305022b}"
FEX_COMMIT="${HUSK_FEX_COMMIT:-220ab1e6d5aec14e43428f97c75530fc0113ce08}"
JOBS="${JOBS:-$(sysctl -n hw.ncpu)}"
export BACHATA_DIR="${BACHATA_DIR:-$ROOT/third_party/sources/aetherps4-husk}"
export HUSK_FEX_DIR="${HUSK_FEX_DIR:-$ROOT/third_party/sources/aetherps4-fex}"
fail() { echo "error: $*" >&2; exit 1; }

retry() {
    local attempt=1
    until "$@"; do
        if [ "$attempt" -ge 3 ]; then return 1; fi
        echo "[retry $attempt/3] $*" >&2
        sleep $((attempt * 2))
        attempt=$((attempt + 1))
    done
}

checkout_pinned() {
    local path="$1" remote="$2" ref="$3" commit="$4"
    if [ -e "$path" ] && [ ! -d "$path/.git" ]; then
        fail "PS4 source path exists but is not a Git checkout: $path"
    fi
    if [ -d "$path/.git" ]; then
        local actual_remote
        actual_remote="$(git -C "$path" remote get-url origin)"
        [ "$actual_remote" = "$remote" ] || fail "$path origin is $actual_remote, expected $remote"
        git -C "$path" diff --quiet || fail "uncommitted tracked changes in $path; refusing to overwrite"
        git -C "$path" diff --cached --quiet || fail "staged changes in $path; refusing to overwrite"
        retry git -C "$path" fetch --filter=blob:none --depth 1 origin "$commit" \
            || fail "could not fetch pinned revision $commit for $path after 3 attempts"
    else
        mkdir -p "$(dirname "$path")"
        local clone_tmp="${path}.clone.$(date +%s)"
        local clone_attempt=1
        while ! git clone --filter=blob:none --depth 1 --branch "$ref" --single-branch --no-checkout "$remote" "$clone_tmp"; do
            rm -rf "$clone_tmp"
            if [ "$clone_attempt" -ge 3 ]; then
                fail "could not clone $remote after 3 attempts"
            fi
            echo "[retry $clone_attempt/3] git clone $remote" >&2
            sleep $((clone_attempt * 2))
            clone_attempt=$((clone_attempt + 1))
        done
        mv "$clone_tmp" "$path"
        retry git -C "$path" fetch --filter=blob:none --depth 1 origin "$commit" \
            || fail "could not fetch pinned revision $commit for $path after 3 attempts"
    fi
    git -C "$path" checkout --force -B "$ref" "$commit"
    [ "$(git -C "$path" rev-parse HEAD)" = "$commit" ] || fail "wrong pinned revision in $path"
    echo "[ok] $path -> $ref @ $commit"
}

echo "##### PS4 source preflight"
checkout_pinned "$BACHATA_DIR" "$CORE_REPO" "$CORE_REF" "$CORE_COMMIT"
checkout_pinned "$HUSK_FEX_DIR" "$FEX_REPO" "$FEX_REF" "$FEX_COMMIT"

echo "##### Initializing pinned Bachata/AetherPS4 dependencies"
git -C "$BACHATA_DIR" submodule sync --recursive
retry git -C "$BACHATA_DIR" submodule update --init --recursive --depth 1 --jobs "$JOBS" \
    || fail "could not initialize all pinned Bachata submodules after 3 attempts"
if git -C "$BACHATA_DIR" submodule status --recursive | grep -E '^[+-U]'; then
    fail "one or more Bachata submodules are not at their pinned revisions"
fi

FEX_SRC="$HUSK_FEX_DIR/runtime/sources/fexcore-darwin"
for required in \
    "$BACHATA_DIR/CMakeLists.txt" \
    "$BACHATA_DIR/src/platform/husk/husk_module.cpp" \
    "$BACHATA_DIR/src/platform/husk/husk_console_abi.h" \
    "$BACHATA_DIR/externals/dear_imgui/misc/fonts/binary_to_compressed_c.cpp" \
    "$FEX_SRC/CMakeLists.txt" \
    "$FEX_SRC/FEXCore/Source/CMakeLists.txt" \
    "$FEX_SRC/External/cephes/CMakeLists.txt" \
    "$FEX_SRC/External/SoftFloat-3e/CMakeLists.txt" \
    "$FEX_SRC/External/unordered_dense/CMakeLists.txt" \
    "$FEX_SRC/External/fmt/CMakeLists.txt" \
    "$FEX_SRC/External/xxhash/cmake_unofficial/CMakeLists.txt" \
    "$FEX_SRC/External/rpmalloc/CMakeLists.txt" \
    "$FEX_SRC/External/range-v3/include"; do
    [ -e "$required" ] || fail "required pinned PS4 source is missing: $required"
done

cmp -s "$BACHATA_DIR/src/platform/husk/husk_console_abi.h" \
       "$ROOT/src/translation-layer-next/husk-console-abi.h" \
    || fail "Bachata/Husk console ABI headers differ; refusing to build an incompatible module"

echo "PS4 core revision: $(git -C "$BACHATA_DIR" rev-parse HEAD)"
echo "FEXCore revision:  $(git -C "$HUSK_FEX_DIR" rev-parse HEAD)"
echo "PS4 source preflight complete"
