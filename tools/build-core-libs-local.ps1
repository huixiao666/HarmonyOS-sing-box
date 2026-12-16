# Build libsbbridge.a for the HarmonyOS Demo project.
# The upstream tools\build-core-libs.ps1 assumes go/ndk/src all live under the
# repo root; on this machine they live under E:\1. This script keeps the exact
# same Go environment and flags, only with the real paths.
$ErrorActionPreference = 'Stop'

$Root    = 'E:\1\github'
$Version = '1.15.0-alpha.16'
$Tags    = 'with_gvisor,with_quic,with_utls,with_clash_api,with_tailscale,with_wireguard,with_dhcp,with_acme,with_openvpn'
$OutName = 'libsbbridge.a'

$go     = 'E:\1\tools\go\go\bin\go.exe'
$srcDir = "E:\1\src\sing-box-$Version"
$ndk    = 'E:\1\ndk'
$shim   = 'E:\1\tools\shim'
$goPath = 'E:\1\tools\gopath'
$out    = "E:\1\dist\$OutName"

if (-not (Test-Path $go))     { throw "go not found: $go" }
if (-not (Test-Path $srcDir)) { throw "source not found: $srcDir" }
if (-not (Test-Path (Join-Path $srcDir 'ohosbridge\remote_export.go'))) {
    throw "ohosbridge 还没同步：先 copy tools\ohosbridge\* 到 $srcDir\ohosbridge"
}

$env:GOOS       = 'linux'
$env:GOARCH     = 'arm64'
$env:CGO_ENABLED = '1'
$env:CC         = Join-Path $ndk 'llvm\bin\clang.exe'
$env:CGO_CFLAGS = "--target=aarch64-linux-ohos --sysroot=$ndk\sysroot -D__MUSL__"
$env:CGO_LDFLAGS = "--target=aarch64-linux-ohos --sysroot=$ndk\sysroot -fuse-ld=lld"
$env:PATH       = "$shim;$ndk\llvm\bin;$env:PATH"
$env:GOPATH     = $goPath
$env:GOPROXY    = 'https://goproxy.cn,https://goproxy.io,direct'
$env:GOSUMDB    = 'off'
$env:GOTOOLCHAIN = 'local'

Write-Host "==> patch sing-tun" -ForegroundColor Cyan
# patch-sing-tun.ps1 resolves the module cache under $Root\tools\gopath; on this
# machine GOPATH lives at E:\1\tools\gopath, so point it there explicitly.
& (Join-Path $Root 'tools\patch-sing-tun.ps1') -Root 'E:\1'

Write-Host "==> sync ohosbridge" -ForegroundColor Cyan
Copy-Item -Path (Join-Path $Root 'tools/ohosbridge/*') -Destination (Join-Path $srcDir 'ohosbridge') -Recurse -Force

Push-Location $srcDir
try {
    Write-Host "==> runtime overlay" -ForegroundColor Cyan
    $runtimeOverlay = & (Join-Path $Root 'tools/go-runtime-overlay.ps1') -Go $go -Source $srcDir -Root $Root

    Write-Host "==> build $Version tags=$Tags" -ForegroundColor Cyan
    & $go build "-overlay=$runtimeOverlay" -buildmode=c-archive -tags $Tags `
        -ldflags "-X 'github.com/sagernet/sing-box/constant.Version=$Version' -checklinkname=0" `
        -o $out ./ohosbridge
    if ($LASTEXITCODE -ne 0) { throw 'go build failed' }
} finally {
    Pop-Location
}

Write-Host ("  -> {0}  {1:N0} KB" -f $out, ((Get-Item $out).Length / 1KB)) -ForegroundColor Green
