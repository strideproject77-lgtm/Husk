#!/bin/bash
# Build the PS4 console module from pinned AetherPS4 and FEXCore source trees.
set -euo pipefail
HUSK="$(cd "$(dirname "$0")/.." && pwd)"
BACHATA="$(printenv BACHATA_DIR || echo "$HUSK/third_party/sources/aetherps4-husk")"
FEX="$(printenv HUSK_FEX_DIR || echo "$HUSK/third_party/sources/aetherps4-fex-snapshot")"
FEX_SRC="$FEX/runtime/sources/fexcore-darwin"
FEX_BUILD="$BACHATA/runtime/build/fexcore-huskfex-ios"
CORE_BUILD="$BACHATA/runtime/build/huskps4-ios"
HOST_TOOLS="$BACHATA/runtime/build/host-tools"
FONT_TOOL="$HOST_TOOLS/Dear_ImGui_FontEmbed"
FONT_TOOL_SRC="$BACHATA/externals/dear_imgui/misc/fonts/binary_to_compressed_c.cpp"
OUT="$HUSK/build/ios-arm64/lib"
JOBS="$(printenv JOBS || sysctl -n hw.ncpu)"
CORE_EXPECTED="03c2deba16f6450f651a51b0e6ae45b66305022b"
FEX_EXPECTED="220ab1e6d5aec14e43428f97c75530fc0113ce08"
RECONFIGURE_CORE=0
[ -d "$BACHATA/.git" ] && [ -d "$FEX/.git" ] || { echo "run scripts/fetch_ps4_sources.sh first" >&2; exit 1; }
[ "$(git -C "$BACHATA" branch --show-current)" = husk ] || { echo "AetherPS4 must be on branch husk" >&2; exit 1; }
[ "$(git -C "$FEX" branch --show-current)" = fex-snapshot ] || { echo "FEX source must be on branch fex-snapshot" >&2; exit 1; }
CORE_REV="$(git -C "$BACHATA" rev-parse HEAD)"
FEX_REV="$(git -C "$FEX" rev-parse HEAD)"
[ "$CORE_REV" = "$CORE_EXPECTED" ] || { echo "unexpected AetherPS4 revision: $CORE_REV" >&2; exit 1; }
[ "$FEX_REV" = "$FEX_EXPECTED" ] || { echo "unexpected FEXCore revision: $FEX_REV" >&2; exit 1; }
[ -s "$FEX_SRC/CMakeLists.txt" ] || { echo "FEXCore Darwin source missing: $FEX_SRC" >&2; exit 1; }
[ -s "$FONT_TOOL_SRC" ] || { echo "Dear ImGui host font tool source missing" >&2; exit 1; }
echo "PS4 layer: AetherPS4 $CORE_REV, FEXCore $FEX_REV"
mkdir -p "$HOST_TOOLS"
if [ ! -x "$FONT_TOOL" ] || [ "$FONT_TOOL_SRC" -nt "$FONT_TOOL" ]; then
    clang++ -std=c++23 "$FONT_TOOL_SRC" -o "$FONT_TOOL"
fi
[ -x "$FONT_TOOL" ] || { echo "Dear ImGui host font tool did not build" >&2; exit 1; }
if [ ! -f "$FEX_BUILD/CMakeCache.txt" ]; then
    cmake -S "$FEX_SRC" -B "$FEX_BUILD" -G "Unix Makefiles" -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos \
        -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=17.4 -DCMAKE_SYSTEM_PROCESSOR=arm64 -DCMAKE_BUILD_TYPE=Release \
        -DBUILD_FEXCORE_ONLY=ON -DBUILD_FEXCORE_SMOKE=OFF -DBUILD_FEXCONFIG=OFF -DBUILD_TESTING=OFF -DBUILD_THUNKS=OFF \
        -DENABLE_LTO=OFF -DENABLE_CCACHE=ON -DENABLE_ASSERTIONS=OFF -DENABLE_JEMALLOC_GLIBC_ALLOC=OFF -DENABLE_OFFLINE_TELEMETRY=OFF \
        -DENABLE_FEX_ALLOCATOR=OFF -DTUNE_ARCH=generic -DTUNE_CPU=none -DCMAKE_CXX_FLAGS=-DMETA_NO_STD_FORWARD_DECLARATIONS
fi
if ! grep -q "^ENABLE_FEX_ALLOCATOR:BOOL=OFF" "$FEX_BUILD/CMakeCache.txt"; then
    cmake -DENABLE_FEX_ALLOCATOR=OFF "$FEX_BUILD"
    rm -f "$FEX_BUILD/External/rpmalloc/librpmalloc.a"
    RECONFIGURE_CORE=1
fi
make -C "$FEX_BUILD" -j"$JOBS" FEXCore Common CommonTools JemallocLibs
if [ ! -f "$CORE_BUILD/CMakeCache.txt" ]; then
    cmake -S "$BACHATA" -B "$CORE_BUILD" -G Ninja -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos -DCMAKE_OSX_ARCHITECTURES=arm64 \
        -DCMAKE_OSX_DEPLOYMENT_TARGET=17.4 -DCMAKE_BUILD_TYPE=Release -DENABLE_FEX_GUEST_CPU=ON \
        -DFEXCORE_GUEST_CPU_BUILD_DIR="$FEX_BUILD" -DFEXCORE_GUEST_CPU_SOURCE_DIR="$FEX_SRC" \
        -DENABLE_SHADPS4_IOS_LIB=ON -DENABLE_HUSK_MODULE=ON -DENABLE_DISCORD_RPC=OFF -DENABLE_UPDATER=OFF \
        -DIMGUI_FONT_EMBED_EXECUTABLE="$FONT_TOOL" -DALLOWS_ONESHOT_TIMERS_WITH_TIMEOUT_ZERO_EXITCODE=0
elif [ "$RECONFIGURE_CORE" = 1 ]; then
    cmake "$CORE_BUILD"
fi
ninja -C "$CORE_BUILD" huskps4
DYLIB="$CORE_BUILD/libhuskps4.dylib"
[ -s "$DYLIB" ] || { echo "CMake did not produce $DYLIB" >&2; exit 1; }
[ "$(lipo -archs "$DYLIB")" = arm64 ] || { echo "libhuskps4 is not arm64-only" >&2; exit 1; }
exports="$(nm -gU "$DYLIB" | awk '{print $3}')"
[ "$exports" = "_husk_console_module_v1" ] || { echo "unexpected libhuskps4 exports:" >&2; echo "$exports" >&2; exit 1; }
if nm -u "$DYLIB" | grep -q BreakGetJITMapping; then
    echo "libhuskps4 still references BreakpointJIT" >&2
    exit 1
fi
mkdir -p "$OUT"
install_name_tool -id @rpath/libhuskps4.dylib "$DYLIB"
install -m 755 "$DYLIB" "$OUT/libhuskps4.dylib"
printf 'AetherPS4 %s\nFEXCore %s\n' "$CORE_REV" "$FEX_REV" > "$OUT/libhuskps4.revision"
echo "libhuskps4.dylib: $(du -h "$OUT/libhuskps4.dylib" | cut -f1) -> $OUT"
