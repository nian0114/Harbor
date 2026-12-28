param(
    [Parameter(Mandatory=$true)][string]$Server,
    [int]$Port=22350,
    [Parameter(Mandatory=$true)][string]$Username,
    [Parameter(Mandatory=$true)][string]$IdentityFile,
    [string]$Executable="$PSScriptRoot/../build-win/windows/harbor.exe",
    [string]$SeedExecutable="$PSScriptRoot/../build-win/windows/test-ssh.exe"
)
# Dedicated key forced to test-windows-broadcast-peer.py; all other shells,
# files and injected state changes belong to this disposable test vault.
. "$PSScriptRoot/test-windows-broadcast.ps1" -HelpersOnly -Server $Server -Port $Port -Username $Username -IdentityFile $IdentityFile -Executable $Executable -SeedExecutable $SeedExecutable
function Post([IntPtr]$h,[uint32]$Message,[int]$Value=0) {
    if(![HarborCloseTest]::PostMessage($h,$Message,[IntPtr]$Value,[IntPtr]::Zero)){throw 'Could not post close test action'}
}
function New-Local {
    $before=@(Children 'HarborWin32Terminal' $false)
    $null=Send $main 0x111 530
    Wait-For {$found=@(Terminals | Where-Object {$before -notcontains $_});if($found.Count -eq 1){$found[0]}} 'Missing Local'
}
function Close-Dialog([IntPtr]$Dialog,[int]$Choice) {
    Click (Item $Dialog $Choice)
    $null=Wait-For {![HarborSftpTest]::IsWindow($Dialog)} 'Close dialog did not finish'
}
function Alive([IntPtr]$h) {if(![HarborSftpTest]::IsWindow($h)){throw 'Cancelled or stale close destroyed a session'}}
function Closed([IntPtr]$h) {$null=Wait-For {![HarborSftpTest]::IsWindow($h)} 'Confirmed original session did not close'}
$oldData=$env:HARBOR_DATA_DIR;$oldShell=$env:HARBOR_SHELL
$oldClipboard=Get-Clipboard -Raw -ErrorAction SilentlyContinue
$root=Join-Path $env:TEMP ('harbor-close-'+[guid]::NewGuid())
$process=$null;$success=$false
try {
    New-Item -ItemType Directory $root | Out-Null
    $env:HARBOR_DATA_DIR=Join-Path $root 'vault';$env:HARBOR_SHELL=Join-Path $env:SystemRoot 'System32/cmd.exe'
    & $SeedExecutable --seed $Server $Port $Username $IdentityFile
    if($LASTEXITCODE){throw 'Could not seed close fixture'}
    $process=Start-Process (Resolve-Path $Executable).Path -PassThru
    $main=Wait-For {$process.Refresh();$h=$process.MainWindowHandle;if($h -ne [IntPtr]::Zero -and (Item $h 580) -ne [IntPtr]::Zero){$h}} 'Missing main'
    [HarborForwardTest]::Activate($main);[HarborForwardKeys]::EnglishLayout($main)
    $workspace=Item $main 580;$tabs=Item $workspace 581
    $a=New-Local;Split $a;$b=Local (@(Pickers)[0])
    Paste $a ('set HARBOR_PANE=A'+[char]13);Paste $b ('set HARBOR_PANE=B'+[char]13)
    Start-Sleep -Milliseconds 300
    $dialog=Choose $a;Approve $dialog;Expect-Broadcast 'Keyboard broadcast: 2/2'
    Keys '^w';$dialog=Dialog 'Close tab'
    Post $workspace 0x111 582;Post $main 0x10
    Keys '{ENTER}'
    $null=Wait-For {![HarborSftpTest]::IsWindow($dialog)} 'Return did not choose Cancel'
    Alive $a;Alive $b;Expect-Focus $a;Expect-Broadcast 'Keyboard broadcast: 2/2'
    Keys '^w';$dialog=Dialog 'Close tab';Keys '{ESC}'
    $null=Wait-For {![HarborSftpTest]::IsWindow($dialog)} 'Escape did not cancel close'
    Expect-Broadcast 'Keyboard broadcast: 2/2';Broadcast-Off
    Marker $a 'A';Marker $b 'B'
    'Native default Cancel/Escape and duplicate requests preserve all sessions, shell state and broadcast authorization: OK'

    Focus $a;Keys '^w';$dialog=Dialog 'Close tab'
    $null=Send $b 0x10
    Close-Dialog $dialog 1;Alive $a;Expect-Counts 1 0 0
    # All panes in the original approval are checked before any are closed.
    Focus $a;Keys '^w';$dialog=Dialog 'Close tab'
    $c=New-Local
    Close-Dialog $dialog 1;Closed $a;Alive $c;Expect-Focus $c
    if((Send $tabs 0x1304) -ne 1){throw 'Stable tab close affected another tab'}
    'Changed topology rejects the entire approval; unrelated new tab never inherits the original close: OK'

    Paste $c ('set HARBOR_PANE=C'+[char]13);Start-Sleep -Milliseconds 150
    Focus $c;Keys '^+f'
    $query=Item $c 614;Set-Text $query 'CLOSE_SELECTION'
    $null=Send $query 0xB1 2 8;$selection=Send $query 0xB0
    Post $main 0x10;$dialog=Dialog 'Close Harbor';Close-Dialog $dialog 2
    Alive $c;Expect-Focus $query
    if((Send $query 0xB0) -ne $selection){throw 'Window close cancellation changed selection'}
    Post $main 0x10;$dialog=Dialog 'Close Harbor'
    $d=New-Local
    Close-Dialog $dialog 1;Alive $c;Alive $d
    if($process.HasExited){throw 'Window approval closed a new unapproved tab'}
    'Window cancellation retains input selection; a changed tab set invalidates window close consent: OK'

    Focus $d;Split $d
    $picker=@(Pickers)[0];$null=Send (Item $picker 591) 0x186;Click (Item $picker 592)
    $peer=Wait-For {
        $trust=[HarborSftpTest]::Dialog($process.Id,'SSH host identity')
        if($trust -ne [IntPtr]::Zero){Click (Item $trust 6)}
        $found=@(Terminals | Where-Object {$_ -ne $d})
        if($found.Count -eq 1 -and [HarborSftpTest]::Text($found[0]) -match ' SSH$'){$found[0]}
    } 'SSH close peer did not connect' 30
    Assert-History $peer 'HARBOR_BROADCAST_PEER_READY'
    Focus $peer;Keys '^w';$dialog=Dialog 'Close tab'
    Paste $peer ([char]17).ToString()
    $null=Wait-For {[HarborSftpTest]::Text($peer) -match 'exited'} 'SSH peer did not exit during approval'
    $null=Send $peer 0x111 584
    $null=Wait-For {[HarborSftpTest]::Text($peer) -match ' SSH$'} 'SSH peer did not reconnect during approval' 30
    Close-Dialog $dialog 1;Alive $peer;Alive $d
    Focus $peer;Keys '^w';Accept-HarborClose $process
    Closed $peer;Closed $d;Alive $c;Expect-Focus $c
    'Same-HWND SSH reconnection invalidates old approval; one new confirmation closes the original workspace atomically: OK'

    # Ended sessions and empty pickers need no running-session confirmation.
    Paste $c ('exit'+[char]13)
    $null=Wait-For {[HarborSftpTest]::Text($c) -match 'exited'} 'Local did not exit'
    Focus $c;Keys '^w';Closed $c
    $e=New-Local;Split $e;$null=Send $e 0x10
    $picker=@(Pickers)[0];Focus (Item $picker 590);Keys '^+w'
    if((Send $tabs 0x1304) -ne 0){throw 'Lone picker did not close'}
    if([HarborSftpTest]::Dialog($process.Id,'Close tab') -ne [IntPtr]::Zero){throw 'Nonrunning tab requested confirmation'}
    $f=New-Local
    Close-HarborWindow $process
    if($process.ExitCode -ne 0){throw 'Confirmed owner teardown failed'}
    $success=$true
    'Ended session/lone-picker close is immediate; confirmed owner close terminates its live sessions: OK'
} catch {
    Write-Output $_.ScriptStackTrace
    throw
} finally {
    if($process -and !$process.HasExited){$process.Kill();$process.WaitForExit()}
    $env:HARBOR_DATA_DIR=$oldData;$env:HARBOR_SHELL=$oldShell
    if($null -ne $oldClipboard){Set-Clipboard -Value $oldClipboard}
    if($success){Remove-Item -LiteralPath $root -Recurse -Force}else{Write-Output "Retained fixture: $root"}
}
