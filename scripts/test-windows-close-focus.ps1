param(
    [string]$Executable="$PSScriptRoot/../build-win/windows/harbor.exe"
)
. "$PSScriptRoot/test-windows-workspace.ps1" -HelpersOnly -Server 127.0.0.1 -Username fixture -IdentityFile unused -Executable $Executable
function New-EndedLocal {
    $before=@(Children 'HarborWin32Terminal' $false)
    $null=Send $main 0x111 530
    $h=Wait-For {$found=@(Terminals | Where-Object {$before -notcontains $_});if($found.Count -eq 1){$found[0]}} 'Missing Local'
    Paste $h ('echo FOCUS_HISTORY'+[char]13+'exit'+[char]13)
    $null=Wait-For {[HarborSftpTest]::Text($h) -match 'exited'} 'Local did not exit'
    return $h
}
function Select-Tab([int]$Index) {$null=Send $tabs 0x1330 $Index}
function Expect-Tab([IntPtr]$Terminal) {
    $null=Wait-For {@(Terminals).Count -eq 1 -and @(Terminals)[0] -eq $Terminal} 'Wrong session chosen after close'
    Expect-Focus $Terminal
}
$oldData=$env:HARBOR_DATA_DIR;$oldShell=$env:HARBOR_SHELL
$oldClipboard=Get-Clipboard -Raw -ErrorAction SilentlyContinue
$root=Join-Path $env:TEMP ('harbor-close-focus-'+[guid]::NewGuid())
$process=$null
try {
    New-Item -ItemType Directory $root | Out-Null
    $env:HARBOR_DATA_DIR=$root;$env:HARBOR_SHELL=Join-Path $env:SystemRoot 'System32/cmd.exe'
    $process=Start-Process (Resolve-Path $Executable).Path -PassThru
    $main=Wait-For {$process.Refresh();$h=$process.MainWindowHandle;if($h -ne [IntPtr]::Zero -and (Item $h 580) -ne [IntPtr]::Zero){$h}} 'Missing main'
    [HarborForwardTest]::Activate($main);[HarborForwardKeys]::EnglishLayout($main)
    $workspace=Item $main 580;$tabs=Item $workspace 581
    $a=New-EndedLocal;$null=Send $main 0x111 531
    $b=New-EndedLocal;$null=Send $main 0x111 531
    $c=New-EndedLocal
    Select-Tab 2;Expect-Tab $b
    $null=Send $b 0x10;Expect-Tab $c
    $null=Send $c 0x10;Expect-Tab $a
    $null=Send $a 0x10
    if([HarborSftpTest]::IsWindowVisible($workspace)){throw 'Last session did not return to Vault'}
    if((Send $tabs 0x1304) -ne 2){throw 'Fallback closed unrelated SFTP tabs'}
    'Active closure selects the right session, then left, skipping SFTP and falling back to Vault: OK'
    $d=New-EndedLocal
    Select-Tab 1;$null=Send $workspace 0x111 582
    Expect-Tab $d
    $e=New-EndedLocal
    Focus $e;Keys '^+f'
    $query=Item $e 614;Set-Text $query 'FOCUS_HISTORY'
    $null=Send $query 0xB1 2 7;Expect-Focus $query
    $selected=Send $query 0xB0
    $null=Send $d 0x10
    Expect-Focus $query
    if((Send $query 0xB0) -ne $selected -or [HarborSftpTest]::Text($query) -ne 'FOCUS_HISTORY'){throw 'Background close changed editor selection'}
    if(@(Terminals)[0] -ne $e){throw 'Background close changed active session'}
    'Non-session adjacent focus and background close preserve the active search, focus and selection: OK'
    Close-HarborWindow $process
    if(!$process.WaitForExit(15000) -or $process.ExitCode -ne 0){throw 'Close focus teardown failed'}
} finally {
    if($process -and !$process.HasExited){$process.Kill();$process.WaitForExit()}
    $env:HARBOR_DATA_DIR=$oldData;$env:HARBOR_SHELL=$oldShell
    if($null -ne $oldClipboard){Set-Clipboard -Value $oldClipboard}
    Remove-Item -LiteralPath $root -Recurse -Force
}
