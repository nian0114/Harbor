param(
    [Parameter(Mandatory=$true)][string]$Server,
    [int]$Port=2222,
    [Parameter(Mandatory=$true)][string]$Username,
    [Parameter(Mandatory=$true)][string]$IdentityFile,
    [string]$Executable="$PSScriptRoot/../build-win/windows/harbor.exe",
    [string]$SeedExecutable="$PSScriptRoot/../build-win/windows/test-ssh.exe"
)
# Dedicated SSH fixture must stay connected after authentication.
. "$PSScriptRoot/test-windows-sftp.ps1" -HelpersOnly -Server $Server -Port $Port -Username $Username -IdentityFile $IdentityFile -RemoteDirectory /tmp/unused -Executable $Executable -SeedExecutable $SeedExecutable
Add-Type @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class HarborPaletteTest {
    [StructLayout(LayoutKind.Sequential)] struct Rect {public int left,top,right,bottom;}
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h,out Rect rect);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h,out uint pid);
    [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h,uint m,IntPtr w,IntPtr l);
    [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] static extern bool AttachThreadInput(uint a,uint b,bool attach);
    [DllImport("user32.dll")] static extern IntPtr SetFocus(IntPtr h);
    [StructLayout(LayoutKind.Sequential)] struct Gui {
        public uint size,flags; public IntPtr active,focus,capture,menu,move,caret;
        public int left,top,right,bottom;
    }
    [DllImport("user32.dll")] static extern bool GetGUIThreadInfo(uint id,ref Gui gui);
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x,int y);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags,uint x,uint y,uint data,UIntPtr extra);
    [DllImport("user32.dll",CharSet=CharSet.Unicode,EntryPoint="SendMessageW")]
    static extern IntPtr ReadText(IntPtr h,uint m,IntPtr w,StringBuilder b);
    [DllImport("user32.dll")] static extern bool OpenClipboard(IntPtr h);
    [DllImport("user32.dll")] static extern bool EmptyClipboard();
    [DllImport("user32.dll")] static extern bool CloseClipboard();
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    public static void Activate(IntPtr window) {
        SetForegroundWindow(window);
        if(GetForegroundWindow()==window) return;
        // Background runners may be denied SetForegroundWindow. Clicking the
        // caption activates the app without changing the query's selection.
        ClickAt(window,200,12);
        for(int i=0;i<20 && GetForegroundWindow()!=window;i++) System.Threading.Thread.Sleep(50);
        if(GetForegroundWindow()!=window) throw new Exception("Fixture could not activate Harbor");
    }
    public static void ClearClipboard() {if(OpenClipboard(IntPtr.Zero)){EmptyClipboard();CloseClipboard();}}
    public static IntPtr Focus(IntPtr window) {
        uint pid; uint thread=GetWindowThreadProcessId(window,out pid);
        Gui gui=new Gui {size=(uint)Marshal.SizeOf(typeof(Gui))};
        if(!GetGUIThreadInfo(thread,ref gui)) throw new Exception("Cannot read focus");
        return gui.focus;
    }
    public static void FocusControl(IntPtr window) {
        uint pid; uint thread=GetWindowThreadProcessId(window,out pid), current=GetCurrentThreadId();
        if(!AttachThreadInput(current,thread,true)) throw new Exception("Cannot attach fixture input");
        try {SetFocus(window);} finally {AttachThreadInput(current,thread,false);}
    }
    public static string Row(IntPtr list,int row) {
        int n=SendMessage(list,0x18A,(IntPtr)row,IntPtr.Zero).ToInt32();
        if(n<0 || n>65536) throw new Exception("Invalid palette row");
        var text=new StringBuilder(n+1);ReadText(list,0x189,(IntPtr)row,text);return text.ToString();
    }
    public static void ClickAt(IntPtr window,int x,int y) {
        Rect rect;GetWindowRect(window,out rect);
        SetCursorPos(rect.left+x,rect.top+y);mouse_event(2,0,0,0,UIntPtr.Zero);mouse_event(4,0,0,0,UIntPtr.Zero);
    }
}
'@
function Palette([string]$Query='') {
    [HarborPaletteTest]::Activate($main)
    [System.Windows.Forms.SendKeys]::SendWait('^k')
    $script:palette=Dialog 'Command palette'
    $script:search=Item $palette 900; $script:results=Item $palette 901
    $null=Wait-For {[HarborPaletteTest]::Focus($palette) -eq $search} 'Palette did not focus its query'
    Set-Text $search $Query
    $null=Wait-For {[HarborSftpTest]::IsWindow($palette)} 'Palette disappeared while filtering'
}
function Result-Count {[HarborSftpTest]::SendMessage($results,0x18B,[IntPtr]::Zero,[IntPtr]::Zero).ToInt32()}
function Result-Selection {[HarborSftpTest]::SendMessage($results,0x188,[IntPtr]::Zero,[IntPtr]::Zero).ToInt32()}
function Scope-Results {
    for($i=0;$i -lt (Result-Count);$i++) {
        $text=[HarborPaletteTest]::Row($results,$i)
        if($text -like 'Palette scope-*') {$text}
    }
}
function Close-Palette {
    [System.Windows.Forms.SendKeys]::SendWait('{ESC}')
    $null=Wait-For {![HarborSftpTest]::IsWindow($palette)} 'Escape did not close palette'
}
function Execute-Palette {
    [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
    $null=Wait-For {![HarborSftpTest]::IsWindow($palette) -or [HarborSftpTest]::Class($palette) -ne 'HarborCommandPalette'} 'Result did not execute'
}
function Terminal {
    Wait-For {$h=[HarborSftpTest]::Descendant($main,'HarborWin32Terminal',$true);if($h -ne [IntPtr]::Zero){$h}} 'No terminal'
}
function Paste([IntPtr]$Terminal,[string]$Value) {
    Set-Clipboard -Value $Value
    [void][HarborSftpTest]::SendMessage($Terminal,0x302,[IntPtr]::Zero,[IntPtr]::Zero)
}
function Dismiss([IntPtr]$Dialog,[int]$Button) {
    Click (Item $Dialog $Button)
    $null=Wait-For {![HarborSftpTest]::IsWindow($Dialog)} 'Dialog did not close'
}

$root=Join-Path $env:TEMP ('harbor-palette-'+[guid]::NewGuid())
$oldData=$env:HARBOR_DATA_DIR; $oldShell=$env:HARBOR_SHELL
$oldClipboard=Get-Clipboard -Raw -ErrorAction SilentlyContinue
$process=$null; $success=$false
try {
    New-Item -ItemType Directory $root | Out-Null
    $env:HARBOR_DATA_DIR=Join-Path $root 'vault'
    $env:HARBOR_SHELL=Join-Path $env:SystemRoot 'System32/cmd.exe'
    $marker=Join-Path $root 'snippet.txt'
    & $SeedExecutable --seed-palette $Server $Port $Username $IdentityFile $marker
    if($LASTEXITCODE) {throw "Palette seed failed: $LASTEXITCODE"}
    $process=Start-Process (Resolve-Path $Executable).Path -PassThru
    if(!$process.WaitForInputIdle(10000)) {throw 'No UI message loop'}
    $process.Refresh(); $main=$process.MainWindowHandle
    $quick=Item $main 200

    foreach($page in 0..8) {
        [void][HarborSftpTest]::SendMessage($main,0x111,[IntPtr](100+$page),[IntPtr]::Zero)
        [HarborPaletteTest]::Activate($main)
        [HarborPaletteTest]::FocusControl($quick)
        Set-Text $quick 'original query'
        [void][HarborSftpTest]::SendMessage($quick,0xB1,[IntPtr]2,[IntPtr]8)
        Palette
        if((Result-Count) -ne 9) {throw "Palette initial count $(Result-Count), root $palette ($([HarborSftpTest]::Class($palette))), input $search text '$([HarborSftpTest]::Text($search))', list $results ($([HarborSftpTest]::Class($results)))"}
        [System.Windows.Forms.SendKeys]::SendWait('{UP}')
        if((Result-Selection) -ne 8) {throw 'Up did not wrap to last result'}
        [System.Windows.Forms.SendKeys]::SendWait('{DOWN}')
        if((Result-Selection) -ne 0) {throw 'Down did not wrap to first result'}
        Close-Palette
        if([HarborPaletteTest]::Focus($main) -ne $quick) {throw 'Escape did not restore prior focus'}
        $selection=[HarborSftpTest]::SendMessage($quick,0xB0,[IntPtr]::Zero,[IntPtr]::Zero).ToInt32()
        if(($selection -band 65535) -ne 2 -or ($selection -shr 16) -ne 8 -or [HarborSftpTest]::Text($quick) -ne 'original query') {throw "Palette restored selection $selection, text '$([HarborSftpTest]::Text($quick))'"}
    }
    Set-Text $quick ''
    Palette
    [System.Windows.Forms.SendKeys]::SendWait('^k')
    $null=Wait-For {![HarborSftpTest]::IsWindow($palette)} 'Ctrl-K did not toggle closed'
    Palette 'no-such-result-829173'
    if((Result-Count) -ne 0 -or ![HarborSftpTest]::IsWindowVisible((Item $palette 902))) {throw 'Missing empty state'}
    [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
    if(![HarborSftpTest]::IsWindow($palette)) {throw 'Empty result executed a command'}
    Close-Palette
    Palette 'wsshf'
    if((Result-Count) -ne 1 -or [HarborPaletteTest]::Row($results,0) -notlike 'Windows SSH fixture*') {throw 'Fuzzy host search failed'}
    Set-Text $search 'palette-keyword'
    if((Result-Count) -ne 9) {throw 'Host keyword search failed'}
    $unicode=([string][char]0x4e2d+[char]0x6587)
    Set-Text $search $unicode
    if((Result-Count) -ne 0) {throw 'Snippet offered without a terminal'}
    Close-Palette
    Write-Output 'Ctrl-K on every page, focus/selection restoration, nine results, wrap navigation, empty state and fuzzy/keyword search passed.'

    Palette 'Local terminal'; Execute-Palette
    $local=Terminal
    $ready=Join-Path $root 'ready.txt'
    Paste $local ('echo READY>"'+$ready+'"'+[char]13)
    $null=Wait-For {Test-Path $ready} 'Local command did not start ConPTY'
    Start-Sleep -Milliseconds 300
    Palette 'scope-'
    $scopes=@(Scope-Results)
    if($scopes.Count -ne 1 -or $scopes[0] -notlike 'Palette scope-global*') {throw "Local snippet scope filter failed: $scopes"}
    Close-Palette
    Palette $unicode
    if((Result-Count) -ne 1) {throw 'Unicode snippet title was not found'}
    Execute-Palette
    $d=Dialog 'Send snippet'
    if((Item $d 1002) -eq [IntPtr]::Zero) {throw 'Snippet did not use guarded preview'}
    Dismiss $d 2
    if(Test-Path $marker) {throw 'Cancelled snippet ran'}
    Palette $unicode; Execute-Palette
    $d=Dialog 'Send snippet'; Dismiss $d 1
    Start-Sleep -Milliseconds 300
    if(Test-Path $marker) {throw 'Paste-only snippet appended Enter'}
    [HarborPaletteTest]::Activate($main)
    [HarborPaletteTest]::ClickAt($local,80,140)
    [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
    $null=Wait-For {Test-Path $marker} 'Palette snippet did not reach original ConPTY'
    if((Get-Content $marker).Count -ne 1 -or (Get-Content $marker -Raw).Trim() -ne 'PALETTE') {throw 'Snippet executed more than once or changed bytes'}
    Write-Output 'Local command, scoped/Unicode snippet lookup, preview cancellation and paste-only ConPTY delivery passed.'

    # Mouse release must still refer to the pressed result and generation.
    Palette 'Appearance'
    [void][HarborSftpTest]::SendMessage($results,0x201,[IntPtr]1,[IntPtr](12 -bor (12 -shl 16)))
    [void][HarborSftpTest]::SendMessage($results,0x202,[IntPtr]::Zero,[IntPtr](12 -bor (500 -shl 16)))
    if(![HarborSftpTest]::IsWindow($palette)) {throw 'Dragging out activated a result'}
    [void][HarborSftpTest]::SendMessage($results,0x201,[IntPtr]1,[IntPtr](12 -bor (12 -shl 16)))
    Set-Text $search 'Local terminal'
    [void][HarborSftpTest]::SendMessage($results,0x202,[IntPtr]::Zero,[IntPtr](12 -bor (12 -shl 16)))
    if(![HarborSftpTest]::IsWindow($palette)) {throw 'Old mouse press activated a rebuilt result'}
    $r=New-Object HarborSftpTest+Rect
    [void][HarborSftpTest]::GetWindowRect($results,[ref]$r)
    [HarborPaletteTest]::ClickAt($results,($r.right-$r.left-24),22)
    $null=Wait-For {![HarborSftpTest]::IsWindow($palette)} 'Subtitle click did not activate result'
    $second=Wait-For {
        $h=[HarborSftpTest]::Descendant($main,'HarborWin32Terminal',$true)
        if($h -ne [IntPtr]::Zero -and $h -ne $local) {$h}
    } 'Mouse command did not open another terminal'
    $ready2=Join-Path $root 'ready2.txt'
    Paste $second ('echo READY>"'+$ready2+'"'+[char]13)
    $null=Wait-For {Test-Path $ready2} 'Second terminal not ready'
    Start-Sleep -Milliseconds 300
    Palette $unicode
    $workspace=[HarborSftpTest]::Descendant($main,'HarborWorkspace',$false)
    if($workspace -eq [IntPtr]::Zero) {$workspace=[HarborSftpTest]::Descendant($main,'HarborWin32Workspace',$false)}
    $tabs=Item $workspace 581
    if($tabs -eq [IntPtr]::Zero) {throw 'Workspace tabs missing'}
    [void][HarborSftpTest]::SendMessage($tabs,0x1330,[IntPtr]::Zero,[IntPtr]::Zero)
    Execute-Palette
    $d=Dialog 'Command palette'
    if(![HarborSftpTest]::HasText($d,'The original terminal is no longer available')) {throw 'Unexpected changed-terminal response'}
    $button=if((Item $d 1) -ne [IntPtr]::Zero){1}else{2}
    Dismiss $d $button
    if((Get-Content $marker).Count -ne 1) {throw 'Changed terminal received a palette snippet'}
    Write-Output 'Mouse release identity, drag-out cancellation, rebuilt results and changed-terminal refusal passed.'

    Palette 'Palette host 00'
    if((Result-Count) -ne 1) {throw 'Stale-record fixture missing'}
    & $SeedExecutable --delete-palette-host 'Palette host 00'
    if($LASTEXITCODE) {throw 'Concurrent fixture deletion failed'}
    Execute-Palette
    $d=Dialog 'Command palette'
    if(![HarborSftpTest]::HasText($d,'This result changed or was deleted')) {throw 'Unexpected stale-record response'}
    $button=if((Item $d 1) -ne [IntPtr]::Zero){1}else{2}
    Dismiss $d $button
    Palette 'Palette host 00'
    if((Result-Count) -ne 0) {throw 'Deleted host remained in results'}
    Close-Palette
    Write-Output 'Concurrent Vault deletion invalidated the selected result before execution.'

    Palette 'wsshf'; Execute-Palette
    $d=Dialog 'SSH host identity'; Dismiss $d 6
    $ssh=Terminal
    $null=Wait-For {[HarborSftpTest]::Text((Item $ssh 620)) -like 'Connected*'} 'Palette host did not connect via real SSH'
    Start-Sleep -Milliseconds 500
    Palette 'scope-'
    $scopes=@(Scope-Results)
    if($scopes.Count -ne 3) {throw "Real SSH host/group/global scope matching failed: $scopes"}
    foreach($text in $scopes) {if($text -like '*scope-other*') {throw 'Foreign-host snippet leaked into results'}}
    Close-Palette

    Palette 'Export connection logs CSV'; Execute-Palette
    $save=Wait-For {$h=[HarborSftpTest]::GetForegroundWindow();if([HarborSftpTest]::Class($h) -eq '#32770'){$h}} 'CSV command did not open the save dialog'
    [System.Windows.Forms.SendKeys]::SendWait('{ESC}')
    $null=Wait-For {![HarborSftpTest]::IsWindow($save)} 'Export cancellation did not close'
    Palette 'Open SFTP'; Execute-Palette
    $tab=Wait-For {$h=[HarborSftpTest]::Descendant($main,'HarborSftpTab',$true);if($h -ne [IntPtr]::Zero){$h}} 'SFTP palette command did not open a tab'
    Palette $unicode
    if((Result-Count) -ne 0) {throw 'Snippet offered for a nonterminal SFTP tab'}
    Close-Palette
    [void][HarborSftpTest]::PostMessage($tab,0x10,[IntPtr]::Zero,[IntPtr]::Zero)
    $null=Wait-For {![HarborSftpTest]::IsWindow($tab)} 'SFTP close failed'
    Write-Output 'Real SSH host activation, host/group scopes, CSV export entry and nonterminal SFTP command passed.'

    $bounds=New-Object HarborSftpTest+Rect
    [void][HarborSftpTest]::GetWindowRect($main,[ref]$bounds)
    [void][HarborSftpTest]::SetWindowPos($main,[IntPtr]::Zero,50,50,640,420,0x14)
    # Windows applies the main shell's existing minimum tracking dimensions.
    # Compare the actual pre-open size, not the requested size.
    $beforeOpen=New-Object HarborSftpTest+Rect
    [void][HarborSftpTest]::GetWindowRect($main,[ref]$beforeOpen)
    Palette 'Palette host'
    $small=New-Object HarborSftpTest+Rect
    [void][HarborSftpTest]::GetWindowRect($main,[ref]$small)
    if(($small.right-$small.left) -ne ($beforeOpen.right-$beforeOpen.left) -or ($small.bottom-$small.top) -ne ($beforeOpen.bottom-$beforeOpen.top)) {throw 'Palette resized the owner'}
    [System.Windows.Forms.SendKeys]::SendWait('{UP}')
    if((Result-Selection) -ne 8 -or [HarborSftpTest]::SendMessage($results,0x18E,[IntPtr]::Zero,[IntPtr]::Zero).ToInt32() -le 0) {throw 'Short palette did not scroll to the last result'}
    Close-Palette
    [void][HarborSftpTest]::SetWindowPos($main,[IntPtr]::Zero,$bounds.left,$bounds.top,($bounds.right-$bounds.left),($bounds.bottom-$bounds.top),0x14)
    Close-HarborWindow $process
    if(!$process.WaitForExit(15000) -or $process.ExitCode -ne 0) {throw 'Owner close failed'}
    $success=$true
    Write-Output ('Native shell minimum '+($small.right-$small.left)+' x '+($small.bottom-$small.top)+': palette preserved the owner and scrolled to the last result.')
    Write-Output 'Windows command palette: keyboard/mouse navigation, fuzzy search, scoped snippets, real SSH/ConPTY, focus restoration and bounded scrolling: OK'
} finally {
    if($process -and !$process.HasExited) {$process.Kill();$process.WaitForExit()}
    $env:HARBOR_DATA_DIR=$oldData; $env:HARBOR_SHELL=$oldShell
    if($null -ne $oldClipboard) {Set-Clipboard -Value $oldClipboard} else {[HarborPaletteTest]::ClearClipboard()}
    if($success) {Remove-Item -Recurse -Force $root}
    else {Write-Output "Failure artifacts: $root"}
}
