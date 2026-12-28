param(
    [Parameter(Mandatory=$true)][string]$Server,
    [int]$Port=22350,
    [Parameter(Mandatory=$true)][string]$Username,
    [Parameter(Mandatory=$true)][string]$IdentityFile,
    [string]$Executable="$PSScriptRoot/../build-win/windows/harbor.exe",
    [string]$SeedExecutable="$PSScriptRoot/../build-win/windows/test-ssh.exe"
)
# Dedicated SSH key forced to test-windows-broadcast-peer.py. All injected
# changes exercise real native controls and sessions in a disposable vault.
. "$PSScriptRoot/test-windows-broadcast.ps1" -HelpersOnly -Server $Server -Port $Port -Username $Username -IdentityFile $IdentityFile -Executable $Executable -SeedExecutable $SeedExecutable
Add-Type @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class HarborWorkspacePaletteTest {
    [DllImport("user32.dll",CharSet=CharSet.Unicode,EntryPoint="SendMessageW")]
    static extern IntPtr Read(IntPtr h,uint m,IntPtr w,StringBuilder b);
    public static string Row(IntPtr h,int row) {
        var text=new StringBuilder(4096);Read(h,0x189,(IntPtr)row,text);return text.ToString();
    }
}
'@
function Palette([string]$Query) {
    [HarborForwardTest]::Activate($main);Keys '^k'
    $script:palette=Dialog 'Command palette'
    $script:search=Item $palette 900;$script:results=Item $palette 901
    Expect-Focus $search
    Set-Text $search $Query
}
function Rows {
    for($i=0;$i -lt (Send $results 0x18B);$i++) {[HarborWorkspacePaletteTest]::Row($results,$i)}
}
function Expect-Command([string]$Name,[bool]$Present=$true) {
    $found=@(Rows | Where-Object {$_ -like ($Name+' - *')}).Count -eq 1
    if($found -ne $Present){throw "Unexpected command availability: $Name; results: $((Rows) -join ', ')"}
}
function Execute-Palette {
    Keys '{ENTER}'
    $null=Wait-For {![HarborSftpTest]::IsWindow($palette) -or [HarborSftpTest]::Class($palette) -ne 'HarborCommandPalette'} 'Palette result did not execute'
}
function Run-Command([string]$Name) {
    Palette $Name;Expect-Command $Name
    if((Send $results 0x18B) -ne 1){throw "Ambiguous fixture query: $Name"}
    Execute-Palette
}
function Close-Palette {
    Keys '{ESC}'
    $null=Wait-For {![HarborSftpTest]::IsWindow($palette)} 'Escape did not close palette'
}
function Expect-Stale {
    Execute-Palette
    $dialog=Dialog 'Command palette'
    if(![HarborSftpTest]::HasText($dialog,'The original workspace changed')){throw 'Missing stale-workspace explanation'}
    $button=if((Item $dialog 1) -ne [IntPtr]::Zero){1}else{2}
    Click (Item $dialog $button)
    $null=Wait-For {![HarborSftpTest]::IsWindow($dialog)} 'Stale-result warning did not close'
}
$oldData=$env:HARBOR_DATA_DIR;$oldShell=$env:HARBOR_SHELL
$oldClipboard=Get-Clipboard -Raw -ErrorAction SilentlyContinue
$root=Join-Path $env:TEMP ('harbor-workspace-palette-'+[guid]::NewGuid())
$process=$null;$success=$false
try {
    New-Item -ItemType Directory $root | Out-Null
    $env:HARBOR_DATA_DIR=Join-Path $root 'vault';$env:HARBOR_SHELL=Join-Path $env:SystemRoot 'System32/cmd.exe'
    & $SeedExecutable --seed $Server $Port $Username $IdentityFile
    if($LASTEXITCODE){throw 'Could not seed workspace palette fixture'}
    $process=Start-Process (Resolve-Path $Executable).Path -PassThru
    $main=Wait-For {$process.Refresh();$h=$process.MainWindowHandle;if($h -ne [IntPtr]::Zero -and (Item $h 580) -ne [IntPtr]::Zero){$h}} 'Missing main'
    [HarborForwardTest]::Activate($main);[HarborForwardKeys]::EnglishLayout($main)
    $workspace=Item $main 580;$tabs=Item $workspace 581
    Palette 'workspace';Expect-Command 'Workspace';Expect-Command 'Split right' $false;Expect-Command '2 x 2 grid' $false;Close-Palette
    Run-Command 'Local terminal'
    $a=Wait-For {$h=@(Terminals);if($h.Count -eq 1){$h[0]}} 'Missing Local'
    Paste $a ('set HARBOR_PANE=A'+[char]13+'echo PALETTE_RETAINED_OUTPUT'+[char]13)
    Marker $a 'A'
    Focus $a;Keys '^+f';$find=Item $a 614;Set-Text $find 'PALETTE_RETAINED_OUTPUT'
    $null=Send $find 0xB1 2 8;$selection=Send $find 0xB0
    Palette 'Split right';Close-Palette;Expect-Focus $find
    if((Send $find 0xB0) -ne $selection){throw 'Palette cancellation lost search selection'}
    Keys '{ESC}';Focus $a
    Run-Command 'Split right';Expect-Counts 1 1 2
    if(@(Children 'HarborWin32Terminal' $false).Count -ne 1){throw 'Palette split started an implicit session'}
    $picker=@(Pickers)[0]
    Palette 'Move pane to new tab';Expect-Command 'Move pane to new tab' $false;Close-Palette
    Run-Command 'Split down';Expect-Counts 1 2 3
    Run-Command '2 x 2 grid';Expect-Counts 1 3 4;Expect-Focus $a
    Run-Command 'Split right';Run-Command 'Split down';Expect-Counts 1 5 6
    Palette 'Split';Expect-Command 'Split right' $false;Expect-Command 'Split down' $false;Close-Palette
    Run-Command '2 x 2 grid';Expect-Counts 1 5 6;Expect-Focus $a
    foreach($picker in @(Pickers | Select-Object -Skip 1)) {Close-Pane (Item $picker 590)}
    Expect-Counts 1 1 2
    $b=Local (@(Pickers)[0]);Paste $b ('set HARBOR_PANE=B'+[char]13)
    Marker $a 'A';Marker $b 'B';Assert-History $a 'PALETTE_RETAINED_OUTPUT';Focus $a;Keys '{ESC}'
    'Palette split/picker/grid/cap, retained shell/VT and Escape search-selection restoration: OK'

    foreach($entry in @(@($a,'A'),@($b,'B'))) {Paste $entry[0] ('set HARBOR_BCAST_FILE='+$root+'/'+$entry[1]+'.txt'+[char]13)}
    Start-Sleep -Milliseconds 300
    Focus $a;Run-Command 'Start keyboard broadcast'
    $dialog=Dialog 'Choose broadcast targets';Keys '{ENTER}'
    $null=Wait-For {![HarborSftpTest]::IsWindow($dialog)} 'Palette broadcast did not default to Cancel'
    Expect-Broadcast 'Keyboard broadcast: off';Expect-Focus $a
    Run-Command 'Start keyboard broadcast';$dialog=Dialog 'Choose broadcast targets';Approve $dialog
    Expect-Broadcast 'Keyboard broadcast: 2/2'
    Type-Live 'echo PALETTE>>%HARBOR_BCAST_FILE%'
    if(Test-Path (Join-Path $root 'A.txt')){throw 'Palette broadcast executed before Enter'}
    Keys '{ENTER}';Expect-Lines 'A' 'PALETTE';Expect-Lines 'B' 'PALETTE'
    Palette 'broadcast';Expect-Command 'Stop keyboard broadcast';Expect-Command 'Start keyboard broadcast' $false;Close-Palette
    Run-Command 'Stop keyboard broadcast';Expect-Broadcast 'Keyboard broadcast: off';Expect-Focus $a
    Paste $a ('echo SOLO>>%HARBOR_BCAST_FILE%'+[char]13)
    Expect-Lines 'A' 'PALETTE,SOLO';Expect-Lines 'B' 'PALETTE'
    Start-Sleep -Milliseconds 200
    Run-Command 'Start keyboard broadcast';$dialog=Dialog 'Choose broadcast targets';Approve $dialog
    Palette 'Stop keyboard broadcast'
    $null=Send $workspace 0x111 593
    Expect-Stale;Expect-Broadcast 'Keyboard broadcast: off'
    if([HarborSftpTest]::Dialog($process.Id,'Choose broadcast targets') -ne [IntPtr]::Zero){throw 'Old Stop became Start'}
    'Palette broadcast retains explicit/default-Cancel approval, real-time input and separate stale-safe Start/Stop: OK'

    Focus $b;Run-Command 'Move pane to new tab';Expect-Counts 1 0 0
    if((Send $tabs 0x1304) -ne 2 -or @(Terminals)[0] -ne $b){throw 'Palette detach replaced a terminal or lost its tab'}
    Marker $b 'B';Tab 0;Marker $a 'A'
    Palette 'Split right';Tab 1;Expect-Stale;Expect-Counts 1 0 0
    Focus $b;Run-Command 'Split right';$picker=@(Pickers)[0]
    Focus $b;Palette '2 x 2 grid'
    $null=Send (Header-For $picker) 0x111 589
    Expect-Stale;Expect-Counts 1 0 0
    Focus $b;Palette 'Split right';$null=Send $main 0x111 100
    Expect-Stale
    if([HarborSftpTest]::IsWindowVisible($workspace)){throw 'Stale workspace command navigated away from Hosts'}
    Palette 'workspace';Expect-Command 'Split right' $false;Expect-Command 'Workspace';Close-Palette
    Run-Command 'Open SFTP';Palette 'workspace';Expect-Command 'Split right' $false;Expect-Command '2 x 2 grid' $false;Close-Palette
    'Detach preserves original session; switched tab, removed picker, hidden page and SFTP reject workspace commands: OK'

    Tab 0;Focus $a;Run-Command 'Split right'
    $picker=@(Pickers)[0];$null=Send (Item $picker 591) 0x186;Click (Item $picker 592)
    $peer=Wait-For {
        $trust=[HarborSftpTest]::Dialog($process.Id,'SSH host identity')
        if($trust -ne [IntPtr]::Zero){Click (Item $trust 6)}
        $found=@(Terminals | Where-Object {$_ -ne $a})
        if($found.Count -eq 1 -and [HarborSftpTest]::Text($found[0]) -match ' SSH$'){$found[0]}
    } 'SSH palette peer did not connect' 30
    Assert-History $peer 'HARBOR_BROADCAST_PEER_READY';Focus $a
    Palette '2 x 2 grid'
    Paste $peer ([char]17).ToString()
    $null=Wait-For {[HarborSftpTest]::Text($peer) -match 'exited'} 'SSH peer did not exit during palette'
    $null=Send $peer 0x111 584
    $null=Wait-For {[HarborSftpTest]::Text($peer) -match ' SSH$'} 'SSH peer did not reconnect during palette' 30
    Expect-Stale;Expect-Counts 2 0 2
    Focus $a;Run-Command '2 x 2 grid';Expect-Counts 2 2 4
    'Same-HWND SSH reconnect invalidates the original complete workspace snapshot; fresh palette executes: OK'
    Close-HarborWindow $process
    if($process.ExitCode -ne 0){throw 'Workspace palette teardown failed'}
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
