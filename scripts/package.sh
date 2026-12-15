# Sourced by build.sh. Writes the release files to dist/:
#   tt-player-engine-<version>-<os>-<arch>.zip   the library, NOTICE.txt and BUILD-INFO.txt
#   tt-player-engine-<version>-source.tar        the complete corresponding source: archives, patches, build scripts
#   SHA256SUMS-<os>-<arch>.txt

NAME=tt-player-engine-$VERSION
REPO=https://github.com/leehunz/tt-player-engine

heading() { printf '\n%s\n%s\n%s\n' "${RULE//-/=}" "$1" "$RULE"; }
RULE=-------------------------------------------------------------------------------

license_text() { # component, license file as written in sources.txt
    case "$2" in
        @*) cat "$ROOT/${2#@}" ;;
        *.h) sed '/\*\//q' "$SRC/$1/$2" ;; # the license is the first comment of the header
        *) cat "$SRC/$1/$2" ;;
    esac | tr -d '\r\f'
}

# Components that this system's build really uses.
shipped() {
    if [ $OS = windows ]; then sources; else sources | grep -v '^nv-codec-headers|'; fi
}

write_notice() {
    cat <<TEXT
TT Player engine $VERSION

$LIB is mpv, linked together with FFmpeg and the other libraries listed below.
As a whole it is licensed under the GNU Lesser General Public License, version 2.1
or later. All license texts follow the list.

You may modify $LIB or replace it with your own compatible build of
libmpv, and you may reverse engineer an application that uses it in order to debug
such changes.

The complete corresponding source code, including the build scripts, can be
downloaded free of charge from
  $REPO/releases/tag/v$VERSION
as $NAME-source.tar.

TEXT
    shipped | while IFS='|' read -r name version license _ _ _; do
        printf '  %-17s %-10s %s\n' "$name" "$version" "$license"
    done
    if [ $OS = windows ]; then
        printf '  %-28s %s\n' "MinGW-w64 runtime" "ZPL-2.1 and others" "LLVM runtimes" "Apache-2.0 WITH LLVM-exception"
    fi
    shipped | while IFS='|' read -r name version license files _ _; do
        heading "$name $version ($license)"
        IFS=',' read -ra list <<<"$files"
        for file in "${list[@]}"; do license_text "$name" "$file"; done
    done
    if [ $OS = windows ]; then
        heading "MinGW-w64 runtime"
        tr -d '\r\f' <"$MINGW_PREFIX/share/licenses/crt/COPYING.MinGW-w64-runtime.txt"
        heading "MinGW-w64 winpthreads"
        tr -d '\r\f' <"$MINGW_PREFIX/share/licenses/winpthreads/COPYING"
        heading "LLVM runtimes: compiler-rt, libc++, libunwind"
        tr -d '\r\f' <"$MINGW_PREFIX/share/licenses/compiler-rt/LICENSE"
    fi
    heading "GNU Lesser General Public License, version 2.1"
    tr -d '\r\f' <"$SRC/ffmpeg/COPYING.LGPLv2.1"
}

write_build_info() {
    echo "TT Player engine $VERSION ($OS $ARCH)"
    echo
    echo "Compiler"
    clang --version | head -n 1
    echo
    echo "Tools"
    echo "meson $(meson --version)"
    nasm --version | head -n 1
    if [ $OS = windows ]; then
        pacman -Q | grep -E '^mingw-w64-clang-x86_64-(lld|compiler-rt|crt|headers|winpthreads|libc\+\+|libunwind)(-git)? '
    fi
    echo
    echo "FFmpeg configuration"
    sed -n 's/^#define FFMPEG_CONFIGURATION "\(.*\)".*/\1/p' "$OBJ/ffmpeg/config.h"
    echo
    echo "mpv configuration"
    sed -n 's/^#define CONFIGURATION "\(.*\)".*/\1/p' "$OBJ/mpv/config.h"
}

write_notice >"$OUT/NOTICE.txt"
write_build_info >"$OUT/BUILD-INFO.txt"
mkdir -p "$DIST"
python3 scripts/archive.py "$DIST/$NAME-$OS-$ARCH.zip" "$OUT"

# Only the archives that sources.txt names, so that leftovers in cache/ never end up in a release.
BUNDLE=$BUILD/bundle
rm -rf "${BUILD:?}/bundle"
mkdir -p "$BUNDLE/$NAME-source/cache"
cp -R README.md LICENSE VERSION sources.txt build.sh build.ps1 scripts patches licenses "$BUNDLE/$NAME-source/"
sources | while IFS='|' read -r name version _ _ _ url; do
    cp "$CACHE/$(archive_name "$name" "$version" "$url")" "$BUNDLE/$NAME-source/cache/"
done
python3 scripts/archive.py "$DIST/$NAME-source.tar" "$BUNDLE/$NAME-source"

for file in "$NAME-$OS-$ARCH.zip" "$NAME-source.tar"; do
    echo "$(sha256 "$DIST/$file")  $file"
done | tee "$DIST/SHA256SUMS-$OS-$ARCH.txt"
