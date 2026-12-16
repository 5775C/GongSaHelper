using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Windows.Forms;

public sealed class ArtCraftScreenPin : NativeWindow, IDisposable
{
    private const int HotkeyId = 0x418;
    private const int MaxFramePixels = 24000000;
    private SelectWindow selection;
    private bool disposed;
    public bool HotkeyAvailable { get; private set; }
    public event Action<string> Status;
    public Func<bool> CanStartCapture { get; set; }
    public event Action<Bitmap> Captured;
    [DllImport("user32.dll")] private static extern bool RegisterHotKey(IntPtr receiver, int id, uint modifiers, uint key);
    [DllImport("user32.dll")] private static extern bool UnregisterHotKey(IntPtr receiver, int id);
    [DllImport("user32.dll")] private static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll")] private static extern bool GetCursorPos(out Point position);
    [DllImport("user32.dll")] private static extern IntPtr MonitorFromPoint(Point position, uint flags);
    [DllImport("user32.dll", CharSet=CharSet.Auto)] private static extern bool GetMonitorInfo(IntPtr monitor, ref MonitorInfo info);

    [StructLayout(LayoutKind.Sequential)] private struct NativeRect
    {
        public int Left, Top, Right, Bottom;
        public Rectangle Box { get { return Rectangle.FromLTRB(Left,Top,Right,Bottom); } }
    }
    [StructLayout(LayoutKind.Sequential)] private struct MonitorInfo { public int Size; public NativeRect Screen, Work; public int Flags; }

    private static IntPtr EnterPhysicalDpi()
    {
        try { return SetThreadDpiAwarenessContext(new IntPtr(-4)); }
        catch (EntryPointNotFoundException) { return IntPtr.Zero; }
    }
    private static void RestoreDpi(IntPtr old) { if (old != IntPtr.Zero) SetThreadDpiAwarenessContext(old); }

    public ArtCraftScreenPin()
    {
        CreateHandle(new CreateParams { Caption = "ArtCraft.ScreenPin", Parent = new IntPtr(-3) });
        HotkeyAvailable = RegisterHotKey(Handle, HotkeyId, 0x4006, (uint)Keys.F8);
    }
    protected override void WndProc(ref Message m)
    {
        if (m.Msg == 0x0312 && m.WParam.ToInt64() == HotkeyId && HotkeyAvailable) { StartCapture(); return; }
        base.WndProc(ref m);
    }
    private void Tell(string value) { var handler = Status; if (handler != null) handler(value); }
    public void StartCapture()
    {
        if (disposed) return;
        if (selection != null && !selection.IsDisposed) { selection.Activate(); return; }
        try { if (CanStartCapture == null || !CanStartCapture()) return; }
        catch { Tell("캡처할 공사를 확인하지 못했어요."); return; }
        var old = EnterPhysicalDpi();
        Bitmap picture = null;
        SelectWindow overlay = null;
        try
        {
            Point pointer;
            var info = new MonitorInfo { Size = Marshal.SizeOf(typeof(MonitorInfo)) };
            if (!GetCursorPos(out pointer) || !GetMonitorInfo(MonitorFromPoint(pointer, 2), ref info))
                throw new InvalidOperationException();
            var box = info.Screen.Box;
            if (box.Width < 8 || box.Height < 8 || (long)box.Width * box.Height > MaxFramePixels)
            { Tell("이 화면은 한 번에 캡처할 수 있는 크기를 넘어요."); return; }
            picture = new Bitmap(box.Width, box.Height, PixelFormat.Format32bppRgb);
            using (var g = Graphics.FromImage(picture))
                g.CopyFromScreen(box.Location, Point.Empty, box.Size, CopyPixelOperation.SourceCopy);
            // Capture once before opening any overlay. Nothing is saved or copied.
            overlay = new SelectWindow(picture, box);
            picture = null;
            selection = overlay;
            overlay.FormClosed += delegate { if (ReferenceEquals(selection, overlay)) selection = null; };
            overlay.Completed += DeliverCapture;
            overlay.Show(); overlay.Activate();
        }
        catch
        {
            if (overlay != null) overlay.Dispose();
            if (ReferenceEquals(selection, overlay)) selection = null;
            Tell("화면을 가져오지 못했어요. 일반 Windows 데스크톱에서 다시 시도하세요.");
        }
        finally { if (picture != null) picture.Dispose(); RestoreDpi(old); }
    }
    // The selector's bitmap is valid only while the callback runs; the editor
    // converts it to the existing post-it PNG draft and saves only on approval.
    private void DeliverCapture(Bitmap crop)
    {
        try
        {
            var handler = Captured;
            if (!disposed && handler != null) handler(crop);
        }
        catch { Tell("캡처를 메모에 넣지 못했어요."); }
        finally { crop.Dispose(); }
    }

    public static Rectangle SelectionPixels(Point first, Point last, Size client, Size pixels)
    {
        if (client.Width <= 0 || client.Height <= 0 || pixels.Width <= 0 || pixels.Height <= 0)
            return Rectangle.Empty;
        int left = Math.Max(0,Math.Min(client.Width,Math.Min(first.X,last.X)));
        int top = Math.Max(0,Math.Min(client.Height,Math.Min(first.Y,last.Y)));
        int right = Math.Max(0,Math.Min(client.Width,Math.Max(first.X,last.X)));
        int bottom = Math.Max(0,Math.Min(client.Height,Math.Max(first.Y,last.Y)));
        if (right-left < 8 || bottom-top < 8) return Rectangle.Empty;
        return Rectangle.FromLTRB((int)((long)left*pixels.Width/client.Width),
            (int)((long)top*pixels.Height/client.Height),
            (int)(((long)right*pixels.Width+client.Width-1)/client.Width),
            (int)(((long)bottom*pixels.Height+client.Height-1)/client.Height));
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        if (HotkeyAvailable) UnregisterHotKey(Handle, HotkeyId);
        HotkeyAvailable = false;
        if (selection != null) { selection.Dispose(); selection = null; }
        CanStartCapture = null;
        Captured = null;
        if (Handle != IntPtr.Zero) DestroyHandle();
    }

    private sealed class SelectWindow : Form
    {
        private Bitmap frame;
        private Point first, last;
        private bool dragging, closing;
        public event Action<Bitmap> Completed;
        public SelectWindow(Bitmap image, Rectangle box)
        {
            frame = image;
            Name = "ArtCraftScreenSelection"; Text = "화면 영역 선택";
            FormBorderStyle = FormBorderStyle.None; ShowInTaskbar = false;
            AutoScaleMode = AutoScaleMode.None; StartPosition = FormStartPosition.Manual;
            Bounds = box; DoubleBuffered = true; TopMost = true; KeyPreview = true; Cursor = Cursors.Cross;
        }
        protected override void OnMouseDown(MouseEventArgs e)
        {
            base.OnMouseDown(e);
            if (e.Button == MouseButtons.Right) { Finish(); return; }
            if (e.Button != MouseButtons.Left) return;
            first = last = e.Location; dragging = true; Capture = true; Invalidate();
        }
        protected override void OnMouseMove(MouseEventArgs e)
        {
            base.OnMouseMove(e);
            if (dragging) { last = e.Location; Invalidate(); }
        }
        protected override void OnMouseUp(MouseEventArgs e)
        {
            base.OnMouseUp(e);
            if (e.Button != MouseButtons.Left || !dragging) return;
            dragging = false; Capture = false;
            var source = SelectionPixels(first,e.Location,ClientSize,frame.Size);
            if (source.IsEmpty) { Invalidate(); return; }
            Bitmap result = frame.Clone(source,PixelFormat.Format32bppRgb);
            var callback = Completed;
            Finish();
            if (callback == null) result.Dispose(); else callback(result);
        }
        protected override bool ProcessCmdKey(ref Message msg, Keys keys)
        {
            if (keys == Keys.Escape) { Finish(); return true; }
            return base.ProcessCmdKey(ref msg,keys);
        }
        protected override void OnDeactivate(EventArgs e)
        {
            base.OnDeactivate(e);
            if (Visible && !Disposing && !IsDisposed) Finish();
        }
        private void Finish() { if (!closing) { closing = true; Close(); } }
        protected override void OnPaint(PaintEventArgs e)
        {
            base.OnPaint(e);
            if (frame == null) return;
            e.Graphics.DrawImage(frame,ClientRectangle);
            using (var tint = new SolidBrush(Color.FromArgb(95,0,0,0))) e.Graphics.FillRectangle(tint,ClientRectangle);
            if (dragging)
            {
                Rectangle here = SelectionPixels(first,last,ClientSize,ClientSize);
                Rectangle source = SelectionPixels(first,last,ClientSize,frame.Size);
                if (!here.IsEmpty && !source.IsEmpty)
                {
                    e.Graphics.DrawImage(frame,here,source,GraphicsUnit.Pixel);
                    using (var pen = new Pen(Color.DeepSkyBlue,2)) e.Graphics.DrawRectangle(pen,here);
                }
            }
            var label = new Rectangle(10,10,Math.Min(610,Math.Max(1,ClientSize.Width-20)),36);
            using (var bg = new SolidBrush(Color.FromArgb(225,12,19,28))) e.Graphics.FillRectangle(bg,label);
            TextRenderer.DrawText(e.Graphics,"메모에 넣을 부분을 드래그하세요   ·   Esc / 우클릭 취소",Font,label,Color.White,
                TextFormatFlags.VerticalCenter | TextFormatFlags.HorizontalCenter | TextFormatFlags.EndEllipsis);
        }
        protected override void Dispose(bool disposing)
        {
            if (disposing && frame != null) { frame.Dispose(); frame = null; }
            base.Dispose(disposing);
        }
    }
}
