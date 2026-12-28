param(
    [switch]$CloseWindow,
    [Parameter(Mandatory=$true)][string]$Server,
    [int]$Port=2222,
    [Parameter(Mandatory=$true)][string]$Username,
    [Parameter(Mandatory=$true)][string]$IdentityFile,
    [Parameter(Mandatory=$true)][string]$RemoteDirectory,
    [string]$Executable="$PSScriptRoot/../build-win/windows/harbor.exe",
    [string]$SeedExecutable="$PSScriptRoot/../build-win/windows/test-ssh.exe"
)
# Uses the fixture's default .txt association (Notepad). Never changes system
# associations or edits/closes an existing user editor. All remote writes stay
# below the unique disposable child created here.
. "$PSScriptRoot/test-windows-sftp.ps1" -HelpersOnly -Server $Server -Port $Port -Username $Username -IdentityFile $IdentityFile -RemoteDirectory $RemoteDirectory -Executable $Executable -SeedExecutable $SeedExecutable

function Editor {
    Wait-For {
        Get-Process notepad -ErrorAction SilentlyContinue |
            Where-Object {$_.Id -notin $existingEditors -and $_.MainWindowTitle.Contains($editStem)} |
            Select-Object -First 1
    } 'System Open did not launch this fixture in Notepad'
}
function Save-Editor([string]$Value,[string]$Path) {
    $editor.Refresh()
    $edit=[HarborSftpTest]::Descendant($editor.MainWindowHandle,'Edit',$true)
    if($edit -eq [IntPtr]::Zero) {throw 'Missing native Notepad editor'}
    Set-Text $edit $Value
    [void][HarborSftpTest]::SetForegroundWindow($editor.MainWindowHandle)
    [System.Windows.Forms.SendKeys]::SendWait('^s')
    $null=Wait-For {[IO.File]::ReadAllText($Path) -eq $Value} 'Notepad did not save the editing copy'
}
function Changed {
    $null=Wait-For {[HarborSftpTest]::Text((Item $tab 831)) -match 'Local changes detected'} 'No save-back change notification'
}
function Upload-Back([bool]$Accept=$true) {
    $count=[HarborSftpTest]::Count((Item $tab 803))
    Click (Item $tab 832)
    $d=Dialog 'Upload back'
    Click (Item $d $(if($Accept){6}else{7}))
    $null=Wait-For {![HarborSftpTest]::IsWindow($d)} 'Upload confirmation did not close'
    if($Accept) {
        $null=Wait-For {[HarborSftpTest]::Count((Item $tab 803)) -eq $count+1} 'Save-back was not queued'
    } elseif([HarborSftpTest]::Count((Item $tab 803)) -ne $count) {throw 'Declined save-back queued an upload'}
    return $count
}
function Download-Check([string]$Name) {
    $dest=Join-Path $root ([guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory $dest | Out-Null
    Go $left $dest
    Refresh $right
    $null=Copy-File $right $Name
    return Join-Path $dest $Name
}

$root=Join-Path $env:TEMP ('harbor-sftp-open-'+[guid]::NewGuid())
$oldData=$env:HARBOR_DATA_DIR
$process=$null; $editor=$null; $copyDirectory=$null
$existingEditors=@(Get-Process notepad -ErrorAction SilentlyContinue | ForEach-Object {$_.Id})
$editStem='edit-'+[guid]::NewGuid().ToString('N')+'-'+[char]0x4e2d+[char]0x6587
$editName=$editStem+'.txt'
$remoteChild='open-'+[guid]::NewGuid().ToString('N')
$remote=$RemoteDirectory.TrimEnd('/')+'/'+$remoteChild
$success=$false
try {
    New-Item -ItemType Directory $root | Out-Null
    $env:HARBOR_DATA_DIR=Join-Path $root 'vault'
    & $SeedExecutable --seed $Server $Port $Username $IdentityFile
    if($LASTEXITCODE) {throw "Fixture seed failed: $LASTEXITCODE"}
    $upload=Join-Path $root 'upload'
    New-Item -ItemType Directory $upload | Out-Null
    $original=Join-Path $upload $editName
    [IO.File]::WriteAllText($original,("Original fixture"+[Environment]::NewLine),[Text.Encoding]::UTF8)
    $process=Start-Process (Resolve-Path $Executable).Path -PassThru
    if(!$process.WaitForInputIdle(10000)) {throw 'No UI message loop'}
    $process.Refresh(); $main=$process.MainWindowHandle
    [void][HarborSftpTest]::SendMessage($main,0x111,[IntPtr]101,[IntPtr]::Zero)
    Click (Item $main 531)
    $tab=Wait-For {$h=[HarborSftpTest]::Descendant($main,'HarborSftpTab',$true);if($h -ne [IntPtr]::Zero){$h}} 'Missing SFTP'
    $left=Item $tab 801; $right=Item $tab 802
    Connect-Pane $left $true; Connect-Pane $right $false
    Go $left $upload; Go $right $RemoteDirectory
    Folder $right $remoteChild; Go $right $remote
    $null=Copy-File $left $editName

    Select-File $left $editName; Action $left 'o'
    $editor=Editor
    [void][HarborSftpTest]::PostMessage($editor.MainWindowHandle,0x10,[IntPtr]::Zero,[IntPtr]::Zero)
    if(!$editor.WaitForExit(5000)) {throw 'Local editor did not close'}
    $editor=$null
    Write-Output 'Local Open launched the system editor.'

    Select-File $right $editName
    $row=[HarborSftpTest]::Count((Item $tab 803))
    Action $right 'o'
    $null=Wait-For {[HarborSftpTest]::Count((Item $tab 803)) -eq $row+1} 'Remote Open did not queue its download'
    Wait-Complete $row
    $copyDirectory=[HarborSftpTest]::Cell((Item $tab 803),$row,1)
    $copy=Join-Path $copyDirectory $editName
    $editor=Editor
    Match-Hash $original $copy
    [void][HarborSftpTest]::SetForegroundWindow($main)
    Click (Item $tab 834)
    $chooser=Wait-For {
        $h=[HarborSftpTest]::GetForegroundWindow()
        if($h -eq $main -or $h -eq $editor.MainWindowHandle -or $h -eq [IntPtr]::Zero) {return $false}
        [uint32]$owner=0
        [void][HarborSftpTest]::GetWindowThreadProcessId($h,[ref]$owner)
        $app=Get-Process -Id $owner -ErrorAction SilentlyContinue
        if($app -and ($owner -eq $process.Id -or $app.ProcessName -eq 'OpenWith')) {$h}
    } 'Native Open with chooser did not appear'
    Write-Output ('Native Open with chooser: '+[HarborSftpTest]::Class($chooser)+' / '+[HarborSftpTest]::Text($chooser))
    [void][HarborSftpTest]::SetForegroundWindow($chooser)
    [System.Windows.Forms.SendKeys]::SendWait('{ESC}')
    $null=Wait-For {[HarborSftpTest]::IsWindowEnabled($main)} 'Open with cancellation did not return to Harbor'
    Match-Hash $original $copy
    $text="Saved from real Notepad: "+[char]0x4e2d+[char]0x6587+[Environment]::NewLine
    Save-Editor $text $copy
    Changed
    $null=Upload-Back $false
    $check=Download-Check $editName
    Match-Hash $original $check

    # Navigation must not change the remote target bound to this edit.
    Folder $right 'other'; Go $right ($remote+'/other')
    $row=Upload-Back
    Wait-Complete $row
    $null=Wait-For {[HarborSftpTest]::Text((Item $tab 831)) -match 'No local changes'} 'Saved version not acknowledged'
    if((File-Index $right $editName) -ge 0) {throw 'Upload followed the new browsing directory'}
    Go $right $remote
    $check=Download-Check $editName
    Match-Hash $copy $check
    Write-Output 'Remote Open, Unicode Notepad save, declined/approved save-back and original-path upload hashes passed.'

    # The approval is for the observed save. A later save during the dialog
    # needs a fresh approval and must never silently replace the remote file.
    Save-Editor ($text+'Before approval') $copy
    Changed
    Click (Item $tab 832); $d=Dialog 'Upload back'
    [IO.File]::WriteAllText($copy,$text+'Changed during approval',[Text.Encoding]::UTF8)
    $row=[HarborSftpTest]::Count((Item $tab 803))
    Click (Item $d 6)
    $null=Wait-For {[HarborSftpTest]::Cell((Item $tab 803),$row,2) -match 'changed during confirmation'} 'Stale local approval was accepted'
    $check=Download-Check $editName
    if([IO.File]::ReadAllText($check) -ne $text) {throw 'Stale confirmation changed the server'}
    $row=Upload-Back
    Wait-Complete $row
    $check=Download-Check $editName
    Match-Hash $copy $check
    [void][HarborSftpTest]::PostMessage($editor.MainWindowHandle,0x10,[IntPtr]::Zero,[IntPtr]::Zero)
    if(!$editor.WaitForExit(5000)) {throw 'Remote editor did not close'}
    $editor=$null

    # A remote file that becomes a directory must not reinterpret the saved
    # path as a new upload destination.
    [IO.File]::AppendAllText($copy,'Pending directory refusal')
    Changed
    Select-File $right $editName; Action $right 'r'; Answer 'Rename' 'held.txt'
    $null=Wait-For {(File-Index $right 'held.txt') -ge 0} 'Remote hold rename failed'
    Folder $right $editName
    $row=Upload-Back
    $null=Wait-For {[HarborSftpTest]::Cell((Item $tab 803),$row,2) -match 'Original connection or remote file unavailable'} 'Directory replacement was treated as an upload destination'
    Go $right ($remote+'/'+$editName)
    if([HarborSftpTest]::Count((Item $right 825)) -ne 0) {throw 'Save-back wrote inside replacement directory'}
    Go $right $remote
    Select-File $right $editName; Action $right 'd'
    $d=Dialog 'Delete files'; Click (Item $d 6)
    $null=Wait-For {(File-Index $right $editName) -lt 0} 'Replacement directory cleanup failed'
    Select-File $right 'held.txt'; Action $right 'r'; Answer 'Rename' $editName
    $null=Wait-For {(File-Index $right $editName) -ge 0} 'Original file restore failed'
    Write-Output 'Remote directory replacement refused without redirected upload.'

    # Copy a large immutable snapshot, then save again during the actual
    # upload. Server bytes must match the snapshot; the newer save stays dirty.
    $chunk=New-Object byte[] (1024*1024)
    (New-Object Random 91).NextBytes($chunk)
    $stream=[IO.File]::Open($copy,[IO.FileMode]::Create)
    try {for($i=0;$i -lt 128;$i++) {$stream.Write($chunk,0,$chunk.Length)};$stream.Flush($true)}
    finally {$stream.Dispose()}
    $snapshotHash=(Get-FileHash -Algorithm SHA256 $copy).Hash
    Changed
    $row=Upload-Back
    $null=Wait-For {
        $status=[HarborSftpTest]::Cell((Item $tab 803),$row,2)
        if($status.StartsWith('Failed')) {throw $status}
        $status -match 'Uploading editing snapshot.*[1-9][0-9]*\.[0-9]%'
    } 'No actual editing upload observed' 90
    $stream=[IO.File]::Open($copy,[IO.FileMode]::Open)
    try {$stream.WriteByte($chunk[0] -bxor 255);$stream.Flush($true)} finally {$stream.Dispose()}
    Wait-Complete $row
    Changed
    $check=Download-Check $editName
    if((Get-FileHash -Algorithm SHA256 $check).Hash -ne $snapshotHash) {throw 'Upload read changing editor bytes instead of snapshot'}
    Write-Output 'Stale approval refusal and immutable 128 MiB save-back snapshot passed; later saves remain pending.'

    # Closing/reusing even the same saved host cannot redirect an old edit.
    Click (Item $right 820)
    $null=Wait-For {[HarborSftpTest]::IsWindowVisible((Item $right 812))} 'Right pane did not close'
    Connect-Pane $right $false; Go $right $remote
    $null=Wait-For {[HarborSftpTest]::Text((Item $tab 831)) -match 'Original connection ended'} 'Old edit attached to replacement session'
    if([HarborSftpTest]::IsWindowEnabled((Item $tab 832))) {throw 'Old editing copy can upload to replacement connection'}
    $count=[HarborSftpTest]::Count((Item $tab 803))
    [void][HarborSftpTest]::PostMessage($tab,0x111,[IntPtr]832,[IntPtr]::Zero)
    $d=Dialog 'Upload back'
    $button=Item $d 2
    if($button -eq [IntPtr]::Zero) {$button=Item $d 1}
    Click $button
    $null=Wait-For {![HarborSftpTest]::IsWindow($d)} 'Disconnected edit warning did not close'
    if([HarborSftpTest]::Count((Item $tab 803)) -ne $count) {throw 'Forged action bypassed original-session guard'}
    $check=Download-Check $editName
    if((Get-FileHash -Algorithm SHA256 $check).Hash -ne $snapshotHash) {throw 'Reconnect sent unapproved local edits'}
    Go $right $RemoteDirectory
    Select-File $right $remoteChild; Action $right 'd'
    $d=Dialog 'Delete files'; Click (Item $d 6)
    $null=Wait-For {(File-Index $right $remoteChild) -lt 0} 'Remote fixture cleanup failed'

    Click (Item $tab 800)
    $null=Wait-For {[HarborSftpTest]::Count((Item $tab 803)) -eq 0} 'Reset did not clear the queue'
    if(!(Test-Path $copy)) {throw 'Reset discarded the local editing copy'}
    [void][HarborSftpTest]::PostMessage($main,0x10,[IntPtr]::Zero,[IntPtr]::Zero)
    $d=Dialog 'Close Harbor';Click (Item $d 2)
    $null=Wait-For {![HarborSftpTest]::IsWindow($d)} 'Window editing-copy close did not cancel'
    if(![HarborSftpTest]::IsWindow($tab) -or !(Test-Path $copy)){throw 'Window cancellation lost pending editing copies'}
    [void][HarborSftpTest]::PostMessage($tab,0x10,[IntPtr]::Zero,[IntPtr]::Zero)
    $d=Dialog 'Close editing copies'; Click (Item $d 7)
    $null=Wait-For {![HarborSftpTest]::IsWindow($d)} 'Declined edit close did not return'
    if(![HarborSftpTest]::IsWindow($tab)) {throw 'Declined close lost editing copies'}
    if($CloseWindow) {
        Close-HarborWindow $process
        if([HarborSftpTest]::IsWindow($tab)){throw 'Confirmed owner close retained the SFTP tab'}
    } else {
        [void][HarborSftpTest]::PostMessage($tab,0x10,[IntPtr]::Zero,[IntPtr]::Zero)
        $d=Dialog 'Close editing copies'; Click (Item $d 6)
        $null=Wait-For {![HarborSftpTest]::IsWindow($tab)} 'Confirmed editing close failed'
    }
    if(!(Test-Path $copy)) {throw 'Close discarded pending local edits'}
    if((Get-FileHash -Algorithm SHA256 $copy).Hash -eq $snapshotHash) {throw 'Pending saved content was lost'}
    Close-HarborWindow $process
    if(!$process.WaitForExit(15000) -or $process.ExitCode -ne 0) {throw 'Owner close failed'}
    $success=$true
    Write-Output 'Windows SFTP editing: launch, save notification, explicit upload, snapshot hashes, original-session guard, reset/close retention: OK'
} finally {
    if($editor -and !$editor.HasExited -and $editor.Id -notin $existingEditors) {$editor.Kill();$editor.WaitForExit()}
    if($process -and !$process.HasExited) {$process.Kill();$process.WaitForExit()}
    $env:HARBOR_DATA_DIR=$oldData
    if($success) {
        Remove-Item -Recurse -Force $root
        if($copyDirectory) {Remove-Item -Recurse -Force $copyDirectory}
    } else {Write-Output "Failure artifacts: $root ; editing copy: $copyDirectory ; dedicated remote fixture: $remote"}
}
