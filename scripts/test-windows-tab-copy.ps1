param(
    [Parameter(Mandatory=$true)][string]$Server,
    [int]$Port=22350,
    [Parameter(Mandatory=$true)][string]$Username,
    [Parameter(Mandatory=$true)][string]$IdentityFile,
    [string]$Executable="$PSScriptRoot/../build-win/windows/harbor.exe",
    [string]$SeedExecutable="$PSScriptRoot/../build-win/windows/test-ssh.exe"
)
. "$PSScriptRoot/test-windows-tab-rename.ps1" -HelpersOnly -Server $Server -Port $Port -Username $Username -IdentityFile $IdentityFile -Executable $Executable -SeedExecutable $SeedExecutable
function All-Terminals {@(Children 'HarborWin32Terminal' $false)}
function Copy-Tab([int]$Index) {
    $before=All-Terminals
    Tab-Action $Index 'Duplicate tab'
    $h=Wait-For {$h=@(All-Terminals | Where-Object {$before -notcontains $_});if($h.Count -eq 1){$h[0]}} 'Duplicate did not create one independent terminal'
    Settle
    if((Send $tabs 0x130B) -ne $Index+1 -or ![HarborSftpTest]::IsWindowVisible($h)){throw 'Duplicate was not inserted and activated immediately after its source'}
    $h
}
function Read-History([IntPtr]$h) {
    $null=Send $h 0x111 612;$null=Send $h 0x301
    Get-Clipboard -Raw
}
function SSH-Ready([IntPtr]$h) {
    $null=Wait-For {
        $trust=[HarborCloseTest]::Dialog($process.Id,'SSH host identity')
        if($trust -ne [IntPtr]::Zero){Click (Item $trust 6)}
        [HarborSftpTest]::Text($h) -match ' SSH$'
    } 'Fresh SSH session did not connect' 30
    Assert-History $h 'HARBOR_BROADCAST_PEER_READY'
    Focus $h;Keys '{ESC}'
}
function Edit-Host([string]$User,[int]$Auth=0) {
    $null=Send $main 0x111 100
    $null=Send (Item $main 300) 0x186 0;Click (Item $main 302)
    $d=Wait-For {$h=[HarborSftpTest]::Dialog($process.Id,'Edit host');if($h -ne [IntPtr]::Zero){$h}} 'Saved host editor missing'
    Set-Text (Item $d 402) $User
    $null=Send (Item $d 404) 0x14E $Auth
    Click (Item $d 411)
    $null=Wait-For {![HarborSftpTest]::IsWindow($d)} 'Host edit failed'
    $null=Send $main 0x111 101
}
function Username-Prompt {
    Wait-For {$h=[HarborCloseTest]::Dialog($process.Id,'SSH username');if($h -ne [IntPtr]::Zero){$h}} 'Duplicate did not reread saved credentials'
}
$oldData=$env:HARBOR_DATA_DIR;$oldShell=$env:HARBOR_SHELL
$oldClipboard=Get-Clipboard -Raw -ErrorAction SilentlyContinue
$root=Join-Path $env:TEMP ('harbor-tab-copy-'+[guid]::NewGuid())
$process=$null;$success=$false
try {
    New-Item -ItemType Directory $root | Out-Null
    $env:HARBOR_DATA_DIR=Join-Path $root 'vault';$env:HARBOR_SHELL=Join-Path $env:SystemRoot 'System32/cmd.exe'
    & $SeedExecutable --seed $Server $Port $Username $IdentityFile
    if($LASTEXITCODE){throw 'Cannot seed duplicate fixture'}
    $process=Start-Process (Resolve-Path $Executable).Path -PassThru
    $main=Wait-For {$process.Refresh();$h=$process.MainWindowHandle;if($h -ne [IntPtr]::Zero -and (Item $h 580) -ne [IntPtr]::Zero){$h}} 'Missing main window'
    [HarborForwardTest]::Activate($main);[HarborForwardKeys]::EnglishLayout($main)
    $workspace=Item $main 580;$tabs=Item $workspace 581;$edit=Item $tabs 598
    $a=New-Local 'A';$b=New-Local 'B'
    Rename-Tab 0;Set-Text $edit 'Source alias';Keys '{ENTER}'
    Paste $a ('echo SOURCE_ONLY_HISTORY'+[char]13)
    $copy=Copy-Tab 0
    Check-Title 0 'Source alias';Check-Title 1 'Source alias'
    if($copy -eq $a -or $copy -eq $b -or @(All-Terminals).Count -ne 3){throw 'Copy reused or replaced a source session'}
    $path=Join-Path $root 'copy-env.txt'
    Paste $copy ('if defined HARBOR_PANE (echo INHERITED) else (echo FRESH) > "'+$path+'"'+[char]13)
    $null=Wait-For {(Test-Path $path) -and (Get-Content $path -Raw).Trim() -eq 'FRESH'} 'Local copy inherited source shell state'
    if((Read-History $copy) -like '*SOURCE_ONLY_HISTORY*'){throw 'Local copy inherited the source scrollback'}
    Paste $copy ('set HARBOR_PANE=COPY'+[char]13);Marker $copy 'COPY'
    Marker $a 'A';Marker $b 'B'
    Select-Tab 2
    if(@(Terminals)[0] -ne $b){throw 'Inserting a copy displaced the wrong neighbor'}
    Rename-Tab 1;Set-Text $edit 'Independent alias';Keys '{ENTER}'
    Check-Title 0 'Source alias';Check-Title 1 'Independent alias'
    Select-Tab 1;Paste $copy ('exit'+[char]13)
    $null=Wait-For {[HarborSftpTest]::Text($copy) -like '*exited*'} 'Local source did not exit'
    $endedCopy=Copy-Tab 1
    Check-Title 2 'Independent alias'
    Paste $endedCopy ('set HARBOR_PANE=ENDED_COPY'+[char]13);Marker $endedCopy 'ENDED_COPY'
    $null=Send $endedCopy 0x10;$null=Send $copy 0x10
    Select-Tab 0;Marker $a 'A'
    'Active/background/ended Local duplication: independent real ConPTY, fresh history/environment, immediate-right order, active selection and per-tab custom titles: OK'

    # Saved SSH opens a new authenticated transport, leaving the original connected.
    $null=Send $main 0x111 100;$null=Send (Item $main 300) 0x186 0;Click (Item $main 304)
    $peer=Wait-For {$h=@(Terminals);if($h.Count -eq 1){$h[0]}} 'Missing saved SSH source'
    SSH-Ready $peer
    Rename-Tab 2;Set-Text $edit 'Saved peer';Keys '{ENTER}'
    Focus $peer;Keys 'a';Assert-History $peer 'INPUT_HEX=61';Keys '{ESC}'
    Select-Tab 0
    $peerCopy=Copy-Tab 2
    SSH-Ready $peerCopy;Check-Title 3 'Saved peer'
    if((Read-History $peerCopy) -match 'INPUT_HEX=61'){throw 'SSH copy reused the original VT'}
    Focus $peerCopy;Keys '{ESC}';Keys 'b';Assert-History $peerCopy 'INPUT_HEX=62';Keys '{ESC}'
    Select-Tab 2;Focus $peer;Keys 'c';Assert-History $peer 'INPUT_HEX=6163';Keys '{ESC}'
    if((Read-History $peer) -match 'INPUT_HEX=62'){throw 'SSH copy input reached the source transport'}
    Focus $peer;Keys '{ESC}';Keys '^q'
    $null=Wait-For {[HarborSftpTest]::Text($peer) -like '*exited*'} 'SSH source did not exit'
    $endedPeer=Copy-Tab 2;SSH-Ready $endedPeer
    if([HarborSftpTest]::Text($peer) -notlike '*exited*'){throw 'Copy reconnected the source instead of creating a session'}
    $null=Send $endedPeer 0x10
    'Connected/ended SSH copies authenticate independent transports and retain source identity, history and custom titles: OK'

    # Fresh saved configuration is read before preparing credentials. Cancellation
    # leaves no placeholder tab and retains the unrelated New Tab query/selection.
    Edit-Host ''
    Focus $peerCopy;Keys '^t'
    $new=@(Children 'HarborNewTab')[0];$query=Item $new 940
    Set-Text $query 'retained copy query';$null=Send $query 0xB1 2 9;Focus $query
    $count=Send $tabs 0x1304
    Tab-Action 3 'Duplicate tab'
    $prompt=Username-Prompt
    if((Send $tabs 0x1304) -ne $count){throw 'Credential preparation created a placeholder tab'}
    Keys '{ESC}';Settle
    if((Send $tabs 0x1304) -ne $count -or [HarborSftpTest]::Text($query) -ne 'retained copy query' -or (Send $query 0xB0) -ne (2 -bor (9 -shl 16))){throw 'Cancelled duplicate disturbed the current tab'}
    Tab-Action 3 'Duplicate tab';$prompt=Username-Prompt
    Set-Text (Item $prompt 1001) $Username;Click (Item $prompt 1)
    $fresh=Wait-For {$h=@(Terminals);if($h.Count -eq 1 -and $h[0] -ne $peerCopy){$h[0]}} 'Accepted credentials did not open a copy'
    SSH-Ready $fresh
    if((Send $tabs 0x130B) -ne 4){throw 'Modal preparation lost source-relative insertion'}
    $null=Send $fresh 0x10
    # Remove a captured source while its credential prompt is outstanding.
    Select-Tab 4;Tab-Action 3 'Duplicate tab';$prompt=Username-Prompt
    $null=Send $peerCopy 0x10
    Set-Text (Item $prompt 1001) $Username;Click (Item $prompt 1);Settle
    if((Send $tabs 0x1304) -ne $count-1 -or @(All-Terminals).Count -ne 3){throw 'Stale credential preparation copied a removed source'}
    'Latest saved username, cancelled preparation, background query/selection and source removal during credentials: OK'

    # Switching a saved host from a key to Ask cannot reuse the previous key.
    Edit-Host $Username 1
    Tab-Action 2 'Duplicate tab'
    $prompt=Wait-For {
        $h=[HarborCloseTest]::Dialog($process.Id,'SSH authentication')
        if($h -eq [IntPtr]::Zero){$h=[HarborCloseTest]::Dialog($process.Id,'SSH connection')}
        if($h -ne [IntPtr]::Zero){$h}
    } 'Duplicate silently reused the prior key after changing authentication' 30
    $authCopy=@(Terminals)[0]
    # A key-only server may refuse password authentication without requesting
    # a password. Either real outcome must leave the new session unconnected.
    Keys '{ESC}'
    $null=Wait-For {
        $error=[HarborCloseTest]::Dialog($process.Id,'SSH connection')
        if($error -ne [IntPtr]::Zero){Click (Item $error 1)}
        [HarborSftpTest]::Text($authCopy) -like '*exited*'
    } 'Rejected/cancelled authentication did not end' 30
    if((Read-History $authCopy) -like '*HARBOR_BROADCAST_PEER_READY*'){throw 'Changed authentication still established a shell'}
    $null=Send $authCopy 0x10
    if([HarborSftpTest]::Text($peer) -notlike '*exited*'){throw 'Authentication affected the original ended session'}
    'Saved authentication changes apply to the new connection without reusing prior key credentials: OK'

    # A one-time quick connection stays outside the saved host list when copied.
    Set-Text (Item $main 200) ($Username+'@'+$Server+':'+$Port)
    Focus (Item $main 200);Keys '{ENTER}'
    $form=Wait-For {$h=[HarborSftpTest]::Dialog($process.Id,'Quick SSH connection');if($h -ne [IntPtr]::Zero){$h}} 'Quick connection form missing'
    Set-Text (Item $form 400) 'One-time peer'
    $null=Send (Item $form 404) 0x14E 2
    Set-Text (Item $form 405) $IdentityFile
    Click (Item $form 412)
    $one=Wait-For {$h=@(Terminals);if($h.Count -eq 1 -and $h[0] -ne $peer){$h[0]}} 'One-time SSH missing'
    SSH-Ready $one
    $index=[int](Send $tabs 0x130B)
    $oneCopy=Copy-Tab $index;SSH-Ready $oneCopy
    $null=Send $main 0x111 100
    Set-Text (Item $main 200) ''
    if((Send (Item $main 300) 0x18B) -ne 1){throw 'Duplicate saved a one-time connection'}
    $null=Send $main 0x111 101
    'One-time SSH duplicates use their nonsecret configuration without persisting a host: OK'
    Close-HarborWindow $process
    if($process.ExitCode -ne 0){throw 'Duplicate teardown failed'}
    $success=$true
} catch {
    Write-Output $_.ScriptStackTrace
    foreach($h in @(All-Terminals)) {
        Write-Output ('Terminal '+$h+' / '+[HarborSftpTest]::Text($h))
        try {Write-Output (Read-History $h)} catch {}
    }
    throw
}
finally {
    if($process -and !$process.HasExited){Stop-Process -Id $process.Id -Force}
    $env:HARBOR_DATA_DIR=$oldData;$env:HARBOR_SHELL=$oldShell
    if($null -ne $oldClipboard){Set-Clipboard -Value $oldClipboard}
    if($success){Remove-Item -LiteralPath $root -Recurse -Force}else{Write-Output "Retained fixture: $root"}
}
