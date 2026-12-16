using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;

// The saved preview is an owned bitmap, never a new CAD render.
public sealed class ArtCraftReferenceViewport : Control
{
    private Bitmap image;
    private double zoom = 1, x, y;
    private bool fit = true, moving;
    private Point previous;
    private const double MinZoom = .02, MaxZoom = 16;
    public event EventHandler ViewChanged;

    public ArtCraftReferenceViewport(Bitmap source)
    {
        if (source == null) throw new ArgumentNullException("source");
        image = source;
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint |
                 ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw |
                 ControlStyles.Selectable, true);
        TabStop = true;
        BackColor = Color.FromArgb(235, 239, 245);
        AccessibleName = "저장된 범례 이미지";
        AccessibleDescription = "휠로 포인터 기준 확대 또는 축소. 휠을 누른 채 끌면 이동.";
    }

    public double ScaleFactor { get { return zoom; } }
    public PointF ImagePosition { get { return new PointF((float)x, (float)y); } }
    public bool IsFit { get { return fit; } }
    public bool IsPanning { get { return moving; } }

    public void FitImage()
    {
        if (image == null || ClientSize.Width <= 0 || ClientSize.Height <= 0) return;
        fit = true;
        zoom = Math.Min(1.0, Math.Min(Math.Max(1, ClientSize.Width - 12) / (double)image.Width,
                                      Math.Max(1, ClientSize.Height - 12) / (double)image.Height));
        x = (ClientSize.Width - image.Width * zoom) / 2.0;
        y = (ClientSize.Height - image.Height * zoom) / 2.0;
        Changed();
    }

    public void SetScaleAtCenter(double value)
    {
        if (fit && Math.Abs(value - zoom) < 1e-10) { fit = false; Changed(); return; }
        ZoomAt(new Point(ClientSize.Width / 2, ClientSize.Height / 2), value);
    }

    private void ZoomAt(Point anchor, double value)
    {
        if (image == null) return;
        double next = Math.Max(Math.Min(MinZoom, zoom), Math.Min(MaxZoom, value));
        if (Math.Abs(next - zoom) < 1e-10) return;
        double ratio = next / zoom;
        x = anchor.X - (anchor.X - x) * ratio;
        y = anchor.Y - (anchor.Y - y) * ratio;
        zoom = next;
        fit = false;
        Clamp();
        Changed();
    }

    private static double KeepVisible(double origin, double extent, int space)
    {
        if (space < 1) return 0;
        double margin = Math.Min(28, Math.Min(space / 2.0, extent));
        return Math.Max(margin - extent, Math.Min(space - margin, origin));
    }

    private void Clamp()
    {
        if (image == null) return;
        x = KeepVisible(x, image.Width * zoom, ClientSize.Width);
        y = KeepVisible(y, image.Height * zoom, ClientSize.Height);
    }

    private void Changed()
    {
        Invalidate();
        var fn = ViewChanged;
        if (fn != null) fn(this, EventArgs.Empty);
    }

    protected override void OnResize(EventArgs e)
    {
        base.OnResize(e);
        if (fit) FitImage(); else { Clamp(); Invalidate(); }
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        base.OnPaint(e);
        if (image == null) return;
        e.Graphics.PixelOffsetMode = PixelOffsetMode.Half;
        e.Graphics.InterpolationMode = zoom > 1.25 ? InterpolationMode.NearestNeighbor : InterpolationMode.HighQualityBicubic;
        e.Graphics.DrawImage(image, new RectangleF((float)x, (float)y, (float)(image.Width * zoom), (float)(image.Height * zoom)),
                             new RectangleF(0, 0, image.Width, image.Height), GraphicsUnit.Pixel);
    }

    public void ApplyWheel(Point anchor, int delta)
    {
        if (delta != 0) ZoomAt(anchor, zoom * Math.Pow(1.20, Math.Max(-8, Math.Min(8, delta / 120.0))));
    }

    protected override void OnMouseWheel(MouseEventArgs e)
    {
        var handled = e as HandledMouseEventArgs;
        if (handled != null) handled.Handled = true;
        ApplyWheel(e.Location, e.Delta);
    }

    protected override void OnMouseEnter(EventArgs e)
    {
        base.OnMouseEnter(e);
        if (!moving && FindForm() != null && FindForm().ContainsFocus) Focus();
    }

    protected override void OnMouseDown(MouseEventArgs e)
    {
        base.OnMouseDown(e);
        if (e.Button != MouseButtons.Middle || image == null) return;
        Focus(); previous = e.Location; moving = true;
        Capture = true; Cursor = Cursors.SizeAll;
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        base.OnMouseMove(e);
        if (!moving) return;
        int dx = e.X - previous.X, dy = e.Y - previous.Y;
        previous = e.Location;
        if (dx == 0 && dy == 0) return;
        fit = false; x += dx; y += dy;
        Clamp(); Changed();
    }

    protected override void OnMouseUp(MouseEventArgs e)
    {
        base.OnMouseUp(e);
        if (e.Button == MouseButtons.Middle && moving) { EndPan(); Capture = false; }
    }

    protected override void OnMouseCaptureChanged(EventArgs e)
    {
        base.OnMouseCaptureChanged(e);
        if (!Capture) EndPan();
    }

    private void EndPan() { moving = false; Cursor = Cursors.Default; }

    protected override void Dispose(bool disposing)
    {
        if (disposing && image != null) { image.Dispose(); image = null; }
        base.Dispose(disposing);
    }
}
