param(
    [Parameter(Mandatory=$true)][string]$Server,
    [int]$Port=22350,
    [Parameter(Mandatory=$true)][string]$Username,
    [Parameter(Mandatory=$true)][string]$IdentityFile,
    [string]$Executable="$PSScriptRoot/../build-win/windows/harbor.exe",
    [string]$SeedExecutable="$PSScriptRoot/../build-win/windows/test-ssh.exe"
)
# Dedicated key forced to test-windows-broadcast-peer.py; a real saved-host
# session and its reconnect must both retain the exact stable host ID in logs.
. "$PSScriptRoot/test-windows-workspace.ps1" -HelpersOnly -Server $Server -Port $Port -Username $Username -IdentityFile $IdentityFile -Executable $Executable -SeedExecutable $SeedExecutable
$oldData=$env:HARBOR_DATA_DIR;$oldClipboard=Get-Clipboard -Raw -ErrorAction SilentlyContinue
$root=Join-Path $env:TEMP ('harbor-host-log-'+[guid]::NewGuid());$process=$null;$success=$false
try {
    New-Item -ItemType Directory $root | Out-Null
    $env:HARBOR_DATA_DIR=Join-Path $root 'vault'
    & $SeedExecutable --seed $Server $Port $Username $IdentityFile
    if($LASTEXITCODE){throw 'Could not seed host log fixture'}
    $process=Start-Process (Resolve-Path $Executable).Path -PassThru
    $main=Wait-For {$process.Refresh();$h=$process.MainWindowHandle;if($h -ne [IntPtr]::Zero -and (Item $h 580) -ne [IntPtr]::Zero){$h}} 'Missing main'
    [HarborForwardTest]::Activate($main);[HarborForwardKeys]::EnglishLayout($main)
    $workspace=Item $main 580;$tabs=Item $workspace 581
    $null=Send (Item $main 300) 0x186;Click (Item $main 304)
    $peer=Wait-For {
        $trust=[HarborSftpTest]::Dialog($process.Id,'SSH host identity')
        if($trust -ne [IntPtr]::Zero){Click (Item $trust 6)}
        $h=@(Terminals)
        if($h.Count -eq 1 -and [HarborSftpTest]::Text($h[0]) -match ' SSH$'){$h[0]}
    } 'Missing host log peer' 30
    for($i=0;$i -lt 2;$i++) {
        Assert-History $peer 'HARBOR_BROADCAST_PEER_READY'
        Paste $peer ([char]17).ToString()
        $null=Wait-For {[HarborSftpTest]::Text($peer) -match 'exited'} 'Peer did not exit'
        if($i -eq 0) {
            $null=Send $peer 0x111 584
            $null=Wait-For {[HarborSftpTest]::Text($peer) -match ' SSH$'} 'Peer did not reconnect' 30
        }
    }
    Close-HarborWindow $process
    & $SeedExecutable --check-host-logs 2
    if($LASTEXITCODE){throw 'Connection logs lost the original host identity'}
    $success=$true
    'Saved-host connection and reconnect retain exact host IDs with real timestamps, results and durations: OK'
} finally {
    if($process -and !$process.HasExited){$process.Kill();$process.WaitForExit()}
    $env:HARBOR_DATA_DIR=$oldData
    if($null -ne $oldClipboard){Set-Clipboard -Value $oldClipboard}
    if($success){Remove-Item -LiteralPath $root -Recurse -Force}else{Write-Output "Retained fixture: $root"}
}
