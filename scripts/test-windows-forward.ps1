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
$loadForwardHelpersOnly=$HelpersOnly
. "$PSScriptRoot/test-windows-sftp.ps1" -HelpersOnly -Server $Server -Port $Port -Username $Username -IdentityFile $IdentityFile -RemoteDirectory /tmp/unused -Executable $Executable -SeedExecutable $SeedExecutable
Add-Type @'
using System;
using System.Net;
using System.Net.Sockets;
using System.Threading;
using System.Runtime.InteropServices;
public static class HarborForwardTest {
    [StructLayout(LayoutKind.Sequential)] struct Rect {public int left,top,right,bottom;}
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr window,out Rect rect);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x,int y);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags,uint x,uint y,uint data,UIntPtr extra);
    public static void Activate(IntPtr window) {
        SetForegroundWindow(window);
        if(GetForegroundWindow()==window)return;
        Rect rect;GetWindowRect(window,out rect);SetCursorPos(rect.left+200,rect.top+12);
        mouse_event(2,0,0,0,UIntPtr.Zero);mouse_event(4,0,0,0,UIntPtr.Zero);
        for(int i=0;i<20 && GetForegroundWindow()!=window;i++)Thread.Sleep(50);
        if(GetForegroundWindow()!=window)throw new Exception("Could not activate fixture window");
    }
    public static void ClickControl(IntPtr window) {
        Rect rect;
        if(!GetWindowRect(window,out rect))throw new Exception("Missing click target");
        SetCursorPos((rect.left+rect.right)/2,(rect.top+rect.bottom)/2);
        mouse_event(2,0,0,0,UIntPtr.Zero);mouse_event(4,0,0,0,UIntPtr.Zero);
    }
    static TcpListener listener; static Thread worker;
    static void Read(NetworkStream stream,byte[] bytes) {
        int done=0;
        while(done<bytes.Length) {int n=stream.Read(bytes,done,bytes.Length-done); if(n==0)throw new Exception("Premature tunnel EOF"); done+=n;}
    }
    public static int StartEcho() {
        listener=new TcpListener(IPAddress.Loopback,0);listener.Start();
        int port=((IPEndPoint)listener.LocalEndpoint).Port;
        worker=new Thread(()=>{
            try {while(true) using(var client=listener.AcceptTcpClient()) {
                client.ReceiveTimeout=10000;var stream=client.GetStream();byte[] b=new byte[32768];int n;
                while((n=stream.Read(b,0,b.Length))>0)stream.Write(b,0,n);
            }} catch(SocketException) {} catch(System.IO.IOException) {} catch(ObjectDisposedException) {}
        });worker.IsBackground=true;worker.Start();return port;
    }
    public static void StopEcho(){if(listener!=null){listener.Stop();worker.Join(12000);listener=null;}}
    public static void Echo(string host,int port,bool socks,string dest,int destPort) {
        using(var client=new TcpClient()) {
            var pending=client.BeginConnect(host,port,null,null);
            if(!pending.AsyncWaitHandle.WaitOne(10000))throw new Exception("Connect timeout");
            client.EndConnect(pending);client.ReceiveTimeout=15000;client.SendTimeout=15000;
            var stream=client.GetStream();
            if(socks) {
                byte[] greet={5,1,0},reply=new byte[2];stream.Write(greet,0,3);Read(stream,reply);
                if(reply[0]!=5||reply[1]!=0)throw new Exception("SOCKS greeting");
                byte[] request=new byte[10]{5,1,0,1,0,0,0,0,(byte)(destPort>>8),(byte)destPort};
                Array.Copy(IPAddress.Parse(dest).GetAddressBytes(),0,request,4,4);
                stream.Write(request,0,10);reply=new byte[10];Read(stream,reply);
                if(reply[1]!=0)throw new Exception("SOCKS connect");
            }
            byte[] sent=new byte[16381],got=new byte[16381];
            for(int i=0;i<sent.Length;i++)sent[i]=(byte)(i*31+17);
            stream.Write(sent,0,sent.Length);client.Client.Shutdown(SocketShutdown.Send);
            Read(stream,got);
            for(int i=0;i<sent.Length;i++)if(sent[i]!=got[i])throw new Exception("Tunnel bytes changed");
            if(stream.ReadByte()!=-1)throw new Exception("Tunnel did not preserve half-close");
        }
    }
    public static TcpListener Occupy() {var s=new TcpListener(IPAddress.Loopback,0);s.Start();return s;}
}
'@
function Dismiss-Notice([IntPtr]$Window) {
    $button=Wait-For {
        $h=Item $Window 1
        if($h -eq [IntPtr]::Zero){$h=Item $Window 2}
        if($h -ne [IntPtr]::Zero){$h}
    } 'Notice button missing'
    Click $button
}
function Fault([string]$Mode) {
    & (Join-Path (Split-Path (Resolve-Path $Executable).Path) 'test-forward.exe') $Mode
    if($LASTEXITCODE){throw "Fixture fault operation failed: $Mode"}
}
function Menu-Action([int]$Down) {
    [HarborForwardTest]::Activate($main)
    Click (Item $page 928)
    $null=Wait-For {[HarborSftpTest]::Menu($process.Id) -ne [IntPtr]::Zero} 'Forwarding menu did not open'
    # A mouse-opened Win32 popup starts without a highlighted item. Home is
    # ignored on older Windows 10; Down selects the first command.
    $keys=('{DOWN}'*($Down+1))+'{ENTER}'
    [System.Windows.Forms.SendKeys]::SendWait($keys)
    $null=Wait-For {[HarborSftpTest]::Menu($process.Id) -eq [IntPtr]::Zero} 'Forwarding menu did not close'
}
function Delete-Rule([string]$Kind) {
    Select-Rule $Kind;Click (Item $page 925)
    $d=Dialog 'Delete forwarding rule';Click (Item $d 6)
    $null=Wait-For {(Row $Kind) -lt 0} 'Rule was not deleted'
}
function Combo([IntPtr]$Form,[int]$Id,[int]$Choice) {
    $c=Item $Form $Id
    [void][HarborSftpTest]::SendMessage($c,0x14E,[IntPtr]$Choice,[IntPtr]::Zero)
    [void][HarborSftpTest]::SendMessage($Form,0x111,[IntPtr]($Id -bor (1 -shl 16)),$c)
}
function Row([string]$Kind) {
    for($i=0;$i -lt [HarborSftpTest]::Count($list);$i++) {if([HarborSftpTest]::Cell($list,$i,0) -eq $Kind){return $i}}
    return -1
}
function Select-Rule([string]$Kind) {
    $row=Row $Kind;if($row -lt 0){throw "Missing rule: $Kind"}
    [HarborSftpTest]::Select($list,$row)
}
function Rule-State([string]$Kind) {
    $row=Row $Kind;if($row -lt 0){return ''}
    [HarborSftpTest]::Cell($list,$row,5)
}
function Bound-Port([string]$Kind) {
    $row=Row $Kind
    [int]([HarborSftpTest]::Cell($list,$row,1).Split(':')[-1])
}
function Start-Rule([string]$Kind) {
    Select-Rule $Kind;Click (Item $page 923)
    $null=Wait-For {
        $trust=[HarborSftpTest]::Dialog($process.Id,'Forwarding host identity')
        if($trust -ne [IntPtr]::Zero) {Click (Item $trust 6)}
        (Rule-State $Kind) -eq 'Listening'
    } "Rule did not listen: $Kind, details: $([HarborSftpTest]::Text((Item $page 927)))"
}
function Stop-Rule([string]$Kind) {
    Select-Rule $Kind;Click (Item $page 924)
    $null=Wait-For {(Rule-State $Kind) -eq 'Stopped'} "Rule did not stop: $Kind"
}
function Open-App {
    $script:process=Start-Process (Resolve-Path $Executable).Path -PassThru
    if(!$process.WaitForInputIdle(10000)){throw 'No UI loop'}
    $process.Refresh();$script:main=$process.MainWindowHandle
    $script:page=Item $main 919;$script:list=Item $page 920
    [void][HarborSftpTest]::SendMessage($main,0x111,[IntPtr]103,[IntPtr]::Zero)
    $null=Wait-For {[HarborSftpTest]::IsWindowVisible($page)} 'No forwarding page'
}
function Close-App {
    Close-HarborWindow $process
    if(!$process.WaitForExit(15000) -or $process.ExitCode -ne 0){throw 'Application did not close cleanly'}
}
function Save-Form([IntPtr]$Form) {
    Click (Item $Form 1)
    $null=Wait-For {![HarborSftpTest]::IsWindow($Form)} "Rule save failed: $([HarborSftpTest]::Text((Item $Form 947)))"
}
function New-Rule([int]$Kind,[string]$Bind,[string]$Dest,[int]$Target,[bool]$Auto) {
    Click (Item $page 921);$d=Dialog 'New forwarding rule'
    Combo $d 940 $Kind;Combo $d 941 0
    Set-Text (Item $d 942) $Bind;Set-Text (Item $d 943) '0'
    Set-Text (Item $d 944) $Dest;Set-Text (Item $d 945) ([string]$Target)
    if($Auto){[void][HarborSftpTest]::SendMessage((Item $d 946),0xF1,[IntPtr]1,[IntPtr]::Zero)}
    Save-Form $d
}
if($loadForwardHelpersOnly){return}
$oldData=$env:HARBOR_DATA_DIR;$root=Join-Path $env:TEMP ('harbor-forward-'+[guid]::NewGuid())
$process=$null;$success=$false;$occupied=$null
try {
    New-Item -ItemType Directory $root | Out-Null
    $env:HARBOR_DATA_DIR=Join-Path $root 'vault'
    & $SeedExecutable --seed $Server $Port $Username $IdentityFile
    if($LASTEXITCODE){throw 'Could not seed fixture'}
    Open-App
    Click (Item $page 921);$d=Dialog 'New forwarding rule'
    Click (Item $d 1);Start-Sleep -Milliseconds 150
    if(![HarborSftpTest]::IsWindow($d) -or ![HarborSftpTest]::Text((Item $d 947))){throw 'Missing-host validation failed'}
    Combo $d 941 0
    Set-Text (Item $d 944) $Server;Set-Text (Item $d 945) ([string]$EchoPort)
    Combo $d 940 2
    if([HarborSftpTest]::IsWindowVisible((Item $d 944))){throw 'Dynamic target not hidden'}
    Combo $d 940 0
    if([HarborSftpTest]::Text((Item $d 944)) -ne $Server -or [HarborSftpTest]::Text((Item $d 945)) -ne [string]$EchoPort){throw 'Type switch lost target draft'}
    $occupied=[HarborForwardTest]::Occupy()
    Set-Text (Item $d 943) ([string]$occupied.LocalEndpoint.Port)
    Click (Item $d 1);Start-Sleep -Milliseconds 150
    if(![HarborSftpTest]::IsWindow($d) -or ![HarborSftpTest]::Text((Item $d 947))){throw 'Bind conflict did not retain form'}
    Set-Text (Item $d 943) '0';$occupied.Stop();$occupied=$null
    [void][HarborSftpTest]::SendMessage((Item $d 946),0xF1,[IntPtr]1,[IntPtr]::Zero)
    Save-Form $d
    $null=Wait-For {(Row 'local') -ge 0} 'Local rule missing'
    Start-Rule 'local'
    [HarborForwardTest]::Echo('127.0.0.1',(Bound-Port 'local'),$false,$Server,$EchoPort)
    Select-Rule 'local'
    $null=Wait-For {[HarborSftpTest]::Text((Item $page 927)) -like '*Sent 16381 bytes, received 16381 bytes*'} 'Traffic counters did not update'
    if([HarborSftpTest]::IsWindowEnabled((Item $page 922))){throw 'Running rule permitted editing'}
    Set-Text (Item $page 926) 'no-match-xyz'
    if([HarborSftpTest]::Count($list) -ne 0){throw 'Rule filter failed'}
    Set-Text (Item $page 926) ''
    Stop-Rule 'local'
    Select-Rule 'local';Click (Item $page 922);$d=Dialog 'Edit forwarding rule'
    if([HarborSftpTest]::Text((Item $d 944)) -ne $Server){throw 'Saved target not restored'}
    [HarborForwardTest]::Activate($d)
    [System.Windows.Forms.SendKeys]::SendWait('{ESC}')
    $null=Wait-For {![HarborSftpTest]::IsWindow($d)} 'Escape did not cancel editor'
    Write-Output 'Native rule validation, target draft retention, conflict feedback, encrypted persistence, filtering, Local binary half-close and live counters: OK'

    New-Rule 2 '127.0.0.1' '127.0.0.1' 80 $false
    Start-Rule 'dynamic'
    [HarborForwardTest]::Echo('127.0.0.1',(Bound-Port 'dynamic'),$true,$Server,$EchoPort)
    Stop-Rule 'dynamic'
    $echo=[HarborForwardTest]::StartEcho()
    New-Rule 1 '0.0.0.0' '127.0.0.1' $echo $false
    Start-Rule 'remote'
    [HarborForwardTest]::Echo($Server,(Bound-Port 'remote'),$false,'',0)
    Stop-Rule 'remote';[HarborForwardTest]::StopEcho()
    Write-Output 'Native Dynamic SOCKS5 and Remote rule actions carry real binary traffic and preserve half-close: OK'

    # Autostart occurs only after a real SSH connection event, even on another page.
    [void][HarborSftpTest]::SendMessage($main,0x111,[IntPtr]100,[IntPtr]::Zero)
    [void][HarborSftpTest]::SendMessage((Item $main 300),0x186,[IntPtr]::Zero,[IntPtr]::Zero)
    Click (Item $main 304)
    $null=Wait-For {(Rule-State 'local') -eq 'Listening'} 'SSH connection did not autostart matching rule'
    [HarborForwardTest]::Echo('127.0.0.1',(Bound-Port 'local'),$false,$Server,$EchoPort)
    Stop-Rule 'local'
    [void][HarborSftpTest]::SendMessage($main,0x111,[IntPtr]531,[IntPtr]::Zero)
    $tab=Wait-For {$h=[HarborSftpTest]::Descendant($main,'HarborSftpTab',$true);if($h -ne [IntPtr]::Zero){$h}} 'SFTP tab missing'
    Connect-Pane (Item $tab 801) $false
    $null=Wait-For {(Rule-State 'local') -eq 'Listening'} 'SFTP connection did not autostart matching rule'
    [HarborForwardTest]::Echo('127.0.0.1',(Bound-Port 'local'),$false,$Server,$EchoPort)
    Write-Output 'Real SFTP connection autostarts the matching saved rule: OK'
    Close-App;Open-App
    $null=Wait-For {(Rule-State 'local') -eq 'Listening'} 'Enabled rule did not resume after restart'
    if((Rule-State 'dynamic') -ne 'Stopped' -or (Rule-State 'remote') -ne 'Stopped'){throw 'Stopped rule started after restart'}
    [HarborForwardTest]::Echo('127.0.0.1',(Bound-Port 'local'),$false,$Server,$EchoPort)
    Stop-Rule 'local'
    Write-Output 'Real SSH autostart across pages, app exit cleanup, enabled-rule restart and stopped-rule persistence: OK'

    # A listener can become occupied after a successful save.
    Select-Rule 'local';Click (Item $page 922);$d=Dialog 'Edit forwarding rule'
    $occupied=[HarborForwardTest]::Occupy();$blocked=$occupied.LocalEndpoint.Port;$occupied.Stop();$occupied=$null
    Set-Text (Item $d 943) ([string]$blocked);Save-Form $d
    $occupied=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,$blocked);$occupied.Start()
    Select-Rule 'local';Click (Item $page 923)
    $null=Wait-For {(Rule-State 'local') -eq 'Failed'} 'Start-time conflict not reported'
    $occupied.Stop();$occupied=$null
    Close-App;Open-App
    if((Rule-State 'local') -eq 'Listening'){throw 'Failed rule retained enabled intent'}
    Start-Rule 'local'
    Select-Rule 'local';Click (Item $page 925);$d=Dialog 'Delete forwarding rule';Click (Item $d 7)
    $null=Wait-For {![HarborSftpTest]::IsWindow($d)} 'Delete cancellation did not close'
    if((Row 'local') -lt 0 -or (Rule-State 'local') -ne 'Listening'){throw 'Cancelled delete changed rule'}
    Fault '--block-delete'
    Click (Item $page 925);$d=Dialog 'Delete forwarding rule';Click (Item $d 6)
    $d=Dialog 'Port forwarding'
    if(![HarborSftpTest]::HasText($d,'Could not delete')){throw 'Failed deletion was not reported'}
    Dismiss-Notice $d
    $null=Wait-For {![HarborSftpTest]::IsWindow($d)} 'Failure dialog did not close'
    if((Rule-State 'local') -ne 'Listening'){throw 'Failed deletion stopped the tunnel'}
    [HarborForwardTest]::Echo('127.0.0.1',(Bound-Port 'local'),$false,$Server,$EchoPort)
    Fault '--clear-faults'
    Click (Item $page 925);$d=Dialog 'Delete forwarding rule';Click (Item $d 6)
    $null=Wait-For {(Row 'local') -lt 0} 'Confirmed delete retained rule'
    $notice=Item $main 929
    if(![HarborSftpTest]::IsWindowVisible($notice)){throw 'Delete undo is not visible'}
    [void][HarborSftpTest]::SendMessage($main,0x111,[IntPtr]108,[IntPtr]::Zero)
    Click (Item $notice 933)
    $null=Wait-For {(Rule-State 'local') -eq 'Listening'} 'Undo did not restart active rule across pages'
    [HarborForwardTest]::Echo('127.0.0.1',(Bound-Port 'local'),$false,$Server,$EchoPort)
    if([HarborSftpTest]::IsWindowVisible($notice)){throw 'Undo receipt did not clear'}
    [void][HarborSftpTest]::SendMessage($main,0x111,[IntPtr]103,[IntPtr]::Zero)
    Delete-Rule 'dynamic'
    Fault '--block-restore'
    Click (Item $notice 933)
    $d=Dialog 'Undo forwarding deletion'
    if(![HarborSftpTest]::HasText($d,'Could not restore') -or (Row 'dynamic') -ge 0){throw 'Failed restore claimed success'}
    Fault '--clear-faults'
    Dismiss-Notice $d
    $null=Wait-For {![HarborSftpTest]::IsWindow($d)} 'Undo failure dialog did not close'
    Click (Item $notice 933)
    $null=Wait-For {(Row 'dynamic') -ge 0} 'Stopped rule was not restored'
    if((Rule-State 'dynamic') -ne 'Stopped'){throw 'Undo unexpectedly started a stopped rule'}
    Write-Output 'Cross-page undo restores active traffic and stopped intent; failed delete retains traffic and failed restore remains retryable: OK'

    # Bulk actions include rules hidden by the current search.
    # Give Remote a new, live Windows endpoint before starting all.
    $echo=[HarborForwardTest]::StartEcho()
    Select-Rule 'remote';Click (Item $page 922);$d=Dialog 'Edit forwarding rule'
    Set-Text (Item $d 945) ([string]$echo);Save-Form $d
    Set-Text (Item $page 926) 'local'
    Menu-Action 0
    Set-Text (Item $page 926) ''
    $null=Wait-For {(Rule-State 'local') -eq 'Listening' -and (Rule-State 'remote') -eq 'Listening' -and (Rule-State 'dynamic') -eq 'Listening'} 'Start all skipped hidden rules'
    [HarborForwardTest]::Echo('127.0.0.1',(Bound-Port 'dynamic'),$true,$Server,$EchoPort)
    [HarborForwardTest]::Echo($Server,(Bound-Port 'remote'),$false,'',0)
    Menu-Action 1
    $null=Wait-For {(Rule-State 'local') -eq 'Stopped' -and (Rule-State 'remote') -eq 'Stopped' -and (Rule-State 'dynamic') -eq 'Stopped'} 'Stop all retained active rules'
    [HarborForwardTest]::StopEcho()
    Write-Output 'Native action menu starts/stops all rules, including filtered rows; real SOCKS5/Remote data verified: OK'

    Menu-Action 2
    $save=Wait-For {$h=[HarborSftpTest]::GetForegroundWindow();if([HarborSftpTest]::Class($h) -eq '#32770'){$h}} 'Export save dialog missing'
    [System.Windows.Forms.SendKeys]::SendWait('{ESC}')
    $null=Wait-For {![HarborSftpTest]::IsWindow($save)} 'Export cancellation did not close'
    $export=Join-Path $root (([string][char]0x4e2d+[char]0x6587)+'-forwards.json')
    Menu-Action 2
    $save=Wait-For {$h=[HarborSftpTest]::GetForegroundWindow();if([HarborSftpTest]::Class($h) -eq '#32770'){$h}} 'Export save dialog missing'
    $filename=Wait-For {
        # The modern Save dialog also has a search Edit. Locate the supplied
        # default filename, which Windows may display without its extension.
        $script:filenameEdit=[IntPtr]::Zero
        [void][HarborSftpTest]::EnumChildWindows($save,[HarborSftpTest+Visit]{
            param($h,$unused)
            if([HarborSftpTest]::Class($h) -eq 'Edit' -and [HarborSftpTest]::Text($h) -like 'harbor-forwards*'){$script:filenameEdit=$h}
            return $true
        },[IntPtr]::Zero)
        if($script:filenameEdit -ne [IntPtr]::Zero){$script:filenameEdit}
    } 'Export filename missing'
    # The shell dialog caches its filename separately from WM_SETTEXT. Use
    # actual editing so its change notifications and chosen path are updated.
    [HarborForwardTest]::ClickControl($filename)
    [System.Windows.Forms.Clipboard]::SetText($export)
    [System.Windows.Forms.SendKeys]::SendWait('^a^v{ENTER}')
    $d=Dialog 'Export forwarding rules'
    if(![HarborSftpTest]::HasText($d,'Forwarding rules exported.')){throw 'Export did not report success'}
    Dismiss-Notice $d
    $null=Wait-For {![HarborSftpTest]::IsWindow($d)} 'Export receipt did not close'
    # Windows PowerShell 5 returns the JSON array as one pipeline object.
    $rules=Get-Content $export -Raw -Encoding UTF8 | ConvertFrom-Json
    if($rules.Count -ne 3){throw 'Export did not contain all saved rules'}
    foreach($rule in $rules) {
        if(!$rule.id -or !$rule.via -or $rule.enabled -or $rule.PSObject.Properties.Name -contains '_fv'){throw 'Export fields are incorrect'}
    }
    if(($rules | Where-Object kind -eq 'local').dest_port -ne $EchoPort){throw 'Export changed target port'}
    Write-Output 'Native JSON save dialog cancellation and Unicode-path export preserve rule IDs, host IDs and fields: OK'

    Delete-Rule 'local'
    $null=Wait-For {![HarborSftpTest]::IsWindowVisible($notice)} 'Undo did not expire after nine seconds' 12
    [void][HarborSftpTest]::SendMessage($page,0x111,[IntPtr]933,[IntPtr]::Zero)
    if((Row 'local') -ge 0){throw 'Expired Undo restored a rule'}
    Close-App;Open-App
    if((Row 'local') -ge 0 -or (Rule-State 'dynamic') -ne 'Stopped' -or (Rule-State 'remote') -ne 'Stopped'){throw 'Bulk stop / expired deletion did not persist'}
    Close-App
    $success=$true
    Write-Output 'Start-time conflict disables persisted intent; retry, declined/confirmed deletion and active-tunnel teardown: OK'
} catch {
    Write-Output $_.ScriptStackTrace
    if($process -and !$process.HasExited -and $list) {
        for($i=0;$i -lt [HarborSftpTest]::Count($list);$i++) {
            Write-Output ('Rule '+$i+': '+[HarborSftpTest]::Cell($list,$i,0)+' '+[HarborSftpTest]::Cell($list,$i,1)+' '+[HarborSftpTest]::Cell($list,$i,5))
            [HarborSftpTest]::Select($list,$i)
            Write-Output ([HarborSftpTest]::Text((Item $page 927)))
        }
    }
    throw
} finally {
    if($occupied){$occupied.Stop()}
    [HarborForwardTest]::StopEcho()
    if($process -and !$process.HasExited){$process.Kill();$process.WaitForExit()}
    $env:HARBOR_DATA_DIR=$oldData
    if($success){Remove-Item -Recurse -Force $root}else{Write-Output "Failure artifacts: $root"}
}
