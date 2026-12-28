param(
    [switch]$HelpersOnly,
    [Parameter(Mandatory=$true)][string]$Server,
    [int]$Port=22350,
    [Parameter(Mandatory=$true)][string]$Username,
    [Parameter(Mandatory=$true)][string]$IdentityFile,
    [string]$Executable="$PSScriptRoot/../build-win/windows/harbor.exe",
    [string]$SeedExecutable="$PSScriptRoot/../build-win/windows/test-ssh.exe"
)
$loadRenameHelpersOnly=$HelpersOnly
. "$PSScriptRoot/test-windows-workspace.ps1" -HelpersOnly -Server $Server -Port $Port -Username $Username -IdentityFile $IdentityFile -Executable $Executable -SeedExecutable $SeedExecutable
. "$PSScriptRoot/windows-tab-helpers.ps1"
Add-Type @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class HarborRenameTest {
    [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h,uint m,IntPtr w,IntPtr l);
    [DllImport("user32.dll")] static extern int GetMenuItemCount(IntPtr menu);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetMenuString(IntPtr menu,uint item,StringBuilder text,int max,uint flags);
    public static string[] Menu(IntPtr window) {
        IntPtr menu=SendMessage(window,0x1E1,IntPtr.Zero,IntPtr.Zero);
        int count=GetMenuItemCount(menu);
        if(count<0)throw new Exception("Cannot inspect native tab menu");
        var labels=new string[count];
        for(int i=0;i<count;i++){var text=new StringBuilder(256);GetMenuString(menu,(uint)i,text,256,0x400);labels[i]=text.ToString();}
        return labels;
    }
}
'@
function Settle {Start-Sleep -Milliseconds 350}
function Select-Tab([int]$Index){$null=Send $tabs 0x1330 $Index;Settle}
function Title([int]$Index){[HarborTabsTest]::Name($tabs,$Index)}
function Open-TabMenu([int]$Index) {
    Settle
    $r=[HarborTabsTest]::ScreenItemRect($tabs,$Index)
    [HarborForwardKeys]::RightClick([int](($r.left+$r.right)/2),[int](($r.top+$r.bottom)/2))
    Wait-For {$h=[HarborSftpTest]::Menu($process.Id);if($h -ne [IntPtr]::Zero){$h}} 'Missing native tab menu'
}
function Menu-Action([string]$Name) {
    $menu=[HarborSftpTest]::Menu($process.Id)
    $labels=@([HarborRenameTest]::Menu($menu) | Where-Object {$_})
    $index=-1
    for($i=0;$i -lt $labels.Count;$i++){if($labels[$i] -like ($Name+'*')){$index=$i;break}}
    if($index -lt 0){throw "Missing menu action: $Name"}
    Keys (('{DOWN}'*($index+1))+'{ENTER}')
}
function Tab-Action([int]$Index,[string]$Name) {
    $null=Open-TabMenu $Index
    Menu-Action $Name
}
function Rename-Tab([int]$Index) {
    Tab-Action $Index 'Rename tab'
    $null=Wait-For {[HarborSftpTest]::IsWindowVisible($edit)} 'Missing in-tab rename editor'
    Expect-Focus $edit
}
function Check-Title([int]$Index,[string]$Expected) {
    if((Title $Index) -ne $Expected){throw "Tab title mismatch: $Index / $(Title $Index) / $Expected"}
}
function New-Local([string]$Name) {
    $before=@(Children 'HarborWin32Terminal' $false)
    $null=Send $main 0x111 530
    $h=Wait-For {$h=@(Terminals | Where-Object {$before -notcontains $_});if($h.Count -eq 1){$h[0]}} 'Missing local session'
    Paste $h ('set HARBOR_PANE='+$Name+[char]13);Marker $h $Name
    Settle;$h
}
if($loadRenameHelpersOnly){return}
$oldData=$env:HARBOR_DATA_DIR;$oldShell=$env:HARBOR_SHELL
$oldClipboard=Get-Clipboard -Raw -ErrorAction SilentlyContinue
$root=Join-Path $env:TEMP ('harbor-tab-rename-'+[guid]::NewGuid())
$process=$null;$success=$false
try {
    New-Item -ItemType Directory $root | Out-Null
    $env:HARBOR_DATA_DIR=Join-Path $root 'vault';$env:HARBOR_SHELL=Join-Path $env:SystemRoot 'System32/cmd.exe'
    & $SeedExecutable --seed $Server $Port $Username $IdentityFile
    if($LASTEXITCODE){throw 'Cannot seed rename fixture'}
    $process=Start-Process (Resolve-Path $Executable).Path -PassThru
    $main=Wait-For {$process.Refresh();$h=$process.MainWindowHandle;if($h -ne [IntPtr]::Zero -and (Item $h 580) -ne [IntPtr]::Zero){$h}} 'Missing main window'
    [HarborForwardTest]::Activate($main);[HarborForwardKeys]::EnglishLayout($main)
    $workspace=Item $main 580;$tabs=Item $workspace 581;$edit=Item $tabs 598
    $a=New-Local 'A';$b=New-Local 'B'
    $menu=Open-TabMenu 0
    $labels=[HarborRenameTest]::Menu($menu)
    if($labels.Count -ne 7 -or $labels[0] -ne 'Duplicate tab' -or $labels[2] -notlike 'Rename tab*' -or $labels[3] -notlike 'Split right*' -or $labels[4] -notlike 'Split down*' -or $labels[6] -notlike 'Close tab*'){throw 'Single terminal tab menu differs from available operations'}
    if((Send $tabs 0x130B) -ne 1){throw 'Right click switched to the background tab'}
    Keys '{ESC}';Expect-Focus $b
    Rename-Tab 0
    if((Send $tabs 0x130B) -ne 1 -or ![HarborSftpTest]::IsWindowVisible($b)){throw 'Editing background title changed the active session'}
    $draft='  '+[char]0x6d4b+[char]0x8bd5+' custom tab  '
    Set-Text $edit $draft;$null=Send $edit 0xB1 3 8;$selection=Send $edit 0xB0
    Set-Text $a 'Native metadata while editing'
    Settle
    if([HarborSftpTest]::Text($edit) -ne $draft -or (Send $edit 0xB0) -ne $selection){throw 'Metadata refresh changed the rename draft or selection'}
    $null=[HarborSftpTest]::SetWindowPos($main,[IntPtr]::Zero,20,20,1120,780,0x14);Settle
    Expect-Focus $edit
    if((Send $edit 0xB0) -ne $selection){throw 'Resize changed the rename selection'}
    Keys '{ENTER}'
    $expected=$draft.Trim();Check-Title 0 $expected;Expect-Focus $b
    Marker $a 'A';Marker $b 'B'
    Set-Text $a 'Later native metadata';Check-Title 0 $expected
    Rename-Tab 0;Set-Text $edit 'cancel this';Keys '{ESC}';Check-Title 0 $expected;Expect-Focus $b
    Rename-Tab 0;Set-Text $edit '    ';Keys '{ENTER}';Check-Title 0 $expected
    Rename-Tab 0;Set-Text $edit $expected;Keys '{ENTER}';Check-Title 0 $expected
    'Background context menu, unchanged active session, inline Unicode trim/cancel/empty/same-title and retained ConPTY/draft/selection across metadata and resize: OK'

    Select-Tab 0;Focus $tabs;Keys '{F2}';Expect-Focus $edit
    $emoji=[char]0xd83d+[string][char]0xde80
    Set-Text $edit ''
    $null=Send $edit 0x102 0xd83d;$null=Send $edit 0x102 0xde80
    if([HarborSftpTest]::Text($edit) -ne $emoji){throw 'Native surrogate input was split by the length limit'}
    Set-Text $edit (($emoji*39)+'Z'+'EXCESS')
    if([HarborSftpTest]::Text($edit) -ne (($emoji*39)+'Z')){throw 'Rename character limit split or miscounted Unicode'}
    Keys '{ENTER}';Check-Title 0 (($emoji*39)+'Z');Expect-Focus $tabs
    Keys '{F2}';Set-Text $edit 'Blur commits';Focus $a;Check-Title 0 'Blur commits'
    Select-Tab 0;Focus $tabs;Keys '{F2}';Set-Text $edit 'IME retained'
    $null=Send $edit 0x10D
    Keys '{ENTER}';Keys '{ESC}'
    if(![HarborSftpTest]::IsWindowVisible($edit)){throw 'IME composition lost ownership of Return/Escape'}
    $null=Send $edit 0x10E;Keys '{ESC}';Check-Title 0 'Blur commits'
    # Enter repeats after focus restoration must not reach the real shell.
    Focus $a;Rename-Tab 0;Set-Text $edit 'No repeat execution'
    $marker=Join-Path $root 'rename-repeat.txt'
    Paste $a ('echo UNEXPECTED > "'+$marker+'"')
    $null=[HarborSftpTest]::PostMessage($edit,0x100,[IntPtr]13,[IntPtr]0)
    $null=Wait-For {![HarborSftpTest]::IsWindowVisible($edit)} 'Return did not finish rename'
    $null=[HarborSftpTest]::PostMessage($a,0x100,[IntPtr]13,[IntPtr]0x40000000)
    $null=[HarborSftpTest]::PostMessage($a,0x101,[IntPtr]13,[IntPtr]0)
    Start-Sleep -Milliseconds 250
    if(Test-Path $marker){throw 'Rename Return repeat executed shell input'}
    Focus $a;Keys '^c';Marker $a 'A'
    'F2, 40 Unicode-character limit, blur commit, IME ownership and post-commit Return repeat isolation: OK'

    # A custom title belongs to its tab through Workspace upgrade/downgrade.
    Focus $a;Split $a
    Settle;Check-Title 0 'No repeat execution'
    $menu=Open-TabMenu 0;$labels=[HarborRenameTest]::Menu($menu)
    if($labels.Count -ne 3 -or $labels[0] -notlike 'Rename tab*' -or $labels[2] -notlike 'Close tab*'){throw 'Workspace menu contains single-terminal actions'}
    Keys '{ESC}';Rename-Tab 0;Set-Text $edit 'Team workspace';Keys '{ENTER}'
    $picker=@(Pickers)[0];Close-Pane (Item $picker 590);Settle
    Check-Title 0 'Team workspace';Marker $a 'A'
    Select-Tab 1;Tab-Action 0 'Split right'
    if((Send $tabs 0x130B) -ne 1 -or ![HarborSftpTest]::IsWindowVisible($b)){throw 'Background split action changed the active tab'}
    Select-Tab 0;Expect-Counts 1 1 2;Check-Title 0 'Team workspace'
    Close-Pane (Item (@(Pickers)[0]) 590);Settle;Marker $a 'A'
    $null=Send $main 0x111 583;Settle
    $new=@(Children 'HarborNewTab')[0];$query=Item $new 940
    $r=[HarborTabsTest]::ScreenItemRect($tabs,2)
    [HarborForwardKeys]::RightClick([int](($r.left+$r.right)/2),[int](($r.top+$r.bottom)/2))
    Start-Sleep -Milliseconds 200
    if([HarborSftpTest]::Menu($process.Id) -ne [IntPtr]::Zero){throw 'New Tab opened a terminal context menu'}
    $null=Send $main 0x111 531;Settle
    $r=[HarborTabsTest]::ScreenItemRect($tabs,3)
    [HarborForwardKeys]::RightClick([int](($r.left+$r.right)/2),[int](($r.top+$r.bottom)/2))
    Start-Sleep -Milliseconds 200
    if([HarborSftpTest]::Menu($process.Id) -ne [IntPtr]::Zero){throw 'SFTP opened a terminal context menu'}
    Select-Tab 2;Set-Text $query 'retained query';Focus $query;$null=Send $query 0xB1 2 6;$selection=Send $query 0xB0
    Rename-Tab 0;Set-Text $edit 'From background';Keys '{ESC}';Expect-Focus $query
    if((Send $query 0xB0) -ne $selection){throw 'Background rename disturbed New Tab query selection'}
    # Closing the edited background tab removes the editor and cannot commit to its successor.
    Rename-Tab 1;Set-Text $edit 'Removed draft'
    $null=Send $b 0x10;Settle
    if([HarborSftpTest]::IsWindowVisible($edit) -or (Send $tabs 0x1304) -ne 3){throw 'Closed tab left a live rename editor'}
    Check-Title 0 'Team workspace';Check-Title 1 'New Tab'
    $null=Send $edit 0x100 13
    Check-Title 1 'New Tab'
    'Workspace title survives upgrade/downgrade; New Tab/SFTP menus are absent; background query selection and removed-target cleanup remain intact: OK'
    # Compact mode expands only the edited tab without changing selection.
    $null=Send $main 0x111 108
    $null=Send (Item $main 515) 0x14E 1;Click (Item $main 514)
    $d=Wait-For {$h=[HarborCloseTest]::Dialog($process.Id,'Harbor');if($h -ne [IntPtr]::Zero){$h}} 'Missing saved-mode confirmation'
    if(![HarborSftpTest]::HasText($d,'Settings saved.')){throw 'Cannot save compact mode'}
    $ok=Item $d 1;if($ok -eq [IntPtr]::Zero){$ok=Item $d 2};Click $ok
    $null=Wait-For {![HarborSftpTest]::IsWindow($d)} 'Mode confirmation did not close'
    $null=Send $main 0x111 101;Select-Tab 1
    $r=[HarborTabsTest]::ItemRect($tabs,0)
    if($r.right-$r.left -gt 54){throw 'Background tab failed to compact'}
    Rename-Tab 0
    $r=[HarborTabsTest]::ItemRect($tabs,0)
    $er=[HarborWorkspaceTest]::Rect($edit)
    if($r.right-$r.left -lt 185 -or $er.right-$er.left -ne 136 -or $er.bottom-$er.top -ne 22 -or (Send $tabs 0x130B) -ne 1){throw 'Compact rename editor geometry or active identity changed'}
    Keys '{ESC}';Settle
    $r=[HarborTabsTest]::ItemRect($tabs,0)
    if($r.right-$r.left -gt 54){throw 'Finishing rename left inactive compact tab expanded'}
    # A menu opened for a now-removed terminal cannot rename its replacement.
    $c=New-Local 'C'
    Select-Tab 1;Tab-Action 3 'Close tab'
    $null=Wait-For {[HarborCloseTest]::Dialog($process.Id,'Close tab') -ne [IntPtr]::Zero} 'Tab menu bypassed close approval'
    Keys '{ESC}'
    if(![HarborSftpTest]::IsWindow($c) -or (Send $tabs 0x130B) -ne 1){throw 'Declined menu close disturbed the session'}
    Tab-Action 3 'Close tab';Accept-HarborClose $process
    $null=Wait-For {![HarborSftpTest]::IsWindow($c)} 'Approved menu close failed'
    $c=New-Local 'C'
    Select-Tab 1;$null=Open-TabMenu 3
    $null=Send $c 0x10
    if([HarborSftpTest]::Menu($process.Id) -ne [IntPtr]::Zero){Menu-Action 'Rename tab'}
    Settle
    if([HarborSftpTest]::IsWindowVisible($edit) -or (Send $tabs 0x1304) -ne 3){throw 'Stale menu renamed another tab'}
    Check-Title 0 'Team workspace';Check-Title 1 'New Tab'
    $null=Open-TabMenu 0
    $null=Send $main 0x111 100
    $null=Wait-For {[HarborSftpTest]::Menu($process.Id) -eq [IntPtr]::Zero} 'Vault navigation left a stale tab menu open'
    $null=Send $main 0x111 101
    'Compact mode retains an expanded 136x22 editor without tab activation; removing a menu target refuses the stale command: OK'

    $null=Send $main 0x111 100;$null=Send (Item $main 300) 0x186 0;Click (Item $main 304)
    $peer=Wait-For {
        $trust=[HarborCloseTest]::Dialog($process.Id,'SSH host identity')
        if($trust -ne [IntPtr]::Zero){Click (Item $trust 6)}
        $h=@(Terminals | Where-Object {$_ -ne $a})
        if($h.Count -eq 1 -and [HarborSftpTest]::Text($h[0]) -match ' SSH$'){$h[0]}
    } 'Missing SSH rename fixture' 30
    Assert-History $peer 'HARBOR_BROADCAST_PEER_READY';Focus $peer;Keys '{ESC}'
    Rename-Tab 3;Set-Text $edit 'Production shell';Keys '{ENTER}';Check-Title 3 'Production shell'
    Focus $peer;Keys '^q'
    $null=Wait-For {[HarborSftpTest]::IsWindowEnabled((Item $workspace 584))} 'SSH did not exit'
    Check-Title 3 'Production shell'
    $null=Open-TabMenu 3
    $null=Send $peer 0x111 584
    $null=Wait-For {[HarborSftpTest]::Text($peer) -match ' SSH$'} 'SSH did not reconnect' 30
    if([HarborSftpTest]::Menu($process.Id) -ne [IntPtr]::Zero){Menu-Action 'Rename tab'}
    if([HarborSftpTest]::IsWindowVisible($edit)){throw 'Same-HWND reconnect accepted a stale rename menu'}
    Check-Title 3 'Production shell'
    $null=Send $main 0x111 100;$null=Send (Item $main 300) 0x186 0;Click (Item $main 302)
    $d=Wait-For {$h=[HarborSftpTest]::Dialog($process.Id,'Edit host');if($h -ne [IntPtr]::Zero){$h}} 'Missing saved host editor'
    if([HarborSftpTest]::Text((Item $d 400)) -ne 'Windows SSH fixture'){throw 'Tab rename changed the saved host name'}
    Keys '{ESC}'
    $null=Wait-For {![HarborSftpTest]::IsWindow($d)} 'Host editor did not cancel'
    $null=Send $main 0x111 101;Select-Tab 3
    Rename-Tab 3;Set-Text $edit 'Hidden commit'
    $null=Send $main 0x111 100
    if([HarborSftpTest]::IsWindowVisible($edit)){throw 'Page hide left rename editor visible'}
    $null=Send $main 0x111 101;Settle;Check-Title 3 'Hidden commit'
    'Real SSH title survives exit and same-HWND reconnect; saved host metadata stays unchanged; page hiding cleans up the editor: OK'

    Close-HarborWindow $process
    if($process.ExitCode -ne 0){throw 'Rename teardown failed'}
    $success=$true
} catch {Write-Output $_.ScriptStackTrace;throw}
finally {
    if($process -and !$process.HasExited){$process.Kill();$process.WaitForExit()}
    $env:HARBOR_DATA_DIR=$oldData;$env:HARBOR_SHELL=$oldShell
    if($null -ne $oldClipboard){Set-Clipboard -Value $oldClipboard}
    if($success){Remove-Item -LiteralPath $root -Recurse -Force}else{Write-Output "Retained fixture: $root"}
}
