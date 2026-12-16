using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Text.RegularExpressions;
using System.Windows.Forms;

public sealed class ArtCraftPostitEditor : TextBox
{
    public event Action<ArtCraftPostitEditor,Image> ImagePaste;
    public event EventHandler ClipboardBusy;
    protected override bool ProcessCmdKey(ref Message msg, Keys keyData)
    {
        if (keyData == (Keys.Control | Keys.V))
        {
            try
            {
                if (Clipboard.ContainsImage())
                {
                    using (Image data = Clipboard.GetImage()) {
                        if (data != null && ImagePaste != null) ImagePaste(this,data);
                    }
                    return true;
                }
            }
            catch (System.Runtime.InteropServices.ExternalException) {
                if (ClipboardBusy != null) ClipboardBusy(this,EventArgs.Empty);
                return true;
            }
        }
        return base.ProcessCmdKey(ref msg,keyData);
    }
}

public sealed class ArtCraftPostitCanvas : Control
{
    private sealed class Row
    {
        public string Text;
        public Bitmap Picture;
        public Font Font;
        public float Y, Height, Width;
        public bool Code, Quote;
    }
    private const float SheetWidth=920, PaperInset=30;
    private static readonly Regex PictureLine=new Regex(@"^\s*!\[\[사진:([0-9a-f]{32})\]\]\s*$",RegexOptions.CultureInvariant);
    private readonly List<Row> rows=new List<Row>();
    private readonly Dictionary<string,Bitmap> pictures=new Dictionary<string,Bitmap>(StringComparer.Ordinal);
    private readonly Font normal=new Font("Malgun Gothic",18f,FontStyle.Regular,GraphicsUnit.Pixel);
    private readonly Font heading=new Font("Malgun Gothic",27f,FontStyle.Bold,GraphicsUnit.Pixel);
    private readonly Font subheading=new Font("Malgun Gothic",21f,FontStyle.Bold,GraphicsUnit.Pixel);
    private readonly Font mono=new Font("Consolas",16f,FontStyle.Regular,GraphicsUnit.Pixel);
    private readonly Font italic=new Font("Malgun Gothic",18f,FontStyle.Italic,GraphicsUnit.Pixel);
    private float height=220;
    private Color paper=Color.FromArgb(255,248,208);
    private double scale=1.0,left,top;
    private bool fit=true,panning;
    private Point previous;
    public double ScaleFactor { get { return scale; } }
    public PointF ViewOrigin { get { return new PointF((float)left,(float)top); } }
    public bool IsPanning { get { return panning; } }

    public ArtCraftPostitCanvas()
    {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint |
            ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw | ControlStyles.Selectable,true);
        BackColor=Color.FromArgb(228,233,241);TabStop=true;
        AccessibleName="포스트잇 미리보기";
        AccessibleDescription="휠로 확대 또는 축소. 휠을 누른 채 끌면 이동.";
    }
    private void ReleasePictures() { foreach(Bitmap b in pictures.Values)b.Dispose();pictures.Clear(); }
    public void SetNote(string title,string body,Color color,IDictionary<string,Bitmap> images)
    {
        ReleasePictures();rows.Clear();paper=color;
        if(images!=null)foreach(var a in images)if(a.Value!=null)pictures.Add(a.Key,a.Value);
        float y=PaperInset;
        bool code=false;
        string fence=new string((char)96,3);
        using(var bmp=new Bitmap(1,1))
        using(var g=Graphics.FromImage(bmp))
        {
            if(!String.IsNullOrWhiteSpace(title))AddText(g,title,heading,false,false,ref y);
            foreach(var raw in (body??"").Replace("\r\n","\n").Replace('\r','\n').Split('\n'))
            {
                string line=raw;
                if(line.TrimStart().StartsWith(fence,StringComparison.Ordinal)){code=!code;y+=6;continue;}
                var image=PictureLine.Match(line);
                if(!code && image.Success)
                {
                    Bitmap b;
                    if(pictures.TryGetValue(image.Groups[1].Value,out b))
                    {
                        float w=Math.Min(SheetWidth-2*PaperInset,b.Width);
                        float h=Math.Min(2100f,b.Height*w/b.Width);w=h*b.Width/b.Height;
                        rows.Add(new Row{Picture=b,Y=y,Height=h,Width=w});y+=h+12;
                    }
                    else AddText(g,"[사진 없음]",italic,false,false,ref y);
                    continue;
                }
                if(String.IsNullOrWhiteSpace(line)){y+=14;continue;}
                Font current=code?mono:normal;
                bool quote=!code && line.StartsWith(">");
                if(quote){current=italic;line=line.Substring(1).TrimStart();}
                if(!code)
                {
                    var h=Regex.Match(line,@"^(#{1,6})\s+");
                    if(h.Success){current=h.Groups[1].Length==1?heading:subheading;line=line.Substring(h.Length);}
                    if(line.StartsWith("**") && line.EndsWith("**") && line.Length>4)
                    {if(current==normal)current=subheading;line=line.Substring(2,line.Length-4);}
                    else line=line.Replace("**","").Replace("__","");
                    line=Regex.Replace(line,@"^(\s*)[-*]\s+\[ \]\s+","$1☐ ");
                    line=Regex.Replace(line,@"^(\s*)[-*]\s+\[[xX]\]\s+","$1☑ ");
                    line=Regex.Replace(line,@"^(\s*)[-*]\s+","$1• ");
                    line=Regex.Replace(line,@"\[([^\]\r\n]+)\]\(([^)\r\n]+)\)","$1 ($2)");
                }
                AddText(g,line,current,code,quote,ref y);
            }
        }
        height=Math.Max(180,y+PaperInset);FitWidth();
    }
    private void AddText(Graphics g,string text,Font font,bool code,bool quote,ref float y)
    {
        float width=SheetWidth-2*PaperInset-(quote?14f:0f);
        SizeF s=g.MeasureString(text,font,new SizeF(width,1048576));
        float h=Math.Max(font.GetHeight(g),s.Height)+5;
        rows.Add(new Row{Text=text,Font=font,Code=code,Quote=quote,Y=y,Height=h,Width=width});
        y+=h;
    }
    public void FitWidth()
    {
        fit=true;scale=Math.Min(1.5,Math.Max(.05,(ClientSize.Width-18)/(double)SheetWidth));
        left=(ClientSize.Width-SheetWidth*scale)/2.0;top=10;Invalidate();
    }
    public void ApplyWheel(Point at,int delta)
    {
        if(delta==0)return;
        double next=Math.Max(.05,Math.Min(12,scale*Math.Pow(1.2,Math.Max(-8,Math.Min(8,delta/120.0)))));
        if(Math.Abs(next-scale)<1e-9)return;
        left=at.X-(at.X-left)*next/scale;top=at.Y-(at.Y-top)*next/scale;
        scale=next;fit=false;Clamp();Invalidate();
    }
    private static double Axis(double offset,double extent,int span)
    {
        double margin=Math.Min(30,Math.Min(span/2.0,extent));
        return Math.Max(margin-extent,Math.Min(span-margin,offset));
    }
    private void Clamp(){left=Axis(left,SheetWidth*scale,ClientSize.Width);top=Axis(top,height*scale,ClientSize.Height);}
    protected override void OnResize(EventArgs e)
    {
        base.OnResize(e);if(fit)FitWidth();else{Clamp();Invalidate();}
    }
    protected override void OnPaint(PaintEventArgs e)
    {
        base.OnPaint(e);var g=e.Graphics;var state=g.Save();
        try
        {
            g.TranslateTransform((float)left,(float)top);g.ScaleTransform((float)scale,(float)scale);
            using(var b=new SolidBrush(paper))g.FillRectangle(b,0,0,SheetWidth,height);
            using(var ink=new SolidBrush(Color.FromArgb(33,42,53)))
            using(var soft=new SolidBrush(Color.FromArgb(42,42,53,64)))
            {
                float first=(float)((e.ClipRectangle.Top-top)/scale),last=(float)((e.ClipRectangle.Bottom-top)/scale);
                g.InterpolationMode=scale>1.5?InterpolationMode.NearestNeighbor:InterpolationMode.HighQualityBicubic;
                foreach(var row in rows)
                {
                    if(row.Y>last)break;if(row.Y+row.Height<first)continue;
                    if(row.Picture!=null)
                        g.DrawImage(row.Picture,new RectangleF(PaperInset,row.Y,row.Width,row.Height),
                          new RectangleF(0,0,row.Picture.Width,row.Picture.Height),GraphicsUnit.Pixel);
                    else
                    {
                        if(row.Code)g.FillRectangle(soft,PaperInset,row.Y,row.Width,row.Height);
                        if(row.Quote)g.FillRectangle(soft,PaperInset,row.Y,3,row.Height);
                        g.DrawString(row.Text,row.Font,ink,new RectangleF(PaperInset+(row.Quote?14:0),row.Y,row.Width,row.Height));
                    }
                }
            }
        }finally{g.Restore(state);}
    }
    protected override void OnMouseEnter(EventArgs e)
    {
        base.OnMouseEnter(e);
        if(FindForm()!=null && FindForm().ContainsFocus && Control.MouseButtons==MouseButtons.None)Focus();
    }
    protected override void OnMouseWheel(MouseEventArgs e)
    {
        var handled=e as HandledMouseEventArgs;if(handled!=null)handled.Handled=true;ApplyWheel(e.Location,e.Delta);
    }
    protected override void OnMouseDown(MouseEventArgs e)
    {
        base.OnMouseDown(e);if(e.Button!=MouseButtons.Middle)return;
        Focus();previous=e.Location;panning=true;Capture=true;Cursor=Cursors.SizeAll;
    }
    protected override void OnMouseMove(MouseEventArgs e)
    {
        base.OnMouseMove(e);if(!panning)return;
        left+=e.X-previous.X;top+=e.Y-previous.Y;previous=e.Location;fit=false;Clamp();Invalidate();
    }
    protected override void OnMouseUp(MouseEventArgs e)
    {
        base.OnMouseUp(e);if(e.Button==MouseButtons.Middle){panning=false;Capture=false;Cursor=Cursors.Default;}
    }
    protected override void OnMouseCaptureChanged(EventArgs e)
    {
        base.OnMouseCaptureChanged(e);if(!Capture){panning=false;Cursor=Cursors.Default;}
    }
    protected override void Dispose(bool disposing)
    {
        if(disposing){ReleasePictures();normal.Dispose();heading.Dispose();subheading.Dispose();mono.Dispose();italic.Dispose();}
        base.Dispose(disposing);
    }
}
