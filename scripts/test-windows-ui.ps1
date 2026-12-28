param([string]$Executable = "$PSScriptRoot/../build-win/windows/harbor.exe")
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/windows-close-helpers.ps1"
function Read-ClipboardText {
    $limit=(Get-Date).AddSeconds(3)
    do {
        try {return Get-Clipboard -Raw -ErrorAction Stop} catch {
            if((Get-Date) -ge $limit) {throw}
            Start-Sleep -Milliseconds 50
        }
    } while($true)
}
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class HarborUiTest {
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
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h,out Rect r);
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x,int y);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags,uint x,uint y,uint data,UIntPtr extra);
    [DllImport("user32.dll")] static extern IntPtr SetFocus(IntPtr h);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h,IntPtr id);
    [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] static extern bool AttachThreadInput(uint a,uint b,bool attach);
    [DllImport("user32.dll")] static extern void keybd_event(byte key,byte scan,uint flags,UIntPtr extra);
    public static void Shortcut(IntPtr main,IntPtr terminal,byte key,bool shift) {
        SetForegroundWindow(main);
        if(GetForegroundWindow()!=main) {
            // Windows can deny foreground activation by a background runner.
            // A real click supplies input ownership before injecting keys.
            Rect bounds; GetWindowRect(terminal,out bounds);
            SetCursorPos(bounds.left+8,bounds.top+80);
            mouse_event(2,0,0,0,UIntPtr.Zero);mouse_event(4,0,0,0,UIntPtr.Zero);
            for(int i=0;i<20 && GetForegroundWindow()!=main;i++) System.Threading.Thread.Sleep(50);
            if(GetForegroundWindow()!=main)throw new Exception("Fixture could not activate Harbor");
        }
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
    [DllImport("user32.dll")] static extern uint GetGuiResources(IntPtr process,uint kind);
    [DllImport("user32.dll")] static extern bool RedrawWindow(IntPtr h,IntPtr area,IntPtr region,uint flags);
    [DllImport("user32.dll",EntryPoint="RedrawWindow")] static extern bool RedrawPart(IntPtr h,ref Rect area,IntPtr region,uint flags);
    public static string CheckPaint(IntPtr terminal,IntPtr process) {
        RedrawWindow(terminal,IntPtr.Zero,IntPtr.Zero,0x101);
        uint before=GetGuiResources(process,0);
        if(before==0)throw new Exception("Cannot inspect GDI resources");
        Rect partial=new Rect {left=10,top=60,right=70,bottom=110};
        var clock=System.Diagnostics.Stopwatch.StartNew();
        for(int i=0;i<32;i++){
            if(!RedrawWindow(terminal,IntPtr.Zero,IntPtr.Zero,0x101) ||
                !RedrawPart(terminal,ref partial,IntPtr.Zero,0x101))
                throw new Exception("Terminal repaint failed");
        }
        uint after=GetGuiResources(process,0);
        if(after>before+2)throw new Exception("Terminal repaint leaked GDI objects: "+before+" -> "+after);
        return "Full/partial terminal paints preserve GDI resources: "+before+" -> "+after+"; 64 paints in "+clock.ElapsedMilliseconds+" ms";
    }
    public static IntPtr Child(IntPtr parent, int id) {
        IntPtr found=IntPtr.Zero;
        EnumChildWindows(parent, (h,p)=>{ if(GetDlgCtrlID(h)==id) found=h; return true; }, IntPtr.Zero);
        return found;
    }
}
'@
$directory = Join-Path $env:TEMP ('harbor-ui-' + [guid]::NewGuid())
$oldData = $env:HARBOR_DATA_DIR
$oldShell = $env:HARBOR_SHELL
$oldClipboard = Get-Clipboard -Raw -ErrorAction SilentlyContinue
$process = $null
try {
    New-Item -ItemType Directory $directory | Out-Null
    $env:HARBOR_DATA_DIR = $directory
    $env:HARBOR_SHELL = Join-Path $env:SystemRoot 'System32\cmd.exe'
    $process = Start-Process (Resolve-Path $Executable).Path -PassThru
    if (!$process.WaitForInputIdle(10000)) { throw 'No UI message loop' }
    $process.Refresh()
    $main = $process.MainWindowHandle
    if ($main -eq 0) { throw 'No main window' }
    $sessions = [HarborUiTest]::Child($main,101)
    if ($sessions -eq [IntPtr]::Zero) { throw 'No Sessions sidebar button' }
    [void][HarborUiTest]::SendMessage($sessions,0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
    $local = [HarborUiTest]::GetDlgItem($main,530)
    if (![HarborUiTest]::IsWindowVisible($local)) { throw 'Sidebar did not show Local terminal' }
    'Sidebar navigation: OK'

    $workspace=[HarborUiTest]::GetDlgItem($main,580)
    $tabs=[HarborUiTest]::GetDlgItem($workspace,581)
    if($workspace -eq [IntPtr]::Zero -or $tabs -eq [IntPtr]::Zero) {throw 'Workspace missing'}
    [void][HarborUiTest]::SendMessage($local,0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
    $first=[HarborUiTest]::Terminal()
    Set-Clipboard -Value ('set HARBOR_TAB=FIRST'+[char]13)
    [void][HarborUiTest]::SendMessage($first,0x302,[IntPtr]::Zero,[IntPtr]::Zero)
    [void][HarborUiTest]::SendMessage($local,0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
    $second=[HarborUiTest]::Terminal()
    if($first -eq $second -or [HarborUiTest]::IsWindowVisible($first) -or
       [HarborUiTest]::SendMessage($tabs,0x1304,[IntPtr]::Zero,[IntPtr]::Zero).ToInt64() -ne 2) {
        throw 'Two independent tabs were not created'
    }
    Set-Clipboard -Value ('set HARBOR_TAB=SECOND'+[char]13)
    [void][HarborUiTest]::SendMessage($second,0x302,[IntPtr]::Zero,[IntPtr]::Zero)
    for($tab=0;$tab -lt 2;$tab++) {
        [void][HarborUiTest]::SendMessage($tabs,0x1330,[IntPtr]$tab,[IntPtr]::Zero)
        $terminal=[HarborUiTest]::Terminal()
        $expected=if($tab -eq 0){'FIRST'}else{'SECOND'}
        $expectedWindow=if($tab -eq 0){$first}else{$second}
        if($terminal -ne $expectedWindow) {throw 'Tab selection did not change visible terminal'}
        $marker=Join-Path $directory ('tab-'+$tab+'.txt')
        Set-Clipboard -Value ('echo %HARBOR_TAB% > "'+$marker+'"'+[char]13)
        [void][HarborUiTest]::SendMessage($terminal,0x302,[IntPtr]::Zero,[IntPtr]::Zero)
        $deadline=(Get-Date).AddSeconds(10)
        while(!(Test-Path $marker) -and (Get-Date) -lt $deadline) {Start-Sleep -Milliseconds 50}
        if(!(Test-Path $marker) -or (Get-Content $marker -Raw).Trim() -ne $expected) {
            throw 'Tab shell state was not isolated'
        }
    }
    # Win32 exposes letter virtual keys as uppercase. Ordinary Ctrl+C must
    # still reach ConPTY as ETX, rather than an extended CSI-u key sequence.
    Set-Clipboard -Value 'echo CANCELLED'
    [void][HarborUiTest]::SendMessage($second,0x302,[IntPtr]::Zero,[IntPtr]::Zero)
    Start-Sleep -Milliseconds 200
    [HarborUiTest]::Shortcut($main,$second,67,$false)
    $controlMarker=Join-Path $directory 'control-key.txt'
    Set-Clipboard -Value ('echo CONTROL_RESET > "'+$controlMarker+'"'+[char]13)
    [void][HarborUiTest]::SendMessage($second,0x302,[IntPtr]::Zero,[IntPtr]::Zero)
    $deadline=(Get-Date).AddSeconds(10)
    while(!(Test-Path $controlMarker) -and (Get-Date) -lt $deadline) {Start-Sleep -Milliseconds 50}
    if(!(Test-Path $controlMarker) -or (Get-Content $controlMarker -Raw).Trim() -ne 'CONTROL_RESET') {
        throw 'Ctrl+C did not cancel the original shell input'
    }
    'Ordinary Ctrl+C cancels ConPTY input: OK'
    [HarborUiTest]::Shortcut($main,$second,9,$false)
    if([HarborUiTest]::Terminal() -ne $first) {throw 'Ctrl+Tab did not switch tabs'}
    [HarborUiTest]::Shortcut($main,$first,9,$true)
    if([HarborUiTest]::Terminal() -ne $second) {throw 'Ctrl+Shift+Tab did not switch tabs'}
    $hosts=[HarborUiTest]::Child($main,100)
    [void][HarborUiTest]::SendMessage($hosts,0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
    if([HarborUiTest]::IsWindowVisible($workspace)) {throw 'Workspace overlaps Hosts'}
    [void][HarborUiTest]::SendMessage($sessions,0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
    if([HarborUiTest]::Terminal() -ne $second) {throw 'Page navigation lost active session'}
    [void][HarborUiTest]::SendMessage($first,0x10,[IntPtr]::Zero,[IntPtr]::Zero)
    if([HarborUiTest]::Terminal() -ne $second -or
       [HarborUiTest]::SendMessage($tabs,0x1304,[IntPtr]::Zero,[IntPtr]::Zero).ToInt64() -ne 1) {
        throw 'Closing inactive tab disturbed active session'
    }
    [HarborUiTest]::Shortcut($main,$second,0x57,$false)
    Accept-HarborClose $process
    if([HarborUiTest]::SendMessage($tabs,0x1304,[IntPtr]::Zero,[IntPtr]::Zero).ToInt64() -ne 0) {
        throw 'Close-tab action did not remove terminal'
    }
    'Embedded tabs, independent shell state, keyboard tab switching/close and page retention: OK'
    for ($iteration=0; $iteration -lt 5; $iteration++) {
        [void][HarborUiTest]::SendMessage($local,0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
        $terminal = [HarborUiTest]::Terminal()
        if ($terminal -eq [IntPtr]::Zero) { throw ('No terminal window iteration='+$iteration+' exited='+$process.HasExited+' code='+$process.ExitCode+' tabs='+[HarborUiTest]::SendMessage($tabs,0x1304,[IntPtr]::Zero,[IntPtr]::Zero)) }
        if ($iteration -eq 0) {
            # Unicode path verifies UTF-16 clipboard -> UTF-8 -> ConPTY.
            $marker = Join-Path $directory ('paste-'+[char]0x4e2d+[char]0x6587+'.txt')
            Set-Clipboard -Value ('echo HARBOR_UI_OK > "'+$marker+'"'+[char]13+'echo HARBOR_UI_VISIBLE '+[char]0x4e2d+[char]0x6587+[char]13)
            [void][HarborUiTest]::SendMessage($terminal,0x302,[IntPtr]::Zero,[IntPtr]::Zero)
            $deadline = (Get-Date).AddSeconds(10)
            while (!(Test-Path $marker) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 100 }
            if (!(Test-Path $marker) -or (Get-Content $marker -Raw).Trim() -ne 'HARBOR_UI_OK') {
                throw 'Clipboard command did not execute with the Unicode path'
            }
            'Unicode clipboard paste and actual shell execution: OK'
            $deadline=(Get-Date).AddSeconds(5)
            do {
                Set-Clipboard -Value 'CLIPBOARD_COPY_SENTINEL'
                [void][HarborUiTest]::SendMessage($terminal,0x111,[IntPtr]612,[IntPtr]::Zero)
                [void][HarborUiTest]::SendMessage($terminal,0x301,[IntPtr]::Zero,[IntPtr]::Zero)
                $copied=Read-ClipboardText
                if($copied -like '*HARBOR_UI_VISIBLE*') {break}
                Start-Sleep -Milliseconds 100
            } while((Get-Date) -lt $deadline)
            if($copied -notlike '*HARBOR_UI_VISIBLE*') {throw ('Select-all copy missed actual terminal contents: '+$copied)}
            Set-Clipboard -Value 'DRAG_COPY_SENTINEL'
            [HarborUiTest]::SelectScreen($terminal)
            [void][HarborUiTest]::SendMessage($terminal,0x301,[IntPtr]::Zero,[IntPtr]::Zero)
            if((Read-ClipboardText) -notlike '*HARBOR_UI_VISIBLE*') {throw 'Mouse selection did not copy visible output'}
            # Search includes scrollback and preserves Unicode characters.
            [HarborUiTest]::Shortcut($main,$terminal,0x46,$true)
            $query=[HarborUiTest]::GetDlgItem($terminal,614)
            if(![HarborUiTest]::IsWindowVisible($query)) {throw ('Keyboard Find did not open: terminal='+$terminal+' query='+$query+' active='+[HarborUiTest]::Terminal()+' exited='+$process.HasExited)}
            [void][HarborUiTest]::SetText($query,0xC,[IntPtr]::Zero,([char]0x4e2d).ToString()+[char]0x6587)
            $count=[HarborUiTest]::Text([HarborUiTest]::GetDlgItem($terminal,618))
            if($count -eq '0 / 0') {throw 'Unicode history search did not find the pasted path'}
            [void][HarborUiTest]::SetText($query,0xC,[IntPtr]::Zero,'HARBOR_UI_VISIBLE')
            $counter=[HarborUiTest]::GetDlgItem($terminal,618)
            $firstCount=[HarborUiTest]::Text($counter)
            if($firstCount -notmatch '^1 / ([2-9]|[1-9][0-9]+)$') {throw ('Expected multiple matches: '+$firstCount)}
            [HarborUiTest]::CheckPaint($terminal,$process.Handle)
            [void][HarborUiTest]::SendMessage($terminal,0x111,[IntPtr]616,[IntPtr]::Zero)
            if([HarborUiTest]::Text($counter) -notlike '2 / *') {throw 'Find Next did not advance'}
            [void][HarborUiTest]::SendMessage($terminal,0x111,[IntPtr]615,[IntPtr]::Zero)
            if([HarborUiTest]::Text($counter) -ne $firstCount) {throw 'Find Previous did not return'}
            [void][HarborUiTest]::SetText($query,0xC,[IntPtr]::Zero,'no-such-terminal-query-7bd31')
            if([HarborUiTest]::Text([HarborUiTest]::GetDlgItem($terminal,618)) -ne '0 / 0') {
                throw 'Search did not clear stale matches'
            }
            [void][HarborUiTest]::SendMessage($query,0x100,[IntPtr]27,[IntPtr]::Zero)
            if([HarborUiTest]::IsWindowVisible($query)) {throw 'Escape did not close Find'}
            # Search and copy must also work after shell exit.
            Set-Clipboard -Value ('exit'+[char]13)
            [void][HarborUiTest]::SendMessage($terminal,0x302,[IntPtr]::Zero,[IntPtr]::Zero)
            $deadline=(Get-Date).AddSeconds(5)
            while([HarborUiTest]::Text($terminal) -notlike '*exited*' -and (Get-Date) -lt $deadline) {
                Start-Sleep -Milliseconds 50
            }
            if([HarborUiTest]::Text($terminal) -notlike '*exited*') {
                [void][HarborUiTest]::SendMessage($terminal,0x111,[IntPtr]612,[IntPtr]::Zero)
                [void][HarborUiTest]::SendMessage($terminal,0x301,[IntPtr]::Zero,[IntPtr]::Zero)
                throw ('Local shell did not exit: '+(Read-ClipboardText))
            }
            [HarborUiTest]::Shortcut($main,$terminal,0x43,$true)
            $limit=(Get-Date).AddSeconds(3)
            do {
                $copied=Read-ClipboardText
                if($copied -like '*HARBOR_UI_VISIBLE*') {break}
                Start-Sleep -Milliseconds 50
            } while((Get-Date) -lt $limit)
            if($copied -notlike '*HARBOR_UI_VISIBLE*') {throw ('Keyboard Copy failed after shell exit: '+$copied)}
            'Terminal selection copy, Unicode search, no-match reset, Escape and copy after exit: OK'

            [void][HarborUiTest]::SendMessage($terminal,0x20A,[IntPtr](120 -shl 16),[IntPtr]::Zero)
        }
        if ($iteration -eq 4) {
            Close-HarborWindow $process
        } else {
            [void][HarborUiTest]::SendMessage($terminal,0x10,[IntPtr]::Zero,[IntPtr]::Zero)
        }
    }
    if (!$process.WaitForExit(10000)) { throw 'Owner close did not exit' }
    if ($process.ExitCode -ne 0) { throw "Application exit: $($process.ExitCode)" }
    'Terminal reopen x4 and owner destruction: OK'
} finally {
    if ($process -and !$process.HasExited) { $process.Kill(); $process.WaitForExit() }
    $env:HARBOR_DATA_DIR = $oldData
    $env:HARBOR_SHELL = $oldShell
    if ($null -ne $oldClipboard) { Set-Clipboard -Value $oldClipboard } else { [HarborUiTest]::ClearClipboard() }
    if (Test-Path $directory) { Remove-Item -Recurse -Force $directory }
}
