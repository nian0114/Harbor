param([string]$Executable="$PSScriptRoot/../build-win/windows/harbor.exe")
$ErrorActionPreference='Stop'
. "$PSScriptRoot/windows-tab-helpers.ps1"
. "$PSScriptRoot/windows-close-helpers.ps1"
Add-Type @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class HBThemeTest {
 public delegate bool Visit(IntPtr h,IntPtr p);
 [StructLayout(LayoutKind.Sequential)] public struct Rect {public int left,top,right,bottom;}
 [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h,out Rect r);
 [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
 [DllImport("user32.dll")] public static extern IntPtr GetLastActivePopup(IntPtr h);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h,StringBuilder s,int n);
 public static IntPtr Terminal(IntPtr parent) {
  IntPtr found=IntPtr.Zero;
  EnumChildWindows(parent,(h,p)=>{var c=new StringBuilder(64);GetClassName(h,c,64);
   if(c.ToString()=="HarborWin32Terminal" && IsWindowVisible(h)) found=h;return true;},IntPtr.Zero);
  return found;
 }
 public static bool HasText(IntPtr parent,string expected) {
  bool found=false;
  EnumChildWindows(parent,(h,p)=>{if(Text(h)==expected) found=true;return true;},IntPtr.Zero);
  return found;
 }
 public static uint Background(IntPtr h) {
  Rect r;if(h==IntPtr.Zero || !GetClientRect(h,out r) || r.right<30 || r.bottom<30)
   throw new Exception("Terminal surface unavailable");
  return Pixel(h,r.right-10,r.bottom-10);
 }
 [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr h,Visit v,IntPtr p);
 [DllImport("user32.dll")] public static extern int GetDlgCtrlID(IntPtr h);
 [DllImport("user32.dll")] public static extern IntPtr GetDC(IntPtr h);
 [DllImport("user32.dll")] public static extern int ReleaseDC(IntPtr h,IntPtr dc);
 [DllImport("gdi32.dll")] public static extern uint GetPixel(IntPtr dc,int x,int y);
 [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h,uint m,IntPtr w,IntPtr l);
 [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h,uint m,IntPtr w,IntPtr l);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(string c,string n);
 [DllImport("user32.dll",CharSet=CharSet.Unicode,EntryPoint="SendMessageW")] public static extern IntPtr ReadText(IntPtr h,uint m,IntPtr n,StringBuilder s);
 [DllImport("user32.dll")] public static extern bool RedrawWindow(IntPtr h,IntPtr r,IntPtr region,uint flags);
 [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
 public static IntPtr Find(IntPtr parent,int id) {
  IntPtr found=IntPtr.Zero;
  EnumChildWindows(parent,(h,p)=>{if(GetDlgCtrlID(h)==id) found=h;return true;},IntPtr.Zero);
  return found;
 }
 public static string Text(IntPtr h) {var s=new StringBuilder(256);ReadText(h,0xD,(IntPtr)s.Capacity,s);return s.ToString();}
 public static uint Pixel(IntPtr h,int x,int y) {
  IntPtr dc=GetDC(h); try{return GetPixel(dc,x,y);} finally{ReleaseDC(h,dc);}
 }
 public static uint Bgr(uint rgb) {return ((rgb>>16)&255)|(rgb&0xFF00)|((rgb&255)<<16);}
 public static void Click(IntPtr h) {SendMessage(h,0xF5,IntPtr.Zero,IntPtr.Zero);}
}
'@
$Executable=(Resolve-Path $Executable).Path
$old=$env:HARBOR_DATA_DIR
$directory=Join-Path $env:TEMP ('harbor-theme-'+[guid]::NewGuid())
$env:HARBOR_DATA_DIR=$directory
$p=$null
function Start-ThemeApp {
 $script:p=Start-Process $Executable -PassThru
 if(!$p.WaitForInputIdle(10000)){throw 'Theme UI did not become idle'}
 $p.Refresh()
 $script:main=$p.MainWindowHandle
 if($main -eq [IntPtr]::Zero){throw ('Theme app has no window; exited='+$p.HasExited)}
 [void][HBThemeTest]::SetForegroundWindow($main)
 [HBThemeTest]::Click([HBThemeTest]::Find($main,108))
}
function Stop-ThemeApp {
 Close-HarborWindow $p
 if(!$p.WaitForExit(10000)){throw 'Theme app close timeout'}
 $p.Refresh()
 if($p.ExitCode -ne 0){throw ('Theme app exit '+$p.ExitCode)}
}
function Save-TerminalTheme([int]$index) {
 [HBThemeTest]::Click([HBThemeTest]::Find($main,108))
 $combo=[HBThemeTest]::Find($main,511)
 if([HBThemeTest]::SendMessage($combo,0x14E,[IntPtr]$index,[IntPtr]::Zero).ToInt32() -ne $index){
  throw 'Could not select terminal theme'
 }
 # The save handler opens a modal message box; post rather than block this
 # test thread inside SendMessage until someone dismisses that dialog.
 [void][HBThemeTest]::PostMessage($main,0x111,[IntPtr]514,[IntPtr]::Zero)
 $deadline=(Get-Date).AddSeconds(10)
 do {
  $dialog=[HBThemeTest]::GetLastActivePopup($main)
  if($dialog -ne $main -and $dialog -ne [IntPtr]::Zero -and [HBThemeTest]::IsWindowVisible($dialog)){break}
  Start-Sleep -Milliseconds 50
 } while((Get-Date) -lt $deadline)
 if($dialog -eq $main -or $dialog -eq [IntPtr]::Zero){throw 'Settings save dialog timeout'}
 if(![HBThemeTest]::HasText($dialog,'Settings saved.')){throw 'Settings save failed'}
 # Native MB_OK can expose its sole button as IDCANCEL for Escape handling.
 $dismiss=[HBThemeTest]::Find($dialog,1)
 if($dismiss -eq [IntPtr]::Zero){$dismiss=[HBThemeTest]::Find($dialog,2)}
 if($dismiss -eq [IntPtr]::Zero){throw 'Settings confirmation button missing'}
 [void][HBThemeTest]::PostMessage($dismiss,0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
 $deadline=(Get-Date).AddSeconds(10)
 while([HBThemeTest]::IsWindowVisible($dialog) -and (Get-Date) -lt $deadline){Start-Sleep -Milliseconds 50}
 if([HBThemeTest]::IsWindowVisible($dialog)){throw 'Settings dialog did not close'}
}
function Check-TerminalBackground([uint32]$rgb) {
 [void][HBThemeTest]::RedrawWindow($main,[IntPtr]::Zero,[IntPtr]::Zero,0x185)
 Start-Sleep -Milliseconds 150
 $surface=[HBThemeTest]::Terminal($main)
 if([HBThemeTest]::Background($surface) -ne [HBThemeTest]::Bgr($rgb)){throw ('Terminal background mismatch: '+$rgb.ToString('X6'))}
 return $surface
}
try {
 New-Item -ItemType Directory $directory | Out-Null
 Start-ThemeApp
 [HBThemeTest]::Click([HBThemeTest]::Find($main,101))
 [HBThemeTest]::Click([HBThemeTest]::Find($main,530))
 [void][HBThemeTest]::SendMessage($main,0x111,[IntPtr]530,[IntPtr]::Zero)
 $tabs=[HBThemeTest]::Find($main,581)
 if([HBThemeTest]::SendMessage($tabs,0x1304,[IntPtr]::Zero,[IntPtr]::Zero).ToInt32() -ne 2){throw 'Expected two local tabs'}
 [HBThemeTest]::Click([HBThemeTest]::Find($main,108))
 $terminal=[HBThemeTest]::Text([HBThemeTest]::Find($main,511))
 $backgrounds=@(0xeff4f5,0xf3f6fa,0xf3ede4,0x131a2b,0x17191e,0x111d18)
 $tabBackgrounds=@(0x18272f,0xe3eaf2,0x2a231f,0x0c1220,0x111216,0x0b1411)
 $tabSelected=@(0x1a4050,0xf2f7ff,0x4d3527,0x172e54,0x252642,0x143629)
 $active=@(0xdfedf1,0xe6eefb,0xece2d4,0x1c2740,0x242731,0x1a2d25)
 for($i=0;$i -lt 6;$i++) {
  $card=[HBThemeTest]::Find($main,630+$i)
  if($card -eq [IntPtr]::Zero){throw ('Missing theme card '+$i)}
  [HBThemeTest]::Click($card)
  [void][HBThemeTest]::RedrawWindow($main,[IntPtr]::Zero,[IntPtr]::Zero,0x185)
  Start-Sleep -Milliseconds 150
  $color=[HBThemeTest]::Pixel($main,245,100)
  if($color -ne [HBThemeTest]::Bgr($backgrounds[$i])) {
   throw ('Theme '+$i+' content color '+$color.ToString('X6'))
  }
  $nav=[HBThemeTest]::Find($main,108)
  $color=[HBThemeTest]::Pixel($nav,8,18)
  if($color -ne [HBThemeTest]::Bgr($active[$i])) {throw ('Theme '+$i+' sidebar selected color '+$color.ToString('X6'))}
  $mode=[HBThemeTest]::SendMessage([HBThemeTest]::Find($main,510),0x147,[IntPtr]::Zero,[IntPtr]::Zero).ToInt32()
  if($mode -ne $(if($i -lt 3){1}else{2})){throw 'Skin and mode disagree'}
  if([HBThemeTest]::Text([HBThemeTest]::Find($main,511)) -ne $terminal){throw 'App skin changed terminal theme'}
  [HBThemeTest]::Click([HBThemeTest]::Find($main,101))
  [void][HBThemeTest]::RedrawWindow($main,[IntPtr]::Zero,[IntPtr]::Zero,0x185)
  Start-Sleep -Milliseconds 150
  $inactiveTabBounds=[HarborTabsTest]::ItemRect($tabs,0);$activeTabBounds=[HarborTabsTest]::ItemRect($tabs,1)
  if([HBThemeTest]::Pixel($tabs,($inactiveTabBounds.left+20),8) -ne [HBThemeTest]::Bgr($tabBackgrounds[$i])){throw ('Inactive tab palette '+$i)}
  if([HBThemeTest]::Pixel($tabs,($activeTabBounds.left+20),8) -ne [HBThemeTest]::Bgr($tabSelected[$i])){throw ('Selected tab palette '+$i)}
  if([HBThemeTest]::SendMessage($tabs,0x130B,[IntPtr]::Zero,[IntPtr]::Zero).ToInt32() -ne 1){throw 'Theme changed selected session'}
  [HBThemeTest]::Click([HBThemeTest]::Find($main,108))
 }
 'All six prototype palettes, selected navigation and independent terminal theme: OK'
 $termIds=@('harbor','nord','catppuccin','gruvbox','everforest','solarized','paper-warm','light','ubuntu')
 $termBackgrounds=@(0x162028,0x2e3440,0x1e1e2e,0x282828,0x272e33,0x002b36,0xfdf6e3,0xf2f5f7,0x2c1024)
 $original=@([IntPtr]::Zero,[IntPtr]::Zero)
 for($i=0;$i -lt $termIds.Count;$i++){
  Save-TerminalTheme $i
  if([HBThemeTest]::Text([HBThemeTest]::Find($main,511)) -ne $termIds[$i]){throw ('Theme selection was not saved: expected '+$termIds[$i]+' actual '+[HBThemeTest]::Text([HBThemeTest]::Find($main,511)))}
  if([HBThemeTest]::Pixel($main,245,100) -ne [HBThemeTest]::Bgr(0x111d18)){throw 'Terminal theme changed app appearance'}
  [HBThemeTest]::Click([HBThemeTest]::Find($main,101))
  for($tab=0;$tab -lt 2;$tab++){
   [void][HBThemeTest]::SendMessage($tabs,0x1330,[IntPtr]$tab,[IntPtr]::Zero)
   $surface=Check-TerminalBackground $termBackgrounds[$i]
   if($i -eq 0){$original[$tab]=$surface}
   elseif($surface -ne $original[$tab]){throw 'Theme save recreated a terminal'}
  }
 }
 [void][HBThemeTest]::SendMessage($main,0x111,[IntPtr]530,[IntPtr]::Zero)
 [void](Check-TerminalBackground 0x2c1024)
 'All terminal palettes update both existing tabs and a newly opened terminal: OK'
 Stop-ThemeApp
 Start-ThemeApp
 [void][HBThemeTest]::RedrawWindow($main,[IntPtr]::Zero,[IntPtr]::Zero,0x185)
 Start-Sleep -Milliseconds 150
 if([HBThemeTest]::Pixel($main,245,100) -ne [HBThemeTest]::Bgr(0x111d18)){throw 'Theme did not survive restart'}
 [HBThemeTest]::Click([HBThemeTest]::Find($main,100))
 [HBThemeTest]::Click([HBThemeTest]::Find($main,101))
 [HBThemeTest]::Click([HBThemeTest]::Find($main,108))
 if([HBThemeTest]::Text([HBThemeTest]::Find($main,511)) -ne 'ubuntu'){throw 'Terminal theme did not survive restart'}
 [HBThemeTest]::Click([HBThemeTest]::Find($main,101))
 [HBThemeTest]::Click([HBThemeTest]::Find($main,530))
 [void](Check-TerminalBackground 0x2c1024)
 'Appearance and terminal palette persistence across restart: OK'
 Stop-ThemeApp
} finally {
 if($p -and !$p.HasExited){$p.Kill();$p.WaitForExit()}
 $env:HARBOR_DATA_DIR=$old
 if(Test-Path $directory){Remove-Item -Recurse -Force $directory}
}
