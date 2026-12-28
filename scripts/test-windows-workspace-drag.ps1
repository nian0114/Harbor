param(
    [switch]$HelpersOnly,
    [Parameter(Mandatory=$true)][string]$Server,
    [int]$Port=22348,
    [Parameter(Mandatory=$true)][string]$Username,
    [Parameter(Mandatory=$true)][string]$IdentityFile,
    [string]$Executable="$PSScriptRoot/../build-win/windows/harbor.exe",
    [string]$SeedExecutable="$PSScriptRoot/../build-win/windows/test-ssh.exe"
)
$loadDragHelpersOnly=$HelpersOnly
. "$PSScriptRoot/windows-tab-helpers.ps1"
. "$PSScriptRoot/test-windows-workspace.ps1" -HelpersOnly -Server $Server -Port $Port -Username $Username -IdentityFile $IdentityFile -Executable $Executable -SeedExecutable $SeedExecutable
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class HarborDragTest {
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h,int n);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h,IntPtr after,int x,int y,int w,int height,uint flags);
    [DllImport("user32.dll")] static extern bool EnumWindows(Visit fn,IntPtr p);
    delegate bool Visit(IntPtr h,IntPtr p);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h,out uint pid);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h,System.Text.StringBuilder b,int n);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h,System.Text.StringBuilder b,int n);
    [DllImport("user32.dll")] static extern IntPtr CreateWindowEx(uint ex,string cls,string title,uint style,int x,int y,int w,int h,IntPtr parent,IntPtr menu,IntPtr instance,IntPtr data);
    [DllImport("user32.dll")] public static extern bool DestroyWindow(IntPtr h);
    public static IntPtr Block(int x,int y,int w,int h) {
        IntPtr window=CreateWindowEx(0x08000080,"BUTTON","Drag blocker",0x90000000,x,y,w,h,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero);
        SetWindowPos(window,(IntPtr)(-1),x,y,w,h,0x10);
        return window;
    }
    public static void Minimize(IntPtr h){ShowWindow(h,6);}
    public static void Restore(IntPtr h){ShowWindow(h,9);}
    public static int Layers(uint pid) {
        int count=0;
        EnumWindows((h,p)=>{uint actual;GetWindowThreadProcessId(h,out actual);
            var b=new System.Text.StringBuilder(128);GetClassName(h,b,128);
            if(actual==pid && b.ToString()=="HarborWorkspaceDragLayer" && IsWindowVisible(h))count++;
            return true;
        },IntPtr.Zero);return count;
    }
    public static bool Hint(uint pid,string text) {
        bool found=false;
        EnumWindows((h,p)=>{uint actual;GetWindowThreadProcessId(h,out actual);
            var b=new System.Text.StringBuilder(640);GetWindowText(h,b,640);
            if(actual==pid && IsWindowVisible(h) && b.ToString().Contains(text))found=true;
            return true;
        },IntPtr.Zero);return found;
    }
}
'@
function Rect([IntPtr]$h){[HarborWorkspaceTest]::Rect($h)}
function Point([IntPtr]$h,[string]$Zone='center') {
    $r=Rect $h
    $x=[int](($r.left+$r.right)/2);$y=[int](($r.top+$r.bottom)/2)
    switch($Zone){
        'left' {$x=$r.left+8}
        'right' {$x=$r.right-8}
        'top' {$y=$r.top+8}
        'bottom' {$y=$r.bottom-8}
        'header' {$x=$r.left+25;$y=$r.top+12}
    }
    @($x,$y)
}
function Mouse([int[]]$Point,[uint32]$Action=0){[HarborWorkspaceTest]::Mouse($Point[0],$Point[1],$Action)}
function Drag-To([IntPtr]$Body,[IntPtr]$Target,[string]$Zone) {
    $from=Point (Header-For $Body) 'header';$to=Point $Target $Zone
    if($Zone -eq 'top'){$to=Point (Header-For $Target) 'top'}
    Mouse $from 2;Mouse @(($from[0]+12),($from[1]+12));Mouse $to
    $action=switch($Zone){'left'{'Dock to the left'}'right'{'Dock to the right'}'top'{'Dock above'}'bottom'{'Dock below'}default{'Swap pane positions'}}
    $null=Wait-For {[HarborDragTest]::Hint($process.Id,$action)} "Missing drag feedback: $action"
    Mouse $to 4
    $null=Wait-For {[HarborDragTest]::Layers($process.Id) -eq 0} 'Drag feedback leaked'
}
function Same-Rect([IntPtr]$h,$Expected) {
    $r=Rect $h
    if($r.left -ne $Expected.left -or $r.top -ne $Expected.top -or $r.right -ne $Expected.right -or $r.bottom -ne $Expected.bottom){throw 'Cancelled gesture changed geometry'}
}
function Tab-Point([int]$Index){
    Start-Sleep -Milliseconds 300
    $r=[HarborTabsTest]::ScreenItemRect($tabs,$Index)
    @([int](($r.left+$r.right)/2),[int](($r.top+$r.bottom)/2))
}
function Clear-Layers {
    $null=Wait-For {[HarborDragTest]::Layers($process.Id) -eq 0} 'Cancelled gesture left feedback'
}
if($loadDragHelpersOnly){return}
$oldData=$env:HARBOR_DATA_DIR;$oldShell=$env:HARBOR_SHELL
$oldClipboard=Get-Clipboard -Raw -ErrorAction SilentlyContinue
$root=Join-Path $env:TEMP ('harbor-workspace-drag-'+[guid]::NewGuid())
$process=$null;$success=$false
try {
    New-Item -ItemType Directory $root | Out-Null
    $env:HARBOR_DATA_DIR=Join-Path $root 'vault'
    $env:HARBOR_SHELL=Join-Path $env:SystemRoot 'System32/cmd.exe'
    & $SeedExecutable --seed $Server $Port $Username $IdentityFile
    if($LASTEXITCODE){throw 'Could not seed drag SSH fixture'}
    $process=Start-Process (Resolve-Path $Executable).Path -PassThru
    $main=Wait-For {$process.Refresh();$h=$process.MainWindowHandle;if($h -ne [IntPtr]::Zero -and (Item $h 580) -ne [IntPtr]::Zero){$h}} 'Missing main'
    [HarborForwardTest]::Activate($main);[HarborForwardKeys]::EnglishLayout($main)
    $workspace=Item $main 580;$tabs=Item $workspace 581
    $null=Send $main 0x111 530
    $a=Wait-For {$h=@(Terminals);if($h.Count -eq 1){$h[0]}} 'Missing first Local'
    Paste $a ('set HARBOR_PANE=A'+[char]13+'echo DRAG_ORIGINAL_A_OUTPUT'+[char]13)
    Marker $a 'A'
    $null=Send $main 0x111 530
    $b=Wait-For {$h=@(Terminals);if($h.Count -eq 1 -and $h[0] -ne $a){$h[0]}} 'Missing second tab'
    Paste $b ('set HARBOR_PANE=B'+[char]13)
    Tab 0;Split $a
    $c=Local (@(Pickers)[0]);Paste $c ('set HARBOR_PANE=C'+[char]13)
    Split $c $true
    $picker=@(Pickers)[0]
    Expect-Counts 2 1 3
    $aHeader=Header-For $a;$cHeader=Header-For $c;$pickerHeader=Header-For $picker
    $aBefore=Rect $aHeader;$cBefore=Rect $cHeader
    Drag-To $c $a 'center'
    $newA=Rect $aHeader;$newC=Rect $cHeader
    if($newC.left -ne $aBefore.left -or $newC.top -ne $aBefore.top -or $newA.left -ne $cBefore.left -or $newA.top -ne $cBefore.top){throw 'Center swap did not exchange panes'}
    Expect-Focus $c;Marker $a 'A';Marker $c 'C';Assert-History $a 'DRAG_ORIGINAL_A_OUTPUT'
    foreach($zone in 'left','right','top','bottom') {
        Drag-To $c $a $zone
        $ar=Rect $aHeader;$cr=Rect $cHeader
        switch($zone){
            'left' {if($cr.right -ge $ar.left){throw 'Left dock failed'}}
            'right' {if($ar.right -ge $cr.left){throw 'Right dock failed'}}
            'top' {if($cr.top -ge $ar.top){throw 'Top dock failed'}}
            'bottom' {if($ar.top -ge $cr.top){throw 'Bottom dock failed'}}
        }
        Expect-Focus $c
        if((Header-For $c) -ne $cHeader -or (Header-For $picker) -ne $pickerHeader){throw 'Dock recreated a pane'}
    }
    Marker $a 'A';Marker $c 'C'
    'Four-side docking, center swap, stable HWND/VT/ConPTY identity and source focus: OK'

    # Below-threshold release only focuses. Once activated, returning close to
    # the press point does not turn the drag into a second click.
    $before=Rect $cHeader;$start=Point $cHeader 'header'
    Mouse $start 2;Mouse @(($start[0]+3),($start[1]+3));Mouse @(($start[0]+3),($start[1]+3)) 4
    Same-Rect $cHeader $before;Clear-Layers;Expect-Focus $c
    Mouse $start 2;Mouse @(($start[0]+12),($start[1]+12));Mouse $start
    $null=Wait-For {[HarborDragTest]::Layers($process.Id) -ge 2} 'Drag lost activation after returning inside threshold'
    Mouse (Point $a)
    $null=Wait-For {[HarborDragTest]::Layers($process.Id) -ge 2} 'Drag did not activate'
    Keys '{ESC}';Clear-Layers;Mouse (Point $a) 4
    Same-Rect $cHeader $before
    # Minimize cancels even before reaching the threshold.
    Mouse $start 2
    [HarborDragTest]::Minimize($main);Start-Sleep -Milliseconds 150
    [HarborDragTest]::Restore($main);[HarborForwardTest]::Activate($main)
    Mouse (Point $a) 4;Same-Rect $cHeader $before;Clear-Layers
    # A different top-level window under the cursor cancels without committing.
    Mouse $start 2;Mouse @(($start[0]+12),($start[1]+12))
    $at=Point $a;$block=[HarborDragTest]::Block($at[0]-20,$at[1]-20,80,80)
    if($block -eq [IntPtr]::Zero){throw 'Could not create fixture blocker'}
    try {Mouse $at;Mouse $at 4;Clear-Layers;Same-Rect $cHeader $before}
    finally {$null=[HarborDragTest]::DestroyWindow($block)}
    [HarborForwardTest]::Activate($main)
    # Hiding the source page cancels and a late up cannot detach it.
    Mouse $start 2;Mouse @(($start[0]+12),($start[1]+12))
    Click ([HarborWorkspaceTest]::Control($main,100))
    Clear-Layers;Mouse (Tab-Point 0) 4
    Click ([HarborWorkspaceTest]::Control($main,101));Expect-Counts 2 1 3
    Same-Rect $cHeader $before
    'Threshold, Escape, pending-minimize, cross-window and hidden-source cancellation: OK'

    # Empty slots detach as removal, not as new tabs or new sessions.
    $from=Point $pickerHeader 'header';$bar=Rect $tabs;$mainRect=Rect $main
    $out=@(($mainRect.left+30),($bar.top+15))
    Mouse $from 2;Mouse $out
    $null=Wait-For {[HarborDragTest]::Hint($process.Id,'Remove empty pane')} 'Empty detach preview missing'
    Mouse $out 4;Expect-Counts 2 0 2
    if((Send $tabs 0x1304) -ne 2){throw 'Empty detach created a tab'}
    # Full-width titlebar hot area, including left of the workspace tab strip.
    $from=Point $cHeader 'header'
    Mouse $from 2;Mouse $out
    $null=Wait-For {[HarborDragTest]::Hint($process.Id,'Move to a new tab')} 'Detach preview missing'
    Mouse $out 4;Expect-Counts 1 0 0
    if(@(Terminals)[0] -ne $c -or (Send $tabs 0x1304) -ne 3){throw 'Real detach did not retain terminal'}
    Expect-Focus $c;Marker $c 'C'
    Tab 0;Expect-Counts 1 0 0;Marker $a 'A'
    'Empty-pane removal and real-pane full-width detach preserve tab/session identity: OK'

    # Drag an inactive single terminal onto the active terminal's body.
    $from=Tab-Point 1;$to=Point $a 'right'
    Mouse $from 2;Mouse @(($from[0]+12),($from[1]+12));Mouse $to
    if(@(Terminals)[0] -ne $a){throw 'Tab drag prematurely selected source or target'}
    $null=Wait-For {[HarborDragTest]::Hint($process.Id,'Dock to the right')} 'Tab-to-body preview missing'
    Mouse $to 4;Expect-Counts 2 0 2;Expect-Focus $b
    if((Send $tabs 0x1304) -ne 2){throw 'Tab-to-body merge did not remove source tab'}
    Marker $a 'A';Marker $b 'B';Assert-History $a 'DRAG_ORIGINAL_A_OUTPUT'
    # The active single terminal can merge into an inactive Workspace tab.
    Tab 1;Expect-Counts 1 0 0
    $from=Tab-Point 1;$to=Tab-Point 0
    Mouse $from 2;Mouse $to
    $null=Wait-For {[HarborDragTest]::Hint($process.Id,'Merge into this workspace')} 'Tab merge highlight missing'
    if(@(Terminals)[0] -ne $c){throw 'Hover switched tabs before merge'}
    Mouse $to 4;Expect-Counts 3 0 3;Expect-Focus $c
    if((Send $tabs 0x1304) -ne 1){throw 'Tab merge retained duplicate tab'}
    Marker $a 'A';Marker $b 'B';Marker $c 'C'
    Layout-Action 2
    Expect-Counts 3 1 4;Expect-Focus $a
    $ar=Rect (Header-For $a);$br=Rect (Header-For $b);$cr=Rect (Header-For $c)
    if($ar.top -ne $br.top -or $ar.left -ge $br.left -or $cr.top -le $ar.top){throw 'Grid did not restore creation order after docking/merge'}
    'Inactive tab-to-body and active tab-to-tab merge retain shell state, order and focus: OK'

    $lone=@(Pickers)[0];$loneHeader=Header-For $lone
    foreach($terminal in @($a,$b,$c)){$null=Send $terminal 0x10}
    Expect-Counts 0 1 1
    $null=Send $main 0x111 530
    $incoming=Wait-For {$h=@(Terminals);if($h.Count -eq 1){$h[0]}} 'Missing incoming tab'
    Paste $incoming ('set HARBOR_PANE=INCOMING'+[char]13)
    $from=Tab-Point 1;$to=Tab-Point 0
    Mouse $from 2;Mouse $to
    $null=Wait-For {[HarborDragTest]::Layers($process.Id) -ge 2} 'Tab drag did not activate'
    Keys '{ESC}';Clear-Layers;Mouse $to 4
    if((Send $tabs 0x1304) -ne 2){throw 'Escape merged a tab'}
    Mouse $from 2
    [HarborDragTest]::Minimize($main);Start-Sleep -Milliseconds 150
    [HarborDragTest]::Restore($main);[HarborForwardTest]::Activate($main)
    Mouse $to 4;Clear-Layers
    if((Send $tabs 0x1304) -ne 2){throw 'Pending tab drag survived minimize'}
    # Removing the source before release and creating a same-title replacement
    # must not allow the old mouse-up to merge the replacement object.
    Mouse $from 2;Mouse $to
    $null=Send $incoming 0x10
    Clear-Layers
    $null=Send $main 0x111 530
    $incoming=Wait-For {$h=@(Terminals);if($h.Count -eq 1){$h[0]}} 'Replacement tab missing'
    Paste $incoming ('set HARBOR_PANE=REPLACEMENT'+[char]13)
    Mouse $to 4
    if((Send $tabs 0x1304) -ne 2){throw 'Stale release merged a replacement tab'}
    $from=Tab-Point 1
    Mouse $from 2;Mouse $to;Mouse $to 4
    Expect-Counts 1 1 2;Expect-Focus $incoming
    if(@(Pickers)[0] -ne $lone -or (Header-For $lone) -ne $loneHeader){throw 'Merge replaced lone picker'}
    Marker $incoming 'REPLACEMENT'
    # A genuine SSH session survives docking and detachment too.
    Focus (Item $lone 592);[HarborForwardTest]::ClickControl((Item $lone 592))
    $ssh=Wait-For {
        $trust=[HarborSftpTest]::Dialog($process.Id,'SSH host identity')
        if($trust -ne [IntPtr]::Zero){Click (Item $trust 6)}
        $h=@(Terminals | Where-Object {$_ -ne $incoming})
        if($h.Count -eq 1 -and [HarborSftpTest]::Text($h[0]) -match ' SSH$'){$h[0]}
    } 'Drag fixture SSH did not connect' 30
    Assert-History $ssh 'HARBOR_FORWARD_SHELL_READY'
    Drag-To $ssh $incoming 'center'
    Assert-History $ssh 'HARBOR_FORWARD_SHELL_READY';Marker $incoming 'REPLACEMENT'
    'Tab Escape/minimize/removal guards, lone-picker merge and real SSH docking: OK'

    # Capacity rejection cannot create a new pane or lose a source terminal.
    Split $ssh
    $empty=@(Pickers)[0]
    for($i=0;$i -lt 3;$i++){Split (Item $empty 590)}
    Expect-Counts 2 4 6
    $null=Send $main 0x111 530
    $extra=Wait-For {$h=@(Terminals);if($h.Count -eq 1){$h[0]}} 'Capacity source missing'
    $from=Tab-Point 1;$to=Tab-Point 0
    Mouse $from 2;Mouse $to;Clear-Layers;Mouse $to 4
    if((Send $tabs 0x1304) -ne 2 -or ![HarborSftpTest]::IsWindow($extra)){throw 'Full target lost a source tab'}
    Tab 0;Expect-Counts 2 4 6
    Marker $incoming 'REPLACEMENT';Assert-History $ssh 'HARBOR_FORWARD_SHELL_READY'
    'Six-pane capacity refusal retains both source tab and full destination: OK'

    # Removing the target cancels the whole gesture before controls can reuse
    # its window handle. A queued release cannot act on the replacement slot.
    $sourceHeader=Header-For $ssh
    $empty=@(Pickers)[0];$emptyHeader=Header-For $empty
    $from=Point $sourceHeader 'header';$to=Point $empty 'center'
    Mouse $from 2;Mouse $to
    $null=Wait-For {[HarborDragTest]::Hint($process.Id,'Swap pane positions')} 'Target-removal drag missing'
    Click (Item $emptyHeader 589)
    Expect-Counts 2 3 5;Clear-Layers
    $expected=Rect $sourceHeader
    Mouse $to 4;Same-Rect $sourceHeader $expected
    if((Send $tabs 0x1304) -ne 2){throw 'Late release changed tab count'}
    Marker $incoming 'REPLACEMENT';Assert-History $ssh 'HARBOR_FORWARD_SHELL_READY'
    'Target removal cancels active gesture before the queued release: OK'

    Close-HarborWindow $process
    if(!$process.WaitForExit(15000) -or $process.ExitCode -ne 0){throw 'Drag workspace teardown failed'}
    $success=$true
} catch {
    Write-Output $_.ScriptStackTrace
    throw
} finally {
    # Always release injected input, including when a feedback assertion fails.
    [HarborWorkspaceTest]::Mouse(20,20,4)
    if($process -and !$process.HasExited){$process.Kill();$process.WaitForExit()}
    $env:HARBOR_DATA_DIR=$oldData;$env:HARBOR_SHELL=$oldShell
    if($null -ne $oldClipboard){Set-Clipboard -Value $oldClipboard}
    if($success){Remove-Item -LiteralPath $root -Recurse -Force}else{Write-Output "Retained fixture: $root"}
}
