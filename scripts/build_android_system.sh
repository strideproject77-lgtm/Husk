#!/bin/bash
# Extract Android fonts, CA roots, APEX modules and framework resources from Lineage.
# Build Husk's Java runtime from those exact system-image inputs.
set -euo pipefail
HUSK_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [ "$#" -ne 1 ]; then
    echo "usage: build_android_system.sh <vda.qcow2|vda.raw>" >&2
    exit 2
fi
IMG="$1"
OUT="$HUSK_ROOT/build/android-system"
RUNTIME_INPUT="$HUSK_ROOT/build/android-runtime-inputs"
APEX_OUT="$RUNTIME_INPUT/apex"
FRAMEWORK_OUT="$RUNTIME_INPUT/framework"
DEBUGFS="$(command -v debugfs || true)"
if [ -z "$DEBUGFS" ]; then
    for candidate in /opt/homebrew/opt/e2fsprogs/sbin/debugfs /usr/local/opt/e2fsprogs/sbin/debugfs; do
        if [ -x "$candidate" ]; then DEBUGFS="$candidate"; break; fi
    done
fi
[ -s "$IMG" ] || { echo "Lineage image is missing or empty: $IMG" >&2; exit 1; }
command -v qemu-img >/dev/null || { echo "qemu-img is required" >&2; exit 1; }
command -v gpt >/dev/null || { echo "gpt is required" >&2; exit 1; }
[ -n "$DEBUGFS" ] && [ -x "$DEBUGFS" ] || { echo "debugfs is required; install e2fsprogs" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
RAW="$IMG"
case "$IMG" in
    *.qcow2)
        echo "==> converting Lineage image to raw"
        qemu-img convert -p -O raw "$IMG" "$WORK/vda.raw"
        RAW="$WORK/vda.raw"
        ;;
esac

echo "==> extracting Android system partition"
python3 - "$RAW" "$WORK" <<'PY'
import os, struct, subprocess, sys
raw, work = sys.argv[1], sys.argv[2]
result = subprocess.run(["gpt", "-r", "show", raw], capture_output=True, text=True, check=True)
start = None
for line in result.stdout.splitlines():
    fields = line.split()
    if len(fields) >= 4 and fields[2:4] == ["2", "GPT"]:
        start = int(fields[0])
        break
if start is None:
    raise SystemExit("GPT partition 2 (super) not found")
base = start * 512
with open(raw, "rb") as image:
    image.seek(base + 12288)
    header = image.read(256)
    if len(header) < 256:
        raise SystemExit("truncated Android super metadata header")
    magic, _, _, header_size = struct.unpack_from("<IHHI", header, 0)
    if magic != 0x414C5030:
        raise SystemExit("unexpected Android super metadata magic")
    offset = 12 + 32
    table_size = struct.unpack_from("<I", header, offset)[0]
    offset += 4 + 32
    descriptors = [struct.unpack_from("<III", header, offset + 12 * i) for i in range(4)]
    image.seek(base + 12288 + header_size)
    tables = image.read(table_size)
    if len(tables) != table_size:
        raise SystemExit("truncated Android super metadata tables")
    (part_offset, part_count, part_size), (extent_offset, extent_count, extent_size) = descriptors[:2]
    extents = [struct.unpack_from("<QIQI", tables, extent_offset + extent_size * i)
               for i in range(extent_count)]
    found = False
    for index in range(part_count):
        entry = tables[part_offset + part_size * index:part_offset + part_size * (index + 1)]
        name = entry[:36].split(b"\0")[0].decode("utf-8", "replace")
        _, first_extent, num_extents, _ = struct.unpack_from("<IIII", entry, 36)
        if name != "system":
            continue
        found = True
        target = os.path.join(work, "system.img")
        with open(target, "wb") as output:
            for extent_index in range(first_extent, first_extent + num_extents):
                sectors, _, data_sector, _ = extents[extent_index]
                image.seek(base + data_sector * 512)
                remaining = sectors * 512
                while remaining:
                    block = image.read(min(remaining, 64 << 20))
                    if not block:
                        raise SystemExit("truncated system partition extent")
                    output.write(block)
                    remaining -= len(block)
        if os.path.getsize(target) == 0:
            raise SystemExit("system partition extracted empty")
        break
    if not found:
        raise SystemExit("system logical partition not found in super metadata")
PY

rm -rf "$OUT" "$RUNTIME_INPUT"
mkdir -p "$OUT/etc" "$OUT/fonts" "$OUT/cacerts" "$APEX_OUT" "$FRAMEWORK_OUT" "$WORK/dump"
echo "==> extracting system fonts"
"$DEBUGFS" -R "rdump /system/fonts $WORK/dump" "$WORK/system.img" >/dev/null
[ -d "$WORK/dump/fonts" ] || { echo "Lineage system image has no fonts directory" >&2; exit 1; }
find "$WORK/dump/fonts" -type f ! -name '*CJK*' -size +100c -exec cp {} "$OUT/fonts/" \;
for file in fonts.xml font_fallback.xml; do
    "$DEBUGFS" -R "dump /system/etc/$file $OUT/etc/$file" "$WORK/system.img" >/dev/null 2>&1
    [ -s "$OUT/etc/$file" ] || { echo "missing font config: $file" >&2; exit 1; }
done
[ -n "$(find "$OUT/fonts" -type f -print -quit)" ] || { echo "no usable system fonts extracted" >&2; exit 1; }

extract_apex() {
    local module="$1"
    local archive="$WORK/$module.archive"
    local payload="$WORK/$module-payload.img"
    local destination="$APEX_OUT/$module"
    local extension found=0
    for extension in apex capex; do
        if "$DEBUGFS" -R "dump /system/apex/$module.$extension $archive" "$WORK/system.img" >/dev/null 2>&1 && [ -s "$archive" ]; then
            found=1
            break
        fi
    done
    [ "$found" -eq 1 ] || { echo "missing APEX module: $module" >&2; exit 1; }
    python3 - "$archive" "$payload" <<'PY'
import io, sys, zipfile
source, destination = sys.argv[1:3]
with zipfile.ZipFile(source) as outer:
    if "original_apex" in outer.namelist():
        with zipfile.ZipFile(io.BytesIO(outer.read("original_apex"))) as inner:
            payload = inner.read("apex_payload.img")
    else:
        payload = outer.read("apex_payload.img")
with open(destination, "wb") as output:
    output.write(payload)
PY
    [ -s "$payload" ] || { echo "empty APEX payload: $module" >&2; exit 1; }
    mkdir -p "$destination"
    "$DEBUGFS" -R "rdump / $destination" "$payload" >/dev/null
    echo "  extracted $module"
}
echo "==> extracting ART, ICU, tzdata and Conscrypt"
for module in com.android.art com.android.i18n com.android.tzdata com.android.conscrypt; do
    extract_apex "$module"
done
if [ -d "$APEX_OUT/com.android.conscrypt/cacerts" ]; then
    cp "$APEX_OUT/com.android.conscrypt/cacerts/"* "$OUT/cacerts/"
fi
[ -n "$(find "$OUT/cacerts" -type f -print -quit)" ] || { echo "no Conscrypt CA certificates extracted" >&2; exit 1; }
for file in framework-res.apk org.apache.http.legacy.jar; do
    "$DEBUGFS" -R "dump /system/framework/$file $FRAMEWORK_OUT/$file" "$WORK/system.img" >/dev/null 2>&1
    [ -s "$FRAMEWORK_OUT/$file" ] || { echo "missing Android framework file: $file" >&2; exit 1; }
done

JDK="$(printenv HUSK_JDK || printenv JAVA_HOME || true)"
D8="$(printenv HUSK_D8 || echo "$HUSK_ROOT/third_party/tools/r8-8.5.35.jar")"
[ -n "$JDK" ] && [ -x "$JDK/bin/javac" ] || { echo "JDK 17 is required; set JAVA_HOME" >&2; exit 1; }
[ -s "$D8" ] || { echo "R8/D8 missing; run scripts/fetch_java_toolchain.sh" >&2; exit 1; }
echo "==> building Java framework/runtime"
ANDROID_APEX_ROOT="$APEX_OUT" HTTP_LEGACY="$FRAMEWORK_OUT/org.apache.http.legacy.jar" \
FRAMEWORK_RES="$FRAMEWORK_OUT/framework-res.apk" HUSK_JDK="$JDK" HUSK_D8="$D8" \
    "$HUSK_ROOT/scripts/build_java_runtime.sh" "$APEX_OUT"
rm -rf "$RUNTIME_INPUT"
echo "==> Android assets: $(find "$OUT/fonts" -type f | wc -l | tr -d ' ') fonts, $(find "$OUT/cacerts" -type f | wc -l | tr -d ' ') CA certificates"
echo "==> Java runtime: $(du -sh "$HUSK_ROOT/build/java-runtime" | cut -f1)"
