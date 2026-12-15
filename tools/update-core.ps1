param(
    [Parameter(Mandatory = $true)][string]$Version,
    [string]$Repo = 'SagerNet/sing-box',
    [string]$Root = '',
    [string]$Tags = '',
    [switch]$SkipHap
)

$ErrorActionPreference = 'Stop'

# PowerShell 5.1 用 -File 调用时 $PSScriptRoot 在参数绑定阶段是空的，这里兜底
if (-not $Root) {
    $Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
}
$Root = (Resolve-Path $Root).Path

$go = Join-Path $Root 'tools\go\go\bin\go.exe'
$srcDir = Join-Path $Root "src\sing-box-$Version"
$zipPath = Join-Path $env:TEMP "sing-box-$Version.zip"
$extractDir = Join-Path $env:TEMP "sing-box-extract-$Version"
$template = Join-Path $Root 'tools\ohosbridge'
$goPath = Join-Path $Root 'tools\gopath'
$ndk = Join-Path $Root 'ndk'
$shim = Join-Path $Root 'tools\shim'
$out = Join-Path $Root 'dist\libsbbridge.a'

function Write-Step($msg) { Write-Host "==> $msg" -ForegroundColor Cyan }

if (-not (Test-Path $go)) { throw "go not found: $go" }
if (-not (Test-Path $template)) { throw "ohosbridge template not found: $template" }

# 1. source
if (-not (Test-Path $srcDir)) {
    Write-Step "Download sing-box $Version from $Repo"
    Invoke-WebRequest -Uri "https://codeload.github.com/$Repo/zip/refs/tags/v$Version" -OutFile $zipPath -UseBasicParsing
    if (Test-Path $extractDir) { Remove-Item $extractDir -Recurse -Force }
    Expand-Archive -Path $zipPath -DestinationPath $extractDir -Force
    $inner = Join-Path $extractDir "sing-box-$Version"
    if (-not (Test-Path $inner)) {
        $inner = (Get-ChildItem $extractDir -Directory | Select-Object -First 1).FullName
    }
    Move-Item $inner $srcDir
} else {
    Write-Step "Reuse existing $srcDir"
}

# 2. bridge
Write-Step "Copy ohosbridge template"
$dstBridge = Join-Path $srcDir 'ohosbridge'
if (-not (Test-Path $dstBridge)) { New-Item -ItemType Directory -Path $dstBridge | Out-Null }
Copy-Item -Path (Join-Path $template '*') -Destination $dstBridge -Recurse -Force

# 3. option/tun.go
Write-Step "Patch option/tun.go"
$optPath = Join-Path $srcDir 'option\tun.go'
if (-not (Test-Path $optPath)) { throw "missing $optPath" }
$opt = [IO.File]::ReadAllText($optPath).Replace("`r`n", "`n").Replace("`r", "`n")
if ($opt -notmatch '(?m)^\s*FileDescriptor\s+int\s') {
    # 清掉之前错误插入、被注释吞掉的补丁
    $pos = $opt.IndexOf('// OHOS patch')
    if ($pos -ge 0) {
        $lineStart = $opt.LastIndexOf("`n", $pos) + 1
        $close = $opt.IndexOf("`n}", $lineStart)
        if ($close -gt $lineStart) {
            $opt = $opt.Substring(0, $lineStart) + $opt.Substring($close)
        }
    }
    $anchor = 'type TunInboundOptions struct {'
    $i = $opt.IndexOf($anchor)
    if ($i -lt 0) { throw 'TunInboundOptions struct not found' }
    $end = $opt.IndexOf("`n}", $i)
    if ($end -lt 0) { throw 'TunInboundOptions end not found' }
    $bt = [char]96
    $block = "`n    // OHOS patch: tun fd from VpnExtension`n    FileDescriptor int " +
        $bt + 'json:"file_descriptor,omitempty"' + $bt
    $opt = $opt.Insert($end, $block)
    [IO.File]::WriteAllText($optPath, $opt, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host '  added FileDescriptor'
} else {
    Write-Host '  already patched'
}

# 4. protocol/tun/inbound.go
Write-Step "Patch protocol/tun/inbound.go"
$inPath = Join-Path $srcDir 'protocol\tun\inbound.go'
if (-not (Test-Path $inPath)) { throw "missing $inPath" }
$in = [IO.File]::ReadAllText($inPath).Replace("`r`n", "`n").Replace("`r", "`n")
if ($in -notmatch 'options\.FileDescriptor') {
    $pat = [regex]'(Name:\s*options\.InterfaceName,)'
    if (-not $pat.IsMatch($in)) { throw 'Name: options.InterfaceName not found' }
    $in = $pat.Replace($in, "`$1`n`t`t`tFileDescriptor:                        options.FileDescriptor,", 1)
    [IO.File]::WriteAllText($inPath, $in, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host '  added FileDescriptor passthrough'
} else {
    Write-Host '  already patched'
}

# 5. route/network.go：鸿蒙禁止 netlink，禁用网络监视器
Write-Step "Patch route/network.go"
$netPath = Join-Path $srcDir 'route\network.go'
if (-not (Test-Path $netPath)) { throw "missing $netPath" }
$net = [IO.File]::ReadAllText($netPath).Replace("`r`n", "`n").Replace("`r", "`n")
if ($net -notmatch 'DisableNetworkMonitor') {
    $net = $net.Replace('type NetworkManager struct {',
        "// OHOS patch: 鸿蒙禁止 netlink，禁用网络监视器避免 ERROR 刷屏`nvar DisableNetworkMonitor bool`n`ntype NetworkManager struct {")
    $anchor = "`tif options.DefaultNetworkStrategy != nil {"
    if (-not $net.Contains($anchor)) { throw 'route network anchor not found' }
    $net = $net.Replace($anchor,
        "`tif DisableNetworkMonitor {`n`t`treturn nm, nil`n`t}`n" + $anchor)
    [IO.File]::WriteAllText($netPath, $net, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host '  disabled network monitor'
} else {
    Write-Host '  already patched'
}

# 6. build env
$env:GOOS = 'linux'
$env:GOARCH = 'arm64'
$env:CGO_ENABLED = '1'
$env:CC = Join-Path $ndk 'llvm\bin\clang.exe'
$env:CGO_CFLAGS = "--target=aarch64-linux-ohos --sysroot=$ndk\sysroot -D__MUSL__"
$env:CGO_LDFLAGS = "--target=aarch64-linux-ohos --sysroot=$ndk\sysroot -fuse-ld=lld"
$env:PATH = "$shim;$ndk\llvm\bin;$env:PATH"
$env:GOPATH = $goPath
# 国内直连 proxy.golang.org 经常超时，优先走镜像
$env:GOPROXY = 'https://goproxy.cn,https://goproxy.io,direct'
$env:GOSUMDB = 'off'

Push-Location $srcDir
try {
    Write-Step "go mod download"
    & $go mod download
    if ($LASTEXITCODE -ne 0) { throw 'go mod download failed' }

    Write-Step "Patch gVisor IsSocketFD"
    $modRoot = Join-Path $goPath 'pkg\mod'
    $patched = 0
    Get-ChildItem $modRoot -Recurse -Filter 'endpoint.go' -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -match 'tcpip\\link\\fdbased' } |
        ForEach-Object {
            $c = [IO.File]::ReadAllText($_.FullName)
            if ($c.Contains('// OHOS TUN metadata permission fallback')) { $patched++; return }
            $re = [regex]'(if err := unix\.Fstat\(fd, &stat\); err != nil \{\s*)(return false, (?:err|fmt\.Errorf\("unix\.Fstat\(%v,\.\.\.\) failed: %v", fd, err\)))'
            if ($re.IsMatch($c)) {
                $c = $re.Replace($c, [System.Text.RegularExpressions.MatchEvaluator]{ param($m)
                    $m.Groups[1].Value + "// OHOS TUN metadata permission fallback`n`t`tif err == unix.EPERM || err == unix.EACCES {`n`t`t`treturn false, nil`n`t`t}`n`t`t" + $m.Groups[2].Value
                }, 1)
                [IO.File]::WriteAllText($_.FullName, $c, (New-Object System.Text.UTF8Encoding($false)))
                $patched++
                Write-Host "  patched $($_.FullName)"
            }
        }
    if ($patched -eq 0) { throw 'gVisor IsSocketFD patch anchor missing; refusing an unpatched OHOS kernel' }

    # Tailscale UDP binding also uses UDPEgressPool with OHOS network monitoring disabled.
    & (Join-Path $Root 'tools\patch-sing-tun.ps1') -Root $Root

    & (Join-Path $Root 'tools\patch-warp-masque.ps1') -Src $srcDir

    Write-Step "Build libsbbridge.a"
    # 不直接用 release/DEFAULT_BUILD_TAGS：它带 with_naive_outbound（Cronet 静态库，OHOS 链接会缺符号）、
    # Tailscale 是工具页端点能力必需项；其余标签可用 -Tags 覆盖。
    $buildTags = $Tags
    if (-not $buildTags) {
        $buildTags = 'with_gvisor,with_quic,with_utls,with_clash_api,with_tailscale,with_wireguard,with_dhcp,with_acme,with_openvpn'
    }
    # reF1nd 分支的 PlatformInterface 签名不同，用 ref1nd 标签切换适配文件
    if (($Version -match 'reF1nd' -or $Repo -match 'reF1nd') -and $buildTags -notmatch 'ref1nd') {
        $buildTags = "$buildTags,ref1nd"
    }
    Write-Host "  tags: $buildTags"
    $runtimeOverlay = & (Join-Path $Root 'tools/go-runtime-overlay.ps1') -Go $go -Source $srcDir -Root $Root
    & $go build "-overlay=$runtimeOverlay" -buildmode=c-archive -tags $buildTags `
        -ldflags "-X 'github.com/sagernet/sing-box/constant.Version=$Version' -checklinkname=0" `
        -o $out ./ohosbridge
    if ($LASTEXITCODE -ne 0) { throw 'go build failed' }
} finally {
    Pop-Location
}

Write-Step "Copy library into project"
$entryLib = Join-Path $Root 'harmony\Demo\entry\libs\arm64-v8a\libsbbridge.a'
Copy-Item $out $entryLib -Force
Write-Host "  $out -> $entryLib"

if (-not $SkipHap) {
    Write-Step "Build HAP"
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Root 'harmony\Demo\build.ps1')
    Write-Host '  (hvigor 成功时会打印 BUILD SUCCESSFUL；进程退出码可忽略)'
}

Write-Host "`nDone: sing-box $Version" -ForegroundColor Green
