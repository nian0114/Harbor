param([string]$Executable="$PSScriptRoot/../build-win/windows/harbor.exe")
. "$PSScriptRoot/test-windows-workspace.ps1" -HelpersOnly -Server 127.0.0.1 -Username fixture -IdentityFile unused -Executable $Executable
function New-EndedLocal {
    $before=@(Children 'HarborWin32Terminal' $false)
    $null=Send $main 0x111 530
    $h=Wait-For {$found=@(Terminals | Where-Object {$before -notcontains $_});if($found.Count -eq 1){$found[0]}} 'Missing Local'
    Paste $h ('echo VAULT_RETURN_HISTORY'+[char]13+'exit'+[char]13)
    $null=Wait-For {[HarborSftpTest]::Text($h) -match 'exited'} 'Local did not exit'
    $h
}
function Expect-Page([string]$Title) {
    $null=Wait-For {[HarborSftpTest]::Text((Item $main 201)) -eq $Title -and ![HarborSftpTest]::IsWindowVisible($workspace)} "Did not retain Vault section: $Title"
}
$oldData=$env:HARBOR_DATA_DIR;$oldShell=$env:HARBOR_SHELL
$oldClipboard=Get-Clipboard -Raw -ErrorAction SilentlyContinue
$root=Join-Path $env:TEMP ('harbor-vault-return-'+[guid]::NewGuid())
$process=$null;$success=$false
try {
    New-Item -ItemType Directory $root | Out-Null
    $env:HARBOR_DATA_DIR=$root;$env:HARBOR_SHELL=Join-Path $env:SystemRoot 'System32/cmd.exe'
    $process=Start-Process (Resolve-Path $Executable).Path -PassThru
    $main=Wait-For {$process.Refresh();$h=$process.MainWindowHandle;if($h -ne [IntPtr]::Zero -and (Item $h 580) -ne [IntPtr]::Zero){$h}} 'Missing main'
    [HarborForwardTest]::Activate($main);[HarborForwardKeys]::EnglishLayout($main)
    $workspace=Item $main 580;$tabs=Item $workspace 581

    foreach($section in 102,103,104,105,106,107,108,100) {
        $null=Send $main 0x111 $section
        $title=[HarborSftpTest]::Text((Item $main 201))
        $local=New-EndedLocal
        $null=Send $local 0x10
        Expect-Page $title
    }
    'Closing the last session returns to the exact prior Vault section for every sidebar page: OK'

    $null=Send $main 0x111 104
    $title=[HarborSftpTest]::Text((Item $main 201))
    $local=New-EndedLocal
    $null=Send $main 0x111 531
    $file=Wait-For {$h=@(Children 'HarborSftpTab');if($h.Count -eq 1){$h[0]}} 'Missing SFTP'
    $null=Send $main 0x111 583
    $page=Wait-For {$h=@(Children 'HarborNewTab');if($h.Count -eq 1){$h[0]}} 'Missing New Tab'
    Tab 0
    $null=Send $local 0x10
    Expect-Page $title
    if((Send $tabs 0x1304) -ne 2){throw 'Session fallback closed unrelated pages'}
    $null=Send $main 0x111 101;Tab 1
    Focus (Item $page 940);Keys '^w'
    Expect-Page $title
    if((Send $tabs 0x1304) -ne 1 -or ![HarborSftpTest]::IsWindow($file)){throw 'New Tab fallback removed SFTP'}
    'Session fallback skips SFTP/New Tab; closing the remaining New Tab also restores the prior Vault section: OK'

    $local=New-EndedLocal
    $null=Send $main 0x111 102
    $title=[HarborSftpTest]::Text((Item $main 201))
    $query=Item $main 200
    Set-Text $query 'vault focus draft'
    Focus $query;$null=Send $query 0xB1 2 8
    $selection=Send $query 0xB0
    $null=Send $local 0x10
    Expect-Page $title;Expect-Focus $query
    if((Send $query 0xB0) -ne $selection -or [HarborSftpTest]::Text($query) -ne 'vault focus draft'){throw 'Background removal changed Vault input selection'}
    'Removing the internally selected session while Vault is visible preserves its page, input focus and selection: OK'
    Close-HarborWindow $process
    if($process.ExitCode -ne 0){throw 'Vault return teardown failed'}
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
