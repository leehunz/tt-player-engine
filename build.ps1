# Builds the engine on Windows. Arguments are passed on to build.sh:
#   pwsh -File build.ps1 [fetch|clean]
#
# The compiler lives in .toolchain\, a private copy of MSYS2. Nothing is installed on the system.
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$tools = Join-Path $root '.toolchain'
$bash = Join-Path $tools 'msys64\usr\bin\bash.exe'
$ready = Join-Path $tools 'ready'

$msys = @{
    Url    = 'https://github.com/msys2/msys2-installer/releases/download/2026-11-20/msys2-base-x86_64-20261120.tar.zst'
    Sha256 = 'adde59fcb53760bd0fd2aa3c3e8da516f03159b771dc62b77c340e4ac187fcdd'
}
$packages = @('make', 'diffutils', 'patch') + (
    'clang', 'lld', 'llvm-tools', 'compiler-rt', 'libc++', 'meson', 'ninja', 'nasm', 'pkgconf', 'python-jinja' |
        ForEach-Object { "mingw-w64-clang-x86_64-$_" })

$env:MSYSTEM = 'CLANG64'
$env:CHERE_INVOKING = '1'
# Keep programs from the Windows PATH (other compilers, other Pythons) out of the build.
$env:MSYS2_PATH_TYPE = 'minimal'

function Invoke-Msys([string]$Command) {
    & $bash -lc $Command
    if ($LASTEXITCODE -ne 0) { throw "Failed with exit code ${LASTEXITCODE}: $Command" }
}

Push-Location $root
try {
    if (-not (Test-Path $ready)) {
        New-Item -ItemType Directory -Force $tools | Out-Null
        if (-not (Test-Path $bash)) {
            $archive = Join-Path $tools ($msys.Url -split '/')[-1]
            Invoke-WebRequest $msys.Url -OutFile $archive
            if ((Get-FileHash $archive -Algorithm SHA256).Hash -ne $msys.Sha256) { throw "SHA-256 mismatch: $archive" }
            # The tar that ships with Windows; another one on the PATH may not read zstd.
            & "$env:SystemRoot\System32\tar.exe" -xf $archive -C $tools
            if ($LASTEXITCODE -ne 0) { throw "Could not unpack $archive" }
            Invoke-Msys 'true' # the first start creates the package manager's keys
        }
        # Twice: the first run may update the MSYS2 core and end the shell early.
        & $bash -lc 'pacman --noconfirm -Syu'
        Invoke-Msys 'pacman --noconfirm -Su'
        Invoke-Msys "pacman --noconfirm --needed -S $($packages -join ' ')"
        New-Item -ItemType File $ready | Out-Null
    }
    Invoke-Msys "./build.sh $($args -join ' ')"
}
finally {
    Pop-Location
}
