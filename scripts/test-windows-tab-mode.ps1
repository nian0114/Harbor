param(
    [Parameter(Mandatory=$true)][string]$Server,
    [int]$Port=22350,
    [Parameter(Mandatory=$true)][string]$Username,
    [Parameter(Mandatory=$true)][string]$IdentityFile,
    [string]$Executable="$PSScriptRoot/../build-win/windows/harbor.exe",
    [string]$SeedExecutable="$PSScriptRoot/../build-win/windows/test-ssh.exe"
)
. "$PSScriptRoot/test-windows-workspace.ps1" -HelpersOnly -Server $Server -Port $Port -Username $Username -IdentityFile $IdentityFile -Executable $Executable -SeedExecutable $SeedExecutable
. "$PSScriptRoot/windows-tab-helpers.ps1"
function Width([int]$Index) {
    $r=[HarborTabsTest]::ItemRect($tabs,$Index);$r.right-$r.left
}
function Settle {Start-Sleep -Milliseconds 350}
function Select-ModeTab([int]$Index) {$null=Send $tabs 0x1330 $Index;Settle}
function Check-Widths([int]$Active,[int[]]$Compact) {
    $count=Send $tabs 0x1304
    for($i=0;$i -lt $count;$i++) {
        $width=Width $i
        if($i -eq $Active -and $width -lt 150){throw "Active tab lost its label width: $i / $width"}
        if($Compact -contains $i) {
            if($width -gt 54){throw "Tab did not compact: $i / $width"}
        } elseif($width -lt 70){throw "Expanded tab collapsed unexpectedly: $i / $width"}
    }
}
function Save-Mode([int]$Mode,[string]$Value) {
    $null=Send $main 0x111 108
    $null=Send (Item $main 515) 0x14E $Mode
    Click (Item $main 514)
    $dialog=Wait-For {$h=[HarborCloseTest]::Dialog($process.Id,'Harbor');if($h -ne [IntPtr]::Zero -and $h -ne $main -and [HarborSftpTest]::HasText($h,'Settings saved.')){$h}} 'Settings confirmation missing'
    if(![HarborSftpTest]::HasText($dialog,'Settings saved.')){throw 'Could not save tab mode'}
    $ok=Item $dialog 1;if($ok -eq [IntPtr]::Zero){$ok=Item $dialog 2};Click $ok
    $null=Wait-For {![HarborSftpTest]::IsWindow($dialog)} 'Settings confirmation did not close'
    & $SeedExecutable --check-tab-settings $Value
    if($LASTEXITCODE){throw 'Tab mode was not stored canonically or reset unrelated preferences'}
    $null=Send $main 0x111 101;Settle
}
function New-Local([string]$Name) {
    $before=@(Children 'HarborWin32Terminal' $false)
    $null=Send $main 0x111 530
    $h=Wait-For {$h=@(Terminals | Where-Object {$before -notcontains $_});if($h.Count -eq 1){$h[0]}} 'Missing Local'
    Paste $h ('set HARBOR_PANE='+$Name+[char]13)
    Marker $h $Name
    $h
}
function New-Page {
    $null=Send $main 0x111 583
    $h=Wait-For {$h=@(Children 'HarborNewTab');if($h.Count -eq 1){$h[0]}} 'Missing New Tab'
    Settle
    $h
}
function Start-App {
    $script:process=Start-Process (Resolve-Path $Executable).Path -PassThru
    $script:main=Wait-For {$process.Refresh();$h=$process.MainWindowHandle;if($h -ne [IntPtr]::Zero -and (Item $h 580) -ne [IntPtr]::Zero){$h}} 'Missing main'
    [HarborForwardTest]::Activate($main);[HarborForwardKeys]::EnglishLayout($main)
    $script:workspace=Item $main 580;$script:tabs=Item $workspace 581
    $null=[HarborSftpTest]::SetWindowPos($main,[IntPtr]::Zero,20,20,1400,900,0x14)
}
$oldData=$env:HARBOR_DATA_DIR;$oldShell=$env:HARBOR_SHELL
$oldClipboard=Get-Clipboard -Raw -ErrorAction SilentlyContinue
$oldAnimation=[HarborTabsTest]::Animation()
$root=Join-Path $env:TEMP ('harbor-tab-mode-'+[guid]::NewGuid())
$process=$null;$success=$false
try {
    New-Item -ItemType Directory $root | Out-Null
    $env:HARBOR_DATA_DIR=Join-Path $root 'vault';$env:HARBOR_SHELL=Join-Path $env:SystemRoot 'System32/cmd.exe'
    & $SeedExecutable --seed $Server $Port $Username $IdentityFile
    if($LASTEXITCODE){throw 'Could not seed tab mode fixture'}
    & $SeedExecutable --seed-tab-settings
    if($LASTEXITCODE){throw 'Could not seed tab preferences'}
    [HarborTabsTest]::Animation($true)
    Start-App
    $null=Send $main 0x111 108
    if((Send (Item $main 515) 0x147) -ne 0){throw 'Unknown mode did not fall back to automatic'}
    $a=New-Local 'A';$b=New-Local 'B';$page=New-Page
    $null=Send $main 0x111 531
    $file=Wait-For {$h=@(Children 'HarborSftpTab');if($h.Count -eq 1){$h[0]}} 'Missing SFTP'
    Settle;Check-Widths 3 @()
    Select-ModeTab 2;Check-Widths 2 @(3)
    Save-Mode 1 'always';Check-Widths 2 @(0,1,3)
    Select-ModeTab 0;Check-Widths 0 @(1,2,3)
    for($i=0;$i -lt 4;$i++) {
        if([HarborTabsTest]::Role($tabs,$i) -ne 0x25){throw 'Native tab accessibility role was lost'}
        $name=[HarborTabsTest]::Name($tabs,$i)
        if([string]::IsNullOrWhiteSpace($name) -or $name.Contains([char]0x200a)){throw 'Layout spacers leaked into the accessible title'}
    }
    if([HarborTabsTest]::Name($tabs,1) -ne [HarborSftpTest]::Text($b)){throw 'Collapsed terminal lost its complete accessible title'}
    if(([HarborTabsTest]::State($tabs,0) -band 2) -eq 0){throw 'Native selected accessibility state was lost'}
    $r=[HarborTabsTest]::ScreenItemRect($tabs,1)
    [HarborWorkspaceTest]::Mouse([int](($r.left+$r.right)/2),[int](($r.top+$r.bottom)/2),0)
    $tip=Wait-For {$h=[HarborTabsTest]::Tooltip($process.Id);if($h -ne [IntPtr]::Zero){$h}} 'Collapsed tab tooltip missing'
    if([HarborSftpTest]::Text($tip) -ne [HarborSftpTest]::Text($b)){throw 'Collapsed tab tooltip lost its full title'}
    $null=Send $main 0x111 100
    $null=Wait-For {![HarborSftpTest]::IsWindowVisible($tip)} 'Hidden workspace left its tab tooltip visible'
    $null=Send $main 0x111 101;Settle
    [HarborWorkspaceTest]::Mouse(20,20,0)
    'Unknown-mode fallback, canonical settings without resetting preferences, native full titles/roles and active-label/SFTP rules: OK'

    $startWidth=Width 0;$small=Width 1
    if(![HarborTabsTest]::Animation()){throw 'System did not enable tab animation'}
    # Warm managed/native measurement before sampling the short transition.
    $null=[HarborTabsTest]::SelectSamples($tabs,0,30)
    $samples=[HarborTabsTest]::SelectSamples($tabs,1,450)
    Check-Widths 1 @(0,2,3)
    "Transition widths: start=$startWidth compact=$small samples=$($samples | ConvertTo-Json -Compress)"
    if(!@($samples | Where-Object {$_.first -gt $small -and $_.first -lt $startWidth}).Count){throw 'Tab width transition did not produce intermediate native geometry'}
    $final=@($samples | Where-Object {$_.first -eq $small -and $_.second -ge 150})
    if(!$final.Count -or $final[0].elapsed -lt 200 -or $final[0].elapsed -gt 420){throw 'Native width transition did not finish around its 260ms duration'}
    [HarborTabsTest]::Animation($false)
    $null=Send $tabs 0x1330 0
    Check-Widths 0 @(1,2,3)
    $instant=Width 0;Start-Sleep -Milliseconds 100
    if((Width 0) -ne $instant){throw 'Reduced animation left a pending width transition'}
    [HarborTabsTest]::Animation($true)
    'Visible tab changes interpolate native hit geometry; system reduced animation applies final widths immediately: OK'

    Save-Mode 0 'auto'
    Check-Widths 0 @(3)
    $null=[HarborSftpTest]::SetWindowPos($main,[IntPtr]::Zero,20,20,1120,780,0x14)
    Settle;Check-Widths 0 @(1,2,3)
    $null=[HarborSftpTest]::SetWindowPos($main,[IntPtr]::Zero,20,20,1400,900,0x14)
    Settle;Check-Widths 0 @(3)
    Marker $a 'A';Marker $b 'B'
    Save-Mode 2 'never'
    $null=[HarborSftpTest]::SetWindowPos($main,[IntPtr]::Zero,20,20,1120,780,0x14)
    Settle;Check-Widths 0 @(3)
    for($i=0;$i -lt 7;$i++){$null=New-Page}
    $last=(Send $tabs 0x1304)-1
    Check-Widths $last @(3)
    $r=[HarborTabsTest]::ItemRect($tabs,$last);$frame=[HarborWorkspaceTest]::Rect($tabs)
    if($r.left -lt 0 -or $r.right -gt $frame.right-$frame.left){throw 'Overflow did not reveal the active tab'}
    if(![HarborSftpTest]::IsWindowVisible((Item $workspace 583))){throw 'New-tab action disappeared during overflow'}
    Focus $tabs;Keys '{HOME}';Settle
    if((Send $tabs 0x130B) -ne 0){throw 'Home did not select the first overflowed tab'}
    $r=[HarborTabsTest]::ItemRect($tabs,0)
    if($r.left -lt 0){throw 'Keyboard selection did not reveal the first tab'}
    Keys '{ENTER}';Expect-Focus $a;Marker $a 'A'
    $r=[HarborTabsTest]::ItemRect($tabs,1)
    if([HarborTabsTest]::Hit($tabs,[int](($r.left+$r.right)/2),15) -ne 1){throw 'Native hit testing disagrees with displayed geometry'}
    Select-ModeTab 2
    $query=Item $page 940;Set-Text $query 'retained mode query';Focus $query;$null=Send $query 0xB1 2 8
    $selection=Send $query 0xB0
    $null=[HarborSftpTest]::SetWindowPos($main,[IntPtr]::Zero,20,20,1400,900,0x14)
    Settle;Expect-Focus $query
    if((Send $query 0xB0) -ne $selection){throw 'Resize changed the native query selection'}
    'Automatic threshold reflows, expanded-mode overflow, keyboard reveal, native hit testing and retained real ConPTY/query state: OK'

    Close-HarborWindow $process
    if($process.ExitCode -ne 0){throw 'Tab mode teardown failed'}
    Start-App
    $null=Send $main 0x111 108
    if((Send (Item $main 515) 0x147) -ne 2 -or [HarborSftpTest]::Text((Item $main 512)) -ne '17' -or [HarborSftpTest]::Text((Item $main 513)) -ne '23456'){throw 'Tab mode or independent settings did not survive restart'}
    for($i=0;$i -lt 6;$i++){$null=New-Page}
    Check-Widths 5 @()
    Close-HarborWindow $process
    if($process.ExitCode -ne 0){throw 'Restarted tab mode teardown failed'}
    'Restart reloads the canonical tab mode and retains font, scrollback, line height and autocomplete: OK'
    $success=$true
} catch {
    Write-Output $_.ScriptStackTrace
    throw
} finally {
    if($process -and !$process.HasExited){$process.Kill();$process.WaitForExit()}
    [HarborTabsTest]::Animation($oldAnimation)
    $env:HARBOR_DATA_DIR=$oldData;$env:HARBOR_SHELL=$oldShell
    if($null -ne $oldClipboard){Set-Clipboard -Value $oldClipboard}
    if($success){Remove-Item -LiteralPath $root -Recurse -Force}else{Write-Output "Retained fixture: $root"}
}
