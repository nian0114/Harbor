# Read the actual native tab-control geometry, including compact/animated tabs.
# TCM messages carry pointers in the target process, so never pass local memory.
if('HarborTabsTest' -as [type]){return}
Add-Type -AssemblyName Accessibility
Add-Type -ReferencedAssemblies Accessibility @'
using System;
using System.Runtime.InteropServices;
using Accessibility;
public static class HarborTabsTest {
    [StructLayout(LayoutKind.Sequential)] public struct Bounds {public int left,top,right,bottom;}
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h,out uint pid);
    [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h,uint m,IntPtr w,IntPtr l);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h,out Bounds r);
    [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint access,bool inherit,uint pid);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll")] static extern IntPtr VirtualAllocEx(IntPtr p,IntPtr a,UIntPtr n,uint type,uint protect);
    [DllImport("kernel32.dll")] static extern bool VirtualFreeEx(IntPtr p,IntPtr a,UIntPtr n,uint type);
    [DllImport("kernel32.dll")] static extern bool ReadProcessMemory(IntPtr p,IntPtr a,byte[] b,UIntPtr n,out UIntPtr done);
    [DllImport("kernel32.dll")] static extern bool WriteProcessMemory(IntPtr p,IntPtr a,byte[] b,UIntPtr n,out UIntPtr done);
    [DllImport("oleacc.dll")] static extern int AccessibleObjectFromWindow(IntPtr h,uint id,ref Guid iid,[MarshalAs(UnmanagedType.Interface)]out object acc);
    [DllImport("user32.dll",EntryPoint="SystemParametersInfoW")] static extern bool GetParameter(uint action,uint n,out int value,uint flags);
    [DllImport("user32.dll",EntryPoint="SystemParametersInfoW")] static extern bool SetParameter(uint action,uint n,IntPtr value,uint flags);
    delegate bool Visit(IntPtr h,IntPtr p);
    [DllImport("user32.dll")] static extern bool EnumWindows(Visit visit,IntPtr p);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h,System.Text.StringBuilder b,int n);
    public static IntPtr Tooltip(uint pid) {
        IntPtr found=IntPtr.Zero;
        EnumWindows((h,p)=>{uint actual;GetWindowThreadProcessId(h,out actual);
            if(actual==pid && IsWindowVisible(h)){
                var cls=new System.Text.StringBuilder(64);GetClassName(h,cls,64);
                if(cls.ToString()=="tooltips_class32")found=h;
            }
            return true;
        },IntPtr.Zero);
        return found;
    }
    static byte[] Message(IntPtr tabs,uint message,int index,byte[] input,out int result) {
        uint pid;GetWindowThreadProcessId(tabs,out pid);
        IntPtr process=OpenProcess(0x38,false,pid),remote=IntPtr.Zero;
        if(process==IntPtr.Zero)throw new Exception("Cannot inspect native tab process");
        try {
            remote=VirtualAllocEx(process,IntPtr.Zero,(UIntPtr)input.Length,0x3000,4);
            if(remote==IntPtr.Zero)throw new Exception("Cannot allocate native tab message");
            UIntPtr done;
            if(!WriteProcessMemory(process,remote,input,(UIntPtr)input.Length,out done))throw new Exception("Cannot write native tab message");
            result=SendMessage(tabs,message,(IntPtr)index,remote).ToInt32();
            if(!ReadProcessMemory(process,remote,input,(UIntPtr)input.Length,out done))throw new Exception("Cannot read native tab message");
            return input;
        } finally {
            if(remote!=IntPtr.Zero)VirtualFreeEx(process,remote,UIntPtr.Zero,0x8000);
            CloseHandle(process);
        }
    }
    public static Bounds ItemRect(IntPtr tabs,int index) {
        int result;byte[] b=Message(tabs,0x130A,index,new byte[16],out result);
        if(result==0)throw new Exception("Native tab rectangle is missing");
        return new Bounds {left=BitConverter.ToInt32(b,0),top=BitConverter.ToInt32(b,4),right=BitConverter.ToInt32(b,8),bottom=BitConverter.ToInt32(b,12)};
    }
    public static Bounds ScreenItemRect(IntPtr tabs,int index) {
        Bounds frame;GetWindowRect(tabs,out frame);Bounds r=ItemRect(tabs,index);
        r.left+=frame.left;r.right+=frame.left;r.top+=frame.top;r.bottom+=frame.top;return r;
    }
    public static int Hit(IntPtr tabs,int x,int y) {
        byte[] b=new byte[12];Array.Copy(BitConverter.GetBytes(x),0,b,0,4);Array.Copy(BitConverter.GetBytes(y),0,b,4,4);
        int result;Message(tabs,0x130D,0,b,out result);return result;
    }
    public sealed class WidthSample {public long elapsed;public int first,second;}
    public static WidthSample[] SelectSamples(IntPtr tabs,int selected,int duration) {
        var samples=new System.Collections.Generic.List<WidthSample>();
        var clock=System.Diagnostics.Stopwatch.StartNew();
        SendMessage(tabs,0x1330,(IntPtr)selected,IntPtr.Zero);
        do {
            Bounds first=ItemRect(tabs,0),second=ItemRect(tabs,1);
            samples.Add(new WidthSample {elapsed=clock.ElapsedMilliseconds,first=first.right-first.left,second=second.right-second.left});
            System.Threading.Thread.Sleep(15);
        } while(clock.ElapsedMilliseconds<duration);
        return samples.ToArray();
    }
    static IAccessible Accessible(IntPtr tabs) {
        Guid iid=new Guid("618736E0-3C3D-11CF-810C-00AA00389B71");object accessible;
        int result=AccessibleObjectFromWindow(tabs,0xFFFFFFFC,ref iid,out accessible);
        if(result<0)Marshal.ThrowExceptionForHR(result);
        return (IAccessible)accessible;
    }
    public static string Name(IntPtr tabs,int index) {
        IAccessible a=Accessible(tabs);try{return a.get_accName(index+1);}finally{Marshal.ReleaseComObject(a);}
    }
    public static int Role(IntPtr tabs,int index) {
        IAccessible a=Accessible(tabs);try{return Convert.ToInt32(a.get_accRole(index+1));}finally{Marshal.ReleaseComObject(a);}
    }
    public static int State(IntPtr tabs,int index) {
        IAccessible a=Accessible(tabs);try{return Convert.ToInt32(a.get_accState(index+1));}finally{Marshal.ReleaseComObject(a);}
    }
    public static bool Animation() {
        int value;if(!GetParameter(0x1042,0,out value,0))throw new Exception("Cannot read system animation preference");return value!=0;
    }
    public static void Animation(bool enabled) {
        if(!SetParameter(0x1043,0,enabled?(IntPtr)1:IntPtr.Zero,2))throw new Exception("Cannot set system animation preference");
    }
}
'@
