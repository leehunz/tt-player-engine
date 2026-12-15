# TT Video engine

The playback engine of TT Video: [mpv](https://mpv.io) as a library, with [FFmpeg](https://ffmpeg.org),
[libass](https://github.com/libass/libass) and everything else it needs linked into one file.

- **One file.** `libmpv-2.dll` on Windows and `libmpv.2.dylib` on macOS. It only depends on libraries that
  are part of the operating system.
- **LGPL 2.1 or later as a whole.** No GPL or non-free code is compiled in. The build stops if that changes.
- **Pinned and complete.** Every third-party source is a released version with a fixed SHA-256, and every
  release includes the sources it was built from.

It is an ordinary libmpv with the standard [client API](https://github.com/mpv-player/mpv/tree/master/include/mpv),
so other applications can use it too.

## What is inside

[sources.txt](sources.txt) lists every component with its version, license and download address.

| Included | Left out |
| --- | --- |
| All native FFmpeg decoders and demuxers, dav1d for AV1 | Encoders, except PNG and JPEG for screenshots |
| Hardware decoding: D3D11VA, DXVA2 and NVDEC on Windows, VideoToolbox on macOS | Vulkan and D3D11 video output: the host application draws through mpv's OpenGL or software render API |
| HTTP(S), HLS, DASH, RTSP and RTMP, with the TLS of the operating system | OpenSSL, SRT |
| Subtitles with libass, using system fonts | Blu-ray and DVD menus, capture devices, scripting |
| LGPL filters | GPL-only filters such as `hqdn3d` and `eq` |

There are a few small changes to the upstream sources. Each file in [patches](patches) explains its reason.

## Build

Windows 10 or later, with PowerShell 7:

```powershell
pwsh -File build.ps1
```

The first run downloads a private copy of MSYS2 into `.toolchain/`. Nothing is installed on the system.

macOS 11 or later, with the Xcode command line tools:

```sh
brew install python ninja nasm pkgconf
./build.sh
```

The library is built for the architecture of the Mac. For Intel Macs, cross-compile on Apple silicon and join both
into one universal library:

```sh
./build.sh                 # arm64
./build.sh --arch x86_64   # Intel; the smoke test runs under Rosetta (softwareupdate --install-rosetta)
./build.sh universal       # joins the two zips in dist/ and tests both halves
```

CI builds all three on Apple silicon. Hardware decoding (VideoToolbox) has been tried in TT Video on Apple silicon;
the x86_64 library has not been tried on a real Intel Mac yet.

The results are written to `dist/`:

| File | Content |
| --- | --- |
| `tt-video-engine-<version>-<os>-<arch>.zip` | The library, `NOTICE.txt` with all licenses, and `BUILD-INFO.txt` with the compiler and the configuration |
| `tt-video-engine-<version>-macos-universal.zip` | The same for arm64 and x86_64 in one library (`./build.sh universal`) |
| `tt-video-engine-<version>-source.tar` | All source archives, patches and build scripts. It builds without this repository |

The app was called TT Player until December 2026. Releases up to 0.42.0-2 were built under that name: their
files have been renamed, but `NOTICE.txt`, `BUILD-INFO.txt` and the build scripts inside still use the old name.

Run `build.ps1 clean` or `./build.sh clean` first if the files are for a release: an incremental build can pick
up leftovers of an earlier one. Each architecture builds in `build/<arch>/`. Two clean builds with the same compiler give an identical library on Windows.

Before packaging, [scripts/check.sh](scripts/check.sh) verifies the license configuration and the
dependencies, and [scripts/smoke_test.py](scripts/smoke_test.py) plays generated files with the new library.

## Update a component

1. Change the version, URL and SHA-256 in `sources.txt`.
2. Run the build. Only that component and the ones built after it are compiled again.
3. If the license or the copyright holders changed, update the entry in `sources.txt` or the text in `licenses/`.
4. Raise `VERSION`: the mpv version, followed by the number of the engine build.

## Release

Push a tag `v<VERSION>`. The [workflow](.github/workflows/build.yml) builds both systems and creates a draft
release. Always publish the library and the source archive together, and keep both available for as long as an
application that contains the library is distributed: that is how the LGPL's source requirement is met.

## Licenses

The library is licensed under the LGPL 2.1 or later. `NOTICE.txt` in each release has the full texts.
An application that loads the library at run time does not have to be open source, but it has to include
`NOTICE.txt` and let users replace the library with a modified version.

The build scripts in this repository are under the [MIT license](LICENSE). The patches are under the license
of the component that they change.
