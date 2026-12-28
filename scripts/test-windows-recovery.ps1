param(
 [Parameter(Mandatory=$true)][string]$Server,
 [Parameter(Mandatory=$true)][string]$Username,
 [Parameter(Mandatory=$true)][string]$IdentityFile,
 [int]$Port=22346,
 [string]$BuildDirectory="$PSScriptRoot/../build-win"
)
# Fixture must print HARBOR_RECOVERY_READY and disconnect its SSH transport on
# "drop", then accept new connections. "echo TEXT" prints TEXT; "exit" exits.
$ErrorActionPreference='Stop'
. "$PSScriptRoot/windows-close-helpers.ps1"
$BuildDirectory=(Resolve-Path $BuildDirectory).Path
$IdentityFile=(Resolve-Path $IdentityFile).Path
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class HarborUiTest {
    [DllImport("user32.dll")] public static extern bool IsWindowEnabled(IntPtr h);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h,uint m,IntPtr w,IntPtr l);
    public static IntPtr Dialog(string title) { return FindWindow("#32770",title); }
    public static IntPtr MainWindow() { return FindWindow("HarborWin32MainWindow",null); }
    public static void Type(IntPtr h,string text) {
        foreach(char c in text) SendMessage(h,0x102,(IntPtr)c,IntPtr.Zero);
        SendMessage(h,0x100,(IntPtr)13,IntPtr.Zero);
    }
    [StructLayout(LayoutKind.Sequential)] public struct Rect {public int left,top,right,bottom;}
    [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h,out Rect r);
    public static void SelectScreen(IntPtr h) {
        Rect r; GetClientRect(h,out r);
        SendMessage(h,0x201,(IntPtr)1,IntPtr.Zero);
        var end=(IntPtr)(((r.bottom-1)<<16)|((r.right-1)&0xffff));
        SendMessage(h,0x200,(IntPtr)1,end);
        SendMessage(h,0x202,IntPtr.Zero,end);
    }
    public delegate bool Visit(IntPtr h, IntPtr data);
    [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr h, Visit visit, IntPtr data);
    [DllImport("user32.dll")] public static extern int GetDlgCtrlID(IntPtr h);
    [DllImport("user32.dll")] public static extern IntPtr GetDlgItem(IntPtr h, int id);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll",CharSet=CharSet.Unicode,EntryPoint="SendMessageW")]
    public static extern IntPtr SetText(IntPtr h,uint m,IntPtr w,string value);
    [DllImport("user32.dll",CharSet=CharSet.Unicode,EntryPoint="SendMessageW")]
    static extern IntPtr ReadText(IntPtr h,uint m,IntPtr w,System.Text.StringBuilder value);
    public static string Text(IntPtr h) {
        var b=new System.Text.StringBuilder(1024); ReadText(h,0xD,(IntPtr)1024,b); return b.ToString();
    }
    [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern IntPtr FindWindow(string cls, string title);
    [DllImport("user32.dll")] static extern bool OpenClipboard(IntPtr owner);
    [DllImport("user32.dll")] static extern bool EmptyClipboard();
    [DllImport("user32.dll")] static extern bool CloseClipboard();
    public static void ClearClipboard() {
        if (OpenClipboard(IntPtr.Zero)) { try { EmptyClipboard(); } finally { CloseClipboard(); } }
    }
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h,System.Text.StringBuilder name,int size);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr SetFocus(IntPtr h);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h,IntPtr id);
    [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] static extern bool AttachThreadInput(uint a,uint b,bool attach);
    [DllImport("user32.dll")] static extern void keybd_event(byte key,byte scan,uint flags,UIntPtr extra);
    public static void Shortcut(IntPtr main,IntPtr terminal,byte key,bool shift) {
        SetForegroundWindow(main);
        uint here=GetCurrentThreadId(), there=GetWindowThreadProcessId(main,IntPtr.Zero);
        AttachThreadInput(here,there,true);
        try {SetFocus(terminal);} finally {AttachThreadInput(here,there,false);}
        keybd_event(0x11,0,0,UIntPtr.Zero);
        if(shift) keybd_event(0x10,0,0,UIntPtr.Zero);
        keybd_event(key,0,0,UIntPtr.Zero);
        System.Threading.Thread.Sleep(150);
        keybd_event(key,0,2,UIntPtr.Zero);
        if(shift) keybd_event(0x10,0,2,UIntPtr.Zero);
        keybd_event(0x11,0,2,UIntPtr.Zero);
        System.Threading.Thread.Sleep(100);
    }
    public static IntPtr Terminal() {
        IntPtr found=IntPtr.Zero;
        EnumChildWindows(FindWindow("HarborWin32MainWindow",null),(h,p)=>{
            var name=new System.Text.StringBuilder(128); GetClassName(h,name,128);
            if(name.ToString()=="HarborWin32Terminal" && IsWindowVisible(h)) found=h;
            return true;
        },IntPtr.Zero);
        return found;
    }
    public static IntPtr Child(IntPtr parent, int id) {
        IntPtr found=IntPtr.Zero;
        EnumChildWindows(parent, (h,p)=>{ if(GetDlgCtrlID(h)==id) found=h; return true; }, IntPtr.Zero);
        return found;
    }
}
'@
function Wait-For([scriptblock]$condition,[string]$message,[int]$seconds=15) {
 $limit=(Get-Date).AddSeconds($seconds)
 do {if(& $condition){return};Start-Sleep -Milliseconds 20} while((Get-Date) -lt $limit)
 throw $message
}
function Clipboard-Text {
 $limit=(Get-Date).AddSeconds(3)
 do {try {return Get-Clipboard -Raw -ErrorAction Stop} catch {Start-Sleep -Milliseconds 30}} while((Get-Date) -lt $limit)
 throw 'Clipboard unavailable'
}
function Copy-Terminal($terminal) {
 [void][HarborUiTest]::SendMessage($terminal,0x111,[IntPtr]612,[IntPtr]::Zero)
 [void][HarborUiTest]::SendMessage($terminal,0x301,[IntPtr]::Zero,[IntPtr]::Zero)
 return Clipboard-Text
}
$oldData=$env:HARBOR_DATA_DIR
$oldClipboard=Clipboard-Text
$directory=Join-Path $env:TEMP ('harbor-recovery-'+[guid]::NewGuid())
$env:HARBOR_DATA_DIR=$directory
$p=$null
try {
 & "$BuildDirectory/windows/test-ssh.exe" --seed $Server $Port $Username $IdentityFile
 if($LASTEXITCODE -ne 0){throw 'Seed failed'}
 $p=Start-Process "$BuildDirectory/windows/harbor.exe" -PassThru
 if(!$p.WaitForInputIdle(10000)){throw 'UI timeout'}
 Wait-For { [HarborUiTest]::MainWindow() -ne [IntPtr]::Zero } 'No main window'
 $main=[HarborUiTest]::MainWindow()
 $list=[HarborUiTest]::GetDlgItem($main,300)
 [void][HarborUiTest]::SendMessage($list,0x186,[IntPtr]::Zero,[IntPtr]::Zero)
 [void][HarborUiTest]::SendMessage([HarborUiTest]::GetDlgItem($main,304),0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
 Wait-For { [HarborUiTest]::Dialog('SSH host identity') -ne [IntPtr]::Zero } 'No fingerprint confirmation'
 $dialog=[HarborUiTest]::Dialog('SSH host identity')
 [void][HarborUiTest]::SendMessage([HarborUiTest]::GetDlgItem($dialog,6),0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
 $terminal=[HarborUiTest]::Terminal()
 $status=[HarborUiTest]::GetDlgItem($terminal,620)
 Wait-For { [HarborUiTest]::Text($status) -like 'Connected*' } 'Not connected'
 # Actual network loss followed by automatic reconnect, same HWND/history.
 [HarborUiTest]::Type($terminal,'drop')
 Wait-For { [HarborUiTest]::Text($status) -like 'Disconnected*' } 'Network loss not reported'
 Wait-For { [HarborUiTest]::Text($status) -like 'Connected*' } 'Automatic reconnect did not complete'
 Start-Sleep -Milliseconds 200
 if([HarborUiTest]::Terminal() -ne $terminal -or
    ([regex]::Matches((Copy-Terminal $terminal),'HARBOR_RECOVERY_READY')).Count -lt 2) {throw 'Automatic reconnect lost history'}
 'Actual SSH disconnect, automatic reconnect and retained history: OK'
 # Stop the next backoff, then type while offline.
 [HarborUiTest]::Type($terminal,'drop')
 Wait-For { [HarborUiTest]::Text($status) -like 'Disconnected*' } 'Second disconnect not reported'
 $pause=[HarborUiTest]::GetDlgItem($terminal,623)
 [void][HarborUiTest]::SendMessage($pause,0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
 [HarborUiTest]::Type($terminal,'echo HARBOR_BUFFER_APPROVED')
 Wait-For { [HarborUiTest]::Text($status) -like '*buffered*' } 'Offline input not buffered'
 $buffered=[HarborUiTest]::Text($status)
 Start-Sleep -Milliseconds 1400
 if([HarborUiTest]::Text($status) -ne $buffered) {throw 'Stop retry did not hold state'}
 $workspace=[HarborUiTest]::GetDlgItem($main,580)
 [void][HarborUiTest]::SendMessage([HarborUiTest]::GetDlgItem($workspace,584),0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
 $send=[HarborUiTest]::GetDlgItem($terminal,621)
 Wait-For { [HarborUiTest]::IsWindowEnabled($send) } 'Buffer send action not enabled after reconnect'
 if((Copy-Terminal $terminal) -like '*HARBOR_BUFFER_APPROVED*'){throw 'Offline input was sent without confirmation'}
 [void][HarborUiTest]::PostMessage($send,0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
 Wait-For { [HarborUiTest]::Dialog('Send buffered input') -ne [IntPtr]::Zero } 'No buffer confirmation'
 $dialog=[HarborUiTest]::Dialog('Send buffered input')
 [void][HarborUiTest]::SendMessage([HarborUiTest]::GetDlgItem($dialog,7),0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
 Wait-For { [HarborUiTest]::Dialog('Send buffered input') -eq [IntPtr]::Zero } 'No did not close confirmation'
 if(![HarborUiTest]::IsWindowEnabled($send)){throw 'No consumed the buffer'}
 [void][HarborUiTest]::PostMessage($send,0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
 Wait-For { [HarborUiTest]::Dialog('Send buffered input') -ne [IntPtr]::Zero } 'Second confirmation missing'
 $dialog=[HarborUiTest]::Dialog('Send buffered input')
 [void][HarborUiTest]::SendMessage([HarborUiTest]::GetDlgItem($dialog,6),0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
 Wait-For { ![HarborUiTest]::IsWindowEnabled($send) } 'Approved buffer not consumed'
 Wait-For { (Copy-Terminal $terminal) -like '*HARBOR_BUFFER_APPROVED*' } 'Approved command did not reach remote shell'
 if([HarborUiTest]::Dialog('Input was not sent') -ne [IntPtr]::Zero){throw 'Guarded replay was rejected'}
 'Stop retry, offline typing, no implicit send, declined confirmation and approved one-time replay: OK'
 # Oversized paste is rejected atomically; Discard also resets the full flag.
 [HarborUiTest]::Type($terminal,'drop')
 Wait-For { [HarborUiTest]::Text($status) -like 'Disconnected*' } 'Third disconnect not reported'
 [void][HarborUiTest]::SendMessage($pause,0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
 Set-Clipboard -Value ('x' * 16385)
 [void][HarborUiTest]::SendMessage($terminal,0x302,[IntPtr]::Zero,[IntPtr]::Zero)
 Wait-For { [HarborUiTest]::Text($status) -like 'Buffer full*0/16384*' } 'Oversized paste was not rejected atomically'
 $discard=[HarborUiTest]::GetDlgItem($terminal,622)
 if(![HarborUiTest]::IsWindowEnabled($discard)){throw 'Full flag cannot be cleared'}
 [void][HarborUiTest]::SendMessage($discard,0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
 [HarborUiTest]::Type($terminal,'echo HARBOR_BUFFER_DISCARDED')
 if(![HarborUiTest]::IsWindowEnabled($discard)){throw 'Discard unavailable for buffered command'}
 [void][HarborUiTest]::SendMessage($discard,0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
 if([HarborUiTest]::IsWindowEnabled($discard)){throw 'Discard did not clear buffered command'}
 [void][HarborUiTest]::SendMessage([HarborUiTest]::GetDlgItem($workspace,584),0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
 Wait-For { [HarborUiTest]::Text($status) -like 'Connected*' } 'Final reconnect did not complete'
 if([HarborUiTest]::IsWindowEnabled($send)){throw 'Discarded buffer was restored'}
 if((Copy-Terminal $terminal) -like '*HARBOR_BUFFER_DISCARDED*'){throw 'Discarded input reached remote shell'}
 [HarborUiTest]::Type($terminal,'exit')
 Wait-For { [HarborUiTest]::Text($status) -like 'SSH exited*' } 'Clean exit still shows connected'
 'Oversized paste rejection, discard, buffer clearing across reconnect and clean-exit status: OK'

 Close-HarborWindow $p
 if(!$p.WaitForExit(10000)){throw ('Recovery UI close timed out pid='+$p.Id)}
 $p.Refresh()
 if($p.ExitCode -ne 0){throw ('Recovery UI close failed exit='+$p.ExitCode)}
} finally {
 if($p -and !$p.HasExited){$p.Kill();$p.WaitForExit()}
 $env:HARBOR_DATA_DIR=$oldData
 if(Test-Path $directory){Remove-Item -Recurse -Force $directory}
 if($null -ne $oldClipboard){Set-Clipboard -Value $oldClipboard}
}
