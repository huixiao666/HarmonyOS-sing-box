# 鍙噸寤?libsbbridge.a锛堜笉涓嬭浇婧愮爜銆佷笉閲嶆墦琛ヤ竵锛夛紝鐢ㄤ簬鏈湴鏀逛簡 ohosbridge 涔嬪悗蹇€熻凯浠ｃ€?# 涓?update-core.ps1 鐨勭 6 姝ョ幆澧冨畬鍏ㄤ竴鑷淬€?#
#   powershell -File tools\build-core-libs.ps1 -Version 1.15.0-alpha.16 `
#       -OutName libsbbridge_official.a -Tags "with_gvisor,...,with_wireguard,...,ref1nd"
param(
    [Parameter(Mandatory = $true)][string]$Version,
    [string]$OutName = 'libsbbridge.a',
    [string]$Tags = 'with_gvisor,with_quic,with_utls,with_clash_api,with_tailscale,with_wireguard,with_dhcp,with_acme,with_openvpn',
    [string]$Root = '',
    [switch]$NoCopy
)

$ErrorActionPreference = 'Stop'

if (-not $Root) {
    $Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
}
$Root = (Resolve-Path $Root).Path

$go = Join-Path $Root 'tools\go\go\bin\go.exe'
$srcDir = Join-Path $Root "src\sing-box-$Version"
$ndk = Join-Path $Root 'ndk'
$shim = Join-Path $Root 'tools\shim'
$goPath = Join-Path $Root 'tools\gopath'
$out = Join-Path $Root "dist\$OutName"

if (-not (Test-Path $go)) { throw "go not found: $go" }
if (-not (Test-Path $srcDir)) { throw "source not found: $srcDir" }
if (-not (Test-Path (Join-Path $srcDir 'ohosbridge\warp.go'))) {
    throw "ohosbridge 杩樻病鍚屾锛氬厛 copy tools\ohosbridge\* 鍒?$srcDir\ohosbridge"
}

$env:GOOS = 'linux'
$env:GOARCH = 'arm64'
$env:CGO_ENABLED = '1'
$env:CC = Join-Path $ndk 'llvm\bin\clang.exe'
$env:CGO_CFLAGS = "--target=aarch64-linux-ohos --sysroot=$ndk\sysroot -D__MUSL__"
$env:CGO_LDFLAGS = "--target=aarch64-linux-ohos --sysroot=$ndk\sysroot -fuse-ld=lld"
$env:PATH = "$shim;$ndk\llvm\bin;$env:PATH"
$env:GOPATH = $goPath
$env:GOPROXY = 'https://goproxy.cn,https://goproxy.io,direct'
$env:GOSUMDB = 'off'

& (Join-Path $Root 'tools\patch-sing-tun.ps1') -Root $Root

Copy-Item -Path (Join-Path $Root 'tools/ohosbridge/*') -Destination (Join-Path $srcDir 'ohosbridge') -Recurse -Force

Write-Host "==> build $Version  tags=$Tags" -ForegroundColor Cyan
Push-Location $srcDir
try {
    $runtimeOverlay = & (Join-Path $Root 'tools/go-runtime-overlay.ps1') -Go $go -Source $srcDir -Root $Root
    & $go build "-overlay=$runtimeOverlay" -buildmode=c-archive -tags $Tags `
        -ldflags "-X 'github.com/sagernet/sing-box/constant.Version=$Version' -checklinkname=0" `
        -o $out ./ohosbridge
    if ($LASTEXITCODE -ne 0) { throw 'go build failed' }
} finally {
    Pop-Location
}

Write-Host ("  -> {0}  {1:N0} KB" -f $out, ((Get-Item $out).Length / 1KB)) -ForegroundColor Green

if (-not $NoCopy) {
    $entryLib = Join-Path $Root "harmony\Demo\entry\libs\arm64-v8a\$OutName"
    Copy-Item $out $entryLib -Force
    Write-Host "  -> $entryLib" -ForegroundColor Green
}
