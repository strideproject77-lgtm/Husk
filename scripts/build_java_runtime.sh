#!/bin/bash
# build_java_runtime.sh [apex-root] -- the files Husk's Dalvik runtime needs, laid out as Android's APEXes so ANDROID_*_ROOT work:
# libcore's jars and native libraries (ART APEX), ICU (i18n APEX), time zones (tzdata APEX), conscrypt, Husk's Java framework, and
# the platform's resources (framework-res.apk, stripped).
# The APEX root comes from the Lineage system image (see build_android_system.sh); output: build/java-runtime.
set -euo pipefail
R="$(cd "$(dirname "$0")/.." && pwd)"
APEX="${1:-${ANDROID_APEX_ROOT:-}}"
HTTP_LEGACY="${HTTP_LEGACY:-}"
FRAMEWORK_RES="${FRAMEWORK_RES:-}"
OUT="$R/build/java-runtime"
JDK="$(printenv HUSK_JDK || printenv JAVA_HOME || true)"
D8="$(printenv HUSK_D8 || echo "$R/third_party/tools/r8-8.5.35.jar")"
[ -n "$JDK" ] && [ -x "$JDK/bin/javac" ] || { echo "JDK 17 is required; set JAVA_HOME" >&2; exit 1; }
[ -s "$D8" ] || { echo "R8/D8 missing; run scripts/fetch_java_toolchain.sh" >&2; exit 1; }

[ -n "$APEX" ] && [ -d "$APEX" ] || {
    echo "usage: ANDROID_APEX_ROOT=<extracted Lineage APEX root> $0 [apex-root]" >&2
    exit 2
}
[ -f "$APEX/com.android.art/javalib/core-oj.jar" ] || { echo "invalid APEX root: missing com.android.art" >&2; exit 1; }
[ -s "$HTTP_LEGACY" ] || { echo "set HTTP_LEGACY to org.apache.http.legacy.jar from the same Android image" >&2; exit 1; }
[ -s "$FRAMEWORK_RES" ] || { echo "set FRAMEWORK_RES to framework-res.apk from the same Android image" >&2; exit 1; }

rm -rf "$OUT"
mkdir -p "$OUT"
copy() {
    local rel="$1"
    [ -s "$APEX/$rel" ] || { echo "missing required Android runtime file: $APEX/$rel" >&2; exit 1; }
    mkdir -p "$OUT/$(dirname "$rel")"
    cp "$APEX/$rel" "$OUT/$rel"
}
for j in core-oj core-libart okhttp bouncycastle apache-xml; do copy "com.android.art/javalib/$j.jar"; done
for l in libandroidio libbase libc++ libexpat libjavacore libnativehelper libopenjdk; do copy "com.android.art/lib64/$l.so"; done
copy com.android.i18n/javalib/core-icu4j.jar
for l in libicu libicui18n libicuuc libicu_jni libandroidicu; do
    f="com.android.i18n/lib64/$l.so"
    [ ! -s "$APEX/$f" ] || copy "$f"
done
[ -d "$APEX/com.android.i18n/etc/icu" ] || { echo "missing ICU data in APEX root" >&2; exit 1; }
mkdir -p "$OUT/com.android.i18n/etc"
cp -R "$APEX/com.android.i18n/etc/icu" "$OUT/com.android.i18n/etc/"
[ -d "$APEX/com.android.tzdata/etc" ] || { echo "missing timezone data in APEX root" >&2; exit 1; }
mkdir -p "$OUT/com.android.tzdata"
cp -R "$APEX/com.android.tzdata/etc" "$OUT/com.android.tzdata/"
copy com.android.conscrypt/javalib/conscrypt.jar
for l in libjavacrypto libcrypto libssl; do copy "com.android.conscrypt/lib64/$l.so"; done
HUSK_JDK="$JDK" HUSK_D8="$D8" "$R/src/java-framework/build.sh" "$OUT/husk-framework.dex"
cp "$HTTP_LEGACY" "$OUT/org.apache.http.legacy.jar"
python3 "$R/tools/strip_framework_res.py" "$FRAMEWORK_RES" "$OUT/framework-res.apk"
if [ "${HUSK_AOSP:-0}" != "0" ]; then
    ANDROID_SYSROOT="${ANDROID_SYSROOT:-}"
    if [ -n "$ANDROID_SYSROOT" ] && [ -d "$ANDROID_SYSROOT" ]; then
        "$R/scripts/copy_aosp_bundle.sh" "$ANDROID_SYSROOT" "$OUT/aosp"
    else
        echo "HUSK_AOSP is enabled but ANDROID_SYSROOT is missing; set HUSK_AOSP=0 to omit it" >&2
        exit 1
    fi
fi
[ -s "$OUT/husk-framework.dex" ] || { echo "Java framework build produced no DEX" >&2; exit 1; }
[ -s "$OUT/framework-res.apk" ] || { echo "framework resource extraction produced no APK" >&2; exit 1; }
du -sh "$OUT"
