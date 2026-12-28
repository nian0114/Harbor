param(
    [string]$BuildDirectory = "$PSScriptRoot/../build-win",
    [string]$OutputDirectory = "$PSScriptRoot/../build-win/dist",
    [string]$ToolchainBin = ''
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$exe = (Resolve-Path (Join-Path $BuildDirectory 'windows/harbor.exe')).Path
if (!$ToolchainBin) {
    $ToolchainBin = Split-Path (Get-Command gcc -ErrorAction Stop).Source -Parent
}
$ToolchainBin = (Resolve-Path $ToolchainBin).Path
$objdump = Join-Path $ToolchainBin 'objdump.exe'
if (!(Test-Path $objdump)) { throw 'MinGW objdump.exe is required to resolve runtime DLLs' }
New-Item -ItemType Directory -Force $OutputDirectory | Out-Null
$destination = (Resolve-Path $OutputDirectory).Path
$staging = Join-Path ([IO.Path]::GetTempPath()) ('harbor-package-'+[guid]::NewGuid())
$bundle = Join-Path $staging 'Harbor'
try {
    New-Item -ItemType Directory $bundle | Out-Null
    Copy-Item $exe (Join-Path $bundle 'harbor.exe')
    $pending = New-Object 'System.Collections.Generic.Queue[string]'
    $pending.Enqueue($exe)
    $seen = @{}
    while ($pending.Count -gt 0) {
        $binary = $pending.Dequeue()
        $imports = & $objdump -p $binary 2>&1
        if ($LASTEXITCODE -ne 0) { throw "Cannot inspect $binary" }
        foreach ($line in $imports) {
            if ($line -notmatch 'DLL Name:\s*(\S+)') { continue }
            $name = $Matches[1]
            if ($seen.ContainsKey($name)) { continue }
            $seen[$name] = $true
            $dependency = Join-Path $ToolchainBin $name
            if (Test-Path $dependency) {
                Copy-Item $dependency (Join-Path $bundle $name)
                $pending.Enqueue($dependency)
            } elseif ($name -notmatch '^(api-ms-|ext-ms-)' -and
                      !(Test-Path (Join-Path "$env:SystemRoot/System32" $name))) {
                throw "Unresolved runtime dependency: $name"
            }
        }
    }
    Copy-Item (Join-Path $root 'windows/README.md') (Join-Path $bundle 'README.md')
    $licenses = Join-Path $bundle 'licenses'
    New-Item -ItemType Directory $licenses | Out-Null
    Copy-Item (Join-Path $root 'core/third_party/cjson/LICENSE') (Join-Path $licenses 'cJSON.txt')
    # Preserve the installed toolchain's notices with this internal test build.
    $toolchainLicenses = Join-Path (Split-Path $ToolchainBin -Parent) 'share/licenses'
    if (Test-Path $toolchainLicenses) {
        Copy-Item -Recurse $toolchainLicenses (Join-Path $licenses 'toolchain')
    }
    @'
Harbor Windows development milestone, for internal acceptance testing.
Windows 10 version 1809 or later. Extract the entire folder, then run harbor.exe.
This is an incomplete desktop port; see README.md for implemented features.
Data: %LOCALAPPDATA%\Harbor (or HARBOR_DATA_DIR).
This archive contains runtime libraries and installed toolchain notices.
It is not a production release or a signed installer.
'@ | Set-Content -Encoding UTF8 (Join-Path $bundle 'START-HERE.txt')
    $archive = Join-Path $destination ('Harbor-Windows-dev-'+(Get-Date -Format 'yyyyMMdd-HHmmss')+'.zip')
    Compress-Archive -Path $bundle -DestinationPath $archive
    Write-Output $archive
} finally {
    if (Test-Path $staging) { Remove-Item -Recurse -Force $staging }
}
