# HarmonyOS 构建脚本：调用 DevEco Studio 自带的 hvigorw
# 用法：powershell -NoProfile -ExecutionPolicy Bypass -File build.ps1 [-DevEco "D:\DevEco Studio"]
param(
    [string]$DevEco = $env:DEVECO_HOME
)

$ErrorActionPreference = 'Stop'

$Demo = $PSScriptRoot
if (-not $Demo) {
    $Demo = Split-Path -Parent $MyInvocation.MyCommand.Path
}

if (-not $DevEco) {
    foreach ($candidate in @(
            'E:\Program Files\Huawei\DevEco Studio',
            'C:\Program Files\Huawei\DevEco Studio',
            'D:\Program Files\Huawei\DevEco Studio')) {
        if (Test-Path $candidate) {
            $DevEco = $candidate
            break
        }
    }
}
if (-not $DevEco -or -not (Test-Path $DevEco)) {
    throw 'DevEco Studio not found. Pass -DevEco <path> or set DEVECO_HOME.'
}

$Node = "$DevEco\tools\node\node.exe"
$Hvigor = "$DevEco\tools\hvigor\bin\hvigorw.js"

$env:DEVECO_SDK_HOME = "$DevEco\sdk"
$env:JAVA_HOME = "$DevEco\jbr"
$env:PATH = "$DevEco\jbr\bin;$DevEco\tools\node;$env:PATH"

Set-Location $Demo

# ---- 构建前：源码树里不允许有调试/诊断残留（它们曾经真的被打进发布包）----
$forbidden = Get-ChildItem -Path (Join-Path $Demo 'entry\src') -Recurse -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -match '^execprobe$|^libexecbin|^libgoprobe|\.bak|^sourceMaps\.map$' }
if ($forbidden) {
    $list = ($forbidden | ForEach-Object { $_.FullName }) -join "`n"
    throw "源码树里有调试/诊断残留，先删掉再构建：`n$list"
}

Write-Host '=== hvigorw assembleHap ===' -ForegroundColor Cyan
& $Node $Hvigor assembleHap --mode module -p product=default --no-daemon
if ($LASTEXITCODE -ne 0) { throw 'hvigor build failed' }

$outDir = "$Demo\entry\build\default\outputs\default"
Get-ChildItem $outDir -Filter *.hap -ErrorAction SilentlyContinue | ForEach-Object {
    Write-Host ("{0}  {1:N0} KB" -f $_.Name, ($_.Length / 1KB)) -ForegroundColor Green
}

# ---- 构建后：跑一遍发布自检（包内白名单 / debug 标志 / 明文 / 绝对路径 / 内联 secret）----
$RepoRoot = Split-Path -Parent (Split-Path -Parent $Demo)
$verify = Join-Path $RepoRoot 'tools\verify-release.ps1'
$hap = Get-ChildItem $outDir -Filter *.hap -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
if ((Test-Path $verify) -and $hap) {
    Write-Host '=== verify-release.ps1 ===' -ForegroundColor Cyan
    & $verify -Hap $hap.FullName -AllowUnsigned -AllowDebug
    if ($LASTEXITCODE -ne 0) { throw 'verify-release.ps1 未通过' }
}
