param(
 [Parameter(Mandatory=$true)][string]$Server,
 [Parameter(Mandatory=$true)][string]$Username,
 [Parameter(Mandatory=$true)][string]$IdentityFile,
 [int]$Port=22,
 [string]$BuildDirectory='',
 [string]$Executable='',
 [string]$FixtureExecutable=''
)
# Explicitly authorizes the fixture fingerprint for this disposable session.
# The server must run a fixed command that prints HARBOR_REMOTE_OK then exits.
$ErrorActionPreference='Stop'
. "$PSScriptRoot/windows-close-helpers.ps1"
if (!$BuildDirectory) {$BuildDirectory=Join-Path $PSScriptRoot '../build-win'}
$BuildDirectory=(Resolve-Path $BuildDirectory).Path
$IdentityFile=(Resolve-Path $IdentityFile).Path
if (!$Executable) {$Executable=Join-Path $BuildDirectory 'windows/harbor.exe'}
$Executable=(Resolve-Path $Executable).Path
if (!$FixtureExecutable) {$FixtureExecutable=Join-Path $BuildDirectory 'windows/test-ssh.exe'}
$FixtureExecutable=(Resolve-Path $FixtureExecutable).Path
& $FixtureExecutable $Server $Port $Username $IdentityFile
if($LASTEXITCODE -ne 0) {throw 'Real SSH transport test failed'}
$oldData=$env:HARBOR_DATA_DIR
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class HarborUiTest {
    public delegate bool Visit(IntPtr h, IntPtr data);
    [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr h, Visit visit, IntPtr data);
    [DllImport("user32.dll")] public static extern int GetDlgCtrlID(IntPtr h);
    [DllImport("user32.dll")] public static extern IntPtr GetDlgItem(IntPtr h, int id);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsWindowEnabled(IntPtr h);
    [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern IntPtr FindWindow(string cls, string title);
    [DllImport("user32.dll")] static extern bool OpenClipboard(IntPtr owner);
    [DllImport("user32.dll")] static extern bool EmptyClipboard();
    [DllImport("user32.dll")] static extern bool CloseClipboard();
    public static void ClearClipboard() {
        if (OpenClipboard(IntPtr.Zero)) { try { EmptyClipboard(); } finally { CloseClipboard(); } }
    }
    public static IntPtr MainWindow() { return FindWindow("HarborWin32MainWindow", null); }
    public static IntPtr HostForm() { return FindWindow("HarborHostForm", null); }
    [DllImport("user32.dll",CharSet=CharSet.Unicode,EntryPoint="SendMessageW")]
    public static extern IntPtr SetText(IntPtr h,uint message,IntPtr w,string text);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h,System.Text.StringBuilder name,int size);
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

$directory=Join-Path $env:TEMP ('harbor-ssh-ui-'+[guid]::NewGuid())
$env:HARBOR_DATA_DIR=$directory
try {
 & $FixtureExecutable --seed $Server $Port $Username $IdentityFile
 if($LASTEXITCODE -ne 0) {throw 'Seed failed'}
 $p=Start-Process $Executable -PassThru
 if(!$p.WaitForInputIdle(10000)) {throw 'UI timeout'}
 $main=[IntPtr]::Zero
 $deadline=(Get-Date).AddSeconds(10)
 while($main -eq [IntPtr]::Zero -and (Get-Date) -lt $deadline) {
  $main=[HarborUiTest]::MainWindow()
  if($main -eq [IntPtr]::Zero) {Start-Sleep -Milliseconds 50}
 }
 if($main -eq [IntPtr]::Zero) {throw 'Main window missing'}
 $list=[HarborUiTest]::GetDlgItem($main,300)
 [void][HarborUiTest]::SendMessage($list,0x186,[IntPtr]::Zero,[IntPtr]::Zero)
 # Edit the seeded host using the same authentication controls as users.
 $edit=[HarborUiTest]::GetDlgItem($main,302)
 [void][HarborUiTest]::SendMessage($edit,0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
 $form=[HarborUiTest]::HostForm()
 if($form -eq [IntPtr]::Zero) {throw 'Host editor missing'}
 $auth=[HarborUiTest]::GetDlgItem($form,404)
 $identity=[HarborUiTest]::GetDlgItem($form,405)
 # Missing Vault key must leave the form open.
 [void][HarborUiTest]::SendMessage($auth,0x14E,[IntPtr]3,[IntPtr]::Zero)
 $save=[HarborUiTest]::GetDlgItem($form,411)
 [void][HarborUiTest]::SendMessage($save,0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
 if([HarborUiTest]::HostForm() -eq [IntPtr]::Zero) {throw 'Missing key was accepted'}
 # Invalid file must also leave the draft open.
 [void][HarborUiTest]::SendMessage($auth,0x14E,[IntPtr]2,[IntPtr]::Zero)
 [void][HarborUiTest]::SetText($identity,0xC,[IntPtr]::Zero,'C:\missing-harbor-test-key')
 [void][HarborUiTest]::SendMessage($save,0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
 if([HarborUiTest]::HostForm() -eq [IntPtr]::Zero) {throw 'Missing file was accepted'}
 [void][HarborUiTest]::SetText($identity,0xC,[IntPtr]::Zero,$IdentityFile)
 [void][HarborUiTest]::SendMessage($save,0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
 if([HarborUiTest]::HostForm() -ne [IntPtr]::Zero) {throw 'Valid identity file did not save'}
 'Authentication editor validation and private-key file save: OK'
 [void][HarborUiTest]::SendMessage($list,0x186,[IntPtr]::Zero,[IntPtr]::Zero)
 $connect=[HarborUiTest]::GetDlgItem($main,304)
 [void][HarborUiTest]::SendMessage($connect,0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
 Start-Sleep -Seconds 2
 Add-Type @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class SSHDialogs {
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(string cls,string title);
 [DllImport("user32.dll")] public static extern IntPtr GetWindow(IntPtr h,uint command);
 [DllImport("user32.dll",CharSet=CharSet.Unicode,EntryPoint="SendMessageW")] public static extern IntPtr ReadText(IntPtr h,uint message,IntPtr size,StringBuilder text);
 public static string Title(IntPtr h) {var s=new StringBuilder(1024);ReadText(h,0xD,(IntPtr)1024,s);return s.ToString();}
}
'@
 $dialog=[IntPtr]::Zero
 $deadline=(Get-Date).AddSeconds(10)
 while($dialog -eq [IntPtr]::Zero -and (Get-Date) -lt $deadline) {
  $dialog=[SSHDialogs]::FindWindow('#32770','SSH host identity')
  if($dialog -eq [IntPtr]::Zero) {Start-Sleep -Milliseconds 50}
 }
 if($dialog -eq [IntPtr]::Zero) {throw 'No host-key confirmation'}
 $terminal=[HarborUiTest]::Terminal()
 $yes=[HarborUiTest]::GetDlgItem($dialog,6)
 [void][HarborUiTest]::SendMessage($yes,0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
 $deadline=(Get-Date).AddSeconds(15)

 while((Get-Date) -lt $deadline -and [SSHDialogs]::Title($terminal) -notlike '*exited*') {Start-Sleep -Milliseconds 100}
 'SSH terminal title: '+[SSHDialogs]::Title($terminal)
 if([SSHDialogs]::Title($terminal) -notlike '*exited*') {throw 'SSH did not exit'}
 Close-HarborWindow $p
 if(!$p.WaitForExit(10000) -or $p.ExitCode -ne 0) {throw ('UI close failed exited='+$p.HasExited+' code='+$p.ExitCode)}
 'Native host connect, fingerprint confirmation, key authentication and SSH terminal exit: OK'
 # Restart the application on the same disposable Vault. A saved fingerprint
 # must bypass HOSTKEY confirmation, including after process restart.
 $p=Start-Process $Executable -PassThru
 if(!$p.WaitForInputIdle(10000)) {throw 'Restart timeout'}
 $main=[IntPtr]::Zero
 $deadline=(Get-Date).AddSeconds(10)
 while($main -eq [IntPtr]::Zero -and (Get-Date) -lt $deadline) {
  $main=[HarborUiTest]::MainWindow()
  if($main -eq [IntPtr]::Zero) {Start-Sleep -Milliseconds 50}
 }
 if($main -eq [IntPtr]::Zero) {throw 'Main window missing'}
 $list=[HarborUiTest]::GetDlgItem($main,300)
 [void][HarborUiTest]::SendMessage($list,0x186,[IntPtr]::Zero,[IntPtr]::Zero)
 # Switch this restarted connection to the imported Vault identity.
 $edit=[HarborUiTest]::GetDlgItem($main,302)
 [void][HarborUiTest]::SendMessage($edit,0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
 $form=[HarborUiTest]::HostForm()
 $auth=[HarborUiTest]::GetDlgItem($form,404)
 [void][HarborUiTest]::SendMessage($auth,0x14E,[IntPtr]3,[IntPtr]::Zero)
 $keys=[HarborUiTest]::GetDlgItem($form,407)
 [void][HarborUiTest]::SendMessage($keys,0x14E,[IntPtr]::Zero,[IntPtr]::Zero)
 $save=[HarborUiTest]::GetDlgItem($form,411)
 [void][HarborUiTest]::SendMessage($save,0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
 if([HarborUiTest]::HostForm() -ne [IntPtr]::Zero) {throw 'Vault identity did not save'}
 [void][HarborUiTest]::SendMessage($list,0x186,[IntPtr]::Zero,[IntPtr]::Zero)
 $connect=[HarborUiTest]::GetDlgItem($main,304)
 [void][HarborUiTest]::SendMessage($connect,0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
 $deadline=(Get-Date).AddSeconds(15)
 $terminal=[HarborUiTest]::Terminal()
 while((Get-Date) -lt $deadline -and [SSHDialogs]::Title($terminal) -notlike '*exited*') {
  if([SSHDialogs]::FindWindow('#32770','SSH host identity') -ne [IntPtr]::Zero) {
   throw 'Saved fingerprint was not retained'
  }
  Start-Sleep -Milliseconds 50
 }
 if([SSHDialogs]::Title($terminal) -notlike '*exited*') {throw 'Trusted reconnect did not exit'}
 # Reconnect in place, retaining both previous output and the tab identity.
 $workspace=[HarborUiTest]::GetDlgItem($main,580)
 $tabs=[HarborUiTest]::GetDlgItem($workspace,581)
 $reconnect=[HarborUiTest]::GetDlgItem($workspace,584)
 if(![HarborUiTest]::IsWindowEnabled($reconnect)) {throw 'Reconnect is disabled after exit'}
 [void][HarborUiTest]::SendMessage($reconnect,0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
 if([HarborUiTest]::Terminal() -ne $terminal -or
    [HarborUiTest]::SendMessage($tabs,0x1304,[IntPtr]::Zero,[IntPtr]::Zero).ToInt64() -ne 1) {
  throw 'Reconnect replaced the tab window or added a duplicate'
 }
 $deadline=(Get-Date).AddSeconds(15)
 while((Get-Date) -lt $deadline -and [SSHDialogs]::Title($terminal) -notlike '*exited*') {
  if([SSHDialogs]::FindWindow('#32770','SSH host identity') -ne [IntPtr]::Zero) {throw 'Reconnect lost saved host trust'}
  Start-Sleep -Milliseconds 50
 }
 if([SSHDialogs]::Title($terminal) -notlike '*exited*') {throw 'In-place SSH reconnect did not finish'}
 $deadline=(Get-Date).AddSeconds(3)
 do {
  [void][HarborUiTest]::SendMessage($terminal,0x111,[IntPtr]612,[IntPtr]::Zero)
  [void][HarborUiTest]::SendMessage($terminal,0x301,[IntPtr]::Zero,[IntPtr]::Zero)
  try {$history=Get-Clipboard -Raw -ErrorAction Stop; break} catch {Start-Sleep -Milliseconds 50}
 } while((Get-Date) -lt $deadline)
 if(([regex]::Matches($history,'HARBOR_REMOTE_OK')).Count -lt 2 -or $history -notlike '*starts a new shell*') {
  throw ('Reconnect did not retain prior terminal output: '+$history)
 }
 'Same-tab SSH reconnect, saved trust, fresh Vault authentication and retained history: OK'
 # Top-bar Enter parses IPv6 into a reviewable draft without persisting it.
 $quick=[HarborUiTest]::GetDlgItem($main,200)
 [void][HarborUiTest]::SetText($quick,0xC,[IntPtr]::Zero,'ssh sample@[::1]:2222')
 [void][HarborUiTest]::SendMessage($quick,0x100,[IntPtr]13,[IntPtr]::Zero)
 $form=[HarborUiTest]::HostForm()
 if($form -eq [IntPtr]::Zero) {throw 'Quick connect did not open'}
 if([SSHDialogs]::Title([HarborUiTest]::GetDlgItem($form,401)) -ne '::1' -or
    [SSHDialogs]::Title([HarborUiTest]::GetDlgItem($form,402)) -ne 'sample' -or
    [SSHDialogs]::Title([HarborUiTest]::GetDlgItem($form,403)) -ne '2222') {
  throw 'IPv6 draft was not parsed correctly'
 }
 [void][HarborUiTest]::SendMessage($form,0x10,[IntPtr]::Zero,[IntPtr]::Zero)
 # Actual quick connection via a Vault identity, without saving the host.
 [void][HarborUiTest]::SendMessage($terminal,0x10,[IntPtr]::Zero,[IntPtr]::Zero)
 [void][HarborUiTest]::SetText($quick,0xC,[IntPtr]::Zero,('ssh '+$Username+'@'+$Server+':'+$Port))
 [void][HarborUiTest]::SendMessage($quick,0x100,[IntPtr]13,[IntPtr]::Zero)
 $form=[HarborUiTest]::HostForm()
 $auth=[HarborUiTest]::GetDlgItem($form,404)
 [void][HarborUiTest]::SendMessage($auth,0x14E,[IntPtr]3,[IntPtr]::Zero)
 $keys=[HarborUiTest]::GetDlgItem($form,407)
 [void][HarborUiTest]::SendMessage($keys,0x14E,[IntPtr]::Zero,[IntPtr]::Zero)
 $once=[HarborUiTest]::GetDlgItem($form,412)
 if($once -eq [IntPtr]::Zero) {throw 'Connect once action missing'}
 [void][HarborUiTest]::SendMessage($once,0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
 $terminal=[HarborUiTest]::Terminal()
 $deadline=(Get-Date).AddSeconds(15)
 while((Get-Date) -lt $deadline -and [SSHDialogs]::Title($terminal) -notlike '*exited*') {
  if([SSHDialogs]::FindWindow('#32770','SSH host identity') -ne [IntPtr]::Zero) {
   throw 'Quick connection did not use saved trust'
  }
  if($terminal -eq [IntPtr]::Zero) {$terminal=[HarborUiTest]::Terminal()}
  Start-Sleep -Milliseconds 50
 }
 if([SSHDialogs]::Title($terminal) -notlike '*exited*') {throw ('Quick connection did not finish hwnd='+$terminal+' title='+[SSHDialogs]::Title($terminal)+' form='+[HarborUiTest]::HostForm())}
 [void][HarborUiTest]::SetText($quick,0xC,[IntPtr]::Zero,'')
 if([HarborUiTest]::SendMessage($list,0x18B,[IntPtr]::Zero,[IntPtr]::Zero).ToInt64() -ne 1) {
  throw 'Temporary connection persisted a host'
 }
 'Quick connect IPv6 review, cancellation and real SSH without persisting a host: OK'
 # Save a separate quick-connect draft and check it appears in Hosts.
 [void][HarborUiTest]::SetText($quick,0xC,[IntPtr]::Zero,'saved-user@example.invalid:2200')
 [void][HarborUiTest]::SendMessage($quick,0x100,[IntPtr]13,[IntPtr]::Zero)
 $form=[HarborUiTest]::HostForm()
 $save=[HarborUiTest]::GetDlgItem($form,411)
 [void][HarborUiTest]::SendMessage($save,0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
 if([HarborUiTest]::HostForm() -ne [IntPtr]::Zero) {throw 'Quick draft did not save'}
 [void][HarborUiTest]::SendMessage($quick,0x100,[IntPtr]27,[IntPtr]::Zero)
 if([SSHDialogs]::Title($quick) -ne '' -or
    [HarborUiTest]::SendMessage($list,0x18B,[IntPtr]::Zero,[IntPtr]::Zero).ToInt64() -ne 2) {
  throw ('Saved quick draft or Escape filter reset failed text='+[SSHDialogs]::Title($quick)+' count='+[HarborUiTest]::SendMessage($list,0x18B,[IntPtr]::Zero,[IntPtr]::Zero))
 }
 'Quick draft save and Escape search reset: OK'

 Close-HarborWindow $p
 if(!$p.WaitForExit(10000) -or $p.ExitCode -ne 0) {throw 'Restarted UI close failed'}
 'Saved fingerprint and Vault key reconnect after application restart: OK'
 & $FixtureExecutable --check-logs 4
 if($LASTEXITCODE -ne 0) {throw 'Connection logs failed'}

} finally {
 if($p -and !$p.HasExited) {$p.Kill();$p.WaitForExit()}
 $env:HARBOR_DATA_DIR=$oldData
 if(Test-Path $directory) {Remove-Item -Recurse -Force $directory}
}
