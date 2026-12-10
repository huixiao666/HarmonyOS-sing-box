# 鸿蒙（musl + OHOS 内核）上禁用 WireGuard 的 UDP 控制消息。
#
# 现象：握手包发不出去，wireguard-go 报
#   failed to send handshake initiation: address family not supported by protocol
# 但诊断已确认 udp4 / udp6 两组 socket 都建成功了（conns=1/1），
# 所以不是"socket 没有"，而是 sendmsg 被内核以 EAFNOSUPPORT 拒绝。
#
# Linux 套餐里 wireguard-go 会带两类 cmsg：
#   1. IP_PKTINFO / IPV6_PKTINFO（sticky source，setSrcControl）
#   2. UDP_SEGMENT（GSO 批量发送，supportsUDPOffload）
# 鸿蒙这两个都不可靠。这里把它们关掉 —— 只影响性能，不影响功能。
#
# 用法：powershell -NoProfile -ExecutionPolicy Bypass -File tools\patch-wireguard-cmsg.ps1
param(
    [string]$Root = ''
)

$ErrorActionPreference = 'Stop'

if (-not $Root) {
    $Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
}
$Root = (Resolve-Path $Root).Path
$modRoot = Join-Path $Root 'tools\gopath\pkg\mod\github.com\sagernet'

$dirs = Get-ChildItem $modRoot -Directory -Filter 'wireguard-go*' -ErrorAction SilentlyContinue
if ($dirs.Count -eq 0) { throw 'no wireguard-go module in cache' }

$patched = 0
foreach ($dir in $dirs) {
    # 1) 关 GSO：features_linux.go 里的 supportsUDPOffload 直接返回 false,false
    $feat = Join-Path $dir.FullName 'conn\features_linux.go'
    if (Test-Path $feat) {
        $text = [IO.File]::ReadAllText($feat).Replace("`r`n", "`n")
        if ($text -notmatch 'OHOS patch: disable GSO') {
            $anchor = 'func supportsUDPOffload(conn *net.UDPConn) (txOffload, rxOffload bool) {'
            $idx = $text.IndexOf($anchor)
            if ($idx -ge 0) {
                $inject = $anchor + "`n`t// OHOS patch: disable GSO (UDP_SEGMENT) - OHOS rejects the cmsg`n`treturn false, false"
                $text = $text.Remove($idx, $anchor.Length).Insert($idx, $inject)
                $item = Get-Item $feat
                if ($item.IsReadOnly) { $item.IsReadOnly = $false }
                [IO.File]::WriteAllText($feat, $text, (New-Object System.Text.UTF8Encoding($false)))
                Write-Host "  GSO disabled: $feat" -ForegroundColor Green
                $patched++
            }
        } else { Write-Host "  GSO already patched: $feat" }
    }

    # 2) 关 PKTINFO：sticky_linux.go 里的 setSrcControl 变成空函数
    $sticky = Join-Path $dir.FullName 'conn\sticky_linux.go'
    if (Test-Path $sticky) {
        $text = [IO.File]::ReadAllText($sticky).Replace("`r`n", "`n")
        if ($text -notmatch 'OHOS patch: disable PKTINFO') {
            $anchor = 'func setSrcControl(control *[]byte, ep *StdNetEndpoint) {'
            $idx = $text.IndexOf($anchor)
            if ($idx -ge 0) {
                $inject = $anchor + "`n`t// OHOS patch: disable PKTINFO - OHOS rejects the cmsg with EAFNOSUPPORT`n`treturn"
                $text = $text.Remove($idx, $anchor.Length).Insert($idx, $inject)
                $item = Get-Item $sticky
                if ($item.IsReadOnly) { $item.IsReadOnly = $false }
                [IO.File]::WriteAllText($sticky, $text, (New-Object System.Text.UTF8Encoding($false)))
                Write-Host "  PKTINFO disabled: $sticky" -ForegroundColor Green
                $patched++
            }
        } else { Write-Host "  PKTINFO already patched: $sticky" }
    }
}

Write-Host "Done: $patched file(s) patched"
