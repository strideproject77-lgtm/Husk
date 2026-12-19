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
curl -fsL "$BASE/$NETBOOT.sha256" -o "$NETBOOT.sha256"
shasum -a 256 -c "$NETBOOT.sha256"

if [ ! -s vmlinuz-virt ] || [ ! -s initramfs-virt ]; then
    echo "[tar ] extracting kernel + initramfs"
    tar -xf "$NETBOOT"
    kernel="$(find . -type f -name vmlinuz-virt -print -quit)"
    initrd="$(find . -type f -name initramfs-virt -print -quit)"
    [ -n "$kernel" ] && [ -s "$kernel" ] || { echo "Alpine archive has no vmlinuz-virt" >&2; exit 1; }
    [ -n "$initrd" ] && [ -s "$initrd" ] || { echo "Alpine archive has no initramfs-virt" >&2; exit 1; }
    cp "$kernel" ./vmlinuz-virt
    cp "$initrd" ./initramfs-virt
fi

[ -s vmlinuz-virt ] || { echo "missing guest kernel: $OUT/vmlinuz-virt" >&2; exit 1; }
[ -s initramfs-virt ] || { echo "missing guest initramfs: $OUT/initramfs-virt" >&2; exit 1; }

# edk2 firmware, required by the Phase 1 disk/UEFI path and package validation.
FW_SRC="$HUSK_ROOT/third_party/build/qemu-10.0.12-utm/pc-bios/edk2-aarch64-code.fd.bz2"
if [ ! -s edk2-aarch64-code.fd ]; then
    [ -s "$FW_SRC" ] || { echo "missing QEMU edk2 firmware source: $FW_SRC" >&2; exit 1; }
    echo "[bz2 ] unpacking edk2-aarch64-code.fd"
    bunzip2 -c "$FW_SRC" > edk2-aarch64-code.fd
fi
[ -s edk2-aarch64-code.fd ] || { echo "edk2 firmware extraction failed" >&2; exit 1; }

echo "--- guests/phase0 ---"
ls -lh vmlinuz-virt initramfs-virt edk2-aarch64-code.fd
