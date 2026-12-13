# Sourced by build.sh. Stops the build when the library is not what the README promises.

OUT=$ROOT/build/out
rm -rf "${ROOT:?}/build/out"
mkdir -p "$OUT"
cp "$OBJ/mpv/$LIB" "$OUT/$LIB"
if [ $OS = windows ]; then
    llvm-strip "$OUT/$LIB"
else
    strip -x "$OUT/$LIB"
    codesign --force --sign - "$OUT/$LIB"
fi

fail() { echo "CHECK FAILED: $*" >&2; exit 1; }

# License: both projects record how they were configured.
grep -q '^#define FFMPEG_LICENSE "LGPL version 2.1 or later"' "$OBJ/ffmpeg/config.h" || fail "FFmpeg is not LGPL 2.1+"
grep -q '^#define HAVE_GPL 0' "$OBJ/mpv/config.h" || fail "mpv was built with GPL code"

# Dependencies: everything that does not belong to the operating system must be inside the library.
if [ $OS = windows ]; then
    for dll in $(llvm-objdump -p "$OUT/$LIB" | tr -d '\r' | sed -n 's/.*DLL Name: //p'); do
        case "$dll" in
            api-ms-win-*) ;;
            *) [ -f "$(cygpath -S)/$dll" ] || fail "needs $dll, which is not part of Windows" ;;
        esac
    done
else
    if otool -L "$OUT/$LIB" | tail -n +3 | grep -vE '^[[:space:]]+(/usr/lib|/System/Library)/'; then
        fail "needs a library that is not part of macOS"
    fi
fi

# The build folder must not leak into the library, in either spelling of a Windows path.
for path in "$ROOT" "$([ $OS = windows ] && cygpath -m "$ROOT" || echo "$ROOT")"; do
    if grep -aqF "$path" "$OUT/$LIB"; then fail "contains the local path $path"; fi
done

for decoder in ASS SUBRIP WEBVTT MOVTEXT PGSSUB DVDSUB DVBSUB SAMI CCAPTION; do
    grep -q "^#define CONFIG_${decoder}_DECODER 1" "$OBJ/ffmpeg/config_components.h" || fail "no $decoder subtitle decoder"
done

python3 scripts/smoke_test.py "$OUT/$LIB"
echo "== checks passed: $LIB, $(($(wc -c <"$OUT/$LIB") / 1024 / 1024)) MB"
