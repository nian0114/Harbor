param(
    [Parameter(Mandatory=$true)][string]$Server,
    [int]$Port=22350,
    [Parameter(Mandatory=$true)][string]$Username,
    [Parameter(Mandatory=$true)][string]$IdentityFile,
    [string]$Executable="$PSScriptRoot/../build-win/windows/harbor.exe",
    [string]$SeedExecutable="$PSScriptRoot/../build-win/windows/test-ssh.exe"
)
# Use a disposable SSH key forced to test-windows-broadcast-peer.py so leaked
# selection keys can be checked byte-for-byte rather than inferred from focus.
. "$PSScriptRoot/test-windows-workspace.ps1" -HelpersOnly -Server $Server -Port $Port -Username $Username -IdentityFile $IdentityFile -Executable $Executable -SeedExecutable $SeedExecutable
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class HarborTabKeysTest {
    [DllImport("user32.dll")] static extern void keybd_event(byte key,byte scan,uint flags,UIntPtr extra);
    public static void Key(byte key,bool down,bool extended=false) {
        keybd_event(key,0,(down?0u:2u)|(extended?1u:0u),UIntPtr.Zero);
    }
}
'@
function Expect-Tab([int]$Index) {
    $null=Wait-For {(Send $tabs 0x130B) -eq $Index} "Wrong selected tab, expected $Index"
}
function Hold-Activation([byte]$Key,[bool]$Extended=$false) {
    Focus $tabs
    try {
        [HarborTabKeysTest]::Key($Key,$true,$Extended)
        Expect-Focus $peer
        for($i=0;$i -lt 5;$i++) {
            [HarborTabKeysTest]::Key($Key,$true,$Extended)
            Start-Sleep -Milliseconds 80
        }
    } finally {[HarborTabKeysTest]::Key($Key,$false,$Extended)}
    Start-Sleep -Milliseconds 100
}
function Expect-Hex([string]$Expected) {
    $null=Wait-For {
        $null=Send $peer 0x111 612;$null=Send $peer 0x301
        $copy=(Get-Clipboard -Raw) -replace '[\r\n]',''
        $null=Send $peer 0x100 27
        $found=[regex]::Matches($copy,'INPUT_HEX=([a-f0-9]*);')
        $found.Count -gt 0 -and $found[$found.Count-1].Groups[1].Value -eq $Expected
    } "Tab selection leaked or swallowed terminal input: $Expected"
}
$oldData=$env:HARBOR_DATA_DIR;$oldShell=$env:HARBOR_SHELL
$oldClipboard=Get-Clipboard -Raw -ErrorAction SilentlyContinue
$root=Join-Path $env:TEMP ('harbor-tab-keys-'+[guid]::NewGuid())
$process=$null;$success=$false
try {
    New-Item -ItemType Directory $root | Out-Null
    $env:HARBOR_DATA_DIR=Join-Path $root 'vault';$env:HARBOR_SHELL=Join-Path $env:SystemRoot 'System32/cmd.exe'
    & $SeedExecutable --seed $Server $Port $Username $IdentityFile
    if($LASTEXITCODE){throw 'Could not seed tab keyboard fixture'}
    $process=Start-Process (Resolve-Path $Executable).Path -PassThru
    $main=Wait-For {$process.Refresh();$h=$process.MainWindowHandle;if($h -ne [IntPtr]::Zero -and (Item $h 580) -ne [IntPtr]::Zero){$h}} 'Missing main'
    [HarborForwardTest]::Activate($main);[HarborForwardKeys]::EnglishLayout($main)
    $workspace=Item $main 580;$tabs=Item $workspace 581
    $null=Send $main 0x111 530
    $a=Wait-For {$h=@(Terminals);if($h.Count -eq 1){$h[0]}} 'Missing Local'
    Paste $a ('set HARBOR_PANE=A'+[char]13);Marker $a 'A'
    Focus $a;Keys '{F6}';Expect-Focus $tabs
    Keys '{ENTER}';Expect-Focus $a;Expect-Tab 0
    Focus $tabs;Keys ' ';Expect-Focus $a;Expect-Tab 0
    $null=Send $main 0x111 531
    $file=Wait-For {$h=[HarborSftpTest]::Descendant($workspace,'HarborSftpTab',$true);if($h -ne [IntPtr]::Zero){$h}} 'Missing SFTP'
    $null=Send $main 0x111 530
    $b=Wait-For {$h=@(Terminals | Where-Object {$_ -ne $a});if($h.Count -eq 1){$h[0]}} 'Missing second Local'
    Paste $b ('set HARBOR_PANE=B'+[char]13);Marker $b 'B'
    Focus $b;Keys '{F6}{LEFT}';Expect-Tab 1;Expect-Focus $tabs
    Keys '{LEFT}';Expect-Tab 0;Expect-Focus $tabs
    Keys '{END}';Expect-Tab 2;Expect-Focus $tabs
    Keys '{HOME}';Expect-Tab 0;Expect-Focus $tabs
    Keys '{RIGHT}{RIGHT}{ENTER}';Expect-Tab 2;Expect-Focus $b
    Marker $a 'A';Marker $b 'B'
    'F6, Return/Space and retained-focus Left/Right/Home/End navigation across Local/SFTP tabs: OK'

    Split $b;$picker=@(Pickers)[0]
    $null=Send (Item $picker 591) 0x186;Click (Item $picker 592)
    $peer=Wait-For {
        $trust=[HarborSftpTest]::Dialog($process.Id,'SSH host identity')
        if($trust -ne [IntPtr]::Zero){Click (Item $trust 6)}
        $h=@(Terminals | Where-Object {$_ -ne $b})
        if($h.Count -eq 1 -and [HarborSftpTest]::Text($h[0]) -match ' SSH$'){$h[0]}
    } 'Missing raw SSH peer' 30
    Assert-History $peer 'HARBOR_BROADCAST_PEER_READY';Focus $peer;Keys '{ESC}'
    Hold-Activation 13
    Hold-Activation 13 $true
    Hold-Activation 32
    Focus $peer;Keys 'x';Expect-Hex '78'
    Keys '{ENTER}';Expect-Hex '780d'
    Keys ' ';Expect-Hex '780d20'
    if((Send $tabs 0x1304) -ne 3){throw 'Keyboard selection created or closed tabs'}
    'Return, keypad Enter and Space activate once; held repeats send zero SSH bytes and later real presses work: OK'

    # Tab removal changes indices: a fresh activation must resolve the current
    # native tab, never an index retained from an earlier key event.
    Focus $tabs;$null=Send $a 0x10
    Expect-Tab 1;Expect-Focus $tabs
    Keys '{ENTER}';Expect-Focus $peer
    Focus $peer;Keys 'z';Expect-Hex '780d207a'
    Marker $b 'B'
    'Background tab removal retains strip focus and selects the current stable workspace: OK'
    Close-HarborWindow $process
    if($process.ExitCode -ne 0){throw 'Tab keyboard teardown failed'}
    $success=$true
} catch {
    Write-Output $_.ScriptStackTrace
    throw
} finally {
    if($process -and !$process.HasExited){$process.Kill();$process.WaitForExit()}
    $env:HARBOR_DATA_DIR=$oldData;$env:HARBOR_SHELL=$oldShell
    if($null -ne $oldClipboard){Set-Clipboard -Value $oldClipboard}
    if($success){Remove-Item -LiteralPath $root -Recurse -Force}else{Write-Output "Retained fixture: $root"}
}
