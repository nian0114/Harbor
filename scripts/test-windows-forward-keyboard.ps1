param(
    [switch]$HelpersOnly,
    [Parameter(Mandatory=$true)][string]$Server,
    [int]$Port=22348,
    [Parameter(Mandatory=$true)][string]$Username,
    [Parameter(Mandatory=$true)][string]$IdentityFile,
    [int]$EchoPort=22349,
    [string]$Executable="$PSScriptRoot/../build-win/windows/harbor.exe",
    [string]$SeedExecutable="$PSScriptRoot/../build-win/windows/test-ssh.exe"
)
$loadForwardKeysOnly=$HelpersOnly
. "$PSScriptRoot/test-windows-forward.ps1" -HelpersOnly -Server $Server -Port $Port -Username $Username -IdentityFile $IdentityFile -EchoPort $EchoPort -Executable $Executable -SeedExecutable $SeedExecutable
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class HarborForwardKeys {
    [StructLayout(LayoutKind.Sequential)] struct Gui {
        public uint size,flags; public IntPtr active,focus,capture,menu,move,caret;
        public int left,top,right,bottom;
    }
    [DllImport("user32.dll")] static extern bool GetGUIThreadInfo(uint id,ref Gui gui);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h,out uint pid);
    [DllImport("user32.dll")] static extern IntPtr GetKeyboardLayout(uint thread);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern IntPtr LoadKeyboardLayout(string name,uint flags);
    [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h,uint message,IntPtr wp,IntPtr lp);
    public static void EnglishLayout(IntPtr window) {
        var layout=LoadKeyboardLayout("00000409",0);
        if(layout==IntPtr.Zero)throw new Exception("Could not load fixture keyboard layout");
        SendMessage(window,0x50,IntPtr.Zero,layout);
        uint pid;uint thread=GetWindowThreadProcessId(window,out pid);
        if(GetKeyboardLayout(thread)!=layout)throw new Exception("Could not select fixture keyboard layout");
    }
    [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] static extern bool AttachThreadInput(uint a,uint b,bool attach);
    [DllImport("user32.dll")] static extern IntPtr SetFocus(IntPtr h);
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x,int y);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags,uint x,uint y,uint data,UIntPtr extra);
    public static IntPtr Focus(IntPtr window) {
        uint pid;uint thread=GetWindowThreadProcessId(window,out pid);
        Gui gui=new Gui {size=(uint)Marshal.SizeOf(typeof(Gui))};
        if(!GetGUIThreadInfo(thread,ref gui))throw new Exception("Cannot read fixture focus");
        return gui.focus;
    }
    public static void FocusControl(IntPtr window) {
        uint pid;uint thread=GetWindowThreadProcessId(window,out pid),current=GetCurrentThreadId();
        if(!AttachThreadInput(current,thread,true))throw new Exception("Cannot attach fixture input");
        try{SetFocus(window);}finally{AttachThreadInput(current,thread,false);}
    }
    public static void RightClick(int x,int y) {
        SetCursorPos(x,y);mouse_event(8,0,0,0,UIntPtr.Zero);mouse_event(16,0,0,0,UIntPtr.Zero);
    }
}
'@
function Keys([string]$Keys) {
    [System.Windows.Forms.SendKeys]::SendWait($Keys)
    Start-Sleep -Milliseconds 150
}
function Expect-Focus([IntPtr]$Control) {
    $null=Wait-For {[HarborForwardKeys]::Focus($main) -eq $Control} "Unexpected keyboard focus; expected $Control"
}
function Context([string]$Command) {
    Keys '+{F10}'
    $null=Wait-For {[HarborSftpTest]::Menu($process.Id) -ne [IntPtr]::Zero} 'Keyboard row menu missing'
    if($Command){Keys $Command}
}
function Wait-Listening {
    $null=Wait-For {
        $trust=[HarborSftpTest]::Dialog($process.Id,'Forwarding host identity')
        if($trust -ne [IntPtr]::Zero){Click (Item $trust 6)}
        (Rule-State 'local') -eq 'Listening'
    } 'Keyboard action did not start forwarding'
}
if($loadForwardKeysOnly){return}
$oldData=$env:HARBOR_DATA_DIR;$root=Join-Path $env:TEMP ('harbor-forward-keyboard-'+[guid]::NewGuid())
$process=$null;$success=$false
try {
    New-Item -ItemType Directory $root | Out-Null
    $env:HARBOR_DATA_DIR=Join-Path $root 'vault'
    & $SeedExecutable --seed $Server $Port $Username $IdentityFile
    if($LASTEXITCODE){throw 'Could not seed keyboard fixture'}
    Open-App
    [HarborForwardTest]::Activate($main)
    # This fixture verifies English shortcuts. Chinese IME preedit commits
    # separately and must not be mistaken for missing text in the Edit.
    [HarborForwardKeys]::EnglishLayout($main)
    [HarborForwardKeys]::FocusControl((Item $page 921))
    Keys '{ENTER}';$d=Dialog 'New forwarding rule'
    Keys '{ESC}'
    $null=Wait-For {![HarborSftpTest]::IsWindow($d)} 'Keyboard new/cancel failed'
    Expect-Focus (Item $page 921)
    # Disabled Edit/Start/Stop/Delete are skipped when no rule is selected.
    Keys '{TAB}';Expect-Focus (Item $page 928)
    Keys '{TAB}';Expect-Focus (Item $page 926)
    Keys '{TAB}';Expect-Focus $list
    Keys '{TAB}';Expect-Focus (Item $main 200)
    Keys '{TAB}';Expect-Focus (Item $main 532)
    Keys '{TAB}';Expect-Focus (Item $page 921)
    Keys '+{TAB}';Expect-Focus (Item $main 532)
    Keys '{ENTER}';$palette=Dialog 'Command palette'
    Keys '{ESC}'
    $null=Wait-For {![HarborSftpTest]::IsWindow($palette)} 'Palette did not close'
    Expect-Focus (Item $main 532)

    New-Rule 0 '127.0.0.1' $Server $EchoPort $false
    [HarborForwardTest]::Activate($main)
    Keys '^f';Expect-Focus (Item $page 926)
    Keys 'no-match'
    $null=Wait-For {[HarborSftpTest]::Count($list) -eq 0} 'Keyboard search failed'
    Keys '^a{DELETE}'
    $null=Wait-For {[HarborSftpTest]::Count($list) -eq 1} 'Delete in search removed a rule'
    Keys '{TAB}';Expect-Focus $list
    Keys '{DOWN} '
    Wait-Listening
    [HarborForwardTest]::Echo('127.0.0.1',(Bound-Port 'local'),$false,$Server,$EchoPort)
    [HarborForwardTest]::Activate($main)
    [HarborForwardKeys]::FocusControl($list)
    Keys ' '
    $null=Wait-For {(Rule-State 'local') -eq 'Stopped'} 'Space did not stop the rule'
    Keys '{F2}';$d=Dialog 'Edit forwarding rule'
    Keys '{ESC}'
    $null=Wait-For {![HarborSftpTest]::IsWindow($d)} 'F2 editor did not cancel'
    Expect-Focus $list
    Keys '{ENTER}';$d=Dialog 'Edit forwarding rule'
    Keys '{ESC}'
    $null=Wait-For {![HarborSftpTest]::IsWindow($d)} 'Enter editor did not cancel'
    Expect-Focus $list
    Context 'e';$d=Dialog 'Edit forwarding rule'
    Keys '{ESC}'
    $null=Wait-For {![HarborSftpTest]::IsWindow($d)} 'Context editor did not cancel'
    Expect-Focus $list
    Context 's';Wait-Listening
    [HarborForwardTest]::Echo('127.0.0.1',(Bound-Port 'local'),$false,$Server,$EchoPort)
    [HarborForwardTest]::Activate($main)
    [HarborForwardKeys]::FocusControl($list)
    $point=[HarborSftpTest]::RowPoint($list,(Row 'local'))
    [HarborForwardKeys]::RightClick($point.x,$point.y)
    $null=Wait-For {[HarborSftpTest]::Menu($process.Id) -ne [IntPtr]::Zero} 'Pointer row menu missing'
    Keys 't'
    $null=Wait-For {(Rule-State 'local') -eq 'Stopped'} 'Pointer menu did not stop the rule'
    Expect-Focus $list
    Write-Output 'Native Tab/Shift-Tab, disabled-control skipping, Ctrl-F, Space, F2/Enter, keyboard/pointer row menus and real tunnel traffic: OK'

    # A popup must not execute a command against an externally changed rule.
    Context ''
    & $SeedExecutable --retarget-forward-fixture
    if($LASTEXITCODE){throw 'Concurrent fixture edit failed'}
    Keys 's'
    $d=Dialog 'Port forwarding'
    if(![HarborSftpTest]::HasText($d,'changed or was deleted')){throw 'Stale menu action was not refused'}
    Dismiss-Notice $d
    $null=Wait-For {![HarborSftpTest]::IsWindow($d)} 'Stale menu receipt did not close'
    if((Rule-State 'local') -ne 'Stopped'){throw 'Stale menu started a changed endpoint'}
    [HarborForwardTest]::Activate($main)
    [HarborForwardKeys]::FocusControl($list)
    Keys '{DELETE}';$d=Dialog 'Delete forwarding rule'
    Keys '{ENTER}' # The native confirmation defaults to No.
    $null=Wait-For {![HarborSftpTest]::IsWindow($d)} 'Delete cancellation failed'
    Expect-Focus $list
    if((Row 'local') -lt 0){throw 'Declined keyboard delete removed rule'}
    Keys '{DELETE}';$d=Dialog 'Delete forwarding rule';Click (Item $d 6)
    $null=Wait-For {(Row 'local') -lt 0} 'Keyboard delete did not remove rule'
    [HarborForwardTest]::Activate($main)
    [HarborForwardKeys]::FocusControl($list)
    Keys '{TAB}';Expect-Focus (Item (Item $main 929) 933)
    Keys '{ENTER}'
    $null=Wait-For {(Row 'local') -ge 0} 'Keyboard undo did not restore rule'
    Expect-Focus (Item $main 200)
    if((Rule-State 'local') -ne 'Stopped'){throw 'Undo started stopped rule'}
    Write-Output 'Stale popup snapshot refused; Delete requires confirmation; Tab reaches timed Undo and restores focus after use: OK'
    Close-App;$success=$true
} catch {
    Write-Output $_.ScriptStackTrace
    if($process -and !$process.HasExited){Write-Output ('Focus '+[HarborForwardKeys]::Focus($main)+' query '+[HarborSftpTest]::Text((Item $page 926))+' rows '+[HarborSftpTest]::Count($list))}
    throw
} finally {
    if($process -and !$process.HasExited){$process.Kill();$process.WaitForExit()}
    $env:HARBOR_DATA_DIR=$oldData
    if($success){Remove-Item -Recurse -Force $root}else{Write-Output "Failure artifacts: $root"}
}
