using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

/// <summary>Side-by-side placement only. No cross-process parenting, input injection or global layout changes.</summary>
public static class ArtCraftCadDock
{
    public sealed class Result
    {
        public string Status { get; internal set; }
        public IntPtr WindowHandle { get; internal set; }
        public int[] Bounds { get; internal set; } // left, top, width, height, all physical pixels
        public Lease Lease { get; internal set; }
        public string ZoneDevice { get; internal set; }
        public int[] Zone { get; internal set; }
    }

    public sealed class Lease
    {
        internal IntPtr Window;
        internal int ProcessId, Port;
        internal ulong ProcessStart;
        internal string Executable;
        internal Rect Original, Applied;
        internal bool WasMaximized, PendingNormalize;
        internal WindowPlacement OriginalPlacement;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct Rect
    {
        internal int Left, Top, Right, Bottom;
        internal int Width { get { return Right - Left; } }
        internal int Height { get { return Bottom - Top; } }
        internal int[] Array() { return new int[] { Left, Top, Width, Height }; }
        internal bool Same(Rect other)
        {
            return Left == other.Left && Top == other.Top && Right == other.Right && Bottom == other.Bottom;
        }
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct Point
    {
        internal int X, Y;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct WindowPlacement
    {
        internal uint Length, Flags, Show;
        internal Point Min, Max;
        internal Rect Normal;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct NativeFileTime
    {
        internal uint Low, High;
        internal ulong Value { get { return ((ulong)High << 32) | Low; } }
    }

    private sealed class Target
    {
        internal IntPtr Window;
        internal int ProcessId;
        internal ulong Start;
        internal string Executable;
    }

    private const int TableOwnerPidListener = 3, IPv4 = 2, Listening = 2, ErrInsufficientBuffer = 122;
    private const int MaxTableBytes = 8 * 1024 * 1024, RowBytes = 24;
    private const uint QueryLimited = 0x1000, GwOwner = 4, GaRoot = 2, nearestMonitor = 2;
    private const uint SwpNoZOrder = 0x0004, SwpNoActivate = 0x0010, SwpNoOwnerZOrder = 0x0200, SwpAsyncWindowPos = 0x4000;
    private const int GwlExStyle = -20, ExToolWindow = 0x80;
    private const uint WpfAsyncWindowPlacement = 0x4, SwShowNoActivate = 4;

    // The one condition accepted is the same IPv4 endpoint used by the shipped CAD bridge: 127.0.0.1:port.
    // Wildcard/non-loopback listeners and ambiguous rows are intentionally rejected.
    private static string FindListenerOwner(int port, out int pid)
    {
        pid = 0;
        if (port < 1024 || port > 65535) return "invalid_control_port";
        int required = 0;
        uint initial = GetExtendedTcpTable(IntPtr.Zero, ref required, false, IPv4, TableOwnerPidListener, 0);
        if (initial != ErrInsufficientBuffer && initial != 0) return "listener_lookup_unavailable";
        for (int retry = 0; retry < 3; retry++)
        {
            if (required < 4 || required > MaxTableBytes) return "listener_lookup_unavailable";
            int capacity = required;
            IntPtr data = Marshal.AllocHGlobal(capacity);
            try
            {
                uint code = GetExtendedTcpTable(data, ref required, false, IPv4, TableOwnerPidListener, 0);
                if (code == ErrInsufficientBuffer) continue;
                if (code != 0) return "listener_lookup_unavailable";
                int count = Marshal.ReadInt32(data, 0);
                if (count < 0 || count > (capacity - 4) / RowBytes) return "listener_lookup_unavailable";
                for (int i = 0; i < count; i++)
                {
                    int row = 4 + i * RowBytes;
                    if (Marshal.ReadInt32(data, row) != Listening) continue;
                    if (Marshal.ReadByte(data, row+4) != 127 || Marshal.ReadByte(data, row+5) != 0
                        || Marshal.ReadByte(data, row+6) != 0 || Marshal.ReadByte(data, row+7) != 1) continue;
                    int networkPort = (Marshal.ReadByte(data, row+8) << 8) | Marshal.ReadByte(data, row+9);
                    if (networkPort != port) continue;
                    int candidate = Marshal.ReadInt32(data, row+20);
                    if (candidate <= 0) return "listener_lookup_unavailable";
                    if (pid != 0 && pid != candidate) return "ambiguous_loopback_listener";
                    pid = candidate;
                }
                return pid > 0 ? null : "no_cadcraft_loopback_listener";
            }
            finally { Marshal.FreeHGlobal(data); }
        }
        return "listener_lookup_unavailable";
    }

    private static string CanonicalExe(string path)
    {
        if (String.IsNullOrWhiteSpace(path) || !Path.IsPathRooted(path) || path.StartsWith(@"\\?\", StringComparison.Ordinal)
            || path.StartsWith(@"\\.\", StringComparison.Ordinal)) return null;
        string full = Path.GetFullPath(path);
        string name = Path.GetFileName(full);
        if (!String.Equals(name, "cadcraft.exe", StringComparison.OrdinalIgnoreCase)
            && !String.Equals(name, "cadcraft-viewer.exe", StringComparison.OrdinalIgnoreCase)) return null;
        return full;
    }

    private static bool GetProcessIdentity(int pid, out string imagePath, out ulong processStart)
    {
        imagePath = null;
        processStart = 0;
        IntPtr process = OpenProcess(QueryLimited, false, (uint)pid);
        if (process == IntPtr.Zero) return false;
        try
        {
            StringBuilder buffer = new StringBuilder(32768);
            int chars = buffer.Capacity;
            NativeFileTime created, exited, kernel, user;
            if (!QueryFullProcessImageNameW(process, 0, buffer, ref chars)
                || !GetProcessTimes(process, out created, out exited, out kernel, out user)
                || exited.Value != 0) return false;
            imagePath = CanonicalExe(buffer.ToString());
            processStart = created.Value;
            return imagePath != null && processStart != 0;
        }
        finally { CloseHandle(process); }
    }

    private static bool IsOwnedBy(IntPtr hwnd, int pid)
    {
        if (hwnd == IntPtr.Zero || !IsWindow(hwnd)) return false;
        uint owner;
        return GetWindowThreadProcessId(hwnd, out owner) != 0 && owner == (uint)pid;
    }

    private static bool LooksLikeMainWindow(IntPtr hwnd, int pid)
    {
        return IsOwnedBy(hwnd, pid) && IsWindowVisible(hwnd) && GetAncestor(hwnd, GaRoot) == hwnd
            && GetWindow(hwnd, GwOwner) == IntPtr.Zero && GetWindowTextLengthW(hwnd) > 0
            && (GetWindowLongW(hwnd, GwlExStyle) & ExToolWindow) == 0;
    }

    // The window-only route cannot issue CAD commands. Confine it to exactly one
    // visible main window of the configured binary in this interactive session.
    private static string ResolveWindowOnly(string configured, out Target target)
    {
        target = null;
        var matches = new List<Target>();
        int currentSession;
        using (Process self = Process.GetCurrentProcess()) currentSession = self.SessionId;
        foreach (Process p in Process.GetProcessesByName(Path.GetFileNameWithoutExtension(configured)))
        {
            using(p)
            {
                try
                {
                    if (p.SessionId != currentSession) continue;
                    int owner = p.Id;
                    string exe;
                    ulong started;
                    if (!GetProcessIdentity(owner, out exe, out started) ||
                        !String.Equals(exe, configured, StringComparison.OrdinalIgnoreCase)) continue;
                    EnumWindowsProc cb = delegate(IntPtr hwnd, IntPtr unused)
                    {
                        if (LooksLikeMainWindow(hwnd, owner))
                            matches.Add(new Target { Window = hwnd, ProcessId = owner, Start = started, Executable = configured });
                        return matches.Count < 2;
                    };
                    EnumWindows(cb, IntPtr.Zero);
                    GC.KeepAlive(cb);
                    if (matches.Count > 1) return "ambiguous_cadcraft_windows";
                }
                catch (InvalidOperationException) { }
                catch (System.ComponentModel.Win32Exception) { }
            }
        }
        if (matches.Count != 1) return "cadcraft_window_not_found";
        target = matches[0];
        return null;
    }

    private static string Resolve(int port, string expectedExe, out Target target)
    {
        target = null;
        string configured = CanonicalExe(expectedExe);
        if (configured == null || !File.Exists(configured)) return "cadcraft_exe_not_configured";
        if (port == 0) return ResolveWindowOnly(configured, out target);
        int pid;
        string issue = FindListenerOwner(port, out pid);
        if (issue != null) return issue;
        if (pid == Process.GetCurrentProcess().Id) return "not_external_cadcraft_listener";
        string exe;
        ulong started;
        if (!GetProcessIdentity(pid, out exe, out started)
            || !String.Equals(exe, configured, StringComparison.OrdinalIgnoreCase))
            return "listener_owner_is_not_configured_cadcraft";
        List<IntPtr> matches = new List<IntPtr>();
        EnumWindowsProc cb = delegate(IntPtr hwnd, IntPtr unused)
        {
            if (LooksLikeMainWindow(hwnd, pid)) matches.Add(hwnd);
            return matches.Count < 2;
        };
        EnumWindows(cb, IntPtr.Zero);
        GC.KeepAlive(cb);
        if (matches.Count == 0) return "cadcraft_window_not_found";
        if (matches.Count != 1) return "ambiguous_cadcraft_windows";
        target = new Target { Window = matches[0], ProcessId = pid, Start = started, Executable = configured };
        return null;
    }

    private static bool StillVerified(Target target, int port, bool allowMaximized = false)
    {
        if (!LooksLikeMainWindow(target.Window, target.ProcessId) || !IsWindowEnabled(target.Window) || IsIconic(target.Window) || (!allowMaximized && IsZoomed(target.Window))) return false;
        if (port == 0)
        {
            Target current;
            return Resolve(0, target.Executable, out current) == null && current.Window == target.Window &&
                current.ProcessId == target.ProcessId && current.Start == target.Start;
        }
        int pid;
        if (FindListenerOwner(port, out pid) != null || pid != target.ProcessId) return false;
        string exe;
        ulong start;
        return GetProcessIdentity(pid, out exe, out start) && start == target.Start
            && String.Equals(exe, target.Executable, StringComparison.OrdinalIgnoreCase);
    }

    private static Result Status(string status, Target target = null, Rect bounds = new Rect(), Lease lease = null)
    {
        return new Result { Status = status, WindowHandle = target == null ? IntPtr.Zero : target.Window,
                            Bounds = bounds.Width > 0 && bounds.Height > 0 ? bounds.Array() : null, Lease = lease };
    }

    private static bool SameLease(Lease lease, Target actual, int port)
    {
        return lease != null && lease.Window == actual.Window && lease.ProcessId == actual.ProcessId
            && lease.Port == port && lease.ProcessStart == actual.Start
            && String.Equals(lease.Executable, actual.Executable, StringComparison.OrdinalIgnoreCase);
    }

    private static IntPtr UsePhysicalCoordinates()
    {
        // Changing and restoring just the calling thread avoids process/system DPI setting changes.
        try
        {
            IntPtr prev = SetThreadDpiAwarenessContext(new IntPtr(-4)); // PER_MONITOR_AWARE_V2
            if (prev == IntPtr.Zero) prev = SetThreadDpiAwarenessContext(new IntPtr(-3));
            return prev;
        }
        catch (EntryPointNotFoundException) { return IntPtr.Zero; }
    }

    private static void RestoreThreadCoordinates(IntPtr previous)
    {
        if (previous != IntPtr.Zero) SetThreadDpiAwarenessContext(previous);
    }

    private static bool Move(IntPtr hwnd, Rect r, bool showAtTopWithoutFocus)
    {
        // HWND_TOP is zero: raise in the ordinary z-order, never TOPMOST and never activate.
        // ASYNCWINDOWPOS avoids blocking the chat on a CAD modal dialog or stalled CAD UI thread.
        uint flags = SwpNoActivate | SwpNoOwnerZOrder | SwpAsyncWindowPos;
        if (!showAtTopWithoutFocus) flags |= SwpNoZOrder;
        return SetWindowPos(hwnd, IntPtr.Zero, r.Left, r.Top, r.Width, r.Height, flags);
    }

    private static bool AwaitGeometry(IntPtr hwnd, Rect expected)
    {
        Rect now;
        for (int i = 0; i < 12; i++)
        {
            if (GetWindowRect(hwnd, out now) && now.Same(expected)) return true;
            Thread.Sleep(16);
        }
        return GetWindowRect(hwnd, out now) && now.Same(expected);
    }

    private static bool ReadPlacement(IntPtr window, out WindowPlacement placement)
    {
        placement = new WindowPlacement { Length = (uint)Marshal.SizeOf(typeof(WindowPlacement)) };
        return GetWindowPlacement(window, ref placement);
    }

    private static bool QueuePlacement(IntPtr window, WindowPlacement placement, bool normalize)
    {
        placement.Flags |= WpfAsyncWindowPlacement;
        if (normalize) placement.Show = SwShowNoActivate; // Documented SW_SHOWNOACTIVATE is normal state without focus.
        return SetWindowPlacement(window, ref placement);
    }

    private static bool AwaitShowState(IntPtr hwnd, bool expectMaximized)
    {
        for (int i = 0; i < 15; i++)
        {
            if (IsWindow(hwnd) && !IsIconic(hwnd) && IsZoomed(hwnd) == expectMaximized) return true;
            Thread.Sleep(16);
        }
        return IsWindow(hwnd) && !IsIconic(hwnd) && IsZoomed(hwnd) == expectMaximized;
    }

    [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
    private struct ZoneMonitor
    {
        internal int Size;
        internal Rect Monitor, Work;
        internal uint Flags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=32)]
        internal string Device;
    }
    private delegate bool ZoneMonitorCallback(IntPtr monitor, IntPtr dc, IntPtr rect, IntPtr userdata);
    [DllImport("user32.dll")]
    private static extern bool EnumDisplayMonitors(IntPtr dc, IntPtr clip, ZoneMonitorCallback callback, IntPtr userdata);
    [DllImport("user32.dll", EntryPoint="GetMonitorInfoW", CharSet=CharSet.Unicode)]
    private static extern bool GetZoneMonitor(IntPtr monitor, ref ZoneMonitor data);

    [DllImport("user32.dll")]
    private static extern bool ShowWindowAsync(IntPtr hwnd, int command);

    [DllImport("user32.dll")]
    private static extern bool SetForegroundWindow(IntPtr hwnd);

    public static bool RaiseVerified(int port, string exe, IntPtr expected)
    {
        Target t;
        if (Resolve(port,exe,out t)!=null || t.Window!=expected ||
            !LooksLikeMainWindow(t.Window,t.ProcessId) || !IsWindowEnabled(t.Window) || IsHungAppWindow(t.Window))
            return false;
        if (IsIconic(t.Window)) ShowWindowAsync(t.Window,9); // SW_RESTORE
        return SetForegroundWindow(t.Window);
    }

    public static Result InspectZone(int port, string exe)
    {
        IntPtr dpi = UsePhysicalCoordinates();
        try
        {
            Target t;
            string issue = Resolve(port,exe,out t);
            if (issue != null) return Status(issue);
            Rect r;
            IntPtr monitor = MonitorFromWindow(t.Window, nearestMonitor);
            ZoneMonitor m = new ZoneMonitor {Size=Marshal.SizeOf(typeof(ZoneMonitor))};
            if (monitor==IntPtr.Zero || !GetZoneMonitor(monitor,ref m) || !GetWindowRect(t.Window,out r))
                return Status("zone_read_failed");
            Rect b=m.Work;
            if(b.Width<=0 || b.Height<=0) return Status("zone_read_failed");
            int x=(int)Math.Round(100.0*(Math.Max(r.Left,b.Left)-b.Left)/b.Width);
            int y=(int)Math.Round(100.0*(Math.Max(r.Top,b.Top)-b.Top)/b.Height);
            int right=(int)Math.Round(100.0*(Math.Min(r.Right,b.Right)-b.Left)/b.Width);
            int bottom=(int)Math.Round(100.0*(Math.Min(r.Bottom,b.Bottom)-b.Top)/b.Height);
            Result result=Status("zone_window_found",t,r);
            result.ZoneDevice=m.Device;
            result.Zone=new int[] {x,y,right-x,bottom-y};
            return result;
        }
        finally {RestoreThreadCoordinates(dpi);}
    }

    public static bool RestoreMinimizedForZone(int port, string exe, IntPtr expected)
    {
        Target target;
        if (Resolve(port, exe, out target) != null || target.Window != expected ||
            !IsWindowEnabled(target.Window) || IsHungAppWindow(target.Window)) return false;
        if (!IsIconic(target.Window)) return StillVerified(target, port, true);
        WindowPlacement placement;
        if (!ReadPlacement(target.Window, out placement)) return false;
        Target current;
        if (Resolve(port, exe, out current) != null || current.Window != expected ||
            current.ProcessId != target.ProcessId || current.Start != target.Start ||
            !IsWindowEnabled(current.Window) || IsHungAppWindow(current.Window)) return false;
        if (!IsIconic(current.Window)) return StillVerified(current, port);
        placement.Flags &= ~2u; // do not restore a previously maximized window as maximized.
        // QueuePlacement normalize=true uses async SW_SHOWNOACTIVATE. AwaitShowState is ~240 ms.
        if (!QueuePlacement(current.Window, placement, true)) return false;
        return AwaitShowState(current.Window, false) && StillVerified(current, port);
    }

    public static Result PlaceZone(int port, string exe, IntPtr expected, string device, int x, int y, int w, int h, Lease previous)
    {
        if(String.IsNullOrEmpty(device) || x<0 || y<0 || w<10 || h<10 || x>100 || y>100 || w>100 || h>100 || x+w>100 || y+h>100)
            return Status("zone_invalid");
        IntPtr dpi=UsePhysicalCoordinates();
        try
        {
            Target t;
            string issue=Resolve(port,exe,out t);
            if(issue!=null) return Status(issue);
            if(t.Window!=expected || !StillVerified(t,port,true) || IsHungAppWindow(t.Window)) return Status("zone_window_not_normal");
            Rect work=new Rect();
            bool found=false;
            ZoneMonitorCallback cb=delegate(IntPtr m,IntPtr dc,IntPtr pr,IntPtr user)
            {
                ZoneMonitor mi=new ZoneMonitor{Size=Marshal.SizeOf(typeof(ZoneMonitor))};
                if(GetZoneMonitor(m,ref mi) && String.Equals(mi.Device,device,StringComparison.OrdinalIgnoreCase))
                {work=mi.Work;found=true;return false;}
                return true;
            };
            EnumDisplayMonitors(IntPtr.Zero,IntPtr.Zero,cb,IntPtr.Zero);
            if(!found) return Status("zone_monitor_unavailable");
            Rect place=new Rect {
                Left=work.Left+work.Width*x/100, Top=work.Top+work.Height*y/100,
                Right=work.Left+work.Width*(x+w)/100, Bottom=work.Top+work.Height*(y+h)/100
            };
            if(place.Width<320 || place.Height<300) return Status("zone_too_small");
            Rect before;
            if(!GetWindowRect(t.Window,out before)) return Status("zone_read_failed");
            bool wasMaximized = IsZoomed(t.Window);
            bool keepOriginal = previous != null && SameLease(previous,t,port) && before.Same(previous.Applied) && !wasMaximized;
            WindowPlacement oldPlacement = new WindowPlacement();
            if(wasMaximized && !ReadPlacement(t.Window,out oldPlacement)) return Status("zone_read_failed");
            Lease lease=new Lease{Window=t.Window,Port=port,ProcessId=t.ProcessId,ProcessStart=t.Start,
                Executable=t.Executable,Applied=place,Original=keepOriginal ? previous.Original : before,
                WasMaximized=keepOriginal ? previous.WasMaximized : wasMaximized,
                OriginalPlacement=keepOriginal ? previous.OriginalPlacement : oldPlacement};
            Rect normalBefore = before;
            if(wasMaximized){
                if(!StillVerified(t,port,true) || !QueuePlacement(t.Window,oldPlacement,true))
                    return Status("zone_window_not_normal");
                if(!AwaitShowState(t.Window,false) || !StillVerified(t,port) || !GetWindowRect(t.Window,out normalBefore)){
                    lease.PendingNormalize = true;
                    return Status("zone_pending",t,place,lease);
                }
            }
            if(!StillVerified(t,port) || !Move(t.Window,place,false)){
                Rect now;
                if(wasMaximized && StillVerified(t,port) && GetWindowRect(t.Window,out now) && now.Same(normalBefore))
                    QueuePlacement(t.Window,oldPlacement,false);
                return Status("zone_move_failed");
            }
            if(!AwaitGeometry(t.Window,place)){
                Rect now;
                if(GetWindowRect(t.Window,out now) && now.Same(place)) return Status("zone_arranged",t,place,lease);
                return Status("zone_pending",t,place,lease);
            }
            return Status("zone_arranged",t,place,lease);
        }
        finally {RestoreThreadCoordinates(dpi);}
    }

    public static string Restore(Lease lease)
    {
        if (lease == null) return "no_active_cadcraft_layout";
        IntPtr dpi = IntPtr.Zero;
        try
        {
            Target target;
            string issue = Resolve(lease.Port, lease.Executable, out target);
            if (issue != null) return issue;
            if (!SameLease(lease, target, lease.Port) || !StillVerified(target, lease.Port, lease.WasMaximized))
                return "cadcraft_window_changed";
            if (IsHungAppWindow(target.Window)) return "cadcraft_window_not_responding";
            dpi = UsePhysicalCoordinates();
            Rect current;
            if (!GetWindowRect(target.Window, out current)) return "window_geometry_unavailable";
            if (lease.WasMaximized)
            {
                if (IsZoomed(target.Window))
                {
                    WindowPlacement currentMax;
                    if (current.Same(lease.Original) && ReadPlacement(target.Window, out currentMax)
                        && currentMax.Normal.Same(lease.OriginalPlacement.Normal)) return "already_restored";
                    return "user_moved_or_resized";
                }
                if (!current.Same(lease.Applied))
                {
                    WindowPlacement normal;
                    if (!lease.PendingNormalize || !ReadPlacement(target.Window, out normal)
                        || !normal.Normal.Same(lease.OriginalPlacement.Normal)) return "user_moved_or_resized";
                }
                if (!QueuePlacement(target.Window, lease.OriginalPlacement, false)) return "cadcraft_restore_failed";
                if (!AwaitShowState(target.Window, true)) return "restore_sent_not_confirmed";
                WindowPlacement restored;
                Rect maximizedRect;
                return ReadPlacement(target.Window, out restored) && restored.Normal.Same(lease.OriginalPlacement.Normal)
                    && GetWindowRect(target.Window, out maximizedRect) && maximizedRect.Same(lease.Original)
                    ? "restored" : "restore_sent_not_confirmed";
            }
            if (current.Same(lease.Original)) return "already_restored";
            if (!current.Same(lease.Applied)) return "user_moved_or_resized";
            if (!Move(target.Window, lease.Original, false)) return "cadcraft_restore_failed";
            return AwaitGeometry(target.Window, lease.Original) ? "restored" : "restore_sent_not_confirmed";
        }
        catch (Exception ex)
        {
            if (!(ex is IOException || ex is ArgumentException || ex is UnauthorizedAccessException
                || ex is ExternalException || ex is InvalidOperationException || ex is EntryPointNotFoundException)) throw;
            return "cadcraft_layout_unavailable";
        }
        finally { RestoreThreadCoordinates(dpi); }
    }

    [UnmanagedFunctionPointer(CallingConvention.Winapi)]
    private delegate bool EnumWindowsProc(IntPtr hwnd, IntPtr lParam);
    [DllImport("iphlpapi.dll")]
    private static extern uint GetExtendedTcpTable(IntPtr table, ref int bytes, [MarshalAs(UnmanagedType.Bool)] bool order, int af, int tableType, uint reserved);
    [DllImport("kernel32.dll", SetLastError=true)]
    private static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
    [DllImport("kernel32.dll")]
    private static extern bool CloseHandle(IntPtr handle);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
    private static extern bool QueryFullProcessImageNameW(IntPtr process, uint flags, StringBuilder name, ref int length);
    [DllImport("kernel32.dll")]
    private static extern bool GetProcessTimes(IntPtr process, out NativeFileTime created, out NativeFileTime exited, out NativeFileTime kernel, out NativeFileTime user);
    [DllImport("user32.dll")]
    private static extern bool EnumWindows(EnumWindowsProc cb, IntPtr lParam);
    [DllImport("user32.dll")]
    private static extern bool IsWindow(IntPtr hwnd);
    [DllImport("user32.dll")]
    private static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")]
    private static extern bool IsWindowEnabled(IntPtr hwnd);
    [DllImport("user32.dll")]
    private static extern bool IsIconic(IntPtr hwnd);
    [DllImport("user32.dll")]
    private static extern bool IsZoomed(IntPtr hwnd);
    [DllImport("user32.dll")]
    private static extern bool IsHungAppWindow(IntPtr hwnd);
    [DllImport("user32.dll")]
    private static extern IntPtr GetAncestor(IntPtr hwnd, uint flags);
    [DllImport("user32.dll")]
    private static extern IntPtr GetWindow(IntPtr hwnd, uint command);
    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint owner);
    [DllImport("user32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
    private static extern int GetWindowTextLengthW(IntPtr hwnd);
    [DllImport("user32.dll", ExactSpelling=true)]
    private static extern int GetWindowLongW(IntPtr hwnd, int index);
    [DllImport("user32.dll")]
    private static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll")]
    private static extern IntPtr MonitorFromWindow(IntPtr hwnd, uint flags);
    [DllImport("user32.dll")]
    private static extern bool GetWindowRect(IntPtr hwnd, out Rect rect);
    [DllImport("user32.dll")]
    private static extern bool GetWindowPlacement(IntPtr hwnd, ref WindowPlacement placement);
    [DllImport("user32.dll", SetLastError=true)]
    private static extern bool SetWindowPlacement(IntPtr hwnd, ref WindowPlacement placement);
    [DllImport("user32.dll", SetLastError=true)]
    private static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int w, int h, uint flags);
}
