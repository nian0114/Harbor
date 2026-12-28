param(
    [Parameter(Mandatory=$true)][string]$Server,
    [int]$Port=22350,
    [Parameter(Mandatory=$true)][string]$Username,
    [Parameter(Mandatory=$true)][string]$IdentityFile,
    [string]$Executable="$PSScriptRoot/../build-win/windows/harbor.exe",
    [string]$SeedExecutable="$PSScriptRoot/../build-win/windows/test-ssh.exe"
)
# Disposable Vault; the dedicated SSH key runs test-windows-broadcast-peer.py.
. "$PSScriptRoot/test-windows-workspace.ps1" -HelpersOnly -Server $Server -Port $Port -Username $Username -IdentityFile $IdentityFile -Executable $Executable -SeedExecutable $SeedExecutable
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class HarborNavigationTest {
    [DllImport("user32.dll")] static extern void keybd_event(byte key,byte scan,uint flags,UIntPtr extra);
    [DllImport("user32.dll")] public static extern bool EnableWindow(IntPtr h,bool enabled);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h,int show);
    public static void Key(byte key,bool down,bool extended=false) {
        keybd_event(key,0,(down?0u:2u)|(extended?1u:0u),UIntPtr.Zero);
        System.Threading.Thread.Sleep(100);
    }
}
'@
function Nav([int]$Index) {Item $navigation (100+$Index)}
function Expect-Page([string]$Name) {
    $null=Wait-For {[HarborSftpTest]::Text((Item $main 201)) -eq $Name} "Wrong page, expected $Name"
}
function Expect-Revealed([IntPtr]$Button) {
    $r=[HarborWorkspaceTest]::Rect($Button);$v=[HarborWorkspaceTest]::Rect($navigation)
    if($r.top -lt $v.top -or $r.bottom -gt $v.bottom -or $r.left -lt $v.left -or $r.right -gt $v.right){throw 'Focused navigation item was clipped'}
}
function Space-Cancel([scriptblock]$Change) {
    Click (Nav 0);Expect-Page 'Hosts';Focus (Nav 8)
    try {
        [HarborNavigationTest]::Key(32,$true)
        Expect-Page 'Hosts'
        & $Change
    } finally {[HarborNavigationTest]::Key(32,$false)}
    Start-Sleep -Milliseconds 150
    Expect-Page 'Hosts'
}
$oldData=$env:HARBOR_DATA_DIR;$oldShell=$env:HARBOR_SHELL
$oldClipboard=Get-Clipboard -Raw -ErrorAction SilentlyContinue
$root=Join-Path $env:TEMP ('harbor-navigation-'+[guid]::NewGuid())
$process=$null;$success=$false
try {
    New-Item -ItemType Directory $root | Out-Null
    $env:HARBOR_DATA_DIR=Join-Path $root 'vault';$env:HARBOR_SHELL=Join-Path $env:SystemRoot 'System32/cmd.exe'
    & $SeedExecutable --seed $Server $Port $Username $IdentityFile
    if($LASTEXITCODE){throw 'Could not seed navigation fixture'}
    $process=Start-Process (Resolve-Path $Executable).Path -PassThru
    $main=Wait-For {$process.Refresh();$h=$process.MainWindowHandle;if($h -ne [IntPtr]::Zero -and (Item $h 580) -ne [IntPtr]::Zero){$h}} 'Missing main'
    [HarborForwardTest]::Activate($main);[HarborForwardKeys]::EnglishLayout($main)
    $workspace=Item $main 580;$tabs=Item $workspace 581;$quick=Item $main 200
    $navigation=[HarborWorkspaceTest]::Control($main,203)
    if($navigation -eq [IntPtr]::Zero){throw 'Missing native navigation viewport'}
    Focus $quick;Keys '+{TAB}';Expect-Focus (Nav 8)
    for($i=7;$i -ge 0;$i--) {Keys '+{TAB}';Expect-Focus (Nav $i)}
    for($i=1;$i -lt 9;$i++) {Keys '{TAB}';Expect-Focus (Nav $i)}
    Keys '{TAB}';Expect-Focus $quick
    Keys '{TAB}';Expect-Focus (Item $main 532)
    Keys '{TAB}';Expect-Focus (Item $main 301)
    Keys '{ENTER}';$dialog=Dialog 'New host';Keys '{ESC}'
    $null=Wait-For {![HarborSftpTest]::IsWindow($dialog)} 'Host editor did not cancel'
    Expect-Focus (Item $main 301)
    'Native Tab/Shift-Tab traverses all navigation items and main-page actions; Enter opens and cancels the real host editor: OK'

    Focus (Nav 8)
    try {
        [HarborNavigationTest]::Key(13,$true,$true)
        Expect-Page 'Appearance & Settings'
        Set-Text (Item $main 512) '19'
        for($i=0;$i -lt 4;$i++){[HarborNavigationTest]::Key(13,$true,$true)}
        if([HarborSftpTest]::Text((Item $main 512)) -ne '19'){throw 'Repeated Enter rerouted and discarded the settings draft'}
    } finally {[HarborNavigationTest]::Key(13,$false,$true)}
    Focus (Nav 0);Keys '{ENTER}';Expect-Page 'Hosts'
    Focus (Nav 8)
    try {
        [HarborNavigationTest]::Key(32,$true)
        for($i=0;$i -lt 4;$i++){[HarborNavigationTest]::Key(32,$true)}
        Expect-Page 'Hosts'
    } finally {[HarborNavigationTest]::Key(32,$false)}
    Expect-Page 'Appearance & Settings';Expect-Focus (Nav 8)
    'Return/keypad Enter routes once; Space routes only on release and held repeats do not rebuild the page: OK'

    Space-Cancel {Focus $quick}
    Space-Cancel {$null=[HarborNavigationTest]::EnableWindow((Nav 8),$false);$null=[HarborNavigationTest]::EnableWindow((Nav 8),$true)}
    Space-Cancel {$null=[HarborNavigationTest]::EnableWindow($navigation,$false);$null=[HarborNavigationTest]::EnableWindow($navigation,$true)}
    Space-Cancel {$null=[HarborNavigationTest]::ShowWindow($navigation,0);$null=[HarborNavigationTest]::ShowWindow($navigation,5)}
    Space-Cancel {$null=Send $main 0x1C 0;$null=Send $main 0x1C 1}
    $null=[HarborNavigationTest]::EnableWindow((Nav 8),$false)
    Click (Nav 8);Start-Sleep -Milliseconds 150;Expect-Page 'Hosts'
    $null=[HarborNavigationTest]::EnableWindow((Nav 8),$true)
    $null=[HarborNavigationTest]::EnableWindow($navigation,$false)
    Click (Nav 8);Start-Sleep -Milliseconds 150;Expect-Page 'Hosts'
    $null=[HarborNavigationTest]::EnableWindow($navigation,$true)
    $null=[HarborNavigationTest]::ShowWindow($navigation,0)
    Click (Nav 8);Start-Sleep -Milliseconds 150;Expect-Page 'Hosts'
    $null=[HarborNavigationTest]::ShowWindow($navigation,5)
    Focus (Nav 8);Keys ' ';Expect-Page 'Appearance & Settings'
    'Focus loss, disable/re-enable, hide/show and activation loss cancel pending Space; hidden/disabled native Press is refused: OK'

    # Exercise the navigation viewport independently of the main shell's
    # current minimum size. This does not claim 640 x 420 window parity.
    $null=[HarborSftpTest]::SetWindowPos($navigation,[IntPtr]::Zero,0,82,228,134,0x14)
    Focus (Nav 0);Expect-Revealed (Nav 0)
    for($i=1;$i -lt 9;$i++) {Keys '{TAB}';Expect-Focus (Nav $i);Expect-Revealed (Nav $i)}
    for($i=7;$i -ge 0;$i--) {Keys '+{TAB}';Expect-Focus (Nav $i);Expect-Revealed (Nav $i)}
    'Clipped navigation viewport scrolls forward/backward to reveal every focused native button: OK'

    Click (Nav 3);Expect-Page 'Port Forwarding'
    Focus $quick;Keys '+{TAB}';Expect-Focus (Nav 8)
    Keys '{TAB}';Expect-Focus $quick;Keys '{TAB}';Expect-Focus (Item $main 532)
    Keys '{TAB}';Expect-Focus (Item (Item $main 919) 921)
    Click (Nav 1);$null=Send $main 0x111 530
    $local=Wait-For {$h=@(Terminals);if($h.Count -eq 1){$h[0]}} 'Missing Local'
    Paste $local ('set HARBOR_PANE=NAV'+[char]13);Marker $local 'NAV'
    Split $local;$picker=@(Pickers)[0]
    $null=Send (Item $picker 591) 0x186;Click (Item $picker 592)
    $peer=Wait-For {
        $trust=[HarborSftpTest]::Dialog($process.Id,'SSH host identity')
        if($trust -ne [IntPtr]::Zero){Click (Item $trust 6)}
        $h=@(Terminals | Where-Object {$_ -ne $local})
        if($h.Count -eq 1 -and [HarborSftpTest]::Text($h[0]) -match ' SSH$'){$h[0]}
    } 'Missing SSH navigation peer' 30
    Assert-History $peer 'HARBOR_BROADCAST_PEER_READY';Focus $peer;Keys '{ESC}'
    Keys '{TAB}';Assert-History $peer 'INPUT_HEX=09;';Focus $peer;Keys '{ESC}'
    Click (Nav 0);Expect-Page 'Hosts';Click (Nav 1);Expect-Page 'Sessions';Focus $peer;Keys 'x'
    Assert-History $peer 'INPUT_HEX=0978;'
    Marker $local 'NAV'
    'Forwarding traversal remains intact; terminal Tab still sends byte 09 and navigation retains real SSH/ConPTY sessions: OK'
    Space-Cancel {
        $button=Nav 8;$null=Send $button 0x10
        $null=Wait-For {![HarborSftpTest]::IsWindow($button)} 'Pressed navigation control did not close'
    }
    'Removing the pressed navigation control cancels its pending action: OK'
    Close-HarborWindow $process
    if($process.ExitCode -ne 0){throw 'Navigation teardown failed'}
    $success=$true
} catch {
    Write-Output $_.ScriptStackTrace
    if($peer -and [HarborSftpTest]::IsWindow($peer)) {
        $null=Send $peer 0x111 612;$null=Send $peer 0x301;Get-Clipboard -Raw
    }
    throw
} finally {
    if($process -and !$process.HasExited){$process.Kill();$process.WaitForExit()}
    $env:HARBOR_DATA_DIR=$oldData;$env:HARBOR_SHELL=$oldShell
    if($null -ne $oldClipboard){Set-Clipboard -Value $oldClipboard}
    if($success){Remove-Item -LiteralPath $root -Recurse -Force}else{Write-Output "Retained fixture: $root"}
}
