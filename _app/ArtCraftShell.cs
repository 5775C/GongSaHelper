using System.Collections.Generic;
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;

public sealed class ArtCraftShell : IDisposable
{
    private readonly ToolStrip ribbonTabs = new ToolStrip();
    private readonly Panel ribbon = new Panel();
    private readonly Dictionary<ToolStripItem,string> groups = new Dictionary<ToolStripItem,string>();
    private readonly Dictionary<ToolStripButton,string> pages = new Dictionary<ToolStripButton,string>();
    private ToolStripButton fold;
    private string selected = "Chat";
    private bool folded;
    public bool RibbonCollapsed { get { return folded; } }

    private void StyleStrip(ToolStrip strip, bool header) {
        strip.GripStyle = ToolStripGripStyle.Hidden;
        strip.LayoutStyle = ToolStripLayoutStyle.HorizontalStackWithOverflow;
        strip.Padding = new Padding(7, 1, 7, 1);
        strip.BackColor = header ? Color.FromArgb(229,239,253) : Color.FromArgb(248,250,255);
        strip.ForeColor = Color.FromArgb(22,46,78);
        strip.RenderMode = ToolStripRenderMode.Professional;
        strip.Font = form.Font;
    }
    private bool NarrowRibbon { get { return ribbonTabs.Width < Pixels(540); } }
    private void RefreshHeaderSpacing() {
        bool narrow = NarrowRibbon;
        var p = narrow ? new Padding(2,0,2,0) : new Padding(6,0,6,0);
        foreach (var item in ribbonTabs.Items) {
            var t = item as ToolStripItem;
            if (t == null) continue;
            if (t.Name == "ArtCraftRibbonChatDivider")
                t.Margin = narrow ? new Padding(1,0,1,0) : new Padding(4,0,4,0);
            else if (t is ToolStripButton || t.Name == "ArtCraftRibbonWindows" || t.Name == "ArtCraftRibbonInfo") {
                if (t == fold) continue;
                t.Padding = p;
            }
        }
    }
    private void AddRibbonIcon(ToolStripItem item, string key) {
        if (key != "Home" && key != "Files" && key != "Settings" && key != "Windows" && key != "Analysis" && key != "Info" && key != "Memo") return;
        int edge = ribbonTabs.ImageScalingSize.Width;
        var icon = new Bitmap(edge, edge);
        using (var g = Graphics.FromImage(icon))
        using (var p = new Pen(Color.FromArgb(49,75,106), 1.35f)) {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.ScaleTransform(edge / 16f, edge / 16f);
            p.StartCap = p.EndCap = LineCap.Round;
            p.LineJoin = LineJoin.Round;
            if (key == "Home") {
                g.DrawLines(p, new PointF[] {new PointF(1.4f,7),new PointF(8,2),new PointF(14.6f,7)});
                g.DrawLines(p, new PointF[] {new PointF(3.2f,6.1f),new PointF(3.2f,13.6f),new PointF(6.4f,13.6f),new PointF(6.4f,10),new PointF(9.6f,10),new PointF(9.6f,13.6f),new PointF(12.8f,13.6f),new PointF(12.8f,6.1f)});
            } else if (key == "Files") {
                g.DrawPolygon(p, new PointF[] {new PointF(1.5f,3.5f),new PointF(6,3.5f),new PointF(7.5f,5.3f),new PointF(14.4f,5.3f),new PointF(14.4f,13),new PointF(1.5f,13)});
            } else if (key == "Memo") {
                g.DrawPolygon(p,new PointF[] {new PointF(2,2),new PointF(13.5f,2),new PointF(13.5f,10),new PointF(9,14),new PointF(2,14)});
                g.DrawLines(p,new PointF[] {new PointF(9,14),new PointF(9,10),new PointF(13.5f,10)});
                g.DrawLine(p,5,6,10.5f,6);
            } else if (key == "Settings") {
                g.DrawEllipse(p,4,4,8,8);
                g.DrawEllipse(p,6.65f,6.65f,2.7f,2.7f);
                for (int i=0;i<8;i++) {
                    double angle=i*Math.PI/4;
                    g.DrawLine(p,8+4f*(float)Math.Cos(angle),8+4f*(float)Math.Sin(angle),
                        8+6.1f*(float)Math.Cos(angle),8+6.1f*(float)Math.Sin(angle));
                }
            } else if (key == "Windows") {
                g.DrawLines(p, new PointF[] {new PointF(4.7f,2.5f),new PointF(14.5f,2.5f),new PointF(14.5f,10.6f)});
                g.DrawRectangle(p,1.5f,5.3f,10,8);
                g.DrawLine(p,1.5f,8.1f,11.5f,8.1f);
            } else if (key == "Info") {
                g.DrawEllipse(p,2,2,12,12);
                g.DrawLine(p,8,7.4f,8,11.4f);
                g.DrawLine(p,8,5,8,5.3f);
            } else {
                g.DrawEllipse(p,2.1f,2.1f,8.5f,8.5f);
                g.DrawLine(p,9.35f,9.35f,14.0f,14.0f);
            }
        }
        item.Image = icon;
        item.DisplayStyle = ToolStripItemDisplayStyle.ImageAndText;
        item.TextImageRelation = TextImageRelation.ImageBeforeText;
        item.Disposed += delegate { icon.Dispose(); };
    }
    public ToolStripButton AddTab(string title, string group) {
        var b = new ToolStripButton(title);
        b.Padding = new Padding(5,0,5,0);
        AddRibbonIcon(b,group);
        pages[b] = group;
        b.Click += delegate { SetRibbonCollapsed(false); SelectGroup(group); };
        ribbonTabs.Items.Insert(ribbonTabs.Items.IndexOf(fold), b);
        return b;
    }
    public ToolStripControlHost AddTopMostToggle(CheckBox toggle) {
        const string label = "창을 항상 위 표시";
        toggle.Text = label;
        toggle.Name = "ArtCraftMainTopMost";
        toggle.AccessibleName = label;
        toggle.Font = ribbonTabs.Font;
        toggle.ForeColor = ribbonTabs.ForeColor;
        toggle.AutoSize = false;
        toggle.Margin = Padding.Empty;
        toggle.BackColor = ribbonTabs.BackColor;
        toggle.TextAlign = ContentAlignment.MiddleLeft;
        toggle.CheckAlign = ContentAlignment.MiddleLeft;
        int labelWidth = TextRenderer.MeasureText(label, toggle.Font).Width;
        toggle.Size = new Size(labelWidth + Pixels(25), Pixels(24));
        var host = new ToolStripControlHost(toggle);
        host.Name = "ArtCraftTopMostHost";
        host.AccessibleName = label;
        host.ToolTipText = label;
        host.Alignment = ToolStripItemAlignment.Right;
        host.AutoSize = false;
        host.Margin = Padding.Empty;
        host.Padding = Padding.Empty;
        host.Size = toggle.Size;
        ribbonTabs.Items.Add(host);
        return host;
    }
    public ToolStripButton AddRightChatTab(string title, string group, string iconPath) {
        var b = new ToolStripButton(title);
        b.Name = "ArtCraftRibbonChat";
        b.Overflow = ToolStripItemOverflow.Never;
        b.AccessibleName = title;
        b.Alignment = ToolStripItemAlignment.Right;
        b.Padding = new Padding(6,0,6,0);
        b.ToolTipText = "채팅 · OpenAI 연결 (공식 ChatGPT 앱이 아님)";
        if (!String.IsNullOrEmpty(iconPath) && System.IO.File.Exists(iconPath)) {
            try {
                using (var source = Image.FromFile(iconPath)) b.Image = new Bitmap(source);
            } catch (ArgumentException) {}
        }
        if (b.Image != null) {
            b.DisplayStyle = ToolStripItemDisplayStyle.ImageAndText;
            b.TextImageRelation = TextImageRelation.ImageBeforeText;
        }
        pages[b] = group;
        b.Click += delegate { SetRibbonCollapsed(false); SelectGroup(group); };
        ribbonTabs.Items.Add(b);
        var sep = new ToolStripSeparator();
        sep.Name = "ArtCraftRibbonChatDivider";
        sep.Alignment = ToolStripItemAlignment.Right;
        sep.Margin = new Padding(4,0,4,0);
        ribbonTabs.Items.Add(sep);
        return b;
    }
    public ToolStripButton AddRightAnalysisTab(string title, string group) {
        var b = new ToolStripButton(title);
        b.Name = "ArtCraftRibbonAnalysis";
        b.Overflow = ToolStripItemOverflow.Never;
        b.AccessibleName = title;
        b.Alignment = ToolStripItemAlignment.Right;
        b.Padding = new Padding(6,0,6,0);
        b.ToolTipText = "검색 · 문서·도면 원본과 통합검색";
        AddRibbonIcon(b,"Analysis");
        pages[b] = group;
        b.Click += delegate { SetRibbonCollapsed(false); SelectGroup(group); };
        var divider = ribbonTabs.Items["ArtCraftRibbonChatDivider"];
        if (divider != null) ribbonTabs.Items.Insert(ribbonTabs.Items.IndexOf(divider), b);
        else ribbonTabs.Items.Add(b);
        RefreshHeaderSpacing();
        return b;
    }
    public ToolStripButton AddRightMemoAction(string title) {
        var b = new ToolStripButton(title);
        b.Name = "ArtCraftRibbonMemo";
        b.Overflow = ToolStripItemOverflow.Never;
        b.AccessibleName = title;
        b.Alignment = ToolStripItemAlignment.Right;
        b.Padding = new Padding(6,0,6,0);
        AddRibbonIcon(b,"Memo");
        var divider = ribbonTabs.Items["ArtCraftRibbonChatDivider"];
        if (divider != null) ribbonTabs.Items.Insert(ribbonTabs.Items.IndexOf(divider), b);
        else ribbonTabs.Items.Add(b);
        RefreshHeaderSpacing();
        return b;
    }
    public ToolStripDropDownButton AddGroupedMenu(string group, string title) {
        var b = new ToolStripDropDownButton(title);
        b.Padding = new Padding(4,1,4,1);
        groups[b] = group;
        tools.Items.Add(b);
        RefreshRibbon();
        return b;
    }
    public ToolStripButton AddTopAction(string title) {
        var b = new ToolStripButton(title);
        b.Padding = new Padding(3,0,3,0);
        ribbonTabs.Items.Insert(ribbonTabs.Items.IndexOf(fold),b);
        return b;
    }
    public ToolStripDropDownButton AddInfoMenu() {
        var b = new ToolStripDropDownButton("정보");
        b.Name = "ArtCraftRibbonInfo";
        b.AccessibleName = "정보";
        b.ToolTipText = "도움말, 프로그램 정보, 라이선스, 진단 로그";
        b.Alignment = ToolStripItemAlignment.Left;
        AddRibbonIcon(b, "Info");
        b.Padding = new Padding(6,0,6,0);
        ribbonTabs.Items.Insert(ribbonTabs.Items.IndexOf(fold), b);
        RefreshHeaderSpacing();
        return b;
    }
    public ToolStripDropDownButton AddWindowsMenu() {
        var b = new ToolStripDropDownButton("창");
        b.Name = "ArtCraftRibbonWindows";
        b.AccessibleName = "열어본 창";
        AddRibbonIcon(b,"Windows");
        b.Padding = new Padding(6,0,6,0);
        ribbonTabs.Items.Insert(ribbonTabs.Items.IndexOf(fold),b);
        return b;
    }
    public ToolStripButton AddGroupedAction(string group, string title) {
        var b = new ToolStripButton(title);
        b.Padding = new Padding(4,1,4,1);
        groups[b] = group;
        tools.Items.Add(b);
        RefreshRibbon();
        return b;
    }
    public void SelectGroup(string group) {
        selected = group;
        RefreshRibbon();
    }
    public void SetRibbonCollapsed(bool value) {
        folded = value;
        RefreshRibbon();
    }
    private void RefreshRibbon() {
        if (fold == null) return;
        // These pages open directly and do not need an empty second row.
        bool directPage = selected == "Analysis" || selected == "Info" || selected == "Memo";
        ribbon.Height = folded || directPage ? Pixels(32) : Pixels(70);
        tools.Visible = !folded && !directPage;
        fold.Text = folded ? "⌄" : "⌃";
        fold.ToolTipText = folded ? "리본 펼치기 (Ctrl+F1)" : "리본 접기 (Ctrl+F1)";
        fold.AccessibleName = fold.ToolTipText;
        foreach (var p in pages) p.Key.Checked = p.Value == selected;
        foreach (var p in groups) {
            string tag = p.Key.Tag as string;
            p.Key.Available = (selected == p.Value && (tag != "wide-only" || !compact));
        }
    }

    private readonly Form form;
    private readonly SplitContainer split = new SplitContainer();
    private readonly ToolStrip tools = new ToolStrip();
    private readonly Panel workspace = new Panel();
    private readonly ToolStripButton reset;
    private bool sizing;
    private bool solo;
    private bool compact;
    private bool singleWorkspace;
    public bool SingleWorkspace { get { return singleWorkspace; } }
    public void SetSingleWorkspace() { singleWorkspace = true; compact = true; split.Panel1Collapsed = true; split.Panel2Collapsed = false; }
    private readonly ToolStripButton layoutMode;
    public bool Compact { get { return compact; } }
    public event EventHandler CompactChanged;
    private bool fullscreen;
    private double fraction = .75;
    private Rectangle previousBounds;
    private FormWindowState previousState;

    public Panel Workspace { get { return workspace; } }
    public bool ToolbarVisible { get { return ribbon.Visible; } set { ribbon.Visible = value; } }
    public double Fraction {
        get { return fraction; }
        set {
            fraction = value >= .05 && value <= .95 ? value : .75;
            ApplySplit();
        }
    }
    public event EventHandler FractionChanged;

    public ArtCraftShell(Form owner, Control legacy)
    {
        form = owner;
        form.Text = "공사자료 AI 검토 도우미";
        form.MaximizeBox = true;
        form.KeyPreview = true;
        form.MinimumSize = new Size(720, 580);
        form.AutoScaleMode = AutoScaleMode.Font;
        var area = Screen.FromPoint(Cursor.Position).WorkingArea;
        form.Bounds = area;
        split.Dock = DockStyle.Fill;
        split.Panel1.Controls.Add(workspace);
        workspace.Dock = DockStyle.Fill;
        split.Panel2.Controls.Add(legacy);
        form.Controls.Add(split);
        StyleStrip(tools,false);
        StyleStrip(ribbonTabs,true);
        ribbon.Name = "ArtCraftRibbon";
        ribbon.Dock = DockStyle.Top;
        ribbonTabs.Dock = DockStyle.Top;
        ribbonTabs.AutoSize = false;
        ribbonTabs.Height = Pixels(32);
        ribbonTabs.ImageScalingSize = new Size(Pixels(16),Pixels(16));
        ribbonTabs.SizeChanged += delegate { RefreshHeaderSpacing(); };
        tools.Dock = DockStyle.Fill;
        tools.AutoSize = false;
        fold = new ToolStripButton("⌃");
        fold.Name = "ArtCraftFoldRibbon";
        fold.Alignment = ToolStripItemAlignment.Right;
        fold.Click += delegate { SetRibbonCollapsed(!folded); };
        ribbonTabs.Items.Add(fold);
        reset = AddGroupedAction("View","분할 초기화");
        reset.Tag = "wide-only";
        reset.Click += delegate { Fraction = .75; NotifyFraction(); };
        var full = AddGroupedAction("View","전체 화면");
        full.Click += delegate { ToggleFullscreen(); };
        var focus = AddGroupedAction("View","자료만 보기");
        focus.Tag = "wide-only";
        focus.Click += delegate {
            Solo = !Solo;
            focus.Text = Solo ? "양쪽 보기" : "자료만 보기";
        };
        layoutMode = AddGroupedAction("View","자료 영역 열기");
        layoutMode.Click += delegate { SetCompact(!Compact); };
        ribbon.Controls.Add(tools);
        ribbon.Controls.Add(ribbonTabs);
        form.Controls.Add(ribbon);
        ribbon.SendToBack();
        RefreshRibbon();
        form.ClientSizeChanged += delegate { ApplySplit(); };
        form.Shown += delegate { ApplySplit(); };
        split.SplitterMoving += delegate(object sender, SplitterCancelEventArgs e) {
            int min = Pixels(250);
            int max = split.ClientSize.Width - split.SplitterWidth - Pixels(386);
            if (!compact && max >= min && (e.SplitX < min || e.SplitX > max)) e.Cancel = true;
        };
        split.SplitterMoved += delegate {
            if (!sizing && !solo && !compact && split.ClientSize.Width > split.SplitterWidth) {
                fraction = (double)split.SplitterDistance / (split.ClientSize.Width - split.SplitterWidth);
                NotifyFraction();
            }
        };
        form.KeyDown += delegate(object sender, KeyEventArgs e) {
            if (e.KeyCode == Keys.F1 && e.Control) {
                SetRibbonCollapsed(!folded);
                e.SuppressKeyPress = true;
                return;
            }
            if (e.KeyCode == Keys.F11 || (e.KeyCode == Keys.Escape && fullscreen)) {
                ToggleFullscreen();
                e.SuppressKeyPress = true;
            }
        };
        SetCompact(true);
    }

    public void SetCompact(bool value)
    {
        if (singleWorkspace || value == compact) return;
        sizing = true;
        try {
            split.Panel2Collapsed = false;
            solo = false;
            compact = value;
            split.Panel1Collapsed = value;
            layoutMode.Text = value ? "자료 영역 열기" : "자료 영역 닫기";
            RefreshRibbon();
        } finally { sizing = false; }
        ApplySplit();
        if (CompactChanged != null) CompactChanged(this, EventArgs.Empty);
    }

    public bool Solo {
        get { return solo; }
        set {
            solo = value;
            sizing = true;
            try { split.Panel2Collapsed = value; }
            finally { sizing = false; }
            ApplySplit();
        }
    }

    private int Pixels(int units)
    {
        using (var graphics = form.CreateGraphics())
            return (int)Math.Ceiling(units * graphics.DpiX / 96.0);
    }

    public ToolStripButton AddAction(string title)
    {
        return AddGroupedAction("View",title);
    }

    public ToolStripLabel AddStatus(string title)
    {
        var label = new ToolStripLabel(title);
        ribbonTabs.Items.Add(label);
        label.Alignment = ToolStripItemAlignment.Right;
        label.Available = false;
        label.TextChanged += delegate { label.Available = label.Text != "직접 조작"; };

        return label;
    }

    private void NotifyFraction()
    {
        if (FractionChanged != null) FractionChanged(this, EventArgs.Empty);
    }

    private void ApplySplit()
    {
        if (sizing || solo || compact) return;
        int width = split.ClientSize.Width - split.SplitterWidth;
        if (width < 2) return;
        int leftMin = Math.Min(Pixels(250), width / 2);
        int rightMin = Math.Min(Pixels(386), width - leftMin);
        int target = (int)Math.Round(width * fraction);
        sizing = true;
        try { split.SplitterDistance = Math.Max(leftMin, Math.Min(width-rightMin, target)); }
        finally { sizing = false; }
    }

    public void ToggleFullView() { ToggleFullscreen(); }
    public void FitCurrentWorkArea() { if (fullscreen) ToggleFullscreen(); form.WindowState = FormWindowState.Normal; form.Bounds = Screen.FromControl(form).WorkingArea; }
    public void LeaveFullscreen() { if (fullscreen) ToggleFullscreen(); }

    private void ToggleFullscreen()
    {
        if (!fullscreen) {
            previousState = form.WindowState;
            previousBounds = previousState == FormWindowState.Normal ? form.Bounds : form.RestoreBounds;
            var area = Screen.FromControl(form).Bounds;
            form.WindowState = FormWindowState.Normal;
            form.FormBorderStyle = FormBorderStyle.None;
            form.Bounds = area;
        } else {
            form.FormBorderStyle = FormBorderStyle.Sizable;
            form.Bounds = previousBounds;
            form.WindowState = previousState;
        }
        fullscreen = !fullscreen;
    }

    public void Dispose() { tools.Dispose(); split.Dispose(); }
}

public sealed class ArtCraftPageDeck : TabControl
{
    private const int AdjustRectMessage = 0x1328;
    public ArtCraftPageDeck()
    {
        TabStop = false;
        Multiline = false;
    }
    public override Rectangle DisplayRectangle {
        get { return ClientRectangle; }
    }
    protected override void WndProc(ref Message m)
    {
        // This control supplies pages only. The single visible navigation is the ribbon.
        if (m.Msg == AdjustRectMessage && !DesignMode) { m.Result = IntPtr.Zero; return; }
        base.WndProc(ref m);
    }
}
