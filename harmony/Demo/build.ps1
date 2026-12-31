# HarmonyOS 构建脚本：调用 DevEco Studio 自带的 hvigorw
# 用法：powershell -NoProfile -ExecutionPolicy Bypass -File build.ps1 [-DevEco "D:\DevEco Studio"]
param(
    [string]$DevEco = $env:DEVECO_HOME,
    # 默认构建 release；旧脚本漏传 buildMode 时 hvigor 会产出 debug 包（debug=true 且带 sourceMaps.map）
    [ValidateSet('release', 'debug')][string]$BuildMode = 'release'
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
$buildStarted = Get-Date
& $Node $Hvigor assembleHap --mode module -p product=default -p buildMode=$BuildMode --no-daemon
if ($LASTEXITCODE -ne 0) { throw 'hvigor build failed' }

$outDir = "$Demo\entry\build\default\outputs\default"
$built = @(Get-ChildItem $outDir -Filter *.hap -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -ge $buildStarted.AddSeconds(-10) })
if ($built.Count -eq 0) { throw 'hvigor 未产出本次构建的 HAP（可能是增量缓存或输出路径变化）' }
$built | ForEach-Object {
    Write-Host ("{0}  {1:N0} KB" -f $_.Name, ($_.Length / 1KB)) -ForegroundColor Green
}

# ---- 构建后：跑一遍发布自检（包内白名单 / debug 标志 / 明文 / 绝对路径 / 内联 secret）----
$RepoRoot = Split-Path -Parent (Split-Path -Parent $Demo)
$verify = Join-Path $RepoRoot 'tools\verify-release.ps1'
if ((Test-Path $verify) -and $built.Count -gt 0) {
    Write-Host '=== verify-release.ps1 ===' -ForegroundColor Cyan
    # 发布构建必须让 debug 门禁真正生效；仅显式 -BuildMode debug 时才允许跳过。
    # 同时校验本次构建新产出的全部 HAP（signed + unsigned），不能只抽查最新一个。
    $verifyArgs = @{ Hap = ($built | ForEach-Object { $_.FullName }); AllowUnsigned = $true }
    if ($BuildMode -eq 'debug') { $verifyArgs['AllowDebug'] = $true }
    & $verify @verifyArgs
    if ($LASTEXITCODE -ne 0) { throw 'verify-release.ps1 未通过' }
}
