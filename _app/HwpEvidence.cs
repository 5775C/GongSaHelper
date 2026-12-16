using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using System.Text;

public static class CadLocalHwp {
    [ComImport, Guid("0000000B-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IStorage {
        void CreateStream([MarshalAs(UnmanagedType.LPWStr)] string name, uint mode, uint a, uint b, out IStream stream);
        void OpenStream([MarshalAs(UnmanagedType.LPWStr)] string name, IntPtr a, uint mode, uint b, out IStream stream);
        void CreateStorage([MarshalAs(UnmanagedType.LPWStr)] string name, uint mode, uint a, uint b, out IStorage store);
        void OpenStorage([MarshalAs(UnmanagedType.LPWStr)] string name, IStorage priority, uint mode, IntPtr exclude, uint reserved, out IStorage store);
    }
    [DllImport("ole32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
    private static extern int StgOpenStorage(string name,IStorage priority,uint mode,IntPtr exclude,uint reserved,out IStorage storage);
    public class Paragraph {
        public string Location {get;set;}
        public string Text {get;set;}
    }
    private static byte[] ReadStream(IStorage root, string name, int max) {
        IStream stream;
        root.OpenStream(name,IntPtr.Zero,0x10,0,out stream);
        IntPtr read=Marshal.AllocHGlobal(4);
        try {
            byte[] chunk=new byte[32768];
            using(var m=new MemoryStream()){
                for(;;){
                    stream.Read(chunk,chunk.Length,read);
                    int n=Marshal.ReadInt32(read);
                    if(n==0)break;
                    if(n<0 || n>chunk.Length || m.Length+n>max) throw new InvalidDataException("HWP stream exceeds limit");
                    m.Write(chunk,0,n);
                }
                return m.ToArray();
            }
        } finally { Marshal.FreeHGlobal(read);Marshal.ReleaseComObject(stream); }
    }
    private static byte[] Inflate(byte[] bytes) {
        using(var src=new MemoryStream(bytes))
        using(var d=new DeflateStream(src,CompressionMode.Decompress))
        using(var dst=new MemoryStream()){
            byte[] buf=new byte[32768];
            int n;
            while((n=d.Read(buf,0,buf.Length))>0){
                if(dst.Length+n>16*1024*1024)throw new InvalidDataException("HWP inflation exceeds limit");
                dst.Write(buf,0,n);
            }
            return dst.ToArray();
        }
    }
    private static string RemoveControls(string src){
        var s=new StringBuilder(Math.Min(src.Length,1800));
        for(int j=0;j<src.Length && s.Length<1800;j++){
            char c=src[j];
            if(c==9){s.Append(' ');j+=7;}
            else if(c==10 || c==13){s.Append(' ');}
            else if(c==1 || c==2 || c==3 || c==4 || c==5 || c==6 || c==7 || c==8 || c==11 || c==12 || (c>=14 && c<=23)){j+=7;}
            else if(c>=32 && c!=127){s.Append(c);}
        }
        return s.ToString().Trim();
    }
    public static Paragraph[] Read(string path){
        IStorage root=null, body=null;
        var output=new List<Paragraph>();
        try {
            Marshal.ThrowExceptionForHR(StgOpenStorage(path,null,0x20,IntPtr.Zero,0,out root));
            byte[] hdr=ReadStream(root,"FileHeader",1024);
            if(hdr.Length<40||!Encoding.ASCII.GetString(hdr,0,32).StartsWith("HWP Document File",StringComparison.Ordinal))throw new InvalidDataException("Not an HWP 5 document");
            uint flags=BitConverter.ToUInt32(hdr,36);
            if((flags & (2u|4u|16u))!=0)throw new InvalidDataException("Protected HWP is unsupported");
            root.OpenStorage("BodyText",null,0x10,IntPtr.Zero,0,out body);
            int aggregate=0;
            for(int section=0;section<60 && output.Count<8000;section++){
                byte[] content;
                try{content=ReadStream(body,"Section"+section,16*1024*1024);}
                catch(COMException e){if(e.ErrorCode==unchecked((int)0x80030002))break;throw;}
                if((flags&1u)!=0)content=Inflate(content);
                aggregate+=content.Length;
                if(aggregate>24*1024*1024)break;
                int i=0, record=0;
                while(i+4<=content.Length && output.Count<8000){
                    uint h=BitConverter.ToUInt32(content,i);i+=4;record++;
                    int tag=(int)(h&1023), size=(int)(h>>20);
                    if(size==4095){
                        if(i+4>content.Length)throw new InvalidDataException("Incomplete HWP record");
                        size=BitConverter.ToInt32(content,i);i+=4;
                    }
                    if(size<0 || size>content.Length-i)throw new InvalidDataException("Invalid HWP record");
                    if(tag==67 && size>=2){
                        string text=RemoveControls(Encoding.Unicode.GetString(content,i,Math.Min(size&~1,16000)));
                        if(text.Length>0)output.Add(new Paragraph{Location="HWP Section"+section+" / record "+record,Text=text});
                    }
                    i+=size;
                }
            }
            return output.ToArray();
        } finally {
            if(body!=null)Marshal.ReleaseComObject(body);
            if(root!=null)Marshal.ReleaseComObject(root);
        }
    }
}
