param(
    [Parameter(Mandatory=$true)][string]$Server,
    [int]$Port=22348,
    [Parameter(Mandatory=$true)][string]$Username,
    [Parameter(Mandatory=$true)][string]$IdentityFile,
    [int]$EchoPort=22349,
    [string]$Executable="$PSScriptRoot/../build-win/windows/harbor.exe",
    [string]$SeedExecutable="$PSScriptRoot/../build-win/windows/test-ssh.exe"
)
. "$PSScriptRoot/test-windows-forward.ps1" -HelpersOnly -Server $Server -Port $Port -Username $Username -IdentityFile $IdentityFile -EchoPort $EchoPort -Executable $Executable -SeedExecutable $SeedExecutable
# Only the explicitly supplied disposable SSH fixture passes through this
# loopback proxy. Cutting its sockets does not affect RDP or other networking.
Add-Type @'
using System;
using System.Collections.Generic;
using System.Net;
using System.Net.Sockets;
using System.Threading;
public static class HarborForwardRelay {
    class Pair { public TcpClient incoming, outgoing; }
    static readonly object gate=new object();
    static readonly List<Pair> pairs=new List<Pair>();
    static TcpListener listener;
    static Thread acceptor;
    static bool online=true, stopped;
    static int attempts;
    static string host;
    static int port;
    static void Copy(TcpClient source,TcpClient target) {
        try {
            var input=source.GetStream();var output=target.GetStream();
            byte[] bytes=new byte[32768];int count;
            while((count=input.Read(bytes,0,bytes.Length))>0) output.Write(bytes,0,count);
        } catch(System.IO.IOException) {} catch(SocketException) {} catch(ObjectDisposedException) {}
        finally {source.Close();target.Close();}
    }
    static void Serve(Pair pair) {
        try {
            var pending=pair.outgoing.BeginConnect(host,port,null,null);
            using(pending.AsyncWaitHandle) {
                if(!pending.AsyncWaitHandle.WaitOne(5000))return;
                pair.outgoing.EndConnect(pending);
            }
            var reverse=new Thread(()=>Copy(pair.outgoing,pair.incoming));
            reverse.IsBackground=true;reverse.Start();
            Copy(pair.incoming,pair.outgoing);reverse.Join(5000);
        } catch(SocketException) {} catch(ObjectDisposedException) {}
        finally {
            pair.incoming.Close();pair.outgoing.Close();
            lock(gate){pairs.Remove(pair);}
        }
    }
    static void Accept() {
        try {
            while(true) {
                var incoming=listener.AcceptTcpClient();
                Interlocked.Increment(ref attempts);
                lock(gate) {
                    if(!online || stopped){incoming.Close();continue;}
                    var pair=new Pair {incoming=incoming,outgoing=new TcpClient()};
                    pairs.Add(pair);
                    var worker=new Thread(()=>Serve(pair));worker.IsBackground=true;worker.Start();
                }
            }
        } catch(SocketException) {} catch(ObjectDisposedException) {}
    }
    public static int Start(string destination,int destinationPort) {
        host=destination;port=destinationPort;online=true;stopped=false;attempts=0;
        listener=new TcpListener(IPAddress.Loopback,0);listener.Start();
        int bound=((IPEndPoint)listener.LocalEndpoint).Port;
        acceptor=new Thread(Accept);acceptor.IsBackground=true;acceptor.Start();return bound;
    }
    public static int Attempts {get {return Interlocked.CompareExchange(ref attempts,0,0);}}
    public static void Available(bool value) {
        lock(gate) {
            online=value;
            if(!value)foreach(var pair in pairs){pair.incoming.Close();pair.outgoing.Close();}
        }
    }
    public static void Stop() {
        lock(gate){stopped=true;}
        Available(false);
        if(listener!=null){listener.Stop();acceptor.Join(5000);listener=null;}
    }
}
'@
function Assert-Traffic {
    [HarborForwardTest]::Echo('127.0.0.1',(Bound-Port 'local'),$false,$Server,$EchoPort)
    [HarborForwardTest]::Echo('127.0.0.1',(Bound-Port 'dynamic'),$true,$Server,$EchoPort)
    [HarborForwardTest]::Echo($Server,(Bound-Port 'remote'),$false,'',0)
}
function All-States([string]$State) {
    (Rule-State 'local') -eq $State -and (Rule-State 'remote') -eq $State -and (Rule-State 'dynamic') -eq $State
}
$oldData=$env:HARBOR_DATA_DIR;$root=Join-Path $env:TEMP ('harbor-forward-recovery-'+[guid]::NewGuid())
$process=$null;$success=$false
try {
    New-Item -ItemType Directory $root | Out-Null
    $env:HARBOR_DATA_DIR=Join-Path $root 'vault'
    $relay=[HarborForwardRelay]::Start($Server,$Port)
    $echo=[HarborForwardTest]::StartEcho()
    & $SeedExecutable --seed 127.0.0.1 $relay $Username $IdentityFile
    if($LASTEXITCODE){throw 'Could not seed recovery fixture'}
    Open-App
    New-Rule 0 '127.0.0.1' $Server $EchoPort $false
    New-Rule 1 '0.0.0.0' '127.0.0.1' $echo $false
    New-Rule 2 '127.0.0.1' '' 0 $false
    Start-Rule 'local';Start-Rule 'remote';Start-Rule 'dynamic'
    Assert-Traffic

    [HarborForwardRelay]::Available($false)
    $null=Wait-For {All-States 'Reconnecting'} 'Dropped SSH tunnels did not enter reconnecting'
    Select-Rule 'local'
    if([HarborSftpTest]::IsWindowEnabled((Item $page 922)) -or ![HarborSftpTest]::IsWindowEnabled((Item $page 924))){throw 'Reconnecting rule cannot be stopped or permits editing'}
    $attempts=[HarborForwardRelay]::Attempts
    $null=Wait-For {[HarborForwardRelay]::Attempts -ge $attempts+3} 'No automatic network retry' 8
    # Repeated failures must back off, and must not create a busy retry loop.
    Start-Sleep -Seconds 6
    if([HarborForwardRelay]::Attempts -gt $attempts+12){throw 'Network failures cause a retry storm'}
    [HarborForwardRelay]::Available($true)
    $null=Wait-For {All-States 'Listening'} 'Tunnels did not recover automatically' 40
    Assert-Traffic
    Write-Output 'Actual SSH socket loss: all three rule types back off, reconnect with saved trust and carry binary half-close traffic again: OK'

    [HarborForwardRelay]::Available($false)
    $null=Wait-For {All-States 'Reconnecting'} 'Second disconnection was not detected'
    Stop-Rule 'dynamic'
    Close-App
    [HarborForwardRelay]::Available($true)
    Open-App
    $null=Wait-For {(Rule-State 'local') -eq 'Listening' -and (Rule-State 'remote') -eq 'Listening'} 'Reconnecting enabled intent was lost at restart'
    if((Rule-State 'dynamic') -ne 'Stopped'){throw 'User stop was undone after restart'}
    [HarborForwardTest]::Echo('127.0.0.1',(Bound-Port 'local'),$false,$Server,$EchoPort)
    [HarborForwardTest]::Echo($Server,(Bound-Port 'remote'),$false,'',0)
    Write-Output 'Enabled intent survives exit while offline; a user-stopped retry stays stopped after restart: OK'

    [HarborForwardRelay]::Available($false)
    $null=Wait-For {(Rule-State 'local') -eq 'Reconnecting' -and (Rule-State 'remote') -eq 'Reconnecting'} 'Final disconnection was not detected'
    Delete-Rule 'remote'
    Click (Item (Item $main 929) 933)
    $null=Wait-For {(Rule-State 'remote') -eq 'Reconnecting'} 'Undo lost reconnecting intent'
    Menu-Action 1
    $null=Wait-For {All-States 'Stopped'} 'Stop all did not cancel queued retries'
    $attempts=[HarborForwardRelay]::Attempts
    [HarborForwardRelay]::Available($true)
    Start-Sleep -Seconds 4
    if(!(All-States 'Stopped') -or [HarborForwardRelay]::Attempts -ne $attempts){throw 'Cancelled retry reconnected'}
    # A stopped retry can be edited and explicitly started normally.
    Select-Rule 'local';Click (Item $page 922);$d=Dialog 'Edit forwarding rule'
    Set-Text (Item $d 943) '0';Save-Form $d
    Start-Rule 'local'
    [HarborForwardTest]::Echo('127.0.0.1',(Bound-Port 'local'),$false,$Server,$EchoPort)
    [HarborForwardRelay]::Available($false)
    $null=Wait-For {(Rule-State 'local') -eq 'Reconnecting'} 'Local did not enter final retry'
    & $SeedExecutable --retarget-forward-fixture
    if($LASTEXITCODE){throw 'Could not update disposable forwarding fixture'}
    $null=Wait-For {(Rule-State 'local') -eq 'Stopped'} 'Concurrent endpoint edit did not cancel retry'
    $attempts=[HarborForwardRelay]::Attempts
    [HarborForwardRelay]::Available($true)
    Start-Sleep -Seconds 3
    if((Rule-State 'local') -ne 'Stopped' -or [HarborForwardRelay]::Attempts -ne $attempts){throw 'Retry silently used a changed endpoint'}
    Select-Rule 'local';Click (Item $page 922);$d=Dialog 'Edit forwarding rule'
    if([HarborSftpTest]::Text((Item $d 945)) -ne '1'){throw 'Concurrent fixture edit was not saved'}
    Set-Text (Item $d 945) ([string]$EchoPort);Save-Form $d
    Start-Rule 'local'
    [HarborForwardTest]::Echo('127.0.0.1',(Bound-Port 'local'),$false,$Server,$EchoPort)
    Stop-Rule 'local';Close-App
    $success=$true
    Write-Output 'Delete/undo retains retry intent; stop all cancels retries; concurrent endpoint edits stop instead of retargeting; explicit edit/start recovers: OK'
} catch {
    Write-Output $_.ScriptStackTrace
    if($process -and !$process.HasExited) {
        foreach($kind in @('local','remote','dynamic')) {
            if((Row $kind) -ge 0){Select-Rule $kind;Write-Output ($kind+': '+[HarborSftpTest]::Text((Item $page 927)))}
        }
    }
    throw
} finally {
    if($process -and !$process.HasExited){$process.Kill();$process.WaitForExit()}
    [HarborForwardRelay]::Stop();[HarborForwardTest]::StopEcho()
    $env:HARBOR_DATA_DIR=$oldData
    if($success){Remove-Item -Recurse -Force $root}else{Write-Output "Failure artifacts: $root"}
}
