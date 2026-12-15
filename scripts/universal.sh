# Sourced by build.sh universal. Joins the arm64 and x86_64 builds in dist/ into one library for every Mac:
#   tt-player-engine-<version>-macos-universal.zip   the universal library, NOTICE.txt and BUILD-INFO.txt
#   SHA256SUMS-macos-universal.txt
# Build both first: `./build.sh` and `./build.sh --arch x86_64` (or download them from the release).

NAME=tt-player-engine-$VERSION
UNI=$ROOT/build/universal
rm -rf "${ROOT:?}/build/universal"
mkdir -p "$UNI/out"

for arch in arm64 x86_64; do
    zip=$DIST/$NAME-macos-$arch.zip
    [ -f "$zip" ] || { echo "missing $zip" >&2; exit 1; }
    mkdir -p "$UNI/$arch"
    unzip -q "$zip" -d "$UNI/$arch"
    [ "$(lipo -archs "$UNI/$arch/$LIB")" = "$arch" ] || { echo "$zip does not hold an $arch library" >&2; exit 1; }
done

# Both halves are built from the same sources, so they must carry the same license notice.
cmp -s "$UNI/arm64/NOTICE.txt" "$UNI/x86_64/NOTICE.txt" || { echo "NOTICE.txt differs between the builds" >&2; exit 1; }
cp "$UNI/arm64/NOTICE.txt" "$UNI/out/"
{ cat "$UNI/arm64/BUILD-INFO.txt"; echo; cat "$UNI/x86_64/BUILD-INFO.txt"; } >"$UNI/out/BUILD-INFO.txt"

lipo -create -output "$UNI/out/$LIB" "$UNI/arm64/$LIB" "$UNI/x86_64/$LIB"
codesign --force --sign - "$UNI/out/$LIB"
for arch in arm64 x86_64; do
    echo "== smoke test: universal, $arch"
    smoke_test "$UNI/out/$LIB" $arch
done

python3 scripts/archive.py "$DIST/$NAME-macos-universal.zip" "$UNI/out"
echo "$(sha256 "$DIST/$NAME-macos-universal.zip")  $NAME-macos-universal.zip" | tee "$DIST/SHA256SUMS-macos-universal.txt"
