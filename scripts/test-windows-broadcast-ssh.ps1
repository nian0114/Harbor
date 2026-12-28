param(
    [Parameter(Mandatory=$true)][string]$Server,
    [int]$Port=22350,
    [Parameter(Mandatory=$true)][string]$Username,
    [Parameter(Mandatory=$true)][string]$IdentityFile,
    [string]$Executable="$PSScriptRoot/../build-win/windows/harbor.exe",
    [string]$SeedExecutable="$PSScriptRoot/../build-win/windows/test-ssh.exe"
)
# The SSH key must run test-windows-broadcast-peer.py as its forced command.
. "$PSScriptRoot/test-windows-broadcast.ps1" -HelpersOnly -Server $Server -Port $Port -Username $Username -IdentityFile $IdentityFile -Executable $Executable -SeedExecutable $SeedExecutable
function Peer([IntPtr]$Picker) {
    $before=@(Terminals)
    $null=Send (Item $Picker 591) 0x186
    Click (Item $Picker 592)
    $h=Wait-For {
        $trust=[HarborSftpTest]::Dialog($process.Id,'SSH host identity')
        if($trust -ne [IntPtr]::Zero){Click (Item $trust 6)}
        $found=@(Terminals | Where-Object {$before -notcontains $_})
        if($found.Count -eq 1 -and [HarborSftpTest]::Text($found[0]) -match ' SSH$'){$found[0]}
    } 'Broadcast peer did not connect' 30
    Assert-History $h 'HARBOR_BROADCAST_PEER_READY'
    $null=Send $h 0x100 27
    return $h
}
function Hex([string]$Text) { -join ([Text.Encoding]::UTF8.GetBytes($Text) | ForEach-Object {$_.ToString('x2')}) }
function Expect-Hex([IntPtr]$h,[string]$Expected) {
    $null=Wait-For {
        $null=Send $h 0x111 612;$null=Send $h 0x301
        $copy=(Get-Clipboard -Raw) -replace '[\r\n]',''
        $null=Send $h 0x100 27
        $matches=[regex]::Matches($copy,'INPUT_HEX=([a-f0-9]*);')
        $matches.Count -gt 0 -and $matches[$matches.Count-1].Groups[1].Value -eq $Expected
    } "Peer did not receive exact bytes: $Expected"
}
$oldData=$env:HARBOR_DATA_DIR;$oldShell=$env:HARBOR_SHELL
$oldClipboard=Get-Clipboard -Raw -ErrorAction SilentlyContinue
$root=Join-Path $env:TEMP ('harbor-broadcast-ssh-'+[guid]::NewGuid())
$process=$null;$success=$false
try {
    New-Item -ItemType Directory $root | Out-Null
    $env:HARBOR_DATA_DIR=Join-Path $root 'vault'
    $env:HARBOR_SHELL=Join-Path $env:SystemRoot 'System32/cmd.exe'
    & $SeedExecutable --seed $Server $Port $Username $IdentityFile
    if($LASTEXITCODE){throw 'Could not seed broadcast peers'}
    $process=Start-Process (Resolve-Path $Executable).Path -PassThru
    $main=Wait-For {$process.Refresh();$h=$process.MainWindowHandle;if($h -ne [IntPtr]::Zero -and (Item $h 580) -ne [IntPtr]::Zero){$h}} 'Missing main'
    [HarborForwardTest]::Activate($main);[HarborForwardKeys]::EnglishLayout($main)
    $workspace=Item $main 580;$tabs=Item $workspace 581
    $null=Send $main 0x111 530
    $local=Wait-For {$h=@(Terminals);if($h.Count -eq 1){$h[0]}} 'Missing Local'
    Split $local;$a=Peer (@(Pickers)[0])
    Split $a;$b=Peer (@(Pickers)[0])
    Focus $a;Keys '^c';Keys '^l'
    Expect-Hex $a '030c'
    'Ordinary terminal Ctrl+C/Ctrl+L encode as control bytes: OK'
    $dialog=Choose $a;Click (Item $dialog 1010);Approve $dialog
    Expect-Broadcast 'Keyboard broadcast: 2/3'
    Type-Live 'abc';Keys '{ENTER}';Keys '{UP}';Keys '^c';Keys '^l'
    Paste $a ('PASTE'+[char]13)
    Expect-Broadcast 'Keyboard broadcast: 2/3'
    $expected='6162630d1b5b41030c50415354450d'
    Expect-Hex $a ('030c'+$expected);Expect-Hex $b $expected
    'SSH raw bytes: live characters, Enter, history, Ctrl+C, Ctrl+L and paste exactly once: OK'
    # A real local cmd and two SSH peers share the same event, with each
    # terminal's own encoder and original process/window identity.
    Broadcast-Off
    $dialog=Choose $local;Approve $dialog;Expect-Broadcast 'Keyboard broadcast: 3/3'
    $command='echo MIXED>'+ (Join-Path $root 'mixed.txt')+[char]13
    Paste $local $command
    $null=Wait-For {(Test-Path (Join-Path $root 'mixed.txt')) -and (Get-Content (Join-Path $root 'mixed.txt') -Raw).Trim() -eq 'MIXED'} 'Local participant did not execute'
    $expected+=Hex $command
    Expect-Hex $a ('030c'+$expected);Expect-Hex $b $expected
    Expect-Broadcast 'Keyboard broadcast: 3/3'
    'Mixed ConPTY/SSH scope preserves exact remote input and executes locally: OK'
    Broadcast-Off
    $dialog=Choose $a;Click (Item $dialog 1010);Approve $dialog
    Focus $a;Keys '^b'
    Assert-History $a 'PEER_BUSY';$null=Send $a 0x100 27
    Expect-Broadcast 'Keyboard broadcast: off'
    $dialog=Choose $a
    if(![HarborSftpTest]::Text((Item $dialog 1011)).Contains('Busy')){throw 'OSC busy state not disclosed'}
    Click (Item $dialog 1010);Approve $dialog;Expect-Broadcast 'Keyboard broadcast: 2/3'
    Keys '^o';Expect-Broadcast 'Keyboard broadcast: off'
    $dialog=Choose $a
    if(![HarborSftpTest]::Text((Item $dialog 1011)).Contains('Idle')){throw 'OSC idle state not disclosed'}
    Click (Item $dialog 1010);Approve $dialog
    Keys '^q';Expect-Broadcast 'Keyboard broadcast: off'
    foreach($peer in @($a,$b)) {
        $null=Wait-For {[HarborSftpTest]::Text($peer) -match 'exited'} 'Peer did not exit'
        Focus $peer;Click (Item $workspace 584)
        $null=Wait-For {[HarborSftpTest]::Text($peer) -match ' SSH$'} 'Peer did not reconnect' 30
        $null=Wait-For {
            $null=Send $peer 0x111 612;$null=Send $peer 0x301
            $copy=(Get-Clipboard -Raw) -replace '[\r\n]',''
            ([regex]::Matches($copy,'HARBOR_BROADCAST_PEER_READY')).Count -ge 2
        } 'Reconnect did not retain old output and start a new peer'
        $null=Send $peer 0x100 27
    }
    Expect-Broadcast 'Keyboard broadcast: off'
    Focus $a;Keys 'r';Expect-Hex $a '72'
    Expect-Hex $b ($expected+'020f11')
    $dialog=Choose $a;Click (Item $dialog 1010);Approve $dialog
    Expect-Broadcast 'Keyboard broadcast: 2/3'
    'Ended peers stop broadcast; same-window reconnect retains history without inheriting input authorization: OK'
    Keys '^x';Expect-Broadcast 'Keyboard broadcast: off'
    Focus $local;Keys '^+b'
    $dialog=[HarborSftpTest]::Dialog($process.Id,'Choose broadcast targets')
    if($dialog -ne [IntPtr]::Zero) {
        if([HarborSftpTest]::IsWindowEnabled((Item $dialog 1011))){throw 'Sensitive SSH peer remained eligible'}
        Click (Item $dialog 2)
    }
    'OSC state transitions revoke authorization; busy reapproval is explicit; secret prompt excluded: OK'
    Close-HarborWindow $process
    if(!$process.WaitForExit(15000) -or $process.ExitCode -ne 0){throw 'SSH broadcast teardown failed'}
    $success=$true
} catch {
    Write-Output $_.ScriptStackTrace
    Write-Output (Broadcast-Text)
    foreach($h in @(Terminals)) {$null=Send $h 0x111 612;$null=Send $h 0x301;Get-Clipboard -Raw}
    throw
} finally {
    if($process -and !$process.HasExited){$process.Kill();$process.WaitForExit()}
    $env:HARBOR_DATA_DIR=$oldData;$env:HARBOR_SHELL=$oldShell
    if($null -ne $oldClipboard){Set-Clipboard -Value $oldClipboard}
    if($success){Remove-Item -LiteralPath $root -Recurse -Force}else{Write-Output "Retained fixture: $root"}
}
