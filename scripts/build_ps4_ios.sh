#!/bin/bash
# Build the real PS4 console module from the pinned AetherPS4 core + FEXCore snapshot.
set -Eeuo pipefail
HUSK="$(cd "$(dirname "$0")/.." && pwd)"
CORE_REPO="${PS4_CORE_REPOSITORY:-https://github.com/Leviidev/AetherPS4.git}"
FEX_REPO="${PS4_FEX_REPOSITORY:-https://github.com/Leviidev/AetherPS4.git}"
BACHATA="${BACHATA_DIR:-$HUSK/third_party/sources/aetherps4-husk}"
FEX="${HUSK_FEX_DIR:-$HUSK/third_party/sources/aetherps4-fex}"
BACHATA_REF="${BACHATA_REF:-husk}"
FEX_REF="${HUSK_FEX_REF:-fex-snapshot}"
BACHATA_COMMIT="${BACHATA_COMMIT:-03c2deba16f6450f651a51b0e6ae45b66305022b}"
FEX_COMMIT="${HUSK_FEX_COMMIT:-220ab1e6d5aec14e43428f97c75530fc0113ce08}"
FEX_SRC="$FEX/runtime/sources/fexcore-darwin"
FEX_BUILD="$BACHATA/runtime/build/fexcore-huskfex-ios"
CORE_BUILD="$BACHATA/runtime/build/huskps4-ios"
HOST_TOOLS="$BACHATA/runtime/build/host-tools"
FONT_TOOL="$HOST_TOOLS/Dear_ImGui_FontEmbed"
FONT_SOURCE="$BACHATA/externals/dear_imgui/misc/fonts/binary_to_compressed_c.cpp"
OUT="$HUSK/build/ios-arm64/lib"
LOGS="$HUSK/build/logs"
JOBS="${JOBS:-$(sysctl -n hw.ncpu)}"
IOS_CC="$(xcrun --sdk iphoneos --find clang)"
IOS_CXX="$(xcrun --sdk iphoneos --find clang++)"
HOST_CXX="$(xcrun --sdk macosx --find clang++)"
fail() { echo "error: $*" >&2; exit 1; }

[ -d "$BACHATA/.git" ] || fail "Bachata/AetherPS4 source checkout is missing; run scripts/fetch_ps4_sources.sh"
[ -d "$FEX/.git" ] || fail "FEX source checkout is missing; run scripts/fetch_ps4_sources.sh"
[ "$(git -C "$BACHATA" branch --show-current)" = "$BACHATA_REF" ] || fail "$BACHATA is not on expected ref $BACHATA_REF"
[ "$(git -C "$FEX" branch --show-current)" = "$FEX_REF" ] || fail "$FEX is not on expected ref $FEX_REF"
[ "$(git -C "$BACHATA" rev-parse HEAD)" = "$BACHATA_COMMIT" ] || fail "Bachata source revision is not pinned commit $BACHATA_COMMIT"
[ "$(git -C "$FEX" rev-parse HEAD)" = "$FEX_COMMIT" ] || fail "FEX source revision is not pinned commit $FEX_COMMIT"
cmp -s "$BACHATA/src/platform/husk/husk_console_abi.h" "$HUSK/src/translation-layer-next/husk-console-abi.h" \
    || fail "console ABI mismatch between Husk and PS4 module"

CORE_REV="$(git -C "$BACHATA" rev-parse HEAD)"
FEX_REV="$(git -C "$FEX" rev-parse HEAD)"
echo "PS4 source pair: Bachata $CORE_REV ($BACHATA_REF), FEXCore $FEX_REV ($FEX_REF)"

# The cross-build cannot execute a target-architecture font converter. Build it natively.
[ -s "$FONT_SOURCE" ] || fail "Dear ImGui font converter source missing: $FONT_SOURCE"
mkdir -p "$HOST_TOOLS" "$LOGS"
"$HOST_CXX" -std=c++11 -O2 "$FONT_SOURCE" -o "$FONT_TOOL"
[ -x "$FONT_TOOL" ] || fail "native Dear ImGui font converter was not produced"

# Always reconfigure so changed flags, source paths and SDK paths are not hidden by stale caches.
cmake -S "$FEX_SRC" -B "$FEX_BUILD" -G "Unix Makefiles" \
    -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_C_COMPILER="$IOS_CC" -DCMAKE_CXX_COMPILER="$IOS_CXX" \
    -DCMAKE_OSX_SYSROOT=iphoneos -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=17.4 -DCMAKE_SYSTEM_PROCESSOR=arm64 \
    -DCMAKE_BUILD_TYPE=Release -DBUILD_FEXCORE_ONLY=ON -DBUILD_FEXCORE_SMOKE=OFF \
    -DBUILD_FEXCONFIG=OFF -DBUILD_TESTING=OFF -DBUILD_THUNKS=OFF \
    -DENABLE_LTO=OFF -DENABLE_CCACHE=ON -DENABLE_ASSERTIONS=OFF \
    -DENABLE_JEMALLOC_GLIBC_ALLOC=OFF -DENABLE_OFFLINE_TELEMETRY=OFF \
    -DENABLE_FEX_ALLOCATOR=OFF -DTUNE_ARCH=generic -DTUNE_CPU=none \
    -DCMAKE_CXX_FLAGS=-DMETA_NO_STD_FORWARD_DECLARATIONS 2>&1 | tee "$LOGS/ps4-fex-configure.log"

echo "##### building FEXCore static libraries"
cmake --build "$FEX_BUILD" --parallel "$JOBS" --target FEXCore Common CommonTools JemallocLibs \
    2>&1 | tee "$LOGS/ps4-fex-build.log"

echo "##### configuring iOS PS4 module"
cmake -S "$BACHATA" -B "$CORE_BUILD" -G Ninja \
    -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_C_COMPILER="$IOS_CC" -DCMAKE_CXX_COMPILER="$IOS_CXX" \
    -DCMAKE_OSX_SYSROOT=iphoneos -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=17.4 -DCMAKE_BUILD_TYPE=Release \
    -DENABLE_FEX_GUEST_CPU=ON \
    -DFEXCORE_GUEST_CPU_BUILD_DIR="$FEX_BUILD" \
    -DFEXCORE_GUEST_CPU_SOURCE_DIR="$FEX_SRC" \
    -DENABLE_SHADPS4_IOS_LIB=ON -DENABLE_HUSK_MODULE=ON \
    -DENABLE_DISCORD_RPC=OFF -DENABLE_UPDATER=OFF \
    -DIMGUI_FONT_EMBED_EXECUTABLE="$FONT_TOOL" \
    -DALLOWS_ONESHOT_TIMERS_WITH_TIMEOUT_ZERO_EXITCODE=0 2>&1 | tee "$LOGS/ps4-core-configure.log"

echo "##### building libhuskps4.dylib"
cmake --build "$CORE_BUILD" --parallel "$JOBS" --target huskps4 \
    2>&1 | tee "$LOGS/ps4-core-build.log"
DYLIB="$CORE_BUILD/libhuskps4.dylib"
[ -s "$DYLIB" ] || fail "CMake did not produce $DYLIB"
lipo -verify_arch arm64 "$DYLIB" || fail "PS4 module is not an arm64 Mach-O binary"

exports="$(nm -gU "$DYLIB" | awk 'NF >= 3 {print $3}' | sort -u)"
[ "$exports" = "_husk_console_module_v1" ] || {
    echo "error: expected exactly _husk_console_module_v1 export; found:" >&2
    echo "$exports" >&2
    exit 1
}
if nm -u "$DYLIB" | grep -E 'Break(GetJITMapping|MarkJITMapping|JITDetach)' >/dev/null; then
    fail "PS4 module still references StikDebug BreakpointJIT symbols instead of the host JIT allocator"
fi

mkdir -p "$OUT"
install_name_tool -id @rpath/libhuskps4.dylib "$DYLIB"
cp "$DYLIB" "$OUT/libhuskps4.dylib"
cat > "$OUT/libhuskps4.revision" <<EOF
repository=$CORE_REPO
core_ref=$BACHATA_REF
core_commit=$CORE_REV
fex_repository=$FEX_REPO
fex_ref=$FEX_REF
fex_commit=$FEX_REV
EOF
lipo -verify_arch arm64 "$OUT/libhuskps4.dylib"
echo "libhuskps4.dylib: $(du -h "$OUT/libhuskps4.dylib" | cut -f1) -> $OUT"
