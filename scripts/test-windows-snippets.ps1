param([string]$Executable = "$PSScriptRoot/../build-win/windows/harbor.exe")
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/windows-close-helpers.ps1"
Add-Type @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class HarborSnippetTest {
    public delegate bool Visit(IntPtr h, IntPtr data);
    [DllImport("user32.dll")] public static extern bool EnumWindows(Visit visit,IntPtr data);
    [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr h,Visit visit,IntPtr data);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h,out uint pid);
    [DllImport("user32.dll")] public static extern IntPtr GetDlgItem(IntPtr h,int id);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h,uint msg,IntPtr w,IntPtr l);
    [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h,uint msg,IntPtr w,IntPtr l);
    [DllImport("user32.dll",CharSet=CharSet.Unicode,EntryPoint="SendMessageW")]
    public static extern IntPtr SendText(IntPtr h,uint msg,IntPtr w,string text);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h,StringBuilder b,int n);
    [DllImport("user32.dll",CharSet=CharSet.Unicode,EntryPoint="SendMessageW")]
    static extern IntPtr ReadText(IntPtr h,uint msg,IntPtr w,StringBuilder b);
    [DllImport("user32.dll")] static extern bool OpenClipboard(IntPtr owner);
    [DllImport("user32.dll")] static extern bool EmptyClipboard();
    [DllImport("user32.dll")] static extern bool CloseClipboard();
    public static void ClearClipboard() {
        if(OpenClipboard(IntPtr.Zero)) {try {EmptyClipboard();} finally {CloseClipboard();}}
    }
    public static IntPtr Child(IntPtr parent,int id) {
        IntPtr result=IntPtr.Zero;
        EnumChildWindows(parent,(h,p)=>{if(GetDlgCtrlID(h)==id) result=h; return true;},IntPtr.Zero);
        return result;
    }
    public static bool HasText(IntPtr parent,string expected) {
        bool found=false;
        EnumChildWindows(parent,(h,p)=>{if(Text(h)==expected) found=true; return true;},IntPtr.Zero);
        return found;
    }
    [DllImport("user32.dll")] static extern int GetDlgCtrlID(IntPtr h);
    public static string Text(IntPtr h) {
        int n=SendMessage(h,0xE,IntPtr.Zero,IntPtr.Zero).ToInt32()+1;
        var b=new StringBuilder(n); ReadText(h,0xD,(IntPtr)n,b); return b.ToString();
    }
    public static IntPtr Dialog(uint pid,string title) {
        IntPtr result=IntPtr.Zero;
        EnumWindows((h,p)=>{
            uint actual; GetWindowThreadProcessId(h,out actual);
            if(actual==pid && Text(h)==title && IsWindowVisible(h)) result=h;
            return true;
        },IntPtr.Zero);
        return result;
    }
    public static IntPtr Terminal(IntPtr main) {
        IntPtr result=IntPtr.Zero;
        EnumChildWindows(main,(h,p)=>{
            var b=new StringBuilder(64); GetClassName(h,b,64);
            if(b.ToString()=="HarborWin32Terminal" && IsWindowVisible(h)) result=h;
            return true;
        },IntPtr.Zero);
        return result;
    }
}
'@
function Wait-For([scriptblock]$Check,[string]$Failure) {
    $deadline=(Get-Date).AddSeconds(10)
    do {
        $value=& $Check
        if($value) {return $value}
        Start-Sleep -Milliseconds 50
    } while((Get-Date) -lt $deadline)
    throw $Failure
}
function Click([IntPtr]$Window) {
    if($Window -eq [IntPtr]::Zero -or ![HarborSnippetTest]::PostMessage($Window,0xF5,[IntPtr]::Zero,[IntPtr]::Zero)) {
        throw 'Could not activate control'
    }
}
function Set-Text([IntPtr]$Window,[string]$Text) {
    [void][HarborSnippetTest]::SendText($Window,0xC,[IntPtr]::Zero,$Text)
}
function Dialog([string]$Title) {
    Wait-For {
        $d=[HarborSnippetTest]::Dialog($process.Id,$Title)
        $readyId=if($Title -eq 'New snippet'){711}else{1}
        if($d -ne [IntPtr]::Zero -and [HarborSnippetTest]::GetDlgItem($d,$readyId) -ne [IntPtr]::Zero) {$d}
    } "Missing dialog: $Title"
}
function Close-Dialog([IntPtr]$Window,[int]$Choice) {
    Click ([HarborSnippetTest]::GetDlgItem($Window,$Choice))
    $null=Wait-For { ![HarborSnippetTest]::IsWindow($Window) } 'Dialog did not close'
}
function Paste([IntPtr]$Terminal,[string]$Text) {
    Set-Clipboard -Value $Text
    [void][HarborSnippetTest]::SendMessage($Terminal,0x302,[IntPtr]::Zero,[IntPtr]::Zero)
}
function Snippets {
    [void][HarborSnippetTest]::SendMessage([HarborSnippetTest]::Child($main,104),0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
    $null=Wait-For { [HarborSnippetTest]::IsWindowVisible([HarborSnippetTest]::GetDlgItem($main,550)) } 'Snippet page missing'
}
function New-Snippet([string]$Title,[string]$Body,[bool]$Run) {
    Snippets
    Click ([HarborSnippetTest]::GetDlgItem($main,551))
    $form=Dialog 'New snippet'
    Set-Text ([HarborSnippetTest]::GetDlgItem($form,700)) $Title
    Set-Text ([HarborSnippetTest]::GetDlgItem($form,701)) $Body
    [void][HarborSnippetTest]::SendMessage([HarborSnippetTest]::GetDlgItem($form,702),0xF1,[IntPtr]([int]$Run),[IntPtr]::Zero)
    Close-Dialog $form 711
}
function Start-Snippet([string]$Title) {
    Snippets
    $index=[HarborSnippetTest]::SendText([HarborSnippetTest]::GetDlgItem($main,550),0x18C,[IntPtr](-1),$Title).ToInt32()
    if($index -lt 0) {throw "Missing saved snippet: $Title"}
    Click ([HarborSnippetTest]::GetDlgItem($main,554))
}
function Variable([string]$Expected,[string]$Value) {
    $dialog=Dialog 'Snippet variable'
    $edit=[HarborSnippetTest]::GetDlgItem($dialog,1001)
    if([HarborSnippetTest]::Text($edit) -ne $Expected) {throw 'Variable default was not preserved'}
    Set-Text $edit $Value
    # Consecutive native dialogs may reuse HWNDs; wait for disappearance OR the next label.
    $label=[HarborSnippetTest]::Text([HarborSnippetTest]::GetDlgItem($dialog,1000))
    [void][HarborSnippetTest]::PostMessage($dialog,0x111,[IntPtr]1,[IntPtr]::Zero)
    $null=Wait-For {
        ![HarborSnippetTest]::IsWindow($dialog) -or
        [HarborSnippetTest]::Text($dialog) -ne 'Snippet variable' -or
        [HarborSnippetTest]::Text([HarborSnippetTest]::GetDlgItem($dialog,1000)) -ne $label
    } 'Variable dialog did not advance'
}
function Preview([bool]$Run) {
    $dialog=Dialog 'Send snippet'
    if([HarborSnippetTest]::GetDlgItem($dialog,1002) -eq [IntPtr]::Zero) {throw 'Expected command preview, received a rejection'}
    $expected=if($Run){'Paste and run'}else{'Paste'}
    if([HarborSnippetTest]::Text([HarborSnippetTest]::GetDlgItem($dialog,1)) -ne $expected) {
        throw 'Saved append-Enter policy was not respected'
    }
    return $dialog
}
$directory=Join-Path $env:TEMP ('harbor-snippets-'+[guid]::NewGuid())
$oldData=$env:HARBOR_DATA_DIR
$oldShell=$env:HARBOR_SHELL
$oldClipboard=Get-Clipboard -Raw -ErrorAction SilentlyContinue
$process=$null
try {
    New-Item -ItemType Directory $directory | Out-Null
    $env:HARBOR_DATA_DIR=$directory
    $env:HARBOR_SHELL=Join-Path $env:SystemRoot 'System32\cmd.exe'
    $process=Start-Process (Resolve-Path $Executable).Path -PassThru
    if(!$process.WaitForInputIdle(10000)) {throw 'No UI message loop'}
    $process.Refresh(); $main=$process.MainWindowHandle
    if($main -eq [IntPtr]::Zero) {throw 'No main window'}
    [void][HarborSnippetTest]::SendMessage([HarborSnippetTest]::Child($main,101),0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
    Click ([HarborSnippetTest]::GetDlgItem($main,530))
    $terminal=Wait-For { $t=[HarborSnippetTest]::Terminal($main); if($t -ne [IntPtr]::Zero) {$t} } 'No local terminal'
    $ready=Join-Path $directory 'ready.txt'
    Paste $terminal ("echo READY > `"$ready`""+[char]13)
    $null=Wait-For { Test-Path $ready } 'Local terminal did not execute command'
    Start-Sleep -Milliseconds 300

    $marker=Join-Path $directory ('snippet-'+[char]0x4e2d+'.txt')
    New-Snippet 'Paste only fixture' 'echo PASTE_ONLY > "{{path}}"' $false
    Start-Snippet 'Paste only fixture'
    Variable '' $marker
    $preview=Preview $false
    Close-Dialog $preview 2
    if(Test-Path $marker) {throw 'Cancelled preview executed command'}
    Start-Snippet 'Paste only fixture'
    Variable '' $marker
    $preview=Preview $false
    Close-Dialog $preview 1
    Start-Sleep -Milliseconds 300
    if([HarborSnippetTest]::Terminal($main) -ne $terminal) {throw 'Send did not reveal the original terminal'}
    if(Test-Path $marker) {throw 'Paste-only snippet appended Enter'}
    [void][HarborSnippetTest]::SendMessage($terminal,0x100,[IntPtr]13,[IntPtr]::Zero)
    $null=Wait-For { Test-Path $marker } 'Pasted snippet did not reach ConPTY'
    if((Get-Content $marker -Raw).Trim() -ne 'PASTE_ONLY') {throw 'Unicode path or command changed'}
    Start-Sleep -Milliseconds 300

    $runMarker=Join-Path $directory 'run.txt'
    New-Snippet 'Run fixture' ('echo {{text=RUN}}{{empty=}}-{{text}} >> "'+$runMarker+'"') $true
    Start-Snippet 'Run fixture'
    Variable 'RUN' 'VALUE'
    Variable '' ''
    $preview=Preview $true
    $body=[HarborSnippetTest]::Text([HarborSnippetTest]::GetDlgItem($preview,1002))
    if($body -notlike 'echo VALUE-VALUE*') {throw 'Repeated or empty variable was not rendered correctly'}
    Close-Dialog $preview 1
    $null=Wait-For { Test-Path $runMarker } 'Run snippet did not execute'
    if((Get-Content $runMarker -Raw).Trim() -ne 'VALUE-VALUE') {throw 'Snippet sent wrong text or executed more than once'}
    Start-Sleep -Milliseconds 300

    # Changing the original terminal input while confirmation is open invalidates it.
    $staleMarker=Join-Path $directory 'must-not-execute.txt'
    New-Snippet 'Stale fixture' ('echo STALE > "'+$staleMarker+'"') $true
    Start-Snippet 'Stale fixture'
    $preview=Preview $true
    Paste $terminal ('echo INPUT_CHANGED'+[char]13)
    [void][HarborSnippetTest]::PostMessage($preview,0x111,[IntPtr]1,[IntPtr]::Zero)
    $rejection=Wait-For {
        $d=[HarborSnippetTest]::Dialog($process.Id,'Send snippet')
        if($d -ne [IntPtr]::Zero -and
           ([HarborSnippetTest]::GetDlgItem($d,1) -ne [IntPtr]::Zero -or
            [HarborSnippetTest]::GetDlgItem($d,2) -ne [IntPtr]::Zero) -and
           [HarborSnippetTest]::HasText($d,'The original terminal changed, stopped accepting input, or the write failed. Check the terminal before trying again.')) {$d}
    } 'Stale confirmation was not rejected'
    # A native MB_OK box can expose its sole button as IDCANCEL to support Escape.
    $dismiss=if([HarborSnippetTest]::GetDlgItem($rejection,1) -ne [IntPtr]::Zero){1}else{2}
    Close-Dialog $rejection $dismiss
    if(Test-Path $staleMarker) {throw 'Stale confirmation executed command'}

    # A cancelled variable prompt cannot render/send its default.
    Start-Snippet 'Run fixture'
    $variable=Dialog 'Snippet variable'
    Close-Dialog $variable 2
    if((Get-Content $runMarker -Raw).Trim() -ne 'VALUE-VALUE') {throw 'Variable cancellation executed command'}

    Close-HarborWindow $process
    if(!$process.WaitForExit(10000) -or $process.ExitCode -ne 0) {throw 'Application did not close cleanly'}
    'Snippet defaults, Unicode path, empty/repeated variables, cancellation, paste-only, run and stale-input refusal: OK'
} finally {
    if($process -and !$process.HasExited) {$process.Kill(); $process.WaitForExit()}
    $env:HARBOR_DATA_DIR=$oldData; $env:HARBOR_SHELL=$oldShell
    if($null -ne $oldClipboard) {Set-Clipboard -Value $oldClipboard} else {[HarborSnippetTest]::ClearClipboard()}
    if(Test-Path $directory) {Remove-Item -Recurse -Force $directory}
}
