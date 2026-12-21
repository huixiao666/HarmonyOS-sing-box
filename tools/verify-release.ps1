<#
.SYNOPSIS
    发布前校验 HAP：内核版本、示例配置是否净化、是否有敏感信息、签名状态。

.DESCRIPTION
    给这个仓库发 Release 用。任何一项 FAIL 都会以退出码 1 结束，方便 CI / agent 拦截。

    检查项：
      1. HAP 是合法 zip，且包含 module.json / ets/modules.abc / libs/arm64-v8a/libentry.so
      2. 内核识别：libentry.so 里是否含 reF1nd，版本串是否匹配
      3. 示例配置净化：rawfile 里的 config.json / vpn-config.json 只允许 node*.example.com + 全零 UUID
      4. 全包二进制扫描：默认敏感串 + 额外传入的串（比如机场域名）
      5. 签名状态：用 hap-sign-tool 判断（未装 java 时记为 unknown）
      6. 打包卫生：execprobe / libexecbin / libgoprobe / *.bak / sourceMaps.map 一律 FAIL
      7. release 构建：debug=true 或 buildMode!=release 一律 FAIL（-AllowDebug 可跳过）
      8. 配置卫生：不得写死绝对路径、不得内联 clash secret、base-config 不得允许明文

.PARAMETER Hap
    一个或多个 HAP 路径。

.PARAMETER ExpectKernel
    auto（默认，只报告）、official、ref1nd —— 与包里实际内核不符时 FAIL。

.PARAMETER ExtraSecrets
    额外要扫描的敏感串，比如你的机场域名、订阅 token。

.PARAMETER AllowServerPattern
    允许的节点服务器正则，默认 /^node\d+\.example\.com$/。

.PARAMETER AllowUnsigned
    允许未签名（默认也不拦，但会标 WARN；加这个开关可把 WARN 变 OK）。

.PARAMETER JavaPath
    java.exe 路径，默认找仓库 tools/jre 或 PATH。

.PARAMETER SignToolPath
    hap-sign-tool.jar 路径，默认找仓库 tools/ohos-sdk。

.EXAMPLE
    powershell -File tools/verify-release.ps1 -Hap dist\*.hap -ExtraSecrets myairport.cc.cd
#>
param(
    [Parameter(Mandatory = $true)][string[]]$Hap,
    [ValidateSet('auto', 'official', 'ref1nd', 'dual')][string]$ExpectKernel = 'auto',
    [string[]]$ExtraSecrets = @(),
    [string]$AllowServerPattern = '^node\d+\.example\.com$',
    [switch]$AllowUnsigned,
    [switch]$AllowDebug,
    [string]$JavaPath = '',
    [string]$SignToolPath = ''
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
# 允许 -Hap a,b 或通配符（powershell -File 传入时数组会被拼成一个字符串）
$Hap = @($Hap | ForEach-Object { $_ -split '[,;]' } | Where-Object { $_ })
$expanded = @()
foreach ($h in $Hap) {
    $r = Resolve-Path -Path $h -ErrorAction SilentlyContinue
    if ($r) { $expanded += ($r | ForEach-Object { $_.Path }) } else { $expanded += $h }
}
$Hap = $expanded | Select-Object -Unique

# 全零 UUID 是上方配置校验要求的示例值，不能同时作为敏感串拦截。
# 真实敏感值通过 -ExtraSecrets 传入，不写回仓库。
$DefaultSecrets = @(
    'example-airport.invalid',   # 机场域名（占位）
    'SN00000000000000',          # 设备序列号（占位）
    'deadbeefdeadbeef'           # 订阅 token 前缀（占位）
)
$Secrets = @($DefaultSecrets) + @($ExtraSecrets) | Where-Object { $_ } | Select-Object -Unique

# ---------- 工具 ----------
function Get-DevEcoCandidates {
    $list = @()
    if ($env:DEVECO_HOME) { $list += $env:DEVECO_HOME }
    $list += @(
        'C:\Program Files\Huawei\DevEco Studio',
        'D:\Program Files\Huawei\DevEco Studio',
        'E:\Program Files\Huawei\DevEco Studio'
    )
    return $list | Where-Object { $_ -and (Test-Path $_) }
}

function Find-Java {
    if ($JavaPath -and (Test-Path $JavaPath)) { return $JavaPath }
    $cands = @(
        (Join-Path $Root 'tools\jre\jdk-21.0.13.1+2-jre\bin\java.exe'),
        (Join-Path $Root 'tools\jre\bin\java.exe')
    )
    foreach ($d in Get-DevEcoCandidates) { $cands += (Join-Path $d 'jbr\bin\java.exe') }
    foreach ($p in $cands) { if (Test-Path $p) { return $p } }
    $cmd = Get-Command java -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return ''
}

function Find-SignTool {
    if ($SignToolPath -and (Test-Path $SignToolPath)) { return $SignToolPath }
    $hit = Get-ChildItem (Join-Path $Root 'tools\ohos-sdk') -Recurse -Filter 'hap-sign-tool.jar' -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if ($hit) { return $hit.FullName }
    foreach ($d in Get-DevEcoCandidates) {
        $hit = Get-ChildItem (Join-Path $d 'sdk') -Recurse -Filter 'hap-sign-tool.jar' -ErrorAction SilentlyContinue |
            Select-Object -First 1
        if ($hit) { return $hit.FullName }
    }
    return ''
}

$Java = Find-Java
$SignTool = Find-SignTool

# ---------- zip 读取 ----------
Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue

function Get-ZipEntryText($zipPath, $entryName) {
    $z = [IO.Compression.ZipFile]::OpenRead($zipPath)
    try {
        $e = $z.GetEntry($entryName)
        if ($null -eq $e) { return $null }
        $sr = New-Object IO.StreamReader($e.Open(), [Text.Encoding]::UTF8)
        try { return $sr.ReadToEnd() } finally { $sr.Dispose() }
    } finally { $z.Dispose() }
}

function Test-Signed($hapPath) {
    if (-not $Java -or -not $SignTool) { return 'unknown' }
    $log = Join-Path $env:TEMP ("vr-sign-" + [guid]::NewGuid().ToString('N') + ".txt")
    $text = ''
    $prev = $ErrorActionPreference
    try {
        # java 会往 stderr 打 WARN；临时放宽 ErrorActionPreference，避免被当成终止错误
        $ErrorActionPreference = 'Continue'
        $out = & $Java -jar $SignTool verify-app -inFile $hapPath `
            -outCertChain (Join-Path $env:TEMP 'vr.cer') -outProfile (Join-Path $env:TEMP 'vr.p7b') 2>&1
        $text = ($out | Out-String)
    } catch {
        $text = ''
    } finally {
        $ErrorActionPreference = $prev
        Remove-Item $log -Force -ErrorAction SilentlyContinue
    }
    if ($text -match 'Find Hap Signing Block success') { return 'signed' }
    if ($text -match 'signature not found|No Hap Signing Block') { return 'unsigned' }
    return 'unknown'
}

# ---------- 主流程 ----------
$failures = 0
$warnings = 0

foreach ($path in $Hap) {
    $resolved = (Resolve-Path $path -ErrorAction SilentlyContinue)
    Write-Host ""
    Write-Host "=== $($path) ===" -ForegroundColor Cyan
    if (-not $resolved) {
        Write-Host "  [FAIL] 文件不存在" -ForegroundColor Red
        $failures++
        continue
    }
    $file = $resolved.Path
    $sizeMB = [math]::Round((Get-Item $file).Length / 1MB, 1)
    Write-Host ("  {0:N1} MB  SHA256 {1}" -f $sizeMB, (Get-FileHash $file -Algorithm SHA256).Hash)

    $zip = $null
    try { $zip = [IO.Compression.ZipFile]::OpenRead($file) } catch { }
    if ($null -eq $zip) {
        Write-Host "  [FAIL] 不是合法 zip / HAP" -ForegroundColor Red
        $failures++
        continue
    }
    $names = $zip.Entries | ForEach-Object { $_.FullName }
    $zip.Dispose()

    # 1. 必需条目
    $required = @('module.json', 'ets/modules.abc', 'libs/arm64-v8a/libentry.so', 'resources/rawfile/config.json')
    $missing = $required | Where-Object { $names -notcontains $_ }
    if ($missing) {
        Write-Host ("  [FAIL] 缺少条目: " + ($missing -join ', ')) -ForegroundColor Red
        $failures++
    } else {
        Write-Host "  [OK]   必需条目齐全（module.json / modules.abc / libentry.so / config.json）" -ForegroundColor Green
    }

    # 2. 内核识别
    $tmp = Join-Path $env:TEMP ("vr-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp | Out-Null
    try {
        [IO.Compression.ZipFile]::ExtractToDirectory($file, $tmp)
        $so = Get-ChildItem $tmp -Recurse -Filter 'libentry.so' -ErrorAction SilentlyContinue | Select-Object -First 1
        $kernel = 'unknown'
        $version = 'unknown'
        if ($so) {
            $bytes = [IO.File]::ReadAllBytes($so.FullName)
            $ascii = [Text.Encoding]::GetEncoding('latin1').GetString($bytes)
            $kernel = if ($ascii.Contains('reF1nd')) { 'ref1nd' } else { 'official' }
            # 1.1.0 起内核为 1.15.0-beta.N（alpha.N 为历史版本）：两种预发布标签都要识别，
            # 否则自检把 beta 包显示成 unknown + official(?)，-ExpectKernel ref1nd/dual 也永远对不上。
            $m = [regex]::Match($ascii, '1\.15\.0-(?:alpha|beta)\.\d+(?:-reF1nd[\.\d]*)?')
            if ($m.Success) { $version = $m.Value }
            # 双内核包：除 libentry.so 外还带 libkernel_official.so
            $soSecond = Get-ChildItem $tmp -Recurse -Filter 'libkernel_official.so' -ErrorAction SilentlyContinue |
                Select-Object -First 1
            if ($soSecond) {
                $ascii2 = [Text.Encoding]::GetEncoding('latin1').GetString([IO.File]::ReadAllBytes($soSecond.FullName))
                $m2 = [regex]::Match($ascii2, '1\.15\.0-(?:alpha|beta)\.\d+(?:-reF1nd[\.\d]*)?')
                $kernel = 'dual'
                $version = $version + ' + ' + ($(if ($m2.Success) { $m2.Value } else { 'official' }))
                Write-Host ("  [OK]   双内核包: {0} + 官方({1}), 两个 .so 共 {2:N1} MB" -f
                    $version, ($(if ($m2.Success) { $m2.Value } else { '?' })), (($so.Length + $soSecond.Length) / 1MB)) -ForegroundColor Green
            } else {
                Write-Host ("  [OK]   内核: {0} ({1}), libentry.so {2:N1} MB" -f $kernel, $version, ($so.Length / 1MB)) -ForegroundColor Green
            }
        } else {
            Write-Host "  [FAIL] 找不到 libentry.so" -ForegroundColor Red
            $failures++
        }
        if ($ExpectKernel -ne 'auto' -and $kernel -ne $ExpectKernel) {
            Write-Host ("  [FAIL] 期望内核 {0}，实际 {1}" -f $ExpectKernel, $kernel) -ForegroundColor Red
            $failures++
        }

        # 2b. 打包卫生：调试/诊断残留（历史上真的发出去过 execprobe + libexecbin + libgoprobe）
        $forbiddenLeaf = @('execprobe', 'libexecbin.so', 'libgoprobe_go.so')
        $hygiene = @()
        foreach ($entryName in $names) {
            $leaf = ($entryName -split '/')[-1]
            # 探针与旧源码备份：任何构建都不允许（它们不参与运行，只会扩大攻击面）
            $alwaysBad = ($forbiddenLeaf -contains $leaf) -or ($leaf -like '*.bak*')
            # sourceMaps.map 是 debug 构建的副产物：release 包必须没有
            $debugOnlyBad = (-not $AllowDebug) -and ($leaf -eq 'sourceMaps.map')
            if ($alwaysBad -or $debugOnlyBad) {
                $hygiene += $entryName
            }
        }
        if ($hygiene.Count -gt 0) {
            Write-Host ("  [FAIL] 包内残留调试/诊断产物: " + (($hygiene | Select-Object -Unique) -join ', ')) -ForegroundColor Red
            $failures++
        } else {
            Write-Host "  [OK]   无 execprobe / libexecbin / libgoprobe / *.bak / sourceMaps.map" -ForegroundColor Green
        }

        # 2c. 构建模式：对外发布不允许 debug 包
        $modulePath = Join-Path $tmp 'module.json'
        if (Test-Path $modulePath) {
            $moduleObj = [IO.File]::ReadAllText($modulePath, [Text.Encoding]::UTF8) | ConvertFrom-Json
            if (-not $AllowDebug -and ($moduleObj.app.debug -eq $true -or $moduleObj.app.buildMode -ne 'release')) {
                Write-Host ("  [FAIL] 这是 debug 构建（debug={0}, buildMode={1}）" -f $moduleObj.app.debug, $moduleObj.app.buildMode) -ForegroundColor Red
                $failures++
            } elseif (-not $AllowDebug) {
                Write-Host "  [OK]   release 构建（debug=false）" -ForegroundColor Green
            }
        }

        # 3. 示例配置净化
        foreach ($cfgName in @('config.json', 'vpn-config.json')) {
            $cfgPath = Get-ChildItem $tmp -Recurse -Filter $cfgName -ErrorAction SilentlyContinue | Select-Object -First 1
            if (-not $cfgPath) { continue }
            try {
                $obj = [IO.File]::ReadAllText($cfgPath.FullName, [Text.Encoding]::UTF8) | ConvertFrom-Json
            } catch {
                Write-Host ("  [WARN] {0} 不是合法 JSON，跳过净化检查" -f $cfgName) -ForegroundColor Yellow
                $warnings++
                continue
            }
            $cfgText = [IO.File]::ReadAllText($cfgPath.FullName, [Text.Encoding]::UTF8)
            if ($cfgText -match '/data/storage/' -or $cfgText -match '[A-Za-z]:\\\\') {
                Write-Host ("  [FAIL] {0} 含写死的绝对路径（换内核目录/换机器后内核起不来）" -f $cfgName) -ForegroundColor Red
                $failures++
            }
            if ($cfgText -match '"secret"') {
                Write-Host ("  [FAIL] {0} 内联了 clash secret（应留空由 app 运行时生成）" -f $cfgName) -ForegroundColor Red
                $failures++
            }
            $bad = @()
            foreach ($ob in @($obj.outbounds)) {
                if ($null -eq $ob) { continue }
                if ($ob.server) {
                    if ($ob.server -notmatch $AllowServerPattern) { $bad += "server=$($ob.server)" }
                }
                if ($ob.uuid) {
                    if ($ob.uuid -ne '00000000-0000-0000-0000-000000000000') { $bad += "uuid=$($ob.uuid)" }
                }
                if ($ob.tls -and $ob.tls.server_name -and $ob.tls.server_name -ne 'example.com') {
                    $bad += "sni=$($ob.tls.server_name)"
                }
                if ($ob.transport -and $ob.transport.headers -and $ob.transport.headers.Host -and
                    $ob.transport.headers.Host -ne 'example.com') {
                    $bad += "host=$($ob.transport.headers.Host)"
                }
            }
            if ($bad.Count -gt 0) {
                Write-Host ("  [FAIL] {0} 含未净化字段: {1}" -f $cfgName, (($bad | Select-Object -Unique) -join ', ')) -ForegroundColor Red
                $failures++
            } else {
                Write-Host ("  [OK]   {0} 已净化（节点为占位域名 / 全零 UUID）" -f $cfgName) -ForegroundColor Green
            }
        }

        # 4. 全包二进制扫描
        $hits = @()
        foreach ($f in Get-ChildItem $tmp -Recurse -File) {
            if ($f.Length -gt 120MB) { continue }
            $txt = [Text.Encoding]::GetEncoding('latin1').GetString([IO.File]::ReadAllBytes($f.FullName))
            foreach ($s in $Secrets) {
                if ($txt.Contains($s)) { $hits += ("{0}:{1}" -f $f.Name, $s) }
            }
            if ($txt -match 'token=[0-9a-fA-F]{16,}') { $hits += ("{0}:token=..." -f $f.Name) }
        }
        if ($hits.Count -gt 0) {
            Write-Host ("  [FAIL] 命中敏感串: " + (($hits | Select-Object -Unique) -join ', ')) -ForegroundColor Red
            $failures++
        } else {
            Write-Host ("  [OK]   未命中敏感串（{0} 个规则）" -f $Secrets.Count) -ForegroundColor Green
        }

        # 5b. 网络安全配置：不允许全局明文 / 不允许出现内网地址
        $netCfg = Get-ChildItem $tmp -Recurse -Filter 'network_config.json' -ErrorAction SilentlyContinue |
            Select-Object -First 1
        if ($netCfg) {
            $netText = [IO.File]::ReadAllText($netCfg.FullName, [Text.Encoding]::UTF8)
            $netObj = $netText | ConvertFrom-Json
            $baseClear = $netObj.'network-security-config'.'base-config'.cleartextTrafficPermitted
            if ($baseClear -eq $true) {
                Write-Host "  [FAIL] base-config 允许全局明文 HTTP" -ForegroundColor Red
                $failures++
            } else {
                Write-Host "  [OK]   仅回环允许明文，其余强制 HTTPS" -ForegroundColor Green
            }
            if ($netText -match '192\.168\.' -or $netText -match '172\.(1[6-9]|2[0-9]|3[01])\.' -or $netText -match '(^|[^0-9])10\.') {
                Write-Host "  [FAIL] network_config.json 里出现内网地址（开发环境泄漏）" -ForegroundColor Red
                $failures++
            }
        }
    } finally {
        if ($Java -and $SignTool) {
            # 5. 签名状态（在解压目录清理前做，避免占用文件）
            $sig = Test-Signed $file
            switch ($sig) {
                'signed'   { Write-Host "  [OK]   已签名" -ForegroundColor Green }
                'unsigned' {
                    if ($AllowUnsigned) { Write-Host "  [OK]   未签名（允许）" -ForegroundColor Green }
                    else { Write-Host "  [WARN] 未签名，需要使用者自己签（DevEco 自动签名 / AGC）" -ForegroundColor Yellow; $warnings++ }
                }
                default    { Write-Host "  [WARN] 签名状态未知（hap-sign-tool 输出无法识别）" -ForegroundColor Yellow; $warnings++ }
            }
        } else {
            Write-Host "  [WARN] 找不到 java / hap-sign-tool，跳过签名检查" -ForegroundColor Yellow
            $warnings++
        }
        Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Write-Host ""
if ($failures -gt 0) {
    Write-Host ("结果: FAIL（{0} 项失败, {1} 项警告）" -f $failures, $warnings) -ForegroundColor Red
    exit 1
}
Write-Host ("结果: PASS（{0} 项警告）" -f $warnings) -ForegroundColor Green
exit 0
