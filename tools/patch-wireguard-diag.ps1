# 给 wireguard-go 的 Open() 加诊断日志：看清 udp4 / udp6 两组 socket 各自的结果。
#
# 现象：鸿蒙上 WARP 握手发出时报
#   failed to send handshake initiation: address family not supported by protocol
# 这是 wireguard-go 里 "IPv4 目标但 s.v4 为空" 才会走到的分支，
# 说明 udp4 那组 socket 没建出来（建设失败被 EAFNOSUPPORT 静默吞掉了）。
#
# 这个补丁只加日志、不改行为，用来定位到底是 bind 失败、还是 control 回调失败。
#
# 用法：powershell -NoProfile -ExecutionPolicy Bypass -File tools\patch-wireguard-diag.ps1
param(
    [string]$Root = ''
)

$ErrorActionPreference = 'Stop'

if (-not $Root) {
    $Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
}
$Root = (Resolve-Path $Root).Path
$modRoot = Join-Path $Root 'tools\gopath\pkg\mod\github.com\sagernet'

$files = Get-ChildItem $modRoot -Directory -Filter 'wireguard-go*' -ErrorAction SilentlyContinue |
    ForEach-Object { Join-Path $_.FullName 'conn\bind_std.go' } |
    Where-Object { Test-Path $_ }

if ($files.Count -eq 0) { throw 'no wireguard-go/conn/bind_std.go found in module cache' }

$patched = 0
foreach ($file in $files) {
    $text = [IO.File]::ReadAllText($file).Replace("`r`n", "`n")
    if ($text.Contains('OHOS-DIAG')) {
        Write-Host "  already patched: $file"
        continue
    }

    $before = $text
    # udp4 结果
    $text = $text.Replace(
        "`tv4conns, v4port, err := s.bindGroup(`"udp4`", port, ns)",
        "`tv4conns, v4port, err := s.bindGroup(`"udp4`", port, ns)`n`tif err != nil {`n`t`tprintln(`"OHOS-DIAG udp4 bind failed:`", err.Error()) // OHOS-DIAG`n`t} else {`n`t`tprintln(`"OHOS-DIAG udp4 bind ok, conns=`", len(v4conns)) // OHOS-DIAG`n`t}")
    # udp6 结果
    $text = $text.Replace(
        "`tv6conns, v6port, err := s.bindGroup(`"udp6`", port, ns)",
        "`tv6conns, v6port, err := s.bindGroup(`"udp6`", port, ns)`n`tif err != nil {`n`t`tprintln(`"OHOS-DIAG udp6 bind failed:`", err.Error()) // OHOS-DIAG`n`t} else {`n`t`tprintln(`"OHOS-DIAG udp6 bind ok, conns=`", len(v6conns)) // OHOS-DIAG`n`t}")

    if ($text -ne $before) {
        $item = Get-Item $file
        if ($item.IsReadOnly) { $item.IsReadOnly = $false }
        [IO.File]::WriteAllText($file, $text, (New-Object System.Text.UTF8Encoding($false)))
        Write-Host "  patched: $file" -ForegroundColor Green
        $patched++
    } else {
        Write-Host "  anchor not found (upstream changed?): $file" -ForegroundColor Yellow
    }
}

Write-Host "Done: $patched file(s) patched"
