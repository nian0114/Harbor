param(
    [Parameter(Mandatory=$true)][string]$Server,
    [int]$Port=22348,
    [Parameter(Mandatory=$true)][string]$Username,
    [Parameter(Mandatory=$true)][string]$IdentityFile,
    [int]$EchoPort=22349,
    [string]$Executable="$PSScriptRoot/../build-win/windows/harbor.exe",
    [string]$SeedExecutable="$PSScriptRoot/../build-win/windows/test-ssh.exe"
)
. "$PSScriptRoot/test-windows-forward-keyboard.ps1" -HelpersOnly -Server $Server -Port $Port -Username $Username -IdentityFile $IdentityFile -EchoPort $EchoPort -Executable $Executable -SeedExecutable $SeedExecutable
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class HarborForwardRows {
    [StructLayout(LayoutKind.Sequential)] public struct Rect {public int left,top,right,bottom;}
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr window,out Rect rect);
    [DllImport("user32.dll")] static extern bool GetClientRect(IntPtr window,out Rect rect);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h,IntPtr after,int x,int y,int width,int height,uint flags);
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x,int y);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags,uint x,uint y,uint data,UIntPtr extra);
    public static void Hover(IntPtr control) {
        SetCursorPos(5,5);System.Threading.Thread.Sleep(100);
        if(control==IntPtr.Zero)return;
        Rect rect;GetWindowRect(control,out rect);
        SetCursorPos((rect.left+rect.right)/2,(rect.top+rect.bottom)/2);
    }
    public static void Press(IntPtr control) {
        Rect rect;GetWindowRect(control,out rect);SetCursorPos((rect.left+rect.right)/2,(rect.top+rect.bottom)/2);
        mouse_event(2,0,0,0,UIntPtr.Zero);
    }
    public static void Release() {mouse_event(4,0,0,0,UIntPtr.Zero);}
    public static int Width(IntPtr window) {Rect rect;GetClientRect(window,out rect);return rect.right;}
    public static void CheckGeometry(IntPtr list,IntPtr row,IntPtr toggle,IntPtr edit,IntPtr remove) {
        Rect outer,actions,a,b,c;GetWindowRect(list,out outer);GetWindowRect(row,out actions);
        GetWindowRect(toggle,out a);GetWindowRect(edit,out b);GetWindowRect(remove,out c);
        if(actions.left<outer.left || actions.right>outer.right || actions.top<outer.top || actions.bottom>outer.bottom)
            throw new Exception("Row controls are clipped outside the list");
        if(actions.bottom-actions.top<32 || a.right>b.left || b.right>c.left ||
            a.left<actions.left+10 || c.right>actions.right-10)
            throw new Exception("Row action geometry: height="+(actions.bottom-actions.top)+" container="+actions.left+","+actions.right+" toggle="+a.left+","+a.right+" edit="+b.left+","+b.right+" delete="+c.left+","+c.right);
    }
}
'@
function Action-Row([string]$Kind) {
    $script:actionRow=[IntPtr]::Zero
    [void][HarborSftpTest]::EnumChildWindows($list,[HarborSftpTest+Visit]{
        param($h,$unused)
        if([HarborSftpTest]::Class($h) -eq 'HarborForwardRow' -and [HarborSftpTest]::IsWindowVisible($h) -and
            [HarborSftpTest]::Text((Item $h 970)) -like "Enable $Kind forwarding *") {$script:actionRow=$h}
        return $true
    },[IntPtr]::Zero)
    $script:actionRow
}
function Actions([string]$Kind) {
    $h=Wait-For {$r=Action-Row $Kind;if($r -ne [IntPtr]::Zero){$r}} "No inline actions for $Kind"
    @($h,(Item $h 970),(Item $h 971),(Item $h 972))
}
function Check-ActionTip([IntPtr]$Control) {
    $expected=[HarborSftpTest]::Text($Control)
    [HarborForwardRows]::Hover($Control)
    $null=Wait-For {
        $script:tipFound=$false
        $null=[HarborSftpTest]::EnumWindows([HarborSftpTest+Visit]{
            param($h,$unused)
            $owner=0;$null=[HarborSftpTest]::GetWindowThreadProcessId($h,[ref]$owner)
            if($owner -eq $process.Id -and [HarborSftpTest]::Class($h) -eq 'tooltips_class32' -and
                [HarborSftpTest]::IsWindowVisible($h) -and [HarborSftpTest]::Text($h) -eq $expected) {$script:tipFound=$true}
            return $true
        },[IntPtr]::Zero)
        $script:tipFound
    } "Missing native action tooltip: $expected" 5
    [HarborForwardRows]::Hover([IntPtr]::Zero)
}
function Assert-Columns {
    $sum=0
    foreach($column in 0..6){$sum+=[HarborSftpTest]::SendMessage($list,0x101D,[IntPtr]$column,[IntPtr]::Zero).ToInt32()}
    if($sum -gt [HarborForwardRows]::Width($list)){throw 'Narrow table hides row actions in horizontal overflow'}
}
$oldData=$env:HARBOR_DATA_DIR;$root=Join-Path $env:TEMP ('harbor-forward-row-'+[guid]::NewGuid())
$process=$null;$success=$false
try {
    New-Item -ItemType Directory $root | Out-Null
    $env:HARBOR_DATA_DIR=Join-Path $root 'vault'
    & $SeedExecutable --seed $Server $Port $Username $IdentityFile
    if($LASTEXITCODE){throw 'Could not seed row fixture'}
    Open-App
    [void][HarborSftpTest]::SendMessage($main,0x111,[IntPtr]100,[IntPtr]::Zero)
    [void][HarborSftpTest]::SendMessage((Item $main 300),0x186,[IntPtr]::Zero,[IntPtr]::Zero)
    Click (Item $main 302);$d=Dialog 'Edit host'
    Set-Text (Item $d 400) ('Very long forwarding fixture host name - '*4)
    Click (Item $d 411)
    $null=Wait-For {![HarborSftpTest]::IsWindow($d)} 'Long host name was not saved'
    [void][HarborSftpTest]::SendMessage($main,0x111,[IntPtr]103,[IntPtr]::Zero)
    New-Rule 0 '127.0.0.1' $Server $EchoPort $false
    New-Rule 1 '0.0.0.0' '127.0.0.1' 12345 $false
    New-Rule 2 '127.0.0.1' '' 0 $false
    [HarborForwardTest]::Activate($main);[HarborForwardKeys]::EnglishLayout($main)
    $actions=Actions 'local';$row=$actions[0];$toggle=$actions[1];$edit=$actions[2];$remove=$actions[3]
    [HarborForwardRows]::CheckGeometry($list,$row,$toggle,$edit,$remove)
    Assert-Columns
    foreach($control in @($toggle,$edit,$remove)){Check-ActionTip $control}
    'Native tooltips identify the actual forwarding action and endpoint: OK'
    [HarborForwardTest]::ClickControl($toggle)
    Wait-Listening
    if([HarborSftpTest]::SendMessage($toggle,0xF0,[IntPtr]::Zero,[IntPtr]::Zero).ToInt32() -ne 1){throw 'Active inline switch is not checked'}
    if([HarborSftpTest]::IsWindowEnabled($edit)){throw 'Active inline editor is enabled'}
    [HarborForwardTest]::Echo('127.0.0.1',(Bound-Port 'local'),$false,$Server,$EchoPort)
    [HarborForwardTest]::Activate($main);[HarborForwardKeys]::FocusControl($toggle)
    Start-Sleep -Seconds 3
    Expect-Focus $toggle
    if((Actions 'local')[1] -ne $toggle){throw 'Stats refresh replaced the focused row control'}
    Keys '{TAB}';Expect-Focus $remove
    Keys '+{TAB}';Expect-Focus $toggle
    Keys ' '
    $null=Wait-For {(Rule-State 'local') -eq 'Stopped'} 'Native switch Space did not stop rule'
    Keys '{TAB}';Expect-Focus $edit
    Keys '{ENTER}';$d=Dialog 'Edit forwarding rule';Keys '{ESC}'
    $null=Wait-For {![HarborSftpTest]::IsWindow($d)} 'Inline edit did not cancel'
    Expect-Focus $edit

    [HarborForwardRows]::SetWindowPos($main,[IntPtr]::Zero,40,40,1120,780,0x14) | Out-Null
    Start-Sleep -Milliseconds 300
    [HarborForwardRows]::CheckGeometry($list,$row,$toggle,$edit,$remove)
    Assert-Columns
    Check-ActionTip $edit
    Set-Text (Item $page 926) 'remote'
    $null=Wait-For {(Action-Row 'local') -eq [IntPtr]::Zero -and (Action-Row 'remote') -ne [IntPtr]::Zero} 'Filtered row controls were not removed'
    if([HarborForwardKeys]::Focus($main) -eq $edit){throw 'Filtering retained focus on a hidden action'}
    Set-Text (Item $page 926) ''
    if((Actions 'local')[1] -ne $toggle){throw 'Filtering retargeted stable row controls'}
    # The hidden row must not receive the release from a previously held press.
    [HarborForwardRows]::Press($toggle)
    Set-Text (Item $page 926) 'remote'
    [HarborForwardRows]::Release()
    Set-Text (Item $page 926) ''
    Start-Sleep -Milliseconds 300
    if((Rule-State 'local') -ne 'Stopped' -or (Rule-State 'remote') -ne 'Stopped'){throw 'Filtered pointer press activated a rule'}
    Write-Output 'Native inline toggle/edit/delete geometry, real SSH traffic, stable focus during stats, keyboard traversal, narrow layout and filter/press cancellation: OK'

    [HarborForwardRows]::Press($toggle)
    & $SeedExecutable --retarget-forward-fixture
    if($LASTEXITCODE){throw 'Concurrent row fixture edit failed'}
    Start-Sleep -Seconds 2 # Includes a refresh while the pointer is held.
    [HarborForwardRows]::Release()
    $d=Dialog 'Port forwarding'
    if(![HarborSftpTest]::HasText($d,'changed or was deleted')){throw 'Held stale row action was not refused'}
    Dismiss-Notice $d
    $null=Wait-For {![HarborSftpTest]::IsWindow($d)} 'Stale row receipt did not close'
    if((Rule-State 'local') -ne 'Stopped'){throw 'Stale row press started changed endpoint'}
    [HarborForwardTest]::Activate($main)
    [HarborForwardTest]::ClickControl($remove)
    $d=Dialog 'Delete forwarding rule';Click (Item $d 7)
    $null=Wait-For {![HarborSftpTest]::IsWindow($d)} 'Row delete cancellation did not close'
    if((Row 'local') -lt 0){throw 'Declined row deletion removed the rule'}
    [HarborForwardTest]::ClickControl($remove)
    $d=Dialog 'Delete forwarding rule';Click (Item $d 6)
    $null=Wait-For {(Row 'local') -lt 0 -and ![HarborSftpTest]::IsWindowVisible($row)} 'Deleted row kept live controls'
    Click (Item (Item $main 929) 933)
    $null=Wait-For {(Action-Row 'local') -ne [IntPtr]::Zero} 'Undo did not restore row controls'
    if((Actions 'local')[1] -ne $toggle){throw 'Undo changed row identity'}

    # Multiple screens of rules must keep buttons aligned and clipped below
    # the native header while scrolling, rather than binding to row indexes.
    foreach($i in 1..25){New-Rule 2 '127.0.0.1' '' 0 $false}
    [void][HarborSftpTest]::SendMessage($list,0x1013,[IntPtr]([HarborSftpTest]::Count($list)-1),[IntPtr]::Zero)
    Start-Sleep -Milliseconds 200
    if([HarborSftpTest]::IsWindowVisible($row)){throw 'Offscreen actions cover a different row'}
    [void][HarborSftpTest]::SendMessage($list,0x1013,[IntPtr](Row 'local'),[IntPtr]::Zero)
    $null=Wait-For {[HarborSftpTest]::IsWindowVisible($row)} 'Scrolling back did not restore row actions'
    [HarborForwardRows]::CheckGeometry($list,$row,$toggle,$edit,$remove)
    Write-Output 'Held pointer snapshot refuses concurrent target edits; row deletion/undo keeps identity; scrolling multiple screens preserves action alignment: OK'
    Close-App;$success=$true
} catch {
    Write-Output $_.ScriptStackTrace
    if($process -and !$process.HasExited){Write-Output ('Focus '+[HarborForwardKeys]::Focus($main))}
    throw
} finally {
    [HarborForwardRows]::Release()
    if($process -and !$process.HasExited){$process.Kill();$process.WaitForExit()}
    $env:HARBOR_DATA_DIR=$oldData
    if($success){Remove-Item -Recurse -Force $root}else{Write-Output "Failure artifacts: $root"}
}
