#!/usr/bin/env bash
# Builds the TT Player engine: one LGPL libmpv library with FFmpeg and libass linked into it.
#
#   ./build.sh            build everything, test the result, and write the release files to dist/
#   ./build.sh fetch      only download and verify the pinned sources into cache/
#   ./build.sh clean      remove build/ (the downloads in cache/ are kept)
#
# Windows: run it through build.ps1, which sets up a private MSYS2 (CLANG64) environment.
# macOS:   needs Xcode command line tools and `brew install python ninja nasm pkgconf`.
#
# Two rules keep the library under the LGPL. scripts/check.sh fails the build if either is broken:
#   - FFmpeg is configured without --enable-gpl, --enable-version3 and --enable-nonfree.
#   - mpv is configured with -Dgpl=false.
set -euo pipefail
cd "$(dirname "$0")"

ROOT=$(pwd -P)
CACHE=$ROOT/cache
SRC=$ROOT/build/src
OBJ=$ROOT/build/obj
PREFIX=$ROOT/build/prefix
DIST=$ROOT/dist
VERSION=$(cat VERSION)
JOBS=$(getconf _NPROCESSORS_ONLN)

case "$(uname -s)" in
    MINGW* | MSYS*)
        [ "${MSYSTEM:-}" = CLANG64 ] || { echo "Run build.ps1, or use the MSYS2 CLANG64 shell." >&2; exit 1; }
        OS=windows ARCH=x64 LIB=libmpv-2.dll
        ;;
    Darwin)
        OS=macos ARCH=$(uname -m) LIB=libmpv.2.dylib
        export MACOSX_DEPLOYMENT_TARGET=11.0
        ;;
    *) echo "Unsupported system: $(uname -s)" >&2; exit 1 ;;
esac
export CC=clang CXX=clang++
export PKG_CONFIG_LIBDIR=$PREFIX/lib/pkgconfig
# Identical sources should give identical output, so no build dates or local paths go into the binary.
export SOURCE_DATE_EPOCH=0
export CFLAGS="-ffile-prefix-map=$ROOT=." CXXFLAGS="-ffile-prefix-map=$ROOT=."

# Prints "name|version|license|license files|sha256|url" for every entry of sources.txt.
sources() { sed -e '/^#/d' -e '/^ *$/d' -e 's/ *| */|/g' "$ROOT/sources.txt"; }

archive_name() { # name version url
    case "$3" in *.tar.xz) echo "$1-$2.tar.xz" ;; *) echo "$1-$2.tar.gz" ;; esac
}

sha256() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }

fetch() {
    mkdir -p "$CACHE"
    sources | while IFS='|' read -r name version _ _ sha url; do
        local file=$CACHE/$(archive_name "$name" "$version" "$url")
        if [ ! -f "$file" ]; then
            echo "-- $url"
            curl -fL --retry 3 -sS -o "$file.part" "$url"
            mv "$file.part" "$file"
        fi
        [ "$(sha256 "$file")" = "$sha" ] || { echo "SHA-256 mismatch: $file" >&2; exit 1; }
    done
}

# Unpacks every archive to build/src/<name>, whatever its top folder is called, and applies patches/<name>-*.patch.
extract() {
    sources | while IFS='|' read -r name version _ _ sha url; do
        local dir=$SRC/$name patch
        for patch in "$ROOT/patches/$name"-*.patch; do
            [ -f "$patch" ] && sha="$sha $(sha256 "$patch")"
        done
        [ "$(cat "$dir/.id" 2>/dev/null)" = "$sha" ] && continue
        rm -rf "$dir" "$OBJ/$name"
        mkdir -p "$dir"
        tar -xf "$CACHE/$(archive_name "$name" "$version" "$url")" -C "$dir" --strip-components=1
        for patch in "$ROOT/patches/$name"-*.patch; do
            [ ! -f "$patch" ] || patch -d "$dir" -p1 --forward <"$patch"
        done
        echo "$sha" >"$dir/.id"
    done
}

# Runs build_<name> once. A component is rebuilt when its source, its recipe or anything built before it changes.
CHAIN=
component() {
    local name=$1 fn=build_${1//-/_}
    CHAIN=$( (echo "$CHAIN"; cat "$SRC/$name/.id"; declare -f "$fn" meson_build meson_compile; echo "$CFLAGS") | (sha256sum 2>/dev/null || shasum -a 256) | cut -d' ' -f1)
    local stamp=$OBJ/$name.done
    [ "$(cat "$stamp" 2>/dev/null)" = "$CHAIN" ] && return
    echo "== $name"
    rm -rf "${OBJ:?}/$name"
    mkdir -p "$OBJ/$name"
    # Written out because `set -e` has no effect inside a command that is followed by `||`.
    local status=0
    set +e
    (set -e; cd "$OBJ/$name"; "$fn" "$SRC/$name") >"$OBJ/$name.log" 2>&1
    status=$?
    set -e
    if [ $status != 0 ]; then
        tail -n 40 "$OBJ/$name.log" >&2
        echo "FAILED: $name (see $OBJ/$name.log)" >&2
        exit 1
    fi
    echo "$CHAIN" >"$stamp"
}

# Every optional feature is off unless a recipe turns it on. Otherwise the result would depend on
# whatever libraries happen to be installed, and so would its license.
meson_build() {
    meson_compile "$@" --prefix="$PREFIX"
    meson install
}

meson_compile() {
    local src=$1
    shift
    meson setup . "$src" --libdir=lib --buildtype=release --default-library=static \
        --prefer-static --wrap-mode=nodownload --auto-features=disabled -Db_ndebug=true "$@"
    ninja -j "$JOBS"
}

build_zlib() {
    cp -R "$1"/. .
    if [ $OS = windows ]; then
        make -f win32/Makefile.gcc -j "$JOBS" CC=clang AR=llvm-ar RC=llvm-windres STRIP=llvm-strip CFLAGS="-O3 $CFLAGS" libz.a
        mkdir -p "$PREFIX/include" "$PREFIX/lib/pkgconfig"
        cp zlib.h zconf.h "$PREFIX/include/"
        cp libz.a "$PREFIX/lib/"
        sed -e "s|@prefix@|$PREFIX|; s|@exec_prefix@|$PREFIX|; s|@libdir@|$PREFIX/lib|; s|@sharedlibdir@|$PREFIX/lib|" \
            -e "s|@includedir@|$PREFIX/include|; s|@VERSION@|$(sed -n 's/^#define ZLIB_VERSION "\(.*\)"/\1/p' zlib.h)|" \
            zlib.pc.in >"$PREFIX/lib/pkgconfig/zlib.pc"
    else
        CFLAGS="-O3 $CFLAGS" ./configure --static --prefix="$PREFIX"
        make -j "$JOBS" install
    fi
}

build_dav1d() { meson_build "$1" -Denable_tools=false -Denable_tests=false; }

build_nv_codec_headers() {
    cp -R "$1"/. .
    make install PREFIX="$PREFIX"
}

# FFmpeg reads DASH manifests with it.
build_libxml2() { meson_build "$1" -Dpush=enabled -Dsax1=enabled; }

# Decoding, demuxing and filtering only. The encoders that stay are for screenshots (PNG, JPEG).
# The only capture "device" is lavfi, the test signal generator (av://lavfi:testsrc2) that automated tests play.
build_ffmpeg() {
    local options=()
    if [ $OS = windows ]; then
        options=(--target-os=mingw32 --enable-w32threads --enable-schannel --enable-d3d11va --enable-dxva2
            --enable-ffnvcodec --enable-cuda --enable-cuda-llvm --enable-nvdec --ar=llvm-ar --nm=llvm-nm)
    else
        options=(--enable-pthreads --enable-securetransport --enable-videotoolbox --enable-audiotoolbox)
    fi
    "$1/configure" --prefix="$PREFIX" --arch="$(uname -m)" --cc=clang --cxx=clang++ \
        --pkg-config=pkgconf --pkg-config-flags=--static --extra-cflags="$CFLAGS" \
        --enable-static --disable-shared --disable-autodetect --disable-programs --disable-doc --disable-debug \
        --disable-indevs --enable-indev=lavfi --disable-outdevs --enable-zlib --enable-libdav1d --enable-libxml2 --disable-encoders --enable-encoder=png,mjpeg \
        "${options[@]}"
    # The library reports its own configuration. Keep this machine's paths out of it.
    sed "/^#define FFMPEG_CONFIGURATION/s|$ROOT|.|g" config.h >config.h.tmp
    mv config.h.tmp config.h
    make -j "$JOBS"
    make install
}

build_freetype() { meson_build "$1" -Dzlib=system; }

build_harfbuzz() {
    meson_build "$1" -Dfreetype=enabled -Draster=disabled -Dvector=disabled -Dgpu=disabled -Dsubset=disabled \
        -Dtests=disabled -Dutilities=disabled
}

build_fribidi() { meson_build "$1" -Ddocs=false -Dbin=false -Dtests=false; }

build_libunibreak() {
    CFLAGS="-O2 $CFLAGS" "$1/configure" --prefix="$PREFIX" --disable-shared --enable-static
    make -j "$JOBS" install
}

# System fonts come from DirectWrite or Core Text, so fontconfig is not needed.
build_libass() {
    meson_build "$1" -Dasm=enabled -Dlibunibreak=enabled \
        "-D$([ $OS = windows ] && echo directwrite || echo coretext)=enabled"
}

build_fast_float() {
    mkdir -p "$PREFIX/include"
    cp -R "$1/include/fast_float" "$PREFIX/include/"
}

# Headers only. libplacebo includes them even when its Vulkan backend is off.
build_vulkan_headers() {
    mkdir -p "$PREFIX/include"
    cp -R "$1/include/vulkan" "$1/include/vk_video" "$PREFIX/include/"
}

# mpv needs libplacebo for colour handling, but TT Player draws through mpv's own OpenGL renderer,
# so none of libplacebo's GPU backends are built.
build_libplacebo() { CPATH=$PREFIX/include meson_build "$1" -Ddemos=false; }

build_mpv() {
    local options=()
    if [ $OS = windows ]; then
        # -static links the compiler and C++ runtimes into the DLL, so it only needs what Windows ships.
        options=(-Dwasapi=enabled -Dwin32-threads=enabled -Dd3d-hwaccel=enabled -Dd3d9-hwaccel=enabled
            -Dcuda-hwaccel=enabled -Dcuda-interop=enabled "-Dc_link_args=-static" "-Dcpp_link_args=-static")
    else
        # b_lundef: report missing functions when linking, not when an application loads the library.
        options=(-Dcoreaudio=enabled -Dcocoa=enabled -Dgl-cocoa=enabled -Dvideotoolbox-gl=enabled -Db_lundef=true)
    fi
    # Not installed: the install path would become part of the library's version information.
    meson_compile "$1" --default-library=shared -Dgpl=false -Dlibmpv=true -Dcplayer=false -Dbuild-date=false \
        -Dlibavdevice=enabled -Dzlib=enabled -Dvector=enabled -Dplain-gl=enabled "${options[@]}"
}

case "${1:-all}" in
    fetch) fetch; exit ;;
    clean) rm -rf "${ROOT:?}/build"; exit ;;
    all) ;;
    *) echo "Usage: $0 [fetch|clean]" >&2; exit 1 ;;
esac

fetch
if [ $OS = macos ]; then
    # Homebrew's Python does not accept extra packages, so Meson and the Jinja2 that libplacebo's
    # build needs get an environment of their own.
    VENV=$ROOT/.toolchain/python
    if [ ! -x "$VENV/bin/meson" ]; then
        python3 -m venv "$VENV"
        "$VENV/bin/pip" install --quiet --disable-pip-version-check meson==1.12.1 jinja2==3.1.6
    fi
    export PATH=$VENV/bin:$PATH
fi
mkdir -p "$SRC" "$OBJ" "$PREFIX"
extract
component zlib
component dav1d
[ $OS = windows ] && component nv-codec-headers
component libxml2
component ffmpeg
component freetype
component harfbuzz
component fribidi
component libunibreak
component libass
component fast_float
component vulkan-headers
component libplacebo
component mpv

. scripts/check.sh
. scripts/package.sh
