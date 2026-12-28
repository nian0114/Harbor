param(
    [Parameter(Mandatory=$true)][string]$Server,
    [int]$Port=2222,
    [Parameter(Mandatory=$true)][string]$Username,
    [Parameter(Mandatory=$true)][string]$IdentityFile,
    [Parameter(Mandatory=$true)][string]$RemoteDirectory,
    [ValidateRange(64,4096)][int]$LargeFileMiB=1024,
    [switch]$HelpersOnly,
    [string]$Executable='',
    [string]$SeedExecutable=''
)
# Dedicated disposable SFTP server required. Creates only a unique child below
# RemoteDirectory; accepts this fixture's fingerprint in a disposable vault.
$ErrorActionPreference='Stop'
. "$PSScriptRoot/windows-close-helpers.ps1"
Add-Type -AssemblyName System.Windows.Forms
Add-Type @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class HarborSftpTest {
    public delegate bool Visit(IntPtr h,IntPtr data);
    [DllImport("user32.dll")] public static extern bool EnumWindows(Visit visit,IntPtr data);
    [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr h,Visit visit,IntPtr data);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h,out uint pid);
    [DllImport("user32.dll")] public static extern IntPtr GetDlgItem(IntPtr h,int id);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsWindowEnabled(IntPtr h);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [StructLayout(LayoutKind.Sequential)] public struct Point {public int x,y;}
    [StructLayout(LayoutKind.Sequential)] public struct Rect {public int left,top,right,bottom;}
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h,out Rect rect);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h,IntPtr after,int x,int y,int w,int height,uint flags);
    [DllImport("user32.dll")] static extern bool ClientToScreen(IntPtr h,ref Point point);
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x,int y);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags,uint x,uint y,uint data,UIntPtr extra);
    [DllImport("user32.dll")] static extern void keybd_event(byte key,byte scan,uint flags,UIntPtr extra);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h,uint m,IntPtr w,IntPtr l);
    [DllImport("user32.dll",EntryPoint="SendMessageW")] public static extern IntPtr SendMessage(IntPtr h,uint m,IntPtr w,IntPtr l);
    [DllImport("user32.dll",CharSet=CharSet.Unicode,EntryPoint="SendMessageW")]
    public static extern IntPtr SendText(IntPtr h,uint m,IntPtr w,string s);
    [DllImport("user32.dll",CharSet=CharSet.Unicode,EntryPoint="SendMessageW")]
    static extern IntPtr ReadText(IntPtr h,uint m,IntPtr w,StringBuilder b);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h,StringBuilder b,int n);
    [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint access,bool inherit,uint pid);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll")] static extern IntPtr VirtualAllocEx(IntPtr p,IntPtr a,UIntPtr n,uint kind,uint protect);
    [DllImport("kernel32.dll")] static extern bool VirtualFreeEx(IntPtr p,IntPtr a,UIntPtr n,uint kind);
    [DllImport("kernel32.dll")] static extern bool WriteProcessMemory(IntPtr p,IntPtr a,byte[] b,UIntPtr n,out UIntPtr done);
    [DllImport("kernel32.dll")] static extern bool ReadProcessMemory(IntPtr p,IntPtr a,byte[] b,UIntPtr n,out UIntPtr done);
    [StructLayout(LayoutKind.Sequential)] struct Item {
        public uint mask; public int row,col; public uint state,stateMask;
        public IntPtr text; public int textMax,image; public IntPtr data;
        public int indent,group; public uint columns; public IntPtr columnData,columnFormat; public int groupIndex;
    }
    public static string Text(IntPtr h) {
        int n=SendMessage(h,0xE,IntPtr.Zero,IntPtr.Zero).ToInt32()+1;
        if(n<1 || n>65536) throw new Exception("Invalid control text length");
        var b=new StringBuilder(n); ReadText(h,0xD,(IntPtr)n,b); return b.ToString();
    }
    public static string Class(IntPtr h) {
        var b=new StringBuilder(64); GetClassName(h,b,64); return b.ToString();
    }
    public static IntPtr Descendant(IntPtr parent,string cls,bool visible) {
        IntPtr result=IntPtr.Zero;
        EnumChildWindows(parent,(h,p)=>{if(Class(h)==cls && (!visible || IsWindowVisible(h))) result=h; return true;},IntPtr.Zero);
        return result;
    }
    public static bool HasText(IntPtr parent,string expected) {
        bool found=false;
        EnumChildWindows(parent,(h,p)=>{if(Text(h).Contains(expected)) found=true; return true;},IntPtr.Zero);
        return found;
    }
    public static IntPtr Dialog(uint pid,string title) {
        IntPtr result=IntPtr.Zero;
        EnumWindows((h,p)=>{uint actual; GetWindowThreadProcessId(h,out actual);
            if(actual==pid && IsWindowVisible(h) && Text(h)==title) result=h; return true;},IntPtr.Zero);
        return result;
    }
    public static IntPtr Menu(uint pid) {
        IntPtr result=IntPtr.Zero;
        EnumWindows((h,p)=>{uint actual; GetWindowThreadProcessId(h,out actual);
            if(actual==pid && Class(h)=="#32768" && IsWindowVisible(h)) result=h; return true;},IntPtr.Zero);
        return result;
    }
    static string ItemMessage(IntPtr list,int row,int col,bool select) {
        uint pid; GetWindowThreadProcessId(list,out pid);
        IntPtr process=OpenProcess(0x38,false,pid), remote=IntPtr.Zero;
        if(process==IntPtr.Zero) throw new Exception("Cannot open fixture process");
        try {
            remote=VirtualAllocEx(process,IntPtr.Zero,(UIntPtr)8192,0x3000,4);
            if(remote==IntPtr.Zero) throw new Exception("Cannot allocate item buffer");
            var item=new Item {row=row,col=col,text=IntPtr.Add(remote,512),textMax=2048,state=3,stateMask=3};
            int size=Marshal.SizeOf(typeof(Item)); byte[] bytes=new byte[size];
            IntPtr local=Marshal.AllocHGlobal(size);
            try {Marshal.StructureToPtr(item,local,false); Marshal.Copy(local,bytes,0,size);}
            finally {Marshal.FreeHGlobal(local);}
            UIntPtr done;
            if(!WriteProcessMemory(process,remote,bytes,(UIntPtr)bytes.Length,out done)) throw new Exception("Item write failed");
            SendMessage(list,select ? 0x102Bu : 0x1073u,(IntPtr)row,remote);
            if(select) return "";
            byte[] value=new byte[4096];
            if(!ReadProcessMemory(process,IntPtr.Add(remote,512),value,(UIntPtr)value.Length,out done)) throw new Exception("Item read failed");
            string text=Encoding.Unicode.GetString(value); int end=text.IndexOf('\0');
            return end<0 ? text : text.Substring(0,end);
        } finally {
            if(remote!=IntPtr.Zero) VirtualFreeEx(process,remote,UIntPtr.Zero,0x8000);
            CloseHandle(process);
        }
    }
    public static string Cell(IntPtr list,int row,int col) {return ItemMessage(list,row,col,false);}
    public static void Select(IntPtr list,int row) {ItemMessage(list,row,0,true);}
    public static int Count(IntPtr list) {return SendMessage(list,0x1004,IntPtr.Zero,IntPtr.Zero).ToInt32();}
    public static Point RowPoint(IntPtr list,int row) {
        SendMessage(list,0x1013,(IntPtr)row,IntPtr.Zero);
        uint pid; GetWindowThreadProcessId(list,out pid);
        IntPtr process=OpenProcess(0x38,false,pid), remote=IntPtr.Zero;
        if(process==IntPtr.Zero) throw new Exception("Cannot open fixture list");
        try {
            remote=VirtualAllocEx(process,IntPtr.Zero,(UIntPtr)16,0x3000,4);
            byte[] rect=new byte[16]; rect[0]=2; UIntPtr done;
            if(remote==IntPtr.Zero || !WriteProcessMemory(process,remote,rect,(UIntPtr)16,out done)) throw new Exception("Cannot prepare row bounds");
            if(SendMessage(list,0x100E,(IntPtr)row,remote)==IntPtr.Zero ||
                !ReadProcessMemory(process,remote,rect,(UIntPtr)16,out done)) throw new Exception("Cannot read row bounds");
            var point=new Point {x=BitConverter.ToInt32(rect,0)+20,
                y=(BitConverter.ToInt32(rect,4)+BitConverter.ToInt32(rect,12))/2};
            ClientToScreen(list,ref point); return point;
        } finally {
            if(remote!=IntPtr.Zero) VirtualFreeEx(process,remote,UIntPtr.Zero,0x8000);
            CloseHandle(process);
        }
    }
    public static void Drag(int x,int y,int toX,int toY,bool cancel) {
        SetCursorPos(x,y); System.Threading.Thread.Sleep(100);
        mouse_event(2,0,0,0,UIntPtr.Zero); System.Threading.Thread.Sleep(100);
        for(int step=1;step<=30;step++) {
            SetCursorPos(x+(toX-x)*step/30,y+(toY-y)*step/30);
            System.Threading.Thread.Sleep(20);
        }
        if(cancel) {keybd_event(27,0,0,UIntPtr.Zero);keybd_event(27,0,2,UIntPtr.Zero);System.Threading.Thread.Sleep(100);}
        mouse_event(4,0,0,0,UIntPtr.Zero);
    }
}
'@
function Wait-For([scriptblock]$Check,[string]$Failure,[int]$Seconds=20) {
    $until=(Get-Date).AddSeconds($Seconds)
    do {
        if($process -and $process.HasExited) {throw "Application exited ($($process.ExitCode)): $Failure"}
        $value=& $Check
        if($value) {return $value}
        Start-Sleep -Milliseconds 50
    } while((Get-Date) -lt $until)
    throw $Failure
}
function Item([IntPtr]$Parent,[int]$Id) {[HarborSftpTest]::GetDlgItem($Parent,$Id)}
function Click([IntPtr]$Control) {
    if($Control -eq [IntPtr]::Zero -or ![HarborSftpTest]::PostMessage($Control,0xF5,[IntPtr]::Zero,[IntPtr]::Zero)) {throw 'Missing control'}
}
function Set-Text([IntPtr]$Control,[string]$Text) {[void][HarborSftpTest]::SendText($Control,0xC,[IntPtr]::Zero,$Text)}
function Dialog([string]$Title) {
    Wait-For {$d=[HarborSftpTest]::Dialog($process.Id,$Title);if($d -ne [IntPtr]::Zero){$d}} "Missing dialog: $Title"
}
function Answer([string]$Title,[string]$Value) {
    $d=Dialog $Title
    $e=Wait-For {$e=Item $d 1001;if($e -ne [IntPtr]::Zero){$e}} 'Missing prompt input'
    Set-Text $e $Value
    Click (Item $d 1)
    $null=Wait-For {![HarborSftpTest]::IsWindow($d)} 'Prompt did not close'
}
function Connect-Pane([IntPtr]$Pane,[bool]$Local) {
    $name=if($Local){'Local'}else{'Windows SSH fixture'}
    $row=[HarborSftpTest]::SendText((Item $Pane 812),0x18C,[IntPtr](-1),$name).ToInt32()
    if($row -lt 0) {throw "Missing picker target $name"}
    Click (Item $Pane 813)
    $null=Wait-For {
        $trust=[HarborSftpTest]::Dialog($process.Id,'SFTP host identity')
        if($trust -ne [IntPtr]::Zero -and (Item $trust 6) -ne [IntPtr]::Zero) {Click (Item $trust 6)}
        [HarborSftpTest]::Text((Item $Pane 814)).Length -gt 0 -and
        [HarborSftpTest]::Text((Item $Pane 824)) -match 'items|Empty directory'
    } "Pane failed to connect: $name"
}
function Go([IntPtr]$Pane,[string]$Path) {
    Set-Text (Item $Pane 814) $Path
    # Go does not display a modal dialog; wait until the request has been
    # submitted so the old directory's completed status cannot satisfy this.
    [void][HarborSftpTest]::SendMessage((Item $Pane 815),0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
    $null=Wait-For {
        [HarborSftpTest]::Text((Item $Pane 814)) -eq $Path.Replace('\','/') -and
        [HarborSftpTest]::Text((Item $Pane 824)) -match 'items|Empty directory'
    } "Directory did not load: $Path"
}
function File-Index([IntPtr]$Pane,[string]$Name) {
    $list=Item $Pane 825
    for($i=0;$i -lt [HarborSftpTest]::Count($list);$i++) {
        if([HarborSftpTest]::Cell($list,$i,0) -eq $Name) {return $i}
    }
    return -1
}
function Select-File([IntPtr]$Pane,[string]$Name) {
    $index=File-Index $Pane $Name
    if($index -lt 0) {throw "Missing file: $Name"}
    [HarborSftpTest]::Select((Item $Pane 825),$index)
}
function Action([IntPtr]$Pane,[string]$Key) {
    [void][HarborSftpTest]::SetForegroundWindow($main)
    Click (Item $Pane 827)
    $null=Wait-For {[HarborSftpTest]::Menu($process.Id) -ne [IntPtr]::Zero} 'Actions menu did not open'
    [System.Windows.Forms.SendKeys]::SendWait($Key)
}
function Folder([IntPtr]$Pane,[string]$Name) {
    Action $Pane 'n'; Answer 'New folder' $Name
    $null=Wait-For {(File-Index $Pane $Name) -ge 0} "Folder was not created: $Name"
}
function Queue-Copy([IntPtr]$Pane,[string]$Name,[bool]$Overwrite=$false) {
    $queue=Item $tab 803
    $before=[HarborSftpTest]::Count($queue)
    Select-File $Pane $Name
    Click (Item $Pane 826)
    if($Overwrite) {$d=Dialog 'Overwrite files'; Click (Item $d 6)}
    $null=Wait-For {[HarborSftpTest]::Count($queue) -eq $before+1} 'Transfer was not queued'
    return $before
}
function Wait-Complete([int]$Row) {
    $queue=Item $tab 803
    $null=Wait-For {
        $status=[HarborSftpTest]::Cell($queue,$Row,2)
        if($status.StartsWith('Failed')) {throw $status}
        $status.StartsWith('Completed')
    } 'Transfer did not complete' 300
}
function Copy-File([IntPtr]$Pane,[string]$Name) {
    $row=Queue-Copy $Pane $Name
    Wait-Complete $row
    return $row
}
function Wait-Active([int]$Row) {
    $null=Wait-For {
        $status=[HarborSftpTest]::Cell((Item $tab 803),$Row,2)
        if($status.StartsWith('Failed') -or $status.StartsWith('Completed')) {throw "No active transfer to cancel: $status"}
        $status -match '([1-9][0-9]*\.[0-9])%'
    } 'No actual transfer progress was observed' 90
}
function Refresh([IntPtr]$Pane) {
    [void][HarborSftpTest]::SendMessage((Item $Pane 819),0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
    $null=Wait-For {[HarborSftpTest]::Text((Item $Pane 824)) -match 'items|Empty directory'} 'Refresh did not finish'
}
function No-Parts([IntPtr]$Pane) {
    $list=Item $Pane 825
    for($i=0;$i -lt [HarborSftpTest]::Count($list);$i++) {
        if([HarborSftpTest]::Cell($list,$i,0) -match '\.harbor-part-') {throw 'Cancelled transfer left a temporary file'}
    }
}
function Match-Hash([string]$A,[string]$B) {
    if((Get-FileHash -Algorithm SHA256 $A).Hash -ne (Get-FileHash -Algorithm SHA256 $B).Hash) {throw 'Transferred bytes differ'}
}
if($HelpersOnly) {return}
# Windows PowerShell 5.1 can bind advanced parameters before PSScriptRoot is set.
if(!$Executable) {$Executable=Join-Path $PSScriptRoot '../build-win/windows/harbor.exe'}
if(!$SeedExecutable) {$SeedExecutable=Join-Path $PSScriptRoot '../build-win/windows/test-ssh.exe'}
$root=Join-Path $env:TEMP ('harbor-sftp-ui-'+[guid]::NewGuid())
$oldData=$env:HARBOR_DATA_DIR
$process=$null
$remoteChild='gui-'+[guid]::NewGuid().ToString('N')
$remote=$RemoteDirectory.TrimEnd('/')+'/'+$remoteChild
$success=$false
try {
    New-Item -ItemType Directory $root | Out-Null
    $env:HARBOR_DATA_DIR=Join-Path $root 'vault'
    & $SeedExecutable --seed $Server $Port $Username $IdentityFile
    if($LASTEXITCODE) {throw "Fixture vault seed failed: $LASTEXITCODE"}
    $upload=Join-Path $root 'upload'
    $download=Join-Path $root 'download'
    New-Item -ItemType Directory $upload,$download | Out-Null
    $name=([string][char]0x4e2d+[char]0x6587)+' binary.bin'
    $payload=New-Object byte[] (3*1024*1024+17)
    (New-Object Random 42).NextBytes($payload)
    [IO.File]::WriteAllBytes((Join-Path $upload $name),$payload)
    [IO.File]::WriteAllText((Join-Path $upload '.hidden'),'hidden')
    $process=Start-Process (Resolve-Path $Executable).Path -PassThru
    if(!$process.WaitForInputIdle(10000)) {throw 'No UI message loop'}
    $process.Refresh(); $main=$process.MainWindowHandle
    [void][HarborSftpTest]::SendMessage($main,0x111,[IntPtr]101,[IntPtr]::Zero)
    Click (Item $main 530)
    $terminal=Wait-For {$h=[HarborSftpTest]::Descendant($main,'HarborWin32Terminal',$true);if($h -ne [IntPtr]::Zero){$h}} 'Missing local terminal'
    Click (Item $main 531)
    $tab=Wait-For {$h=[HarborSftpTest]::Descendant($main,'HarborSftpTab',$true);if($h -ne [IntPtr]::Zero){$h}} 'Missing SFTP tab'
    $left=Item $tab 801; $right=Item $tab 802
    Connect-Pane $left $true
    Connect-Pane $right $false
    Go $left $upload
    Go $right $RemoteDirectory
    Folder $right $remoteChild
    Go $right $remote
    $null=Copy-File $left $name
    Write-Output 'Native UI upload completed.'

    # A hidden filter preserves its query/results; the other pane is independent.
    Set-Text (Item $left 811) 'no-file-matches'
    $null=Wait-For {[HarborSftpTest]::Count((Item $left 825)) -eq 0} 'Filter did not apply'
    Click (Item $left 829)
    Click (Item $left 819)
    $null=Wait-For {![HarborSftpTest]::IsWindowVisible((Item $left 811)) -and [HarborSftpTest]::Count((Item $left 825)) -eq 0} 'Hidden filter was lost'
    Click (Item $left 829)
    Set-Text (Item $left 811) ''
    $null=Wait-For {(File-Index $left $name) -ge 0} 'Clearing filter failed'
    if((File-Index $left '.hidden') -ge 0) {throw 'Hidden file displayed initially'}
    Click (Item $left 828)
    $null=Wait-For {(File-Index $left '.hidden') -ge 0} 'Hidden toggle failed'

    Go $left $download
    $null=Wait-For {(File-Index $right $name) -ge 0} 'Upload absent from remote list'
    $null=Copy-File $right $name
    Match-Hash (Join-Path $upload $name) (Join-Path $download $name)
    $null=Copy-File $right $name
    $renamed=[IO.Path]::GetFileNameWithoutExtension($name)+' (1)'+[IO.Path]::GetExtension($name)
    Match-Hash (Join-Path $upload $name) (Join-Path $download $renamed)
    Write-Output 'Native UI download hashes and rename conflict passed.'

    # Exercise both remote panes and real download/upload staging.
    Folder $right 'destination'
    Click (Item $left 820)
    $null=Wait-For {[HarborSftpTest]::IsWindowVisible((Item $left 812))} 'Left pane did not close'
    if(![HarborSftpTest]::IsWindowVisible((Item $right 825))) {throw 'Closing left pane disconnected right'}
    Connect-Pane $left $false
    Go $left $remote
    Go $right ($remote+'/destination')
    $null=Copy-File $left $name
    Click (Item $left 820)
    $null=Wait-For {[HarborSftpTest]::IsWindowVisible((Item $left 812))} 'Left pane did not reset'
    Connect-Pane $left $true
    $staged=Join-Path $root 'staged'
    New-Item -ItemType Directory $staged | Out-Null
    Go $left $staged
    $null=Copy-File $right $name
    Match-Hash (Join-Path $upload $name) (Join-Path $staged $name)
    Write-Output 'Native UI remote-to-remote staging hash passed.'

    # Real active upload cancellation must remove its temporary file. Retrying
    # the same queue record then completes a 1 GiB round trip by default.
    $large=Join-Path $staged 'large.bin'
    $chunk=New-Object byte[] (1024*1024)
    (New-Object Random 71).NextBytes($chunk)
    $stream=[IO.File]::Open($large,[IO.FileMode]::Create)
    try {for($i=0;$i -lt $LargeFileMiB;$i++) {$stream.Write($chunk,0,$chunk.Length)}; $stream.Flush($true)}
    finally {$stream.Dispose()}
    $originalHash=(Get-FileHash -Algorithm SHA256 $large).Hash
    Refresh $left
    $row=Queue-Copy $left 'large.bin'
    Wait-Active $row
    [HarborSftpTest]::Select((Item $tab 803),$row)
    Click (Item $tab 804)
    $null=Wait-For {[HarborSftpTest]::Cell((Item $tab 803),$row,2) -eq 'Cancelled'} 'Active upload did not cancel'
    Click (Item $right 828)
    Refresh $right
    No-Parts $right
    if((File-Index $right 'large.bin') -ge 0) {throw 'Cancelled upload published a final file'}
    Click (Item $tab 805)
    Wait-Complete $row
    $largeDownload=Join-Path $root 'large-download'
    New-Item -ItemType Directory $largeDownload | Out-Null
    Go $left $largeDownload
    $null=Wait-For {(File-Index $right 'large.bin') -ge 0} 'Large upload missing'
    $null=Copy-File $right 'large.bin'
    Match-Hash $large (Join-Path $largeDownload 'large.bin')
    Write-Output "Native UI active cancellation, same-record retry and $LargeFileMiB MiB round-trip hash passed."

    # Reset during an overwrite download must preserve the existing final
    # file and retire its worker before a new operation can reuse the path.
    [void][HarborSftpTest]::SendMessage((Item $tab 806),0x14E,[IntPtr]2,[IntPtr]::Zero)
    $row=Queue-Copy $right 'large.bin' $true
    Wait-Active $row
    Click (Item $tab 800)
    $null=Wait-For {
        [HarborSftpTest]::IsWindowVisible((Item $left 812)) -and
        [HarborSftpTest]::IsWindowVisible((Item $right 812)) -and
        [HarborSftpTest]::Count((Item $tab 803)) -eq 0
    } 'Active reset did not retire both panes and clear the queue'
    Match-Hash $large (Join-Path $largeDownload 'large.bin')
    $null=Wait-For {
        @(Get-ChildItem -Force $largeDownload | Where-Object {$_.Name -match '\.harbor-part-'}).Count -eq 0
    } 'Reset left local temporary files'

    # Cancel closing once, then close during an active remote overwrite. The
    # original remote final file must survive and its temporary file be gone.
    Connect-Pane $left $true; Connect-Pane $right $false
    Go $left $staged; Go $right ($remote+'/destination')
    $stream=[IO.File]::Open($large,[IO.FileMode]::Open)
    try {$stream.WriteByte($chunk[0] -bxor 255); $stream.Flush($true)} finally {$stream.Dispose()}
    $row=Queue-Copy $left 'large.bin' $true
    Wait-Active $row
    [void][HarborSftpTest]::PostMessage($tab,0x10,[IntPtr]::Zero,[IntPtr]::Zero)
    $d=Dialog 'Close SFTP'; Click (Item $d 7)
    $null=Wait-For {![HarborSftpTest]::IsWindow($d)} 'Declined close did not return to the tab'
    if(![HarborSftpTest]::IsWindow($tab)) {throw 'Declined close destroyed the tab'}
    [void][HarborSftpTest]::PostMessage($tab,0x10,[IntPtr]::Zero,[IntPtr]::Zero)
    $d=Dialog 'Close SFTP'; Click (Item $d 6)
    $null=Wait-For {![HarborSftpTest]::IsWindow($tab)} 'Confirmed close did not finish' 30
    if(![HarborSftpTest]::IsWindowVisible($terminal)) {throw 'Active close lost the original terminal'}
    Click (Item $main 531)
    $tab=Wait-For {$h=[HarborSftpTest]::Descendant($main,'HarborSftpTab',$true);if($h -ne [IntPtr]::Zero){$h}} 'SFTP did not reopen'
    $left=Item $tab 801; $right=Item $tab 802
    Connect-Pane $left $true; Connect-Pane $right $false
    $closeCheck=Join-Path $root 'close-check'
    New-Item -ItemType Directory $closeCheck | Out-Null
    Go $left $closeCheck; Go $right ($remote+'/destination')
    Click (Item $right 828)
    Refresh $right; No-Parts $right
    $null=Copy-File $right 'large.bin'
    if((Get-FileHash -Algorithm SHA256 (Join-Path $closeCheck 'large.bin')).Hash -ne $originalHash) {throw 'Active close replaced the original remote file'}
    Write-Output 'Native UI active reset, declined/confirmed close, temporary cleanup and original-file preservation passed.'

    # Rename and permission changes go through the real server.
    Select-File $right $name
    Action $right 'r'; Answer 'Rename' 'renamed.bin'
    $null=Wait-For {(File-Index $right 'renamed.bin') -ge 0} 'Remote rename failed'
    Select-File $right 'renamed.bin'
    Action $right 'p'
    $d=Dialog 'Permissions'
    Set-Text (Item $d 1001) '888'
    if([HarborSftpTest]::IsWindowEnabled((Item $d 1))) {throw 'Invalid permissions enabled Apply'}
    Set-Text (Item $d 1001) '644'
    foreach($id in 1016,1017,1018) {Click (Item $d $id)}
    $null=Wait-For {[HarborSftpTest]::Text((Item $d 1001)) -eq '755'} 'Execute matrix did not produce 755'
    Click (Item $d 1)
    $null=Wait-For {![HarborSftpTest]::IsWindow($d)} 'Permissions apply did not close'
    $null=Wait-For {[HarborSftpTest]::Text((Item $right 824)) -match 'items'} 'Remote chmod failed'
    Select-File $right 'renamed.bin'
    Action $right 'p'
    $d=Dialog 'Permissions'
    if([HarborSftpTest]::Text((Item $d 1001)) -ne '755') {throw 'Server did not retain the requested permissions'}
    foreach($id in 1016,1017,1018) {
        if([HarborSftpTest]::SendMessage((Item $d $id),0xF0,[IntPtr]::Zero,[IntPtr]::Zero).ToInt32() -ne 1) {throw 'Remote execute permission missing from matrix'}
    }
    Set-Text (Item $d 1001) '777'
    Click (Item $d 2)
    $null=Wait-For {![HarborSftpTest]::IsWindow($d)} 'Permissions inspection did not close'
    Refresh $right
    Select-File $right 'renamed.bin'
    Action $right 'p'
    $d=Dialog 'Permissions'
    if([HarborSftpTest]::Text((Item $d 1001)) -ne '755') {throw 'Cancelled permissions changed the remote file'}
    Click (Item $d 2)
    $null=Wait-For {![HarborSftpTest]::IsWindow($d)} 'Permissions cancellation did not close'
    Write-Output 'Native UI permission matrix: invalid input, real 644 to 755 chmod, reopen and cancellation passed.'
    Go $right $RemoteDirectory
    Select-File $right $remoteChild
    Action $right 'd'
    $d=Dialog 'Delete files'; Click (Item $d 6)
    $null=Wait-For {(File-Index $right $remoteChild) -lt 0} 'Remote fixture cleanup failed'

    Click (Item $tab 800)
    $null=Wait-For {
        [HarborSftpTest]::IsWindowVisible((Item $left 812)) -and
        [HarborSftpTest]::IsWindowVisible((Item $right 812)) -and
        [HarborSftpTest]::Count((Item $tab 803)) -eq 0
    } 'Reset did not clear both targets and the queue'
    if(![HarborSftpTest]::IsWindow($terminal)) {throw 'SFTP operations destroyed the terminal'}
    [void][HarborSftpTest]::PostMessage($tab,0x10,[IntPtr]::Zero,[IntPtr]::Zero)
    $null=Wait-For {![HarborSftpTest]::IsWindow($tab) -and [HarborSftpTest]::IsWindowVisible($terminal)} 'Closing SFTP did not restore existing terminal'
    Close-HarborWindow $process
    if(!$process.WaitForExit(15000) -or $process.ExitCode -ne 0) {throw 'Owner-close cleanup failed'}
    $success=$true
    Write-Output 'Windows SFTP desktop: independent panes, Unicode binary hashes, conflicts, filters, hidden files, mkdir/rename/chmod/delete, remote staging, reset and terminal preservation: OK'
} finally {
    if($process -and !$process.HasExited) {
        try {Close-HarborWindow $process} catch {Write-Warning 'Fixture cleanup could not complete native close; terminating its process.'}
        if(!$process.WaitForExit(15000)) {$process.Kill();$process.WaitForExit()}
    }
    $env:HARBOR_DATA_DIR=$oldData
    if($success) {Remove-Item -Recurse -Force $root}
    else {Write-Output "Failure artifacts: $root ; dedicated remote fixture: $remote"}
}
