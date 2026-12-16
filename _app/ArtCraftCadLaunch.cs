using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

// Only used by the startup flow. No global taskbar, foreground, keyboard, or arbitrary-window operation.
public static class ArtCraftCadLaunch
{
    private const int OwnerPidListener = 3, AfInet = 2, Listening = 2;
    private const uint QueryLimited = 0x1000, GaRoot = 2, GwOwner = 4;
    private const int ShowMinNoActive = 7, GwlExStyle = -20, ExToolWindow = 0x80;
    [StructLayout(LayoutKind.Sequential)]
    private struct NativeTime { public uint Low, High; public long Value { get { return (long)(((ulong)High << 32) | Low); } } }
    private delegate bool WindowCallback(IntPtr h, IntPtr arg);

    public sealed class Probe
    {
        public readonly string Status;
        public readonly int ProcessId;
        internal Probe(string state, int pid) { Status=state; ProcessId=pid; }
    }

    private static string CleanExe(string value)
    {
        if (String.IsNullOrWhiteSpace(value) || !Path.IsPathRooted(value) ||
            value.StartsWith(@"\\?\", StringComparison.Ordinal) || value.StartsWith(@"\\.\", StringComparison.Ordinal)) return null;
        string path = Path.GetFullPath(value);
        string name = Path.GetFileName(path);
        if (!String.Equals(name,"cadcraft.exe",StringComparison.OrdinalIgnoreCase) &&
            !String.Equals(name,"cadcraft-viewer.exe",StringComparison.OrdinalIgnoreCase)) return null;
        return path;
    }

    private static bool TryIdentity(int pid, string expected, out long born)
    {
        born=0;
        if (pid <= 0 || expected == null) return false;
        IntPtr p=OpenProcess(QueryLimited,false,(uint)pid);
        if (p==IntPtr.Zero) return false;
        try {
            var image=new StringBuilder(32768);
            int n=image.Capacity;
            NativeTime start, end, kernel, user;
            if (!QueryFullProcessImageNameW(p,0,image,ref n) ||
                !GetProcessTimes(p,out start,out end,out kernel,out user) || end.Value!=0 || start.Value<=0) return false;
            if (!String.Equals(CleanExe(image.ToString()),expected,StringComparison.OrdinalIgnoreCase)) return false;
            born=start.Value;return true;
        } finally { CloseHandle(p); }
    }

    public static long BirthOf(int pid,string executable)
    {
        long born;return TryIdentity(pid,CleanExe(executable),out born)?born:0;
    }

    public static bool HasExactProcess(string executable)
    {
        string expected=CleanExe(executable);
        if (expected==null) return false;
        foreach (Process p in Process.GetProcessesByName(Path.GetFileNameWithoutExtension(expected)))
        {
            using(p)
            {
                long start;
                if (TryIdentity(p.Id,expected,out start)) return true;
            }
        }
        return false;
    }

    // Return a trusted PID only for a precise IPv4 loopback listener owned by the configured binary.
    // Any other listener on the port is a collision. Never send a token to an unverified process.
    public static Probe ProbeControl(int port,string executable)
    {
        string expected=CleanExe(executable);
        if (expected==null || !File.Exists(expected) || port<1024 || port>65535) return new Probe("missing",0);
        int size=0;
        uint ret=GetExtendedTcpTable(IntPtr.Zero,ref size,false,AfInet,OwnerPidListener,0);
        if (ret!=0 && ret!=122) return new Probe("unavailable",0);
        for (int i=0;i<3;i++)
        {
            if (size<4 || size>8*1024*1024) return new Probe("unavailable",0);
            int capacity=size;
            IntPtr p=Marshal.AllocHGlobal(capacity);
            try {
                ret=GetExtendedTcpTable(p,ref size,false,AfInet,OwnerPidListener,0);
                if (ret==122) continue;
                if (ret!=0) return new Probe("unavailable",0);
                int count=Marshal.ReadInt32(p);
                if(count<0 || count>(capacity-4)/24) return new Probe("unavailable",0);
                int pid=0;
                for(int j=0;j<count;j++)
                {
                    int at=4+j*24;
                    if (Marshal.ReadInt32(p,at)!=Listening) continue;
                    if (((Marshal.ReadByte(p,at+8)<<8)|Marshal.ReadByte(p,at+9)) != port) continue;
                    if(Marshal.ReadByte(p,at+4)!=127 || Marshal.ReadByte(p,at+5)!=0 ||
                       Marshal.ReadByte(p,at+6)!=0 || Marshal.ReadByte(p,at+7)!=1) return new Probe("port_occupied",0);
                    int x=Marshal.ReadInt32(p,at+20);
                    if(x<=0 || (pid!=0 && x!=pid)) return new Probe("port_occupied",0);
                    pid=x;
                }
                if(pid==0) return new Probe("free",0);
                long born;
                return TryIdentity(pid,expected,out born) ? new Probe("controlled",pid) : new Probe("port_occupied",0);
            } finally {Marshal.FreeHGlobal(p);}
        }
        return new Probe("unavailable",0);
    }

    private static bool OwnWindow(IntPtr h,int pid)
    {
        uint owner;
        return h!=IntPtr.Zero && IsWindow(h) && GetWindowThreadProcessId(h,out owner)!=0 && owner==(uint)pid &&
               GetAncestor(h,GaRoot)==h && GetWindow(h,GwOwner)==IntPtr.Zero && GetWindowTextLengthW(h)>0 &&
               (GetWindowLongW(h,GwlExStyle)&ExToolWindow)==0 && IsWindowVisible(h);
    }

    public static string ReadWindowState(int pid,string executable)
    {
        string expected=CleanExe(executable);
        long born;
        if(!TryIdentity(pid,expected,out born)) return "unverified";
        var matches=new List<IntPtr>();
        WindowCallback cb=delegate (IntPtr h,IntPtr unused) {
            if (OwnWindow(h,pid)) matches.Add(h);
            return matches.Count<2;
        };
        EnumWindows(cb,IntPtr.Zero);GC.KeepAlive(cb);
        if(matches.Count!=1 || !OwnWindow(matches[0],pid)) return matches.Count==0?"no_window":"ambiguous";
        return IsIconic(matches[0])?"minimized":"normal";
    }

    // Never reuse this on an existing process. Caller supplies the new PID and kernel creation time.
    // Return 0 not found yet, 1 sent, 2 confirmed minimized, -1 identity changed.
    public static int MinimizeStarted(int pid,long born,string executable)
    {
        string path=CleanExe(executable);
        long now;
        if (born<=0 || !TryIdentity(pid,path,out now) || now!=born) return -1;
        var matches=new List<IntPtr>();
        WindowCallback cb=delegate (IntPtr h,IntPtr unused) {
            if (OwnWindow(h,pid)) matches.Add(h);
            return matches.Count<2;
        };
        EnumWindows(cb,IntPtr.Zero);GC.KeepAlive(cb);
        if(matches.Count!=1 || !OwnWindow(matches[0],pid)) return 0;
        if(!TryIdentity(pid,path,out now) || now!=born) return -1;
        IntPtr target=matches[0];
        if(IsIconic(target)) return 2;
        return ShowWindowAsync(target,ShowMinNoActive)?1:0;
    }

    [DllImport("iphlpapi.dll")]
    private static extern uint GetExtendedTcpTable(IntPtr table,ref int size,bool sort,int family,int cls,uint reserved);
    [DllImport("kernel32.dll",SetLastError=true)]
    private static extern IntPtr OpenProcess(uint access,bool inherit,uint pid);
    [DllImport("kernel32.dll",SetLastError=true)]
    private static extern bool CloseHandle(IntPtr handle);
    [DllImport("kernel32.dll",CharSet=CharSet.Unicode,ExactSpelling=true,SetLastError=true)]
    private static extern bool QueryFullProcessImageNameW(IntPtr p,uint flags,StringBuilder s,ref int n);
    [DllImport("kernel32.dll",SetLastError=true)]
    private static extern bool GetProcessTimes(IntPtr p,out NativeTime start,out NativeTime end,out NativeTime kernel,out NativeTime user);
    [DllImport("user32.dll")]
    private static extern bool EnumWindows(WindowCallback callback,IntPtr unused);
    [DllImport("user32.dll")]
    private static extern bool IsWindow(IntPtr h);
    [DllImport("user32.dll")]
    private static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")]
    private static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr h,out uint pid);
    [DllImport("user32.dll")]
    private static extern IntPtr GetAncestor(IntPtr h,uint ga);
    [DllImport("user32.dll")]
    private static extern IntPtr GetWindow(IntPtr h,uint cmd);
    [DllImport("user32.dll",CharSet=CharSet.Unicode,ExactSpelling=true)]
    private static extern int GetWindowTextLengthW(IntPtr h);
    [DllImport("user32.dll",CharSet=CharSet.Unicode,ExactSpelling=true)]
    private static extern int GetWindowLongW(IntPtr h,int index);
    [DllImport("user32.dll")]
    private static extern bool ShowWindowAsync(IntPtr h,int command);
}
