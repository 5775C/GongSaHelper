using System;
using System.IO;
using System.IO.Compression;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using System.Text;
using System.Xml;
using System.Collections.Generic;
using System.Text.RegularExpressions;

public static class ArtCraftHancomPdfSafety {
    [ComImport, Guid("0000000B-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IStorage {
        void CreateStream([MarshalAs(UnmanagedType.LPWStr)] string name, uint mode, uint a, uint b, out IStream stream);
        void OpenStream([MarshalAs(UnmanagedType.LPWStr)] string name, IntPtr a, uint mode, uint b, out IStream stream);
        void CreateStorage([MarshalAs(UnmanagedType.LPWStr)] string name, uint mode, uint a, uint b, out IStorage store);
        void OpenStorage([MarshalAs(UnmanagedType.LPWStr)] string name, IStorage priority, uint mode, IntPtr exclude, uint reserved, out IStorage store);
    }
    [DllImport("ole32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
    private static extern int StgOpenStorage(string name,IStorage priority,uint mode,IntPtr exclude,uint reserved,out IStorage storage);
    [DllImport("ole32.dll", ExactSpelling=true)]
    private static extern int CoCreateInstance(ref Guid clsid, IntPtr outer, uint context, ref Guid iid, [MarshalAs(UnmanagedType.Interface)] out object server);
    public static object StartLocalHancom(string clsid){
        Guid id=Guid.Parse(clsid);
        Guid dispatch=new Guid("00020400-0000-0000-C000-000000000046");
        object result;
        Marshal.ThrowExceptionForHR(CoCreateInstance(ref id,IntPtr.Zero,4u,ref dispatch,out result));
        return result;
    }
    private const int NotFound=unchecked((int)0x80030002);
    public static bool SafeToOpen(string path,string ext) {
        if(ext==".hwp")return SafeHwp(path);
        if(ext==".hwpx")return SafeHwpx(path);
        return false;
    }
    private static bool SafeHwp(string path) {
        IStorage root=null, options=null;
        IStream header=null, link=null;
        var n=Marshal.AllocHGlobal(4);
        try {
            Marshal.ThrowExceptionForHR(StgOpenStorage(path,null,0x20,IntPtr.Zero,0,out root));
            root.OpenStream("FileHeader",IntPtr.Zero,0x10,0,out header);
            var b=new byte[40];
            header.Read(b,b.Length,n);
            if(Marshal.ReadInt32(n)!=40 || !Encoding.ASCII.GetString(b,0,32).StartsWith("HWP Document File",StringComparison.Ordinal))return false;
            // Hancom HWP 5 FileHeader: password, distribution, saved script, DRM,
            // certificate encryption, certificate DRM and personal-info protection.
            uint flags=BitConverter.ToUInt32(b,36);
            if((flags&0x251Eu)!=0)return false;
            if(HasLinkedResources(root,(flags&1u)!=0) || HasScript(root,(flags&1u)!=0))return false;
            try {
                root.OpenStorage("DocOptions",null,0x10,IntPtr.Zero,0,out options);
                options.OpenStream("_LinkDoc",IntPtr.Zero,0x10,0,out link);
                var initial=new byte[2];
                link.Read(initial,initial.Length,n);
                // Hancom writes a fixed buffer with potentially uncleared padding.
                // The first WCHAR is NUL when no document link is set.
                int bytes=Marshal.ReadInt32(n);
                if(bytes!=0 && (bytes!=2 || initial[0]!=0 || initial[1]!=0))return false;
            }catch(COMException e){if(e.ErrorCode!=NotFound)throw;}
            return true;
        }finally{
            if(link!=null)Marshal.ReleaseComObject(link);
            if(header!=null)Marshal.ReleaseComObject(header);
            if(options!=null)Marshal.ReleaseComObject(options);
            if(root!=null)Marshal.ReleaseComObject(root);
            Marshal.FreeHGlobal(n);
        }
    }
    private static byte[] ReadRecordStream(IStorage store,string name,bool compressed,int max){
        IStream s=null;
        var n=Marshal.AllocHGlobal(4);
        try {
            store.OpenStream(name,IntPtr.Zero,0x10,0,out s);
            var buf=new byte[16384];
            using(var data=new MemoryStream()){
                for(;;){
                    s.Read(buf,buf.Length,n);
                    var m=Marshal.ReadInt32(n);
                    if(m==0)break;
                    if(m<0 || m>buf.Length || data.Length+m>max)throw new InvalidDataException();
                    data.Write(buf,0,m);
                }
                if(!compressed)return data.ToArray();
                data.Position=0;
                using(var dec=new DeflateStream(data,CompressionMode.Decompress,true))
                using(var output=new MemoryStream()){
                    int m;
                    while((m=dec.Read(buf,0,buf.Length))!=0){
                        if(output.Length+m>max)throw new InvalidDataException();
                        output.Write(buf,0,m);
                    }
                    return output.ToArray();
                }
            }
        }finally{
            if(s!=null)Marshal.ReleaseComObject(s);
            Marshal.FreeHGlobal(n);
        }
    }
    private static bool HasLinkedResources(IStorage root,bool compressed){
        byte[] doc=ReadRecordStream(root,"DocInfo",compressed,16*1024*1024);
        for(int off=0;off<doc.Length;){
            if(doc.Length-off<4)return true;
            uint v=BitConverter.ToUInt32(doc,off);off+=4;
            int size=(int)(v>>20);
            if(size==4095){
                if(doc.Length-off<4)return true;
                size=BitConverter.ToInt32(doc,off);off+=4;
            }
            if(size<0 || size>doc.Length-off)return true;
            if((v&1023u)==18u && (size<2 || (BitConverter.ToUInt16(doc,off)&15)==0))return true;
            off+=size;
        }
        return false;
    }
    private static bool HasScript(IStorage root,bool compressed){
        IStorage script=null;
        try {
            root.OpenStorage("Scripts",null,0x10,IntPtr.Zero,0,out script);
            byte[] d=ReadRecordStream(script,"DefaultJScript",compressed,1024*1024);
            if(d.Length==0)return false;
            string[] strings=new string[4];
            int off=0;
            for(int i=0;i<strings.Length;i++){
                if(d.Length-off<4)return true;
                int len=BitConverter.ToInt32(d,off);off+=4;
                if(len<0 || len>(d.Length-off)/2)return true;
                strings[i]=Encoding.Unicode.GetString(d,off,len*2).Trim('\0',' ','\t','\r','\n');
                off+=len*2;
            }
            if(d.Length-off!=4 || BitConverter.ToUInt32(d,off)!=UInt32.MaxValue)return true;
            if(strings[2].Length!=0 || strings[3].Length!=0)return true;
            string header=strings[0].Replace("\r\n","\n");
            string source=strings[1].Replace("\r\n","\n");
            return (header.Length!=0 && header!="var Documents = XHwpDocuments;\nvar Document = Documents.Active_XHwpDocument;")
                || (source.Length!=0 && source!="function OnDocument_New()\n{\n\t//todo : \n}");
        }catch(COMException e){if(e.ErrorCode==NotFound)return false;throw;}
        finally{if(script!=null)Marshal.ReleaseComObject(script);}
    }
    private static bool SafeHwpx(string path) {
        using(var file=File.OpenRead(path))
        using(var zip=new ZipArchive(file,ZipArchiveMode.Read,false)){
            if(zip.Entries.Count==0 || zip.Entries.Count>10000)return false;
            long total=0;
            var names=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach(var e in zip.Entries){
                var name=e.FullName;
                if(name.Length>512 || name.StartsWith("/",StringComparison.Ordinal) || name.Contains("\\") || name.Contains(":") || !names.Add(name))return false;
                foreach(var seg in name.Split('/'))if(seg=="." || seg=="..")return false;
                if(name.IndexOf("scripts/",StringComparison.OrdinalIgnoreCase)>=0 ||
                   name.EndsWith(".js",StringComparison.OrdinalIgnoreCase) ||
                   name.EndsWith(".vbs",StringComparison.OrdinalIgnoreCase) ||
                   name.EndsWith(".mcr",StringComparison.OrdinalIgnoreCase) ||
                   name.EndsWith(".msr",StringComparison.OrdinalIgnoreCase))return false;
                total+=e.Length;
                if(e.Length<0 || total>256L*1024*1024)return false;
                bool xml=name.StartsWith("Contents/",StringComparison.OrdinalIgnoreCase) && (name.EndsWith(".xml",StringComparison.OrdinalIgnoreCase)||name.EndsWith(".hpf",StringComparison.OrdinalIgnoreCase));
                xml=xml||String.Equals(name,"META-INF/manifest.xml",StringComparison.OrdinalIgnoreCase);
                if(!xml)continue;
                if(e.Length>32*1024*1024)return false;
                using(var s=e.Open()){
                    var xs=new XmlReaderSettings{DtdProcessing=DtdProcessing.Prohibit,XmlResolver=null,MaxCharactersInDocument=32000000};
                    using(var reader=XmlReader.Create(s,xs)){
                        while(reader.Read()){
                            if(reader.NodeType!=XmlNodeType.Element)continue;
                            if(reader.LocalName.IndexOf("encryption-data",StringComparison.OrdinalIgnoreCase)>=0 ||
                               Regex.IsMatch(reader.LocalName,@"^(?:scripts?|script[-_]|scriptCode|scriptSource|scriptEvent|macro|eventListener)",RegexOptions.IgnoreCase))return false;
                            while(reader.MoveToNextAttribute()){
                                string k=reader.LocalName;
                                if(k!="href"&&k!="src")continue;
                                var value=reader.Value.Trim();
                                if(value.StartsWith("//",StringComparison.Ordinal)||value.StartsWith("\\",StringComparison.Ordinal)||value.Contains(":"))return false;
                            }
                        }
                    }
                }
            }
            return names.Contains("Contents/content.hpf") && names.Contains("Contents/section0.xml");
        }
    }
}