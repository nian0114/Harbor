param(
    [switch]$HelpersOnly,
    [Parameter(Mandatory=$true)][string]$Server,
    [int]$Port=22348,
    [Parameter(Mandatory=$true)][string]$Username,
    [Parameter(Mandatory=$true)][string]$IdentityFile,
    [string]$Executable="$PSScriptRoot/../build-win/windows/harbor.exe",
    [string]$SeedExecutable="$PSScriptRoot/../build-win/windows/test-ssh.exe"
)
$loadBroadcastHelpersOnly=$HelpersOnly
. "$PSScriptRoot/test-windows-workspace.ps1" -HelpersOnly -Server $Server -Port $Port -Username $Username -IdentityFile $IdentityFile -Executable $Executable -SeedExecutable $SeedExecutable
function Broadcast-Text { [HarborSftpTest]::Text((Item $workspace 593)) }
function Expect-Broadcast([string]$Value) {
    $null=Wait-For {(Broadcast-Text) -eq $Value} "Expected '$Value', got '$(Broadcast-Text)'"
}
function Choose([IntPtr]$Source) {
    Focus $Source;Keys '^+b'
    Dialog 'Choose broadcast targets'
}
function Approve([IntPtr]$Dialog) {
    Click (Item $Dialog 1)
    $null=Wait-For {![HarborSftpTest]::IsWindow($Dialog)} 'Broadcast chooser did not close'
}
function Type-Live([string]$Text) {
    foreach($c in $Text.ToCharArray()) {
        $key=$c.ToString()
        if('+^%~(){}[]'.Contains($key)){$key='{'+$key+'}'}
        [System.Windows.Forms.SendKeys]::SendWait($key)
        Start-Sleep -Milliseconds 45
    }
}
function Lines([string]$Name) {
    $path=Join-Path $root ($Name+'.txt')
    if(Test-Path $path){@(Get-Content $path | ForEach-Object {$_.Trim()} | Where-Object {$_})}
}
function Expect-Lines([string]$Name,[string]$Expected) {
    $null=Wait-For {((Lines $Name) -join ',') -eq $Expected} "Unexpected $Name output: $((Lines $Name) -join ',')"
}
function Badge([IntPtr]$Terminal) {Item (Header-For $Terminal) 594}
function Broadcast-Off {
    if((Broadcast-Text) -ne 'Keyboard broadcast: off'){
        Click (Item $workspace 593);Expect-Broadcast 'Keyboard broadcast: off'
    }
}
if($loadBroadcastHelpersOnly){return}
$oldData=$env:HARBOR_DATA_DIR;$oldShell=$env:HARBOR_SHELL
$oldClipboard=Get-Clipboard -Raw -ErrorAction SilentlyContinue
$root=Join-Path $env:TEMP ('harbor-broadcast-'+[guid]::NewGuid())
$process=$null;$success=$false
try {
    New-Item -ItemType Directory $root | Out-Null
    $env:HARBOR_DATA_DIR=Join-Path $root 'vault'
    $env:HARBOR_SHELL=Join-Path $env:SystemRoot 'System32/cmd.exe'
    & $SeedExecutable --seed $Server $Port $Username $IdentityFile
    if($LASTEXITCODE){throw 'Could not seed broadcast fixture'}
    $process=Start-Process (Resolve-Path $Executable).Path -PassThru
    $main=Wait-For {$process.Refresh();$h=$process.MainWindowHandle;if($h -ne [IntPtr]::Zero -and (Item $h 580) -ne [IntPtr]::Zero){$h}} 'Missing main'
    [HarborForwardTest]::Activate($main);[HarborForwardKeys]::EnglishLayout($main)
    $workspace=Item $main 580;$tabs=Item $workspace 581
    $null=Send $main 0x111 530
    $a=Wait-For {$h=@(Terminals);if($h.Count -eq 1){$h[0]}} 'Missing Local'
    Split $a;$b=Local (@(Pickers)[0])
    Split $b $true;$c=Local (@(Pickers)[0])
    foreach($entry in @(@($a,'A'),@($b,'B'),@($c,'C'))) {
        Paste $entry[0] ('set HARBOR_BCAST_FILE='+$root+'/'+$entry[1]+'.txt'+[char]13)
    }
    Start-Sleep -Milliseconds 400
    $dialog=Choose $a
    if(![HarborSftpTest]::Text((Item $dialog 1010)).Contains('Unknown')){throw 'ConPTY was incorrectly assumed idle'}
    Keys '{ENTER}'
    $null=Wait-For {![HarborSftpTest]::IsWindow($dialog)} 'Return did not cancel by default'
    Expect-Broadcast 'Keyboard broadcast: off'
    $dialog=Choose $a
    Click (Item $dialog 1012)
    Approve $dialog;Expect-Broadcast 'Keyboard broadcast: 2/3';Expect-Focus $a
    Type-Live 'echo TYPED>>%HARBOR_BCAST_FILE%'
    Expect-Broadcast 'Keyboard broadcast: 2/3'
    Assert-History $a 'TYPED';Assert-History $b 'TYPED'
    if(Test-Path (Join-Path $root 'A.txt')){throw 'Typing executed before Enter'}
    # History inspection selects text; return to the normal terminal view.
    Focus $a;Keys '{ESC}';Keys '{ENTER}'
    Expect-Lines 'A' 'TYPED';Expect-Lines 'B' 'TYPED';Expect-Lines 'C' ''
    Expect-Broadcast 'Keyboard broadcast: 2/3'
    # Arrow history, control keys and clipboard paste go through the same
    # event router, without echo being mistaken for changed authorization.
    Keys '{UP}{ENTER}'
    Expect-Lines 'A' 'TYPED,TYPED';Expect-Lines 'B' 'TYPED,TYPED'
    Type-Live 'echo SHOULD_NOT_RUN'
    Keys '^c'
    # Ctrl+L is verified byte-for-byte by the raw SSH fixture: cmd.exe does
    # not implement the shell clear-screen binding.
    Paste $a ('echo PASTE>>%HARBOR_BCAST_FILE%'+[char]13)
    Expect-Lines 'A' 'TYPED,TYPED,PASTE';Expect-Lines 'B' 'TYPED,TYPED,PASTE'
    Expect-Broadcast 'Keyboard broadcast: 2/3'
    'Explicit target selection, safe Return default, real-time characters, Enter/history/control keys and paste: OK'

    Focus $c
    Paste $c ('echo EXCLUDED>>%HARBOR_BCAST_FILE%'+[char]13)
    Expect-Lines 'C' 'EXCLUDED';Expect-Lines 'A' 'TYPED,TYPED,PASTE'
    Focus $a
    Click (Badge $b);Expect-Broadcast 'Keyboard broadcast: 1/3'
    Paste $a ('echo SOLO>>%HARBOR_BCAST_FILE%'+[char]13)
    Expect-Lines 'A' 'TYPED,TYPED,PASTE,SOLO';Expect-Lines 'B' 'TYPED,TYPED,PASTE'
    Click (Badge $b)
    $dialog=Dialog 'Choose broadcast targets'
    Click (Item $dialog 2)
    $null=Wait-For {![HarborSftpTest]::IsWindow($dialog)} 'Restore cancel did not close'
    Expect-Broadcast 'Keyboard broadcast: off'
    $dialog=Choose $a;Approve $dialog;Expect-Broadcast 'Keyboard broadcast: 3/3'
    Paste $a ('echo RESTORED>>%HARBOR_BCAST_FILE%'+[char]13)
    Expect-Lines 'A' 'TYPED,TYPED,PASTE,SOLO,RESTORED'
    Expect-Lines 'B' 'TYPED,TYPED,PASTE,RESTORED';Expect-Lines 'C' 'EXCLUDED,RESTORED'
    # Theme changes must not add/remove authorization.
    $null=Send $main 0x111 633;Expect-Broadcast 'Keyboard broadcast: 3/3'
    $null=Send $main 0x111 630;Expect-Broadcast 'Keyboard broadcast: 3/3'
    Split $a
    Expect-Counts 3 1 4;Expect-Broadcast 'Keyboard broadcast: off'
    $picker=@(Pickers)[0]
    $dialog=Choose $a
    if([HarborSftpTest]::IsWindowEnabled((Item $dialog 1013))){throw 'Empty picker authorized as a terminal'}
    Approve $dialog;Expect-Broadcast 'Keyboard broadcast: 3/3'
    'Per-pane exclusion, reconfirmed restoration, counts excluding pickers and topology stop: OK'

    Broadcast-Off
    $dialog=Choose $a
    # Input is injected only into this disposable fixture to exercise a stale
    # approval while the real native chooser is open.
    Paste $b ('echo CHANGED>>%HARBOR_BCAST_FILE%'+[char]13)
    Expect-Lines 'B' 'TYPED,TYPED,PASTE,RESTORED,CHANGED'
    Approve $dialog;Expect-Broadcast 'Keyboard broadcast: off'
    $dialog=Choose $a
    $null=Send $c 0x10
    Approve $dialog;Expect-Broadcast 'Keyboard broadcast: off'
    Expect-Counts 2 1 3
    'Intervening input and removed target invalidate an open approval: OK'

    # Prepare a real program that publishes a recognizable secret prompt only
    # after a file trigger. The terminal is UNKNOWN while waiting, then must
    # revoke its previous broadcast authorization before another input.
    $trigger=Join-Path $root 'prompt.trigger'
    $ready=Join-Path $root 'prompt.ready'
    $promptScript=Join-Path $root 'prompt.ps1'
    @"
New-Item -ItemType File -Path '$ready' | Out-Null
while (!(Test-Path -LiteralPath '$trigger')) {Start-Sleep -Milliseconds 30}
[Console]::Write('password:')
Start-Sleep -Seconds 20
"@ | Set-Content -LiteralPath $promptScript -Encoding ASCII
    Paste $b ('powershell -NoProfile -ExecutionPolicy Bypass -File "'+$promptScript+'"'+[char]13)
    $null=Wait-For {Test-Path $ready} 'Sensitive-prompt fixture did not become ready' 20
    Start-Sleep -Milliseconds 300
    $dialog=Choose $a;Approve $dialog;Expect-Broadcast 'Keyboard broadcast: 2/2'
    New-Item -ItemType File $trigger | Out-Null
    Assert-History $b 'password:'
    Expect-Broadcast 'Keyboard broadcast: off'
    Focus $a;Keys '^+b';Start-Sleep -Milliseconds 200
    if([HarborSftpTest]::Dialog($process.Id,'Choose broadcast targets') -ne [IntPtr]::Zero){throw 'Sensitive target remained eligible'}
    Expect-Broadcast 'Keyboard broadcast: off'
    Paste $a ('echo SAFE>>%HARBOR_BCAST_FILE%'+[char]13)
    Expect-Lines 'A' 'TYPED,TYPED,PASTE,SOLO,RESTORED,SAFE'
    'Asynchronous sensitive prompt stops broadcast and cannot be reauthorized: OK'
    Close-HarborWindow $process
    if(!$process.WaitForExit(15000) -or $process.ExitCode -ne 0){throw 'Broadcast workspace teardown failed'}
    $success=$true
} catch {
    Write-Output $_.ScriptStackTrace
    foreach($h in @(Terminals)) {
        $null=Send $h 0x111 612;$null=Send $h 0x301
        Write-Output ([HarborSftpTest]::Text($h));Get-Clipboard -Raw
    }
    throw
} finally {
    if($process -and !$process.HasExited){$process.Kill();$process.WaitForExit()}
    $env:HARBOR_DATA_DIR=$oldData;$env:HARBOR_SHELL=$oldShell
    if($null -ne $oldClipboard){Set-Clipboard -Value $oldClipboard}
    if($success){Remove-Item -LiteralPath $root -Recurse -Force}else{Write-Output "Retained fixture: $root"}
}
