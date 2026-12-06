<#
.SYNOPSIS
    切换工程变体：换内核（官方 / reF1nd）+ 换包名，方便「两个版本并存」。

.DESCRIPTION
    一个 HAP 只能带一套 Go 内核（静态链接，符号冲突），所以官方版和 reF1nd 版必须出两个包。
    想让两个版本**同时装在一台手机上**，还要求包名不同（同包名只能覆盖安装），
    而包名必须在签名 profile 里登记 —— profile 只能由 DevEco「自动签名」生成（需登录华为账号）。

    用法：
      1. powershell -File tools/switch-variant.ps1 -Variant official -Bundle com.singuedene.singbox.official
      2. DevEco 打开 harmony/Demo → 登录账号 + 连手机 → 勾「自动生成签名」→ 构建 → 安装
      3. 再切回 reF1nd（可选）：-Variant ref1nd -Bundle com.singuedene.singbox

    不传 -LibPath 时只改包名，不动已有的 libsbbridge.a。

.PARAMETER Variant
    official / ref1nd —— 只用于提示该配哪个内核库，不会自动下载。

.PARAMETER Bundle
    目标包名。默认：official → com.singuedene.singbox.official，ref1nd → com.singuedene.singbox。

.PARAMETER LibPath
    可选：要拷贝到 entry/libs/arm64-v8a/libsbbridge.a 的内核静态库（Release 里下载的 .a）。

.PARAMETER ClearSigning
    清空 build-profile.json5 里的 signingConfigs，避免复用旧证书导致 00303074。

.EXAMPLE
    powershell -File tools/switch-variant.ps1 -Variant official -Bundle com.singuedene.singbox.official `
        -LibPath .\libsbbridge-alpha16.a -ClearSigning
#>
param(
    [Parameter(Mandatory = $true)][ValidateSet('official', 'ref1nd')][string]$Variant,
    [string]$Bundle = '',
    [string]$LibPath = '',
    [switch]$ClearSigning,
    [string]$Root = ''
)

$ErrorActionPreference = 'Stop'

if (-not $Root) { $Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path) }
$Root = (Resolve-Path $Root).Path
$Demo = Join-Path $Root 'harmony\Demo'
$AppJson = Join-Path $Demo 'AppScope\app.json5'
$Profile = Join-Path $Demo 'build-profile.json5'

if (-not (Test-Path $AppJson)) { throw "找不到 $AppJson" }
if (-not (Test-Path $Profile)) { throw "找不到 $Profile" }

if (-not $Bundle) {
    $Bundle = if ($Variant -eq 'official') { 'com.singuedene.singbox.official' } else { 'com.singuedene.singbox' }
}

# 当前包名
$appText = [IO.File]::ReadAllText($AppJson, [Text.Encoding]::UTF8)
$m = [regex]::Match($appText, 'bundleName:\s*"([^"]+)"')
$oldBundle = if ($m.Success) { $m.Groups[1].Value } else { '' }
Write-Host "包名: $oldBundle -> $Bundle" -ForegroundColor Cyan

$appText = [regex]::Replace($appText, 'bundleName:\s*"[^"]+"', "bundleName: `"$Bundle`"")
[IO.File]::WriteAllText($AppJson, $appText, (New-Object Text.UTF8Encoding($false)))

$profText = [IO.File]::ReadAllText($Profile, [Text.Encoding]::UTF8)
$profText = [regex]::Replace($profText, 'bundleName:\s*"[^"]+"', "bundleName: `"$Bundle`"")
if ($ClearSigning) {
    $profText = [regex]::Replace($profText, '(?s)signingConfigs:\s*\[.*?\],', 'signingConfigs: [],')
    $profText = [regex]::Replace($profText, '\s*signingConfig:\s*"[^"]*",', '')
    Write-Host "已清空 signingConfigs（请在 DevEco 里重新自动签名）" -ForegroundColor Yellow
}
[IO.File]::WriteAllText($Profile, $profText, (New-Object Text.UTF8Encoding($false)))

if ($LibPath) {
    $lib = (Resolve-Path $LibPath).Path
    $dst = Join-Path $Demo 'entry\libs\arm64-v8a\libsbbridge.a'
    Copy-Item $lib $dst -Force
    Write-Host ("内核库: {0} -> entry/libs/arm64-v8a/libsbbridge.a ({1:N1} MB)" -f (Split-Path $lib -Leaf), ((Get-Item $dst).Length / 1MB)) -ForegroundColor Green
}

Write-Host ""
Write-Host "下一步：" -ForegroundColor Cyan
Write-Host "  1. DevEco 打开 harmony/Demo，登录华为账号并连接手机"
Write-Host "  2. File -> Project Structure -> Signing Configs，勾选 Automatically generate signature"
Write-Host "  3. Build -> Build Hap(s)，产物：entry/build/default/outputs/default/entry-default-signed.hap"
Write-Host "  4. hdc install -r <hap>，然后 hdc shell aa start -a EntryAbility -b $Bundle"
Write-Host ""
Write-Host "变体: $Variant  包名: $Bundle" -ForegroundColor Green
