#!/bin/bash
# Phase 0 guest: a minimal aarch64 Linux that proves JIT -> TCG -> display -> input.
#
# Alpine, not Debian. The brief suggested a Debian cloud image, but for a first
# bring-up Alpine's netboot flavour is strictly better: a 15 MB kernel + initramfs
# that boots directly via -kernel/-initrd with no UEFI firmware, no disk image, no
# bootloader and no installer in the way. Under TCG on a phone, every second of
# guest boot costs real time, and every extra moving part is one more thing that
# can fail ambiguously on the first run.
#
# The edk2 firmware is also unpacked, because the ISO path is what Phase 1 will
# need once we boot a real Android image.
set -euo pipefail

HUSK_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$HUSK_ROOT/guests/phase0"
mkdir -p "$OUT"

ALPINE_VER="3.24.1"
ALPINE_BRANCH="v3.24"
BASE="https://dl-cdn.alpinelinux.org/alpine/$ALPINE_BRANCH/releases/aarch64"
NETBOOT="alpine-netboot-$ALPINE_VER-aarch64.tar.gz"

cd "$OUT"

if [ ! -s "$NETBOOT" ]; then
    echo "[get ] $NETBOOT"
    curl -fL --retry 3 -o "$NETBOOT.part" "$BASE/$NETBOOT"
    mv "$NETBOOT.part" "$NETBOOT"
else
    echo "[skip] $NETBOOT"
fi

echo "[sha ] verifying"
curl -fsL --retry 3 --retry-delay 2 "$BASE/$NETBOOT.sha256" -o "$NETBOOT.sha256"
shasum -a 256 -c "$NETBOOT.sha256"

if [ ! -s vmlinuz-virt ] || [ ! -s initramfs-virt ]; then
    echo "[tar ] unpacking missing kernel/initramfs files"
    tar -xf "$NETBOOT"
    if [ ! -s vmlinuz-virt ]; then
        kernel_src="$(find . -type f -name 'vmlinuz-virt' ! -path './vmlinuz-virt' -print -quit)"
        [ -n "$kernel_src" ] && cp "$kernel_src" ./vmlinuz-virt
    fi
    if [ ! -s initramfs-virt ]; then
        initramfs_src="$(find . -type f -name 'initramfs-virt' ! -path './initramfs-virt' -print -quit)"
        [ -n "$initramfs_src" ] && cp "$initramfs_src" ./initramfs-virt
    fi
fi

for required in vmlinuz-virt initramfs-virt; do
    [ -s "$required" ] || { echo "error: Alpine archive did not provide $required" >&2; exit 1; }
done

# edk2 firmware, for the Phase 1 ISO/disk path. QEMU source must already be fetched.
FW_SRC="$HUSK_ROOT/third_party/build/qemu-10.0.12-utm/pc-bios/edk2-aarch64-code.fd.bz2"
[ -s "$FW_SRC" ] || { echo "error: QEMU edk2 firmware archive missing: $FW_SRC" >&2; exit 1; }
if [ ! -s edk2-aarch64-code.fd ]; then
    echo "[bz2 ] unpacking edk2-aarch64-code.fd"
    bunzip2 -c "$FW_SRC" > edk2-aarch64-code.fd.part
    mv edk2-aarch64-code.fd.part edk2-aarch64-code.fd
fi
[ -s edk2-aarch64-code.fd ] || { echo "error: edk2 firmware extraction is empty" >&2; exit 1; }

echo "--- guests/phase0 ---"
ls -la "$OUT" | grep -vE '^total|\.part$'
