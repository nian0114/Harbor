param(
    [Parameter(Mandatory=$true)][string]$Server,
    [int]$Port=2222,
    [Parameter(Mandatory=$true)][string]$Username,
    [Parameter(Mandatory=$true)][string]$IdentityFile,
    [Parameter(Mandatory=$true)][string]$RemoteDirectory,
    [string]$Executable="$PSScriptRoot/../build-win/windows/harbor.exe",
    [string]$SeedExecutable="$PSScriptRoot/../build-win/windows/test-ssh.exe"
)
# Actual mouse gestures: Explorer multi-file drop, then pane-to-pane copies.
# The fixture creates/closes only its own Explorer window and disposable files.
. "$PSScriptRoot/test-windows-sftp.ps1" -HelpersOnly -Server $Server -Port $Port -Username $Username -IdentityFile $IdentityFile -RemoteDirectory $RemoteDirectory -Executable $Executable -SeedExecutable $SeedExecutable
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes

function Target-Point([IntPtr]$Pane) {
    $r=New-Object HarborSftpTest+Rect
    if(![HarborSftpTest]::GetWindowRect((Item $Pane 825),[ref]$r)) {throw 'Missing target list'}
    return @([int](($r.left+$r.right)/2),[int]($r.bottom-40))
}
function Pane-Drag([IntPtr]$From,[IntPtr]$To,[string]$Name,[bool]$Cancel=$false) {
    [void][HarborSftpTest]::SetForegroundWindow($main)
    Select-File $From $Name
    $point=[HarborSftpTest]::RowPoint((Item $From 825),(File-Index $From $Name))
    $dest=Target-Point $To
    $row=[HarborSftpTest]::Count((Item $tab 803))
    [HarborSftpTest]::Drag($point.x,$point.y,$dest[0],$dest[1],$Cancel)
    if(!$Cancel) {
        $null=Wait-For {[HarborSftpTest]::Count((Item $tab 803)) -eq $row+1} 'Drag did not queue a transfer'
        Wait-Complete $row
    }
    return $row
}
function Explorer-Drop([IntPtr]$To) {
    $shell.Open($upload)
    $script:explorer=Wait-For {
        foreach($window in $shell.Windows()) {
            try {if($window.Document.Folder.Self.Path -eq $upload) {return $window}} catch {}
        }
    } 'Fixture Explorer window did not open'
    $handle=[IntPtr]$explorer.HWND
    # Keep the right target pane exposed; only move this fixture's window.
    [void][HarborSftpTest]::SetWindowPos($handle,[IntPtr]::Zero,0,60,500,550,0x40)
    [void][HarborSftpTest]::SetForegroundWindow($handle)
    $element=Wait-For {
        $window=[System.Windows.Automation.AutomationElement]::FromHandle($handle)
        $items=$window.FindAll([System.Windows.Automation.TreeScope]::Descendants,[System.Windows.Automation.Condition]::TrueCondition)
        foreach($item in $items) {
            $name=$item.Current.Name
            if(($name -eq $fileName -or $name -eq [IO.Path]::GetFileNameWithoutExtension($fileName)) -and
                $item.Current.ControlType -eq [System.Windows.Automation.ControlType]::ListItem -and
                $item.Current.BoundingRectangle.Width -gt 0) {return $item}
        }
    } 'Explorer fixture file item not found'
    $element.SetFocus()
    [System.Windows.Forms.SendKeys]::SendWait('^a')
    $r=$element.Current.BoundingRectangle
    $dest=Target-Point $To
    [HarborSftpTest]::Drag([int]($r.Left+$r.Width/2),[int]($r.Top+$r.Height/2),$dest[0],$dest[1],$false)
}

$root=Join-Path $env:TEMP ('harbor-sftp-drag-'+[guid]::NewGuid())
$oldData=$env:HARBOR_DATA_DIR
$process=$null; $explorer=$null
$shell=New-Object -ComObject Shell.Application
$remoteChild='drag-'+[guid]::NewGuid().ToString('N')
$remote=$RemoteDirectory.TrimEnd('/')+'/'+$remoteChild
$fileName=([string][char]0x4e2d+[char]0x6587)+' drag.bin'
$success=$false
try {
    New-Item -ItemType Directory $root | Out-Null
    $env:HARBOR_DATA_DIR=Join-Path $root 'vault'
    & $SeedExecutable --seed $Server $Port $Username $IdentityFile
    if($LASTEXITCODE) {throw "Fixture seed failed: $LASTEXITCODE"}
    $upload=Join-Path $root 'upload'; $download=Join-Path $root 'download'
    New-Item -ItemType Directory $upload,$download,(Join-Path $upload 'bundle') | Out-Null
    $payload=New-Object byte[] (1024*1024+17); (New-Object Random 18).NextBytes($payload)
    [IO.File]::WriteAllBytes((Join-Path $upload $fileName),$payload)
    [IO.File]::WriteAllText((Join-Path $upload 'second.txt'),'Second dropped file')
    [IO.File]::WriteAllText((Join-Path $upload 'bundle/nested.txt'),'Recursive dropped directory')
    $process=Start-Process (Resolve-Path $Executable).Path -PassThru
    if(!$process.WaitForInputIdle(10000)) {throw 'No UI message loop'}
    $process.Refresh(); $main=$process.MainWindowHandle
    [void][HarborSftpTest]::SendMessage($main,0x111,[IntPtr]101,[IntPtr]::Zero)
    Click (Item $main 531)
    $tab=Wait-For {$h=[HarborSftpTest]::Descendant($main,'HarborSftpTab',$true);if($h -ne [IntPtr]::Zero){$h}} 'Missing SFTP'
    $left=Item $tab 801; $right=Item $tab 802
    Connect-Pane $right $false
    Go $right $RemoteDirectory; Folder $right $remoteChild; Go $right $remote
    Explorer-Drop $right
    $null=Wait-For {[HarborSftpTest]::Count((Item $tab 803)) -eq 3} 'Explorer multi-drop did not queue all three items'
    foreach($row in 0,1,2) {Wait-Complete $row}
    $explorer.Quit();$explorer=$null
    Connect-Pane $left $true; Go $left $download
    foreach($name in $fileName,'second.txt','bundle') {$null=Copy-File $right $name}
    Match-Hash (Join-Path $upload $fileName) (Join-Path $download $fileName)
    Match-Hash (Join-Path $upload 'second.txt') (Join-Path $download 'second.txt')
    Match-Hash (Join-Path $upload 'bundle/nested.txt') (Join-Path $download 'bundle/nested.txt')
    Write-Output 'Actual Explorer multi-file/Unicode/directory drop and remote round-trip hashes passed with the other pane disconnected.'

    Folder $right 'internal'; Go $right ($remote+'/internal'); Go $left $upload
    $null=Pane-Drag $left $right $fileName
    $internal=Join-Path $root 'internal'
    New-Item -ItemType Directory $internal | Out-Null
    Go $left $internal
    $null=Pane-Drag $right $left $fileName
    Match-Hash (Join-Path $upload $fileName) (Join-Path $internal $fileName)
    $before=Pane-Drag $right $left $fileName $true
    Start-Sleep -Milliseconds 500
    if([HarborSftpTest]::Count((Item $tab 803)) -ne $before) {throw 'Escape drag queued a transfer'}
    if(Test-Path (Join-Path $internal (([IO.Path]::GetFileNameWithoutExtension($fileName))+' (1).bin'))) {throw 'Cancelled drag created a copy'}

    # Real default rename, skip, and declined overwrite all use queue policy.
    $null=Pane-Drag $right $left $fileName
    Match-Hash (Join-Path $upload $fileName) (Join-Path $internal (([IO.Path]::GetFileNameWithoutExtension($fileName))+' (1).bin'))
    [void][HarborSftpTest]::SendMessage((Item $tab 806),0x14E,[IntPtr]1,[IntPtr]::Zero)
    $row=Pane-Drag $right $left $fileName
    if([HarborSftpTest]::Cell((Item $tab 803),$row,2) -notmatch 'skipped') {throw 'Drag ignored skip policy'}
    [void][HarborSftpTest]::SendMessage((Item $tab 806),0x14E,[IntPtr]2,[IntPtr]::Zero)
    Select-File $right $fileName
    $point=[HarborSftpTest]::RowPoint((Item $right 825),(File-Index $right $fileName))
    $dest=Target-Point $left; $before=[HarborSftpTest]::Count((Item $tab 803))
    [HarborSftpTest]::Drag($point.x,$point.y,$dest[0],$dest[1],$false)
    $d=Dialog 'Overwrite files'; Click (Item $d 7)
    $null=Wait-For {![HarborSftpTest]::IsWindow($d)} 'Overwrite decline did not return'
    if([HarborSftpTest]::Count((Item $tab 803)) -ne $before) {throw 'Declined drag overwrite queued a transfer'}
    Write-Output 'Actual pane upload/download drag, Escape, rename/skip conflict policies and declined overwrite passed.'

    # Both remote panes use the existing download/upload staging path.
    [void][HarborSftpTest]::SendMessage((Item $tab 806),0x14E,[IntPtr]0,[IntPtr]::Zero)
    Click (Item $left 820)
    $null=Wait-For {[HarborSftpTest]::IsWindowVisible((Item $left 812))} 'Left pane did not close'
    Connect-Pane $left $false
    Go $left $remote; Folder $left 'remote-drag'; Go $left ($remote+'/remote-drag')
    $null=Pane-Drag $right $left $fileName
    Click (Item $right 820)
    $null=Wait-For {[HarborSftpTest]::IsWindowVisible((Item $right 812))} 'Right pane did not close'
    Connect-Pane $right $true
    $staging=Join-Path $root 'staging'; New-Item -ItemType Directory $staging | Out-Null
    Go $right $staging
    $null=Pane-Drag $left $right $fileName
    Match-Hash (Join-Path $upload $fileName) (Join-Path $staging $fileName)
    Write-Output 'Remote-to-remote pane drag staging hash passed.'

    $before=[HarborSftpTest]::Count((Item $tab 803))
    Explorer-Drop $right
    $null=Wait-For {[HarborSftpTest]::Count((Item $tab 803)) -eq $before+3} 'Explorer drop into Local did not queue all items'
    for($row=$before;$row -lt $before+3;$row++) {Wait-Complete $row}
    $explorer.Quit();$explorer=$null
    Match-Hash (Join-Path $upload $fileName) (Join-Path $staging (([IO.Path]::GetFileNameWithoutExtension($fileName))+' (1).bin'))
    Match-Hash (Join-Path $upload 'second.txt') (Join-Path $staging 'second.txt')
    Match-Hash (Join-Path $upload 'bundle/nested.txt') (Join-Path $staging 'bundle/nested.txt')
    Write-Output 'Actual Explorer multi-drop into Local passed recursive hashes and rename conflicts.'

    Go $left $RemoteDirectory
    Select-File $left $remoteChild; Action $left 'd'
    $d=Dialog 'Delete files'; Click (Item $d 6)
    $null=Wait-For {(File-Index $left $remoteChild) -lt 0} 'Remote fixture cleanup failed'
    Close-HarborWindow $process
    if(!$process.WaitForExit(15000) -or $process.ExitCode -ne 0) {throw 'Owner close failed'}
    $success=$true
    Write-Output 'Windows SFTP drag/drop: Explorer multi-drop, recursive hashes, pane uploads/downloads, cancellation, conflicts and remote staging: OK'
} finally {
    if($explorer) {$explorer.Quit()}
    if($process -and !$process.HasExited) {$process.Kill();$process.WaitForExit()}
    $env:HARBOR_DATA_DIR=$oldData
    if($success) {Remove-Item -Recurse -Force $root}
    else {Write-Output "Failure artifacts: $root ; dedicated remote fixture: $remote"}
}
