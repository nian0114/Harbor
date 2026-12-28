param(
    [switch]$HelpersOnly,
    [Parameter(Mandatory=$true)][string]$Server,
    [int]$Port=22348,
    [Parameter(Mandatory=$true)][string]$Username,
    [Parameter(Mandatory=$true)][string]$IdentityFile,
    [string]$Executable="$PSScriptRoot/../build-win/windows/harbor.exe",
    [string]$SeedExecutable="$PSScriptRoot/../build-win/windows/test-ssh.exe"
)
$loadWorkspaceHelpersOnly=$HelpersOnly
# Uses a disposable vault and real ConPTY + explicitly supplied SSH fixture.
. "$PSScriptRoot/test-windows-forward-keyboard.ps1" -HelpersOnly -Server $Server -Port $Port -Username $Username -IdentityFile $IdentityFile -Executable $Executable -SeedExecutable $SeedExecutable
Add-Type @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class HarborWorkspaceTest {
    public delegate bool Visit(IntPtr h,IntPtr p);
    [StructLayout(LayoutKind.Sequential)] public struct Bounds { public int left,top,right,bottom; }
    [DllImport("user32.dll")] static extern int GetDlgCtrlID(IntPtr h);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h,out Bounds r);
    [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr h,Visit visit,IntPtr p);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h,System.Text.StringBuilder b,int n);
    static string Class(IntPtr h) { var b=new System.Text.StringBuilder(64);GetClassName(h,b,64);return b.ToString(); }
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x,int y);
    [DllImport("user32.dll")] static extern void mouse_event(uint f,uint x,uint y,uint d,UIntPtr e);
    [DllImport("user32.dll")] public static extern IntPtr GetParent(IntPtr h);
    public static IntPtr Control(IntPtr parent,int id) {
        IntPtr result=IntPtr.Zero;
        EnumChildWindows(parent,(h,p)=>{if(GetDlgCtrlID(h)==id)result=h;return true;},IntPtr.Zero);
        return result;
    }
    public static IntPtr[] Children(IntPtr parent,string cls,bool visible) {
        var found=new List<IntPtr>();
        EnumChildWindows(parent,(h,p)=>{
            if(Class(h)==cls && (!visible || IsWindowVisible(h)))found.Add(h);
            return true;
        },IntPtr.Zero);
        return found.ToArray();
    }
    public static Bounds Rect(IntPtr h) {
        Bounds r;
        if(!GetWindowRect(h,out r))throw new Exception("Missing geometry");
        return r;
    }
    public static void Mouse(int x,int y,uint action) {
        SetCursorPos(x,y);System.Threading.Thread.Sleep(40);
        if(action!=0)mouse_event(action,0,0,0,UIntPtr.Zero);
        System.Threading.Thread.Sleep(80);
    }
}
'@
function Send([IntPtr]$h,[uint32]$m,[long]$w=0,[long]$l=0) {
    [HarborSftpTest]::SendMessage($h,$m,[IntPtr]$w,[IntPtr]$l).ToInt64()
}
function Children([string]$Class,[bool]$Visible=$true) {
    [HarborWorkspaceTest]::Children($workspace,$Class,$Visible)
}
function Terminals { @(Children 'HarborWin32Terminal') }
function Pickers { @(Children 'HarborPanePicker') }
function Headers { @(Children 'HarborPaneHeader') }
function Expect-Counts([int]$Terms,[int]$Pickers,[int]$Headers) {
    $null=Wait-For { @(Terminals).Count -eq $Terms -and @(Pickers).Count -eq $Pickers -and @(Headers).Count -eq $Headers } "Wrong pane counts; expected terminals=$Terms pickers=$Pickers headers=$Headers"
}
function Focus([IntPtr]$h) { [HarborForwardKeys]::FocusControl($h); Expect-Focus $h }
function Split([IntPtr]$From,[bool]$Down=$false) {
    Focus $From
    if($Down){Keys '^+d'}else{Keys '^d'}
}
function Local([IntPtr]$Picker) {
    $before=@(Terminals)
    Click (Item $Picker 590)
    Wait-For { $h=@(Terminals | Where-Object {$before -notcontains $_}); if($h.Count -eq 1){$h[0]} } 'Local picker did not start one terminal'
}
function Paste([IntPtr]$h,[string]$text) {
    Set-Clipboard -Value $text
    $null=Send $h 0x302
}
function Marker([IntPtr]$h,[string]$Expected) {
    $path=Join-Path $root ([guid]::NewGuid().ToString()+'.txt')
    Paste $h ('echo %HARBOR_PANE% > "'+$path+'"'+[char]13)
    $null=Wait-For {(Test-Path $path) -and (Get-Content $path -Raw).Trim() -eq $Expected} "Original shell state lost: $Expected"
}
function Assert-History([IntPtr]$h,[string]$Expected) {
    $null=Wait-For {
        $null=Send $h 0x111 612
        $null=Send $h 0x301
        try {$copy=Get-Clipboard -Raw -ErrorAction Stop} catch {return $false}
        # Six panes may wrap the fixture marker across several terminal rows.
        ($copy -replace '[\r\n]','') -like "*$Expected*"
    } "Original VT output missing: $Expected" 10
}
function Layout-Action([int]$Index) {
    Click (Item $workspace 585)
    $null=Wait-For {[HarborSftpTest]::Menu($process.Id) -ne [IntPtr]::Zero} 'Layout menu missing'
    Keys (('{DOWN}'*($Index+1))+'{ENTER}')
    $null=Wait-For {[HarborSftpTest]::Menu($process.Id) -eq [IntPtr]::Zero} 'Layout menu stuck'
}
function Close-Pane([IntPtr]$Body) { Focus $Body; Keys '^+w' }
function Tab([int]$Index) { $null=Send $tabs 0x1330 $Index; Start-Sleep -Milliseconds 100 }
function Header-For([IntPtr]$Body) {
    $b=[HarborWorkspaceTest]::Rect($Body)
    @(Headers | Where-Object {
        $r=[HarborWorkspaceTest]::Rect($_)
        $r.left -eq $b.left -and $r.bottom -eq $b.top
    })[0]
}
function Ratio([IntPtr]$LeftHeader) {
    $a=[HarborWorkspaceTest]::Rect($LeftHeader);$r=[HarborWorkspaceTest]::Rect($workspace)
    ($a.right+4-($r.left+6))/[double]($r.right-$r.left-12)
}
if($loadWorkspaceHelpersOnly){return}
$oldData=$env:HARBOR_DATA_DIR;$oldShell=$env:HARBOR_SHELL
$oldClipboard=Get-Clipboard -Raw -ErrorAction SilentlyContinue
$root=Join-Path $env:TEMP ('harbor-workspace-'+[guid]::NewGuid())
$process=$null;$success=$false
try {
    New-Item -ItemType Directory $root | Out-Null
    $env:HARBOR_DATA_DIR=Join-Path $root 'vault'
    $env:HARBOR_SHELL=Join-Path $env:SystemRoot 'System32/cmd.exe'
    & $SeedExecutable --seed $Server $Port $Username $IdentityFile
    if($LASTEXITCODE){throw 'Could not seed workspace fixture'}
    $process=Start-Process (Resolve-Path $Executable).Path -PassThru
    if(!$process.WaitForInputIdle(15000)){throw 'Missing message loop'}
    $main=Wait-For {
        $process.Refresh();$h=$process.MainWindowHandle
        if($h -ne [IntPtr]::Zero -and (Item $h 580) -ne [IntPtr]::Zero){$h}
    } 'Workspace main window missing'
    [HarborForwardTest]::Activate($main)
    [HarborForwardKeys]::EnglishLayout($main)
    $workspace=Item $main 580;$tabs=Item $workspace 581
    $null=Send $main 0x111 530
    $a=Wait-For {$h=@(Terminals);if($h.Count -eq 1){$h[0]}} 'First Local missing'
    Paste $a ('set HARBOR_PANE=A'+[char]13+'echo RETAINED_A_OUTPUT'+[char]13)
    Marker $a 'A'
    Split $a
    Expect-Counts 1 1 2
    if(@(Children 'HarborWin32Terminal' $false).Count -ne 1){throw 'Splitting started an implicit session'}
    $picker=@(Pickers)[0];$aHeader=Header-For $a
    Click ([HarborWorkspaceTest]::Control($main,100))
    $null=Wait-For {![HarborSftpTest]::IsWindowVisible($workspace)} 'Workspace did not hide'
    Click (Item $picker 590)
    Start-Sleep -Milliseconds 200
    if(@(Children 'HarborWin32Terminal' $false).Count -ne 1){throw 'Hidden picker accepted a late connection'}
    Click ([HarborWorkspaceTest]::Control($main,101))
    Expect-Counts 1 1 2
    if((Send $tabs 0x1304) -ne 1){throw 'Split created a new tab'}
    $r=[HarborWorkspaceTest]::Rect($workspace);$left=[HarborWorkspaceTest]::Rect($aHeader)
    $x=$left.right+4;$y=$left.top+70
    $target=[int]($r.left+6+($r.right-$r.left-12)*.36)
    [HarborSftpTest]::Drag($x,$y,$target,$y,$false)
    if([Math]::Abs((Ratio $aHeader)-.36) -gt .01){throw 'Divider drag did not retain 36%'}
    $b=Local $picker
    Expect-Counts 2 0 2
    Paste $b ('set HARBOR_PANE=B'+[char]13)
    Split $b $true
    Expect-Counts 2 1 3
    if([Math]::Abs((Ratio $aHeader)-.36) -gt .01){throw 'Nested split changed ancestor ratio'}
    $nested=@(Pickers)[0];$staleHeader=Header-For $nested
    Close-Pane (Item $nested 590)
    Expect-Counts 2 0 2
    if([Math]::Abs((Ratio $aHeader)-.36) -gt .01){throw 'Closing nested leaf changed ancestor ratio'}
    $null=Send $staleHeader 0x111 589
    Expect-Counts 2 0 2
    $null=[HarborSftpTest]::SetWindowPos($main,[IntPtr]::Zero,40,40,1120,780,0x14)
    if([Math]::Abs((Ratio $aHeader)-.36) -gt .01){throw 'Resize changed stored ratio'}
    Click ([HarborWorkspaceTest]::Control($main,100));Start-Sleep -Milliseconds 100;Click ([HarborWorkspaceTest]::Control($main,101))
    Expect-Counts 2 0 2
    if([Math]::Abs((Ratio $aHeader)-.36) -gt .01){throw 'Navigation changed stored ratio'}
    $left=[HarborWorkspaceTest]::Rect($aHeader);$x=$left.right+4;$y=$left.top+70
    [HarborWorkspaceTest]::Mouse($x,$y,2)
    [HarborWorkspaceTest]::Mouse($x,$y,4)
    [HarborWorkspaceTest]::Mouse($x,$y,2)
    [HarborWorkspaceTest]::Mouse($x,$y,4)
    $null=Wait-For {[Math]::Abs((Ratio $aHeader)-.5) -lt .01} 'Double-click did not reset divider'
    Marker $a 'A';Marker $b 'B';Assert-History $a 'RETAINED_A_OUTPUT'
    'Nested split, no implicit sessions, ratio drag/reset/resize/navigation and retained ConPTY/VT: OK'

    Focus $b;Keys '{F6}';Expect-Focus (Header-For $b);Keys '{TAB}'
    Expect-Focus (Item (Header-For $b) 589)
    Keys '+{TAB}';Keys '{ENTER}';Expect-Focus $b
    Layout-Action 3
    if((Send $tabs 0x1304) -ne 2){throw 'Detach failed'}
    Expect-Counts 1 0 0
    if(@(Terminals)[0] -ne $b){throw 'Detach replaced terminal HWND'}
    Marker $b 'B';Tab 0
    Expect-Counts 1 0 0
    if(@(Terminals)[0] -ne $a){throw 'Source did not downgrade retaining original terminal'}
    Marker $a 'A';Assert-History $a 'RETAINED_A_OUTPUT'
    Split $a
    $p=@(Pickers)[0];$singleHeader=Header-For $p
    Close-Pane $a
    Expect-Counts 0 1 1
    if([HarborSftpTest]::IsWindowVisible((Item $singleHeader 589))){throw 'Lone picker has a close action'}
    $null=Send $singleHeader 0x111 589
    Expect-Counts 0 1 1
    $c=Local $p
    Expect-Counts 1 0 1
    Paste $c ('set HARBOR_PANE=C'+[char]13)
    if((Header-For $c) -ne $singleHeader){throw 'Picker replacement lost slot identity'}
    Split $c
    Close-Pane (Item (@(Pickers)[0]) 590)
    Expect-Counts 1 0 0
    Marker $c 'C'
    'Header keyboard traversal, detach/downgrade, lone-picker identity and stale close refusal: OK'

    Split $c
    $d=Local (@(Pickers)[0]);Paste $d ('set HARBOR_PANE=D'+[char]13)
    Split $d
    $e=Local (@(Pickers)[0]);Paste $e ('set HARBOR_PANE=E'+[char]13)
    Focus $d
    Click (Item (Header-For $c) 589)
    Expect-Counts 2 0 2
    Expect-Focus $e
    Marker $d 'D';Marker $e 'E'
    Focus $e;Layout-Action 2
    Expect-Counts 2 2 4
    Expect-Focus $d
    $gridHeaders=@(Headers)
    Split (Item (@(Pickers)[0]) 590)
    Split (Item (@(Pickers)[0]) 590) $true
    Expect-Counts 2 4 6
    # Win32 menu navigation visits disabled items too.
    Layout-Action 2
    Expect-Counts 2 4 6
    Expect-Focus $d
    $extraHeaders=@(Headers | Where-Object {$gridHeaders -notcontains $_})
    foreach($header in $gridHeaders) {
        $box=[HarborWorkspaceTest]::Rect($header)
        foreach($extra in $extraHeaders) {
            $other=[HarborWorkspaceTest]::Rect($extra)
            if($box.right -ge $other.left){throw 'Grid did not put extra panes to its right'}
        }
    }
    Marker $d 'D';Marker $e 'E'
    $oldPickers=@(Pickers)
    Split (Item $oldPickers[0] 590)
    Expect-Counts 2 4 6
    foreach($h in $oldPickers){if(![HarborSftpTest]::IsWindow($h)){throw 'Grid/cap discarded a picker'}}
    'Creation-order focus and four-pane grid retain all six panes and sessions: OK'

    # A saved SSH host is selected only on explicit Connect, in the same slot.
    $sshPicker=@(Pickers | Sort-Object { $r=[HarborWorkspaceTest]::Rect($_);$r.bottom-$r.top })[0]
    $sshHeader=Header-For $sshPicker
    Focus (Item $sshPicker 592)
    $button=[HarborWorkspaceTest]::Rect((Item $sshPicker 592))
    $body=[HarborWorkspaceTest]::Rect($sshPicker)
    if($button.top -lt $body.top -or $button.bottom -gt $body.bottom){throw 'Picker did not scroll its focused action into view'}
    [HarborForwardTest]::ClickControl((Item $sshPicker 592))
    $ssh=Wait-For {
        $trust=[HarborSftpTest]::Dialog($process.Id,'SSH host identity')
        if($trust -ne [IntPtr]::Zero){Click (Item $trust 6)}
        $h=@(Terminals | Where-Object {$_ -ne $d -and $_ -ne $e})
        if($h.Count -eq 1 -and [HarborSftpTest]::Text($h[0]) -match ' SSH$'){$h[0]}
    } 'Workspace SSH did not connect' 30
    Expect-Counts 3 3 6
    if((Header-For $ssh) -ne $sshHeader){throw 'SSH replaced pane/header identity'}
    Assert-History $ssh 'HARBOR_FORWARD_SHELL_READY'
    Focus $d
    $before=[HarborForwardKeys]::Focus($main)
    $null=Send $b 0x10
    if((Send $tabs 0x1304) -ne 1){throw 'Background tab did not close'}
    Expect-Focus $before
    Marker $d 'D';Marker $e 'E'
    'Real SSH picker, stable header/session identity and inactive-tab focus preservation: OK'
    Close-HarborWindow $process
    if(!$process.WaitForExit(15000) -or $process.ExitCode -ne 0){throw 'Workspace teardown failed'}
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
