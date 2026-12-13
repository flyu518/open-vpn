$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$config = Get-Content -LiteralPath (Join-Path $repo 'project-config.json') -Raw | ConvertFrom-Json
$cmake = (Get-Command cmake.exe -ErrorAction Stop).Source
$version = & $cmake -DOPENVPN_CONFIG_KEY=version -P (Join-Path $repo 'cmake/ProjectConfig.cmake')
if ($LASTEXITCODE -ne 0 -or $version.Trim() -ne $config.version) { throw 'Shared version query failed' }
try {
    & (Join-Path $repo 'packaging/windows/build-qt-package.ps1') -Version "$($config.version).invalid" -QtDir 'missing-test-sdk'
    throw 'Mismatched packaging version was accepted'
} catch {
    if ($_.Exception.Message -notmatch 'differs from project-config.json') { throw }
}
$errors = $null
$tokens = $null
$packageScript = Join-Path $repo 'packaging/windows/build-qt-package.ps1'
$packageSource = Get-Content -Raw -LiteralPath $packageScript
if ($packageSource -match '\*d\.dll') {
    throw 'Windows packaging must not classify every DLL ending in d.dll as a debug binary'
}
if ($packageSource -notmatch 'Test-QtDebugDll' -or
    $packageSource -notmatch 'qschannelbackend\.dll') {
    throw 'Windows packaging must preserve and validate the Qt Schannel TLS backend'
}
[void][System.Management.Automation.Language.Parser]::ParseFile(
    $packageScript, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw ($errors | Out-String) }
Write-Output 'Windows shared packaging configuration tests passed'
