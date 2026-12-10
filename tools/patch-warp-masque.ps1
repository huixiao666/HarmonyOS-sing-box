# 把 WARP-MASQUE 端点移植进官方 sing-box 源码树（可重复执行、幂等）。
#
# 做了什么：
#   1. 从 tools/warpmasque-port 复制 10 个 Go 文件到源码树（option / include / protocol / transport）
#   2. constant/proxy.go 里加 TypeWARPMASQUE 常量
#   3. include/registry.go 里挂上 registerWARPMASQUEEndpoint
#   4. 把 Throne fork 的 C.TypeMASQUE 改名为 C.TypeWARPMASQUE
#   5. 删掉 probe.go（它依赖 Throne fork 独有的 dialer API；端点扫描我们自己有）
#
# 来源：throneproj/sing-box @ fc5cd6065fad（GPL-3.0，与本项目一致）
# 只在官方源码树上"新增文件 + 两处一行改动"，不改动官方既有逻辑。
#
# 用法：
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\patch-warp-masque.ps1
#   powershell ... -Src E:\1\src\sing-box-1.15.0-alpha.17
param(
    [string]$Src = 'E:\1\src\sing-box-1.15.0-alpha.17'
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$Vendor = Join-Path $Root 'warpmasque-port'

if (-not (Test-Path $Src)) { throw "源码目录不存在: $Src" }
if (-not (Test-Path $Vendor)) { throw "缺少移植文件目录: $Vendor" }

Write-Host '==> 复制 WARP-MASQUE 文件' -ForegroundColor Cyan
$files = Get-ChildItem $Vendor -Recurse -File -Filter '*.go'
foreach ($file in $files) {
    $rel = $file.FullName.Substring($Vendor.Length).TrimStart('\')
    $dest = Join-Path $Src $rel
    New-Item -ItemType Directory -Force -Path (Split-Path $dest) | Out-Null
    Copy-Item $file.FullName $dest -Force
    Write-Host ("    {0}" -f $rel)
}

Write-Host '==> 注册 endpoint 类型常量' -ForegroundColor Cyan
$constPath = Join-Path $Src 'constant\proxy.go'
$constText = [IO.File]::ReadAllText($constPath, [Text.Encoding]::UTF8)
if ($constText -notmatch 'TypeWARPMASQUE') {
    $anchor = "`tTypeMASQUEServer       = `"masque-server`""
    if ($constText -notmatch [regex]::Escape($anchor)) { throw 'constant/proxy.go 里找不到 TypeMASQUEServer 锚点' }
    $insert = $anchor + "`r`n`t// TypeWARPMASQUE: Cloudflare WARP's private MASQUE flavour (ECDSA key auth + CONNECT-IP).`r`n`t// Ported from throneproj/sing-box as a local patch; official sing-box has no such type.`r`n`tTypeWARPMASQUE = `"warp-masque`""
    $constText = $constText.Replace($anchor, $insert)
    [IO.File]::WriteAllText($constPath, $constText, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host '    TypeWARPMASQUE added'
}
else {
    Write-Host '    already present'
}

Write-Host '==> 挂到 EndpointRegistry' -ForegroundColor Cyan
$regPath = Join-Path $Src 'include\registry.go'
$regText = [IO.File]::ReadAllText($regPath, [Text.Encoding]::UTF8)
if ($regText -notmatch 'registerWARPMASQUEEndpoint') {
    $anchor = "`tmasque.RegisterEndpoint(registry)"
    if ($regText -notmatch [regex]::Escape($anchor)) { throw 'include/registry.go 里找不到 masque.RegisterEndpoint 锚点' }
    $regText = $regText.Replace($anchor, $anchor + "`r`n`tregisterWARPMASQUEEndpoint(registry)")
    [IO.File]::WriteAllText($regPath, $regText, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host '    registerWARPMASQUEEndpoint wired'
}
else {
    Write-Host '    already present'
}

Write-Host '==> 改名 C.TypeMASQUE -> C.TypeWARPMASQUE' -ForegroundColor Cyan
foreach ($rel in @('protocol\warpmasque\endpoint.go', 'include\warp_masque_stub.go')) {
    $path = Join-Path $Src $rel
    if (-not (Test-Path $path)) { continue }
    $text = [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8)
    if ($text -match 'C\.TypeMASQUE\b') {
        $text = [regex]::Replace($text, 'C\.TypeMASQUE\b', 'C.TypeWARPMASQUE')
        [IO.File]::WriteAllText($path, $text, (New-Object System.Text.UTF8Encoding($false)))
        Write-Host ("    {0}" -f $rel)
    }
}

Write-Host '==> 移除依赖 fork 专有 API 的 probe.go' -ForegroundColor Cyan
$probe = Join-Path $Src 'protocol\warpmasque\probe.go'
if (Test-Path $probe) {
    Remove-Item $probe -Force
    Write-Host '    removed'
}
else {
    Write-Host '    already absent'
}

Write-Host ''
Write-Host 'WARP-MASQUE 移植完成。构建时确保带 with_quic tag。' -ForegroundColor Green
