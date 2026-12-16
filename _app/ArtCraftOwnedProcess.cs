using System;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

namespace ArtCraft {
    // A private non-inheritable job is assigned before the first instruction executes.
    // Nothing is identified by process name, guessed PID, or window handle.
    public sealed class OwnedProcess : IDisposable {
        [StructLayout(LayoutKind.Sequential)]
        struct StartupInfo {
            public int cb;
            public IntPtr reserved, desktop, title;
            public int x, y, width, height, xchars, ychars, fill, flags;
            public short show, cbReserved;
            public IntPtr reserved2, stdin, stdout, stderr;
        }
        [StructLayout(LayoutKind.Sequential)]
        struct ProcessInformation {
            public IntPtr process, thread;
            public int pid, tid;
        }
        [StructLayout(LayoutKind.Sequential)]
        struct BasicLimit {
            public long perProcessTime, perJobTime;
            public uint flags;
            public UIntPtr minWorkingSet, maxWorkingSet;
            public uint activeProcessLimit;
            public UIntPtr affinity;
            public uint priority, scheduling;
        }
        [StructLayout(LayoutKind.Sequential)]
        struct IoCounters {
            public ulong reads, writes, others, readBytes, writeBytes, otherBytes;
        }
        [StructLayout(LayoutKind.Sequential)]
        struct ExtendedLimit {
            public BasicLimit basic;
            public IoCounters io;
            public UIntPtr processMemory, jobMemory, peakProcessMemory, peakJobMemory;
        }
        [StructLayout(LayoutKind.Sequential)]
        struct BasicAccounting {
            public long user, kernel, currentUser, currentKernel;
            public uint pageFaults, totalProcesses, activeProcesses, terminatedProcesses;
        }
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern IntPtr CreateJobObject(IntPtr attributes, string name);
        [DllImport("kernel32.dll", SetLastError=true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        static extern bool SetInformationJobObject(IntPtr job, int kind, ref ExtendedLimit info, int size);
        [DllImport("kernel32.dll", SetLastError=true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        static extern bool QueryInformationJobObject(IntPtr job, int kind, out BasicAccounting info, int size, out uint returned);
        [DllImport("kernel32.dll", SetLastError=true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
        [DllImport("kernel32.dll", SetLastError=true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        static extern bool TerminateJobObject(IntPtr job, uint code);
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        static extern bool CreateProcess(string app, StringBuilder command, IntPtr pa, IntPtr ta,
            bool inherits, uint flags, IntPtr env, string cwd, ref StartupInfo si, out ProcessInformation pi);
        [DllImport("kernel32.dll", SetLastError=true)]
        static extern uint ResumeThread(IntPtr thread);
        [DllImport("kernel32.dll", SetLastError=true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        static extern bool TerminateProcess(IntPtr process, uint code);
        [DllImport("kernel32.dll", SetLastError=true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        static extern bool GetExitCodeProcess(IntPtr process, out uint code);
        [DllImport("kernel32.dll", SetLastError=true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        static extern bool CloseHandle(IntPtr handle);

        IntPtr job, process;
        readonly int pid;
        OwnedProcess(IntPtr job, IntPtr process, int pid) { this.job=job; this.process=process; this.pid=pid; }
        static Win32Exception Error() { return new Win32Exception(Marshal.GetLastWin32Error()); }
        public static OwnedProcess Start(ProcessStartInfo spec) {
            if(spec==null || spec.UseShellExecute || spec.RedirectStandardInput ||
               spec.RedirectStandardOutput || spec.RedirectStandardError ||
               !Path.IsPathRooted(spec.FileName) || spec.FileName.IndexOf('"')>=0)
                throw new ArgumentException("Invalid extraction process arguments.");
            IntPtr j=CreateJobObject(IntPtr.Zero,null);
            if(j==IntPtr.Zero) throw Error();
            ProcessInformation p=new ProcessInformation();
            try {
                var limits=new ExtendedLimit();
                limits.basic.flags=0x00002000; // JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE; no breakaway.
                if(!SetInformationJobObject(j,9,ref limits,Marshal.SizeOf(typeof(ExtendedLimit)))) throw Error();
                var si=new StartupInfo();
                si.cb=Marshal.SizeOf(typeof(StartupInfo));
                uint flags=0x00000004 | (spec.CreateNoWindow ? 0x08000000u : 0u);
                var command=new StringBuilder("\""+spec.FileName+"\" "+spec.Arguments);
                if(!CreateProcess(spec.FileName,command,IntPtr.Zero,IntPtr.Zero,false,flags,
                    IntPtr.Zero,spec.WorkingDirectory,ref si,out p)) throw Error();
                if(!AssignProcessToJobObject(j,p.process)) throw Error();
                if(ResumeThread(p.thread)==uint.MaxValue) throw Error();
                var result=new OwnedProcess(j,p.process,p.pid);
                j=IntPtr.Zero; p.process=IntPtr.Zero;
                return result;
            } finally {
                if(p.thread!=IntPtr.Zero) CloseHandle(p.thread);
                if(p.process!=IntPtr.Zero) { TerminateProcess(p.process,125); CloseHandle(p.process); }
                if(j!=IntPtr.Zero) CloseHandle(j);
            }
        }
        public int Id { get { return pid; } }
        public bool HasExited {
            get {
                BasicAccounting info; uint returned;
                if(!QueryInformationJobObject(job,1,out info,Marshal.SizeOf(typeof(BasicAccounting)),out returned)) throw Error();
                return info.activeProcesses==0;
            }
        }
        public int ExitCode {
            get {
                uint code;
                if(!GetExitCodeProcess(process,out code)) throw Error();
                return unchecked((int)code);
            }
        }
        public void Stop() { if(!HasExited && !TerminateJobObject(job,125)) throw Error(); }
        void Close() {
            if(job!=IntPtr.Zero) { CloseHandle(job); job=IntPtr.Zero; }
            if(process!=IntPtr.Zero) { CloseHandle(process); process=IntPtr.Zero; }
        }
        public void Dispose() { Close(); GC.SuppressFinalize(this); }
        ~OwnedProcess() { Close(); }
    }
}
