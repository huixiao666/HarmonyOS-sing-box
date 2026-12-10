# 给 sing-tun 的 UDPEgressPool 加 nil 守卫。
#
# 背景：鸿蒙禁止 netlink，update-core.ps1 会用 route.DisableNetworkMonitor 关掉网络监视器，
# 于是 NetworkManager.InterfaceMonitor() / InterfaceFinder() 可能是 nil。
# WireGuard 端点会走 sing-tun 的 UDPEgressPool，而它直接解引用这两个字段：
#
#	sing-tun.(*UDPEgressPool).SetEgressPort  udp_egress.go:119
#	  ← wireguard-go/conn.(*StdNetBind).Open
#	  ← device.BindUpdate / Up
#	panic: invalid memory address or nil pointer dereference (SIGSEGV addr=0x28)
#
# 表现为：点启动后一直"启动中"，VPN 扩展进程 CPP_CRASH，App 闪退。
#
# 用法：powershell -NoProfile -ExecutionPolicy Bypass -File tools\patch-sing-tun.ps1
param(
    [string]$Root = ''
)

$ErrorActionPreference = 'Stop'

if (-not $Root) {
    $Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
}
$Root = (Resolve-Path $Root).Path
$modRoot = Join-Path $Root 'tools\gopath\pkg\mod\github.com\sagernet'

if (-not (Test-Path $modRoot)) { throw "module cache not found: $modRoot" }

$files = Get-ChildItem $modRoot -Directory -Filter 'sing-tun*' |
    ForEach-Object { Join-Path $_.FullName 'udp_egress.go' } |
    Where-Object { Test-Path $_ }

if ($files.Count -eq 0) { throw 'no sing-tun/udp_egress.go found in module cache' }

$patchedCount = 0
foreach ($file in $files) {
    $text = [IO.File]::ReadAllText($file).Replace("`r`n", "`n")
    if ($text.Contains('OHOS patch: interfaceMonitor')) {
        Write-Host "  already patched: $file"
        continue
    }

    $before = $text

    # 1) Close(): finder 可能为 nil
    $text = $text.Replace(
        "`tif p.finderElement != nil {`n`t`tp.interfaceFinder.UnregisterInterfaceUpdateCallback(p.finderElement)",
        "`tif p.finderElement != nil && p.interfaceFinder != nil { // OHOS patch: interfaceFinder may be nil`n`t`tp.interfaceFinder.UnregisterInterfaceUpdateCallback(p.finderElement)")

    # 2) SetEgressPort(): monitor 可能为 nil
    $text = $text.Replace(
        "`tdefaultInterface := p.interfaceMonitor.DefaultInterface()`n`tif defaultInterface != nil {`n`t`tp.anchorInterfaceIndex = defaultInterface.Index`n`t}",
        "`t// OHOS patch: interfaceMonitor may be nil when network monitor is disabled`n`tif p.interfaceMonitor != nil {`n`t`tdefaultInterface := p.interfaceMonitor.DefaultInterface()`n`t`tif defaultInterface != nil {`n`t`t`tp.anchorInterfaceIndex = defaultInterface.Index`n`t`t}`n`t}")

    # 3) SetEgressPort(): 注册回调前判 finder
    $text = $text.Replace(
        "`tif p.finderElement == nil {`n`t`tp.finderElement = p.interfaceFinder.RegisterInterfaceUpdateCallback",
        "`tif p.finderElement == nil && p.interfaceFinder != nil { // OHOS patch: interfaceFinder may be nil`n`t`tp.finderElement = p.interfaceFinder.RegisterInterfaceUpdateCallback")

    # 4) rebuildLocked(): 枚举接口前判 finder
    $text = $text.Replace(
        "`tif !p.isExempt() {`n`t`tfor _, networkInterface := range p.interfaceFinder.Interfaces() {",
        "`tif !p.isExempt() && p.interfaceFinder != nil { // OHOS patch: interfaceFinder may be nil`n`t`tfor _, networkInterface := range p.interfaceFinder.Interfaces() {")

    if ($text -ne $before) {
        # Go module cache 里的文件是只读的，写入前先去掉只读位
        $item = Get-Item $file
        if ($item.IsReadOnly) { $item.IsReadOnly = $false }
        [IO.File]::WriteAllText($file, $text, (New-Object System.Text.UTF8Encoding($false)))
        Write-Host "  patched: $file" -ForegroundColor Green
        $patchedCount++
    } else {
        Write-Host "  no anchor matched (upstream changed?): $file" -ForegroundColor Yellow
    }
}

Write-Host "Done: $patchedCount file(s) patched"
