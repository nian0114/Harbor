param(
    [Parameter(Mandatory=$true)][string]$Server,
    [int]$Port=22350,
    [Parameter(Mandatory=$true)][string]$Username,
    [Parameter(Mandatory=$true)][string]$IdentityFile,
    [string]$Executable="$PSScriptRoot/../build-win/windows/harbor.exe",
    [string]$SeedExecutable="$PSScriptRoot/../build-win/windows/test-ssh.exe"
)
. "$PSScriptRoot/test-windows-workspace.ps1" -HelpersOnly -Server $Server -Port $Port -Username $Username -IdentityFile $IdentityFile -Executable $Executable -SeedExecutable $SeedExecutable
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class HarborNewTabTest {
    [DllImport("user32.dll")] static extern void keybd_event(byte key,byte scan,uint flags,UIntPtr extra);
    [DllImport("user32.dll")] public static extern bool EnableWindow(IntPtr h,bool enabled);
    public static void Key(byte key,bool down) {keybd_event(key,0,down?0u:2u,UIntPtr.Zero);}
}
'@
function Page {
    Wait-For {$h=@(Children 'HarborNewTab');if($h.Count -eq 1){$h[0]}} 'Missing New Tab'
}
function Rows([IntPtr]$Page) {
    @([HarborWorkspaceTest]::Children($Page,'Button',$true) | Where-Object {
        (Send $_ 0xE) -gt 0 -and $_ -ne (Item $Page 941) -and $_ -ne (Item $Page 942) -and
        $_ -ne (Item $Page 943) -and $_ -ne (Item $Page 946)
    })
}
function Set-Query([IntPtr]$Page,[string]$Text) {
    $null=[HarborSftpTest]::SendText((Item $Page 940),0xC,[IntPtr]::Zero,$Text)
    Start-Sleep -Milliseconds 100
}
function Expect-Tabs([int]$Count,[int]$Active) {
    $null=Wait-For {(Send $tabs 0x1304) -eq $Count -and (Send $tabs 0x130B) -eq $Active} "Wrong tabs; expected $Count / $Active"
}
function Form([string]$Title) {
    Wait-For {$h=[HarborSftpTest]::Dialog($process.Id,$Title);if($h -ne [IntPtr]::Zero){$h}} "Missing $Title"
}
function Cancel-Form([IntPtr]$Form) {
    $null=Send $Form 0x10
    $null=Wait-For {![HarborSftpTest]::IsWindow($Form)} 'Form did not close'
}
function New-Page {
    $before=Send $tabs 0x1304
    Keys '^t'
    $page=Page
    Expect-Tabs ($before+1) $before
    Expect-Focus (Item $page 940)
    $page
}
$oldData=$env:HARBOR_DATA_DIR;$oldShell=$env:HARBOR_SHELL
$oldClipboard=Get-Clipboard -Raw -ErrorAction SilentlyContinue
$root=Join-Path $env:TEMP ('harbor-palette-new-tab-'+[guid]::NewGuid())
$process=$null;$success=$false
try {
    New-Item -ItemType Directory $root | Out-Null
    $env:HARBOR_DATA_DIR=Join-Path $root 'vault'
    $env:HARBOR_SHELL=Join-Path $env:SystemRoot 'System32/cmd.exe'
    & $SeedExecutable --seed-palette $Server $Port $Username $IdentityFile (Join-Path $root 'unused.txt')
    if($LASTEXITCODE){throw 'Could not seed New Tab fixture'}
    & $SeedExecutable --prepare-new-tab
    if($LASTEXITCODE){throw 'Could not prepare recent identity fixture'}
    $process=Start-Process (Resolve-Path $Executable).Path -PassThru
    $main=Wait-For {$process.Refresh();$h=$process.MainWindowHandle;if($h -ne [IntPtr]::Zero -and (Item $h 580) -ne [IntPtr]::Zero){$h}} 'Missing main'
    [HarborForwardTest]::Activate($main);[HarborForwardKeys]::EnglishLayout($main)
    $workspace=Item $main 580;$tabs=Item $workspace 581
    Keys '^t';$first=Page;Expect-Tabs 1 0;Expect-Focus (Item $first 940)
    if(@(Terminals).Count -or @(Pickers).Count){throw 'New Tab started an implicit session'}
    if([HarborSftpTest]::Text((Item $first 941)) -notmatch 'cmd.exe'){throw 'Local caption does not match the selected shell'}
    $rows=@(Rows $first)
    if($rows.Count -ne 16){throw "Incorrect connectable rows: $($rows.Count)"}
    if([HarborSftpTest]::Text($rows[0]) -notmatch '^Recent by identity'){
        throw 'Recent ordering ignored exact host ID or inferred identity from a legacy address'
    }
    Focus (Item $first 940);Keys '{TAB}';Expect-Focus (Item $first 941)
    Keys '+{TAB}';Expect-Focus (Item $first 940)
    Set-Query $first 'Palette host 07'
    $null=Send (Item $first 940) 0xB1 2 7
    Click (Item $workspace 583);Expect-Tabs 2 1
    $second=Page
    if($second -eq $first){throw 'Plus reused the first New Tab'}
    Set-Query $second 'separate query'
    Tab 0
    $null=Wait-For {[HarborSftpTest]::IsWindowVisible($first)} 'First New Tab did not activate'
    if([HarborSftpTest]::Text((Item $first 940)) -ne 'Palette host 07'){throw 'Independent query was lost'}
    if((Send (Item $first 940) 0xB0) -ne (2 -bor (7 -shl 16))){throw 'Returning to New Tab lost the edit selection'}
    Tab 1
    if([HarborSftpTest]::Text((Item $second 940)) -ne 'separate query'){throw 'Second query was overwritten'}
    Focus (Item $second 940);Keys '^w';Expect-Tabs 1 0
    'Ctrl-T/plus create independent session-free pages; native focus, shell caption, edit selection and ID-based recent ordering: OK'

    Set-Query $first 'New Tab team'
    if(@(Rows $first).Count -ne 3){throw 'Group-name filtering failed'}
    $unicode=[string][char]0x672c+[char]0x5730
    Set-Query $first $unicode
    if(@(Rows $first).Count -ne 1){throw 'Unicode title filtering failed'}
    Set-Query $first 'engineering-tag'
    if(@(Rows $first).Count -ne 1){throw 'Tag filtering failed'}
    Set-Query $first 'Plthst07'
    if(@(Rows $first).Count -ne 1 -or [HarborSftpTest]::Text(@(Rows $first)[0]) -notmatch 'Palette host 07'){throw 'Fuzzy ranking failed'}
    Set-Query $first 'not a valid target !'
    if(@(Rows $first).Count){throw 'Invalid raw target offered a connection'}
    Click (Item $first 946)
    $null=Wait-For {[HarborSftpTest]::Text((Item $first 940)) -eq ''} 'Clear search failed'
    Focus (Item $first 940);Keys '{DOWN}'
    $rows=@(Rows $first);Expect-Focus $rows[0]
    Keys '{UP}';Expect-Focus $rows[$rows.Count-1]
    $r=[HarborWorkspaceTest]::Rect($rows[$rows.Count-1]);$body=[HarborWorkspaceTest]::Rect($first)
    if($r.bottom -gt $body.bottom){throw 'Last row could not scroll into view'}
    Keys '{ESC}';Expect-Focus (Item $first 940)
    Set-Query $first 'Unsupported saved';Focus (Item $first 940);Keys '{ENTER}'
    if([HarborSftpTest]::Dialog($process.Id,'Quick SSH connection') -ne [IntPtr]::Zero -or @(Terminals).Count){throw 'Unsupported saved host became a raw SSH target'}
    foreach($bad in @('host:0','ssh host command','a@@host','host:65536')) {
        Set-Query $first $bad;Focus (Item $first 940);Keys '{ENTER}'
        if(@(Rows $first).Count -or [HarborSftpTest]::Dialog($process.Id,'Quick SSH connection') -ne [IntPtr]::Zero){throw "Invalid target accepted: $bad"}
    }
    Set-Query $first 'SSH user@[::1]:2222';Focus (Item $first 940);Keys '{ENTER}'
    $form=Form 'Quick SSH connection'
    if([HarborSftpTest]::Text((Item $form 401)) -ne '::1' -or [HarborSftpTest]::Text((Item $form 402)) -ne 'user' -or [HarborSftpTest]::Text((Item $form 403)) -ne '2222'){throw 'IPv6 target parsed incorrectly'}
    Cancel-Form $form;Expect-Focus (Item $first 940)
    if([HarborSftpTest]::Text((Item $first 940)) -ne 'SSH user@[::1]:2222'){throw 'Cancellation cleared the query'}
    Set-Query $first 'new.example';Focus (Item $first 940);Keys '{ENTER}'
    $form=Form 'Quick SSH connection'
    if([HarborSftpTest]::Text((Item $form 402)) -ne ''){throw 'Missing username fell back to a local account'}
    Cancel-Form $form
    'Group/Unicode/fuzzy search, keyboard scrolling, empty-state clearing, strict raw SSH parsing and cancelled draft retention: OK'

    # Release must still belong to the exact original row. Filtering destroys
    # that button, and owner disable cancels a held keyboard press.
    Set-Query $first 'Palette host 01'
    $row=@(Rows $first)[0];$r=[HarborWorkspaceTest]::Rect($row)
    [HarborWorkspaceTest]::Mouse(($r.left+30),($r.top+25),2)
    Set-Query $first 'Palette host 02'
    [HarborWorkspaceTest]::Mouse(($r.left+30),($r.top+25),4)
    if(@(Terminals).Count){throw 'Rebuilt pointer result executed on release'}
    $row=@(Rows $first)[0];Focus $row
    try {
        [HarborNewTabTest]::Key(32,$true);Start-Sleep -Milliseconds 100
        $null=[HarborNewTabTest]::EnableWindow($main,$false)
        $null=[HarborNewTabTest]::EnableWindow($main,$true)
    } finally {[HarborNewTabTest]::Key(32,$false)}
    Start-Sleep -Milliseconds 100
    if(@(Terminals).Count){throw 'Cancelled keyboard press executed'}
    Focus (Item $first 940)
    # Simulated composition verifies routing preserves native IME ownership;
    # actual IME candidate input remains a separate desktop acceptance item.
    Set-Query $first 'composition draft'
    $null=Send (Item $first 940) 0x10D
    Keys '{ENTER}'
    if([HarborSftpTest]::Dialog($process.Id,'Quick SSH connection') -ne [IntPtr]::Zero){throw 'IME Enter executed a query'}
    $null=Send (Item $first 940) 0x10E
    if([HarborSftpTest]::Text((Item $first 940)) -ne 'composition draft'){throw 'IME routing changed the query'}
    Focus (Item $first 940);$emptyEnter=New-Page
    & $SeedExecutable --delete-new-tab-host 'Recent by identity'
    if($LASTEXITCODE){throw 'Could not remove first recent'}
    Set-Query $emptyEnter '   ';Focus (Item $emptyEnter 940);Keys '{ENTER}'
    $recent=Wait-For {$h=@(Terminals);if($h.Count -eq 1){$h[0]}} 'Empty Enter did not skip the deleted recent and open the next legal Local'
    Expect-Tabs 2 1
    Paste $recent ('exit'+[char]13)
    $null=Wait-For {[HarborSftpTest]::Text($recent) -match 'exited'} 'Recent Local did not exit'
    Focus $recent;Keys '^w';Expect-Tabs 1 -1
    $null=Send $main 0x111 101;Tab 0;Expect-Tabs 1 0
    'Rebuilt pointer/disabled-owner keyboard presses cancel; IME keeps Enter; whitespace Enter skips deleted recent targets: OK'

    Set-Query $first 'Newly saved'
    Click (Item $first 943);$form=Form 'New host'
    $null=[HarborSftpTest]::SendText((Item $form 400),0xC,[IntPtr]::Zero,'Newly saved')
    $null=[HarborSftpTest]::SendText((Item $form 401),0xC,[IntPtr]::Zero,'new.example')
    Click (Item $form 411)
    $null=Wait-For {![HarborSftpTest]::IsWindow($form)} 'Save host did not finish'
    $null=Wait-For {@(Rows $first).Count -eq 1 -and [HarborSftpTest]::Text(@(Rows $first)[0]) -match '^Newly saved'} 'Saved host did not refresh the existing query'
    Expect-Tabs 1 0
    Set-Query $first 'Palette host 06'
    $old=@(Rows $first)[0]
    & $SeedExecutable --delete-palette-host 'Palette host 06'
    if($LASTEXITCODE){throw 'Could not delete stale fixture'}
    Click $old
    $notice=Form 'New tab'
    $ok=Item $notice 1;if($ok -eq [IntPtr]::Zero){$ok=Item $notice 2};Click $ok
    $null=Wait-For {![HarborSftpTest]::IsWindow($notice)} 'Stale notice stuck'
    if(@(Terminals).Count){throw 'Deleted result was executed'}
    'Saved-host refresh preserves the page/query; concurrent deletion refuses the displayed stale target: OK'

    Click (Item $first 941)
    $a=Wait-For {$h=@(Terminals);if($h.Count -eq 1){$h[0]}} 'Local replacement missing'
    Expect-Tabs 1 0
    if([HarborSftpTest]::IsWindow($first)){throw 'Replaced New Tab was not destroyed'}
    Paste $a ('set HARBOR_PANE=A'+[char]13);Marker $a 'A'
    Focus $a;$page=New-Page
    Click (Item $page 942)
    Expect-Counts 0 2 2;Expect-Tabs 2 1
    if([HarborSftpTest]::IsWindow($page)){throw 'Workspace replacement retained its old New Tab'}
    $left=@(Pickers)[0];$b=Local $left
    Paste $b ('set HARBOR_PANE=B'+[char]13);Marker $b 'B'
    Tab 0;Marker $a 'A'
    'Local and two-empty-picker Workspace replace their original tabs; existing ConPTY HWND/history/state survive: OK'

    Focus $a;$page=New-Page
    Set-Query $page 'Windows SSH fixture';Focus (Item $page 940);Keys '{ENTER}'
    $peer=Wait-For {
        $trust=[HarborSftpTest]::Dialog($process.Id,'SSH host identity')
        if($trust -ne [IntPtr]::Zero){Click (Item $trust 6)}
        $h=@(Terminals)
        if($h.Count -eq 1 -and [HarborSftpTest]::Text($h[0]) -match ' SSH$'){$h[0]}
    } 'Saved SSH did not replace New Tab' 30
    Expect-Tabs 3 2
    Assert-History $peer 'HARBOR_BROADCAST_PEER_READY';Focus $peer;Keys '{ESC}'
    $page=New-Page
    $target='ssh '+$Username+'@'+$Server+':'+$Port
    Set-Query $page $target;Focus (Item $page 940);Keys '{ENTER}'
    $form=Form 'Quick SSH connection'
    $null=Send (Item $form 404) 0x14E 2
    $null=Send $form 0x111 (404 -bor (1 -shl 16)) (Item $form 404).ToInt64()
    $null=[HarborSftpTest]::SendText((Item $form 405),0xC,[IntPtr]::Zero,$IdentityFile)
    Click (Item $form 412)
    $raw=Wait-For {$h=@(Terminals);if($h.Count -eq 1 -and [HarborSftpTest]::Text($h[0]) -match ' SSH$'){$h[0]}} 'Unsaved SSH did not replace New Tab' 30
    Expect-Tabs 4 3
    Assert-History $raw 'HARBOR_BROADCAST_PEER_READY';Focus $raw;Keys '{ESC}'
    $page=New-Page
    Set-Query $page 'stale.example';Focus (Item $page 940);Keys '{ENTER}'
    $form=Form 'Quick SSH connection'
    Tab 0
    Click (Item $form 412)
    $null=Wait-For {![HarborSftpTest]::IsWindow($form)} 'Switched-tab form did not close'
    Expect-Tabs 5 0
    if(@(Children 'HarborWin32Terminal' $false).Count -ne 4){throw 'Hidden New Tab draft connected into another tab'}
    Tab 4
    if([HarborSftpTest]::Text((Item $page 940)) -ne 'stale.example'){throw 'Switched-tab draft lost its query'}
    Focus (Item $page 940);Keys '{ENTER}'
    $form=Form 'Quick SSH connection'
    $null=Send $page 0x10
    Click (Item $form 412)
    $null=Wait-For {![HarborSftpTest]::IsWindow($form)} 'Stale form did not close'
    Expect-Tabs 4 3
    if(@(Children 'HarborWin32Terminal' $false).Count -ne 4){throw 'Closed New Tab draft connected into another tab'}
    Tab 0;Marker $a 'A';Tab 1;Marker $b 'B'
    'Real saved and unsaved SSH replace in place; switching or closing the original page while its draft is open cannot retarget another tab: OK'
    Close-HarborWindow $process
    if($process.ExitCode -ne 0){throw 'New Tab teardown failed'}
    # An empty Vault still provides two independently startable Local panes.
    $env:HARBOR_DATA_DIR=Join-Path $root 'empty-vault'
    $process=Start-Process (Resolve-Path $Executable).Path -PassThru
    $main=Wait-For {$process.Refresh();$h=$process.MainWindowHandle;if($h -ne [IntPtr]::Zero -and (Item $h 580) -ne [IntPtr]::Zero){$h}} 'Missing empty-vault main'
    [HarborForwardTest]::Activate($main);[HarborForwardKeys]::EnglishLayout($main)
    $workspace=Item $main 580;$tabs=Item $workspace 581
    Keys '^t';$page=Page
    Set-Query $page '  ';Focus (Item $page 940);Keys '{ENTER}'
    Expect-Tabs 1 0
    if(@(Terminals).Count -or @(Rows $page).Count){throw 'Empty Vault fabricated a connection'}
    Click (Item $page 942);Expect-Counts 0 2 2
    $picks=@(Pickers);$one=Local $picks[0];$two=Local $picks[1]
    Expect-Counts 2 0 2
    Paste $one ('set HARBOR_PANE=ONE'+[char]13);Marker $one 'ONE'
    Paste $two ('set HARBOR_PANE=TWO'+[char]13);Marker $two 'TWO'
    Close-HarborWindow $process
    if($process.ExitCode -ne 0){throw 'Empty-vault teardown failed'}
    'Empty Vault Enter stays on New Tab; Workspace can start two independent Local shells: OK'
    $success=$true
} catch {
    Write-Output $_.ScriptStackTrace
    throw
} finally {
    if($process -and !$process.HasExited){$process.Kill();$process.WaitForExit()}
    $env:HARBOR_DATA_DIR=$oldData;$env:HARBOR_SHELL=$oldShell
    if($null -ne $oldClipboard){Set-Clipboard -Value $oldClipboard}
    if($success){Remove-Item -LiteralPath $root -Recurse -Force}else{Write-Output "Retained fixture: $root"}
}
