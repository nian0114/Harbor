# Test-only helpers: explicitly accept the product's native close confirmation
# for disposable fixtures. No environment variable bypass exists in Harbor.
if(-not ('HarborCloseTest' -as [type])) {
Add-Type @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class HarborCloseTest {
    public delegate bool Visit(IntPtr h,IntPtr p);
    [DllImport("user32.dll")] static extern bool EnumWindows(Visit visit,IntPtr p);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h,out uint pid);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h,StringBuilder b,int n);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h,StringBuilder b,int n);
    [DllImport("user32.dll")] public static extern IntPtr GetDlgItem(IntPtr h,int id);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h,uint m,IntPtr w,IntPtr l);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
    public static IntPtr Dialog(uint pid,string title) {
        IntPtr result=IntPtr.Zero;
        EnumWindows((h,p)=>{
            uint actual;GetWindowThreadProcessId(h,out actual);
            if(actual!=pid || !IsWindowVisible(h))return true;
            var cls=new StringBuilder(64);GetClassName(h,cls,64);
            var text=new StringBuilder(256);GetWindowText(h,text,256);
            if(cls.ToString()=="#32770" && text.ToString()==title)result=h;
            return true;
        },IntPtr.Zero);
        return result;
    }
}
'@
}
function Accept-HarborClose([System.Diagnostics.Process]$Process,[string]$Title='Close tab') {
    $until=(Get-Date).AddSeconds(10);$dialog=[IntPtr]::Zero
    do {
        $dialog=[HarborCloseTest]::Dialog($Process.Id,$Title)
        if($dialog -ne [IntPtr]::Zero){break}
        Start-Sleep -Milliseconds 40
    } while((Get-Date) -lt $until -and !$Process.HasExited)
    if($dialog -eq [IntPtr]::Zero){throw "Missing close confirmation: $Title"}
    $null=[HarborCloseTest]::PostMessage([HarborCloseTest]::GetDlgItem($dialog,1),0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
    do {Start-Sleep -Milliseconds 40} while([HarborCloseTest]::IsWindow($dialog) -and (Get-Date) -lt $until)
    if([HarborCloseTest]::IsWindow($dialog)){throw 'Close confirmation did not finish'}
}
function Close-HarborWindow([System.Diagnostics.Process]$Process) {
    $Process.Refresh()
    if($Process.HasExited){return}
    if(![HarborCloseTest]::PostMessage($Process.MainWindowHandle,0x10,[IntPtr]::Zero,[IntPtr]::Zero)){throw 'Cannot request window close'}
    $until=(Get-Date).AddSeconds(20);$accepted=$false
    while(!$Process.HasExited -and (Get-Date) -lt $until) {
        if([HarborCloseTest]::Dialog($Process.Id,'Close Harbor') -ne [IntPtr]::Zero) {
            if($accepted){throw 'Duplicate owner close confirmation'}
            Accept-HarborClose $Process 'Close Harbor';$accepted=$true
        }
        Start-Sleep -Milliseconds 40
    }
    if(!$Process.HasExited){throw 'Owner close timed out'}
}
