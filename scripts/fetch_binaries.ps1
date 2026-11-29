# Keep the existing entry point. Build both Android executables from pinned sources.
[CmdletBinding()]
param(
    [string]$Ndk = $env:ANDROID_NDK_HOME,
    [string]$Go = "go"
)
$ErrorActionPreference = "Stop"
$rootDir = Split-Path -Parent $PSScriptRoot
$cache = Join-Path $rootDir ".bin-cache"
$jni = Join-Path $rootDir "android/app/src/main/jniLibs"
if (!$Ndk) {
    $sdk = $env:ANDROID_HOME
    if (!$sdk) { $sdk = Join-Path $env:LOCALAPPDATA "Android/sdk" }
    $Ndk = Join-Path $sdk "ndk/28.2.13676358"
}
$bin = Join-Path $Ndk "toolchains/llvm/prebuilt/windows-x86_64/bin"
$clang = (Get-Item -LiteralPath (Join-Path $bin "clang.exe")).FullName
$objdump = Join-Path $bin "llvm-objdump.exe"
$Go = (Get-Command $Go -CommandType Application).Source
New-Item -ItemType Directory -Force $cache | Out-Null

function Get-Source($name, $url, $tag, $commit) {
    $path = Join-Path $cache $name
    if (!(Test-Path -LiteralPath $path)) {
        & git clone --quiet --depth 1 --branch $tag $url $path
        if ($LASTEXITCODE) { throw "Could not fetch $name" }
    }
    $head = & git -C $path rev-parse HEAD
    if ($LASTEXITCODE -or $head -ne $commit) { throw "Unexpected revision in $path" }
    $changes = & git -C $path status --porcelain
    if ($LASTEXITCODE -or $changes) { throw "Expected a clean source tree at $path" }
    return $path
}

function Test-LoadAlignment($file) {
    $headers = & $objdump -p $file
    if ($LASTEXITCODE) { throw "Invalid ELF: $file" }
    $loads = @($headers | Where-Object { $_ -match '^\s*LOAD\s' })
    if (!$loads.Count) { throw "No load segments: $file" }
    foreach ($load in $loads) {
        if ($load -notmatch 'align 2\*\*(\d+)' -or [int]$Matches[1] -lt 14) {
            throw "Insufficient ELF alignment in $file ($load)"
        }
    }
}

$rclone = Get-Source "rclone-v1.75.0" "https://github.com/rclone/rclone.git" "v1.75.0" "9ee9d0a0cafd5e5fe3b271d2280b090ab6e64048"
$fuse = Get-Source "libfuse-2.9.9" "https://github.com/libfuse/libfuse.git" "fuse-2.9.9" "d04687923194d906fe5ad82dcd546c9807bf15b6"
$stage = Join-Path $cache ("native-" + [Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory $stage | Out-Null
@'
#define PACKAGE_VERSION "2.9.9"
#define IGNORE_MTAB 1
'@ | Set-Content -LiteralPath (Join-Path $stage "config.h") -Encoding ascii

$targets = @(
    @{ Abi = "arm64-v8a"; Arch = "arm64"; Triple = "aarch64-linux-android26" },
    @{ Abi = "x86_64"; Arch = "amd64"; Triple = "x86_64-linux-android26" },
    @{ Abi = "armeabi-v7a"; Arch = "arm"; Triple = "armv7a-linux-androideabi26" }
)
Push-Location $rclone
try {
    $env:CGO_ENABLED = "1"
    $env:GOOS = "android"
    $env:GOARM = "7"
    foreach ($t in $targets) {
        $out = Join-Path $stage $t.Abi
        New-Item -ItemType Directory $out | Out-Null
        $env:GOARCH = $t.Arch
        $env:CC = '"{0}" --target={1}' -f $clang.Replace('\','/'), $t.Triple
        $env:CXX = $env:CC.Replace('clang.exe','clang++.exe')
        Write-Host "Building $($t.Abi)"
        & $Go build -mod=readonly -trimpath -ldflags '-s -w -X github.com/rclone/rclone/fs.Version=v1.75.0 -linkmode=external -extldflags=-Wl,-z,max-page-size=16384' -o "$out/librclone.so" .
        if ($LASTEXITCODE) { throw "rclone build failed for $($t.Abi)" }
        & $clang "--target=$($t.Triple)" -O2 -fPIE -pie -s '-Wl,-z,max-page-size=16384' -D_FILE_OFFSET_BITS=64 "-I$stage" "-I$fuse/lib" "$fuse/util/fusermount.c" "$fuse/lib/mount_util.c" -o "$out/libfusermount.so"
        if ($LASTEXITCODE) { throw "fusermount build failed for $($t.Abi)" }
        Test-LoadAlignment "$out/librclone.so"
        Test-LoadAlignment "$out/libfusermount.so"
    }
    foreach ($t in $targets) {
        $dest = Join-Path $jni $t.Abi
        New-Item -ItemType Directory -Force $dest | Out-Null
        Copy-Item "$stage/$($t.Abi)/*.so" -Destination $dest -Force
    }
} finally {
    Pop-Location
    # Only remove the unique scratch directory created above.
    if ((Split-Path -Parent $stage) -eq $cache -and (Split-Path -Leaf $stage) -match '^native-[0-9a-f]{32}$') {
        Remove-Item -LiteralPath $stage -Recurse -Force
    }
}
