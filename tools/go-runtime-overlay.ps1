param(
    [Parameter(Mandatory = $true)][string]$Go,
    [Parameter(Mandatory = $true)][string]$Source,
    [string]$Root = (Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path))
)
$ErrorActionPreference = 'Stop'
$goRootPath = (& $Go env GOROOT).Trim()
if ($LASTEXITCODE -ne 0) { throw 'Cannot determine GOROOT' }
$replacements = @{}
foreach ($name in @('rt0_linux_arm64.s', 'tls_arm64.s', 'ohos_tls.go')) {
    $original = Join-Path $goRootPath "src/runtime/$name"
    $replacement = Join-Path $Root "tools/go-runtime/$name"
    if (-not (Test-Path $replacement)) { throw "Missing OHOS runtime overlay: $replacement" }
    $replacements[$original] = $replacement
}
$destination = Join-Path $Source 'ohos-go-overlay.json'
[IO.File]::WriteAllText($destination, (@{ Replace = $replacements } | ConvertTo-Json -Depth 4), [Text.UTF8Encoding]::new($false))
$destination
