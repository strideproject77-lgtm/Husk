#!/bin/bash
# Husk: build everything from a clean checkout to the IPA, in order.
#
# Runs on macOS with Xcode. Usage: ./scripts/ci_build.sh [output.ipa]
set -euo pipefail

HUSK_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$HUSK_ROOT/build/Husk.ipa}"
cd "$HUSK_ROOT"

step() { printf '\n\033[1;34m##### %s\033[0m\n' "$*"; }

step "fetch QEMU and base sources"
./scripts/fetch_sources.sh

# Build the mandatory PS4 dylib before the long QEMU/ANGLE stages.
export BACHATA_DIR="${BACHATA_DIR:-$HUSK_ROOT/third_party/sources/aetherps4-husk}"
export HUSK_FEX_DIR="${HUSK_FEX_DIR:-$HUSK_ROOT/third_party/sources/aetherps4-fex}"
export BACHATA_REF="${BACHATA_REF:-husk}"
export HUSK_FEX_REF="${HUSK_FEX_REF:-fex-snapshot}"
export BACHATA_COMMIT="${BACHATA_COMMIT:-03c2deba16f6450f651a51b0e6ae45b66305022b}"
export HUSK_FEX_COMMIT="${HUSK_FEX_COMMIT:-220ab1e6d5aec14e43428f97c75530fc0113ce08}"
step "PS4 source preflight"
./scripts/fetch_ps4_sources.sh
step "FEXCore + PS4 console module"
./scripts/build_ps4_ios.sh

step "dependencies: libffi glib pixman libucontext libslirp"
./scripts/build_ios.sh libffi glib pixman libucontext libslirp

if [ ! -f build/ios-arm64/sysroot/lib/libANGLE-shared.dylib ]; then
    step "ANGLE (EGL/GLES over Metal)"
    ./scripts/build_angle_ios.sh
fi

if [ ! -f build/ios-arm64/sysroot/lib/libvirglrenderer.a ]; then
    step "libepoxy + virglrenderer"
    # build_ios.sh's cross environment, which the GPU script assumes is set.
    PKG_CONFIG_LIBDIR="$HUSK_ROOT/build/ios-arm64/sysroot/lib/pkgconfig:$HUSK_ROOT/build/ios-arm64/sysroot/share/pkgconfig" \
        ./scripts/build_gpu_ios.sh
fi

step "QEMU"
./scripts/build_ios.sh qemu

step "integrate Husk sources into QEMU, then rebuild it"
./scripts/integrate_husk.sh
./scripts/build_ios.sh qemurebuild

step "guest kernel + firmware"
./scripts/fetch_phase0_guest.sh

if [ ! -d build/ios-arm64/lib/MoltenVK.xcframework ]; then
    step "MoltenVK (Vulkan over Metal, for Unreal Engine games)"
    ./scripts/build_moltenvk_ios.sh
fi

step "on-device pairing (Rust)"
./scripts/build_rppairing_ios.sh

# Android 17's runtime adds about 170 MB to the IPA, so it is asked for. iOS loads only code signed with the app, so unlike
# the Android 17 system, which Husk downloads, it cannot be fetched later.
if [ "${HUSK_KERNARIUM:-0}" = 1 ]; then
    step "Kernarium runtime (Android 17)"
    ./scripts/fetch_kernarium_frameworks.sh
else
    rm -rf src/app/Frameworks/Kernarium
fi

step "app + IPA"
mkdir -p "$(dirname "$OUT")"
./scripts/package_ipa.sh "$OUT"
./scripts/package_ipa.sh --trollstore "${OUT%.ipa}.tipa"
