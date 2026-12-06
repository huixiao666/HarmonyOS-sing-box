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
Write-Host '=== hvigorw assembleHap ===' -ForegroundColor Cyan
& $Node $Hvigor assembleHap --mode module -p product=default --no-daemon
if ($LASTEXITCODE -ne 0) { throw 'hvigor build failed' }

$outDir = "$Demo\entry\build\default\outputs\default"
Get-ChildItem $outDir -Filter *.hap -ErrorAction SilentlyContinue | ForEach-Object {
    Write-Host ("{0}  {1:N0} KB" -f $_.Name, ($_.Length / 1KB)) -ForegroundColor Green
}
