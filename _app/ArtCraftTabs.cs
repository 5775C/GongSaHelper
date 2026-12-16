using System;
using System.Collections.Generic;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Windows.Forms;
using System.Xml;
using System.Xml.Serialization;

public sealed class ArtCraftItem
{
    public string Id, Kind, Title, Body, DocumentId, Sha, Locator, Url, Record;
    public List<string> Related = new List<string>();
    public bool Pinned, Closed, Detached, Compare;
    public Rectangle Bounds;
    public int Page;
    public string Keyword;
}

public sealed class ArtCraftState
{
    public int Schema = 1;
    public double Fraction = .75;
    public double CompareFraction = .5;
    public bool Comparing;
    public string Active;
    public List<ArtCraftItem> Items = new List<ArtCraftItem>();
}

public sealed class ArtCraftTabs : IDisposable
{
    private readonly Form owner;
    private readonly ArtCraftShell shell;
    private readonly TabControl left = new TabControl();
    private readonly TabControl right = new TabControl();
    private readonly SplitContainer compare = new SplitContainer();
    private readonly ToolStrip bar = new ToolStrip();
    private readonly ToolStripDropDownButton archive = new ToolStripDropDownButton("보관함");
    private readonly ToolStripLabel status = new ToolStripLabel("CADCraft · 별도 창");
    private readonly Dictionary<string, Form> detached = new Dictionary<string, Form>();
    private ArtCraftState state = new ArtCraftState();
    private string path;
    private bool loading;
    private ArtCraftItem active;
    private TabPage home;
    public bool IsHomeSelected { get { return home != null && left.SelectedTab == home; } }
    public string HomeDiagnostics { get { return (home == null ? "null" : home.Name) + ":" + left.TabCount + ":" + left.SelectedIndex + ":" + (left.SelectedTab == null ? "null" : left.SelectedTab.Name) + ":" + (home != null && left.TabPages.Contains(home)); } }
    private Point mouseDown;
    private ArtCraftItem dragItem;

    public ArtCraftItem Active { get { return active; } }
    public List<ArtCraftItem> Items { get { return state.Items.ToList(); } }
    public event Action<ArtCraftItem> OpeningResource;
    public event Action<ArtCraftItem> Viewing;
    public event Func<ArtCraftItem, Control> ResourceView;
    public bool PreferIntegratedViews { get; set; }

    public ArtCraftTabs(Form owner, ArtCraftShell shell)
    {
        this.owner = owner;
        this.shell = shell;
        compare.Dock = DockStyle.Fill;
        compare.Panel1.Controls.Add(left);
        compare.Panel2.Controls.Add(right);
        compare.Panel2Collapsed = true;
        compare.SplitterMoved += delegate {
            if (!loading && !compare.Panel2Collapsed && compare.ClientSize.Width > compare.SplitterWidth) {
                state.CompareFraction = (double)compare.SplitterDistance / (compare.ClientSize.Width - compare.SplitterWidth);
                Save();
            }
        };
        compare.SizeChanged += delegate { ApplyCompareRatio(); };
        foreach (var group in new[] { left, right }) Configure(group);
        shell.Workspace.Controls.Add(compare);
        bar.Dock = DockStyle.Top;
        bar.GripStyle = ToolStripGripStyle.Hidden;
        AddButton("고정 / 해제", delegate {
            if (active != null) { active.Pinned = !active.Pinned; Rebuild(); Save(); }
        });
        AddButton("닫기", delegate {
            if (active != null) { active.Closed = true; active.Detached = false; active = null; Rebuild(); Save(); }
        });
        AddButton("분리 / 결합", delegate {
            if (active != null) { active.Detached = !active.Detached; Rebuild(); Save(); }
        });
        AddButton("비교로 이동", delegate {
            if (active != null) {
                active.Detached = false;
                active.Compare = !active.Compare;
                if (active.Compare) state.Comparing = true;
                Rebuild(); Save();
            }
        });
        AddButton("비교 켜기 / 끄기", delegate { state.Comparing = !state.Comparing; Rebuild(); Save(); });
        AddButton("메모", AddNote);
        AddButton("CADCraft 도면", ShowCad);
        bar.Items.Add(archive);
        bar.Items.Add(status);
        archive.DropDownOpening += delegate {
            while (archive.DropDownItems.Count > 0) archive.DropDownItems[0].Dispose();
            foreach (var item in state.Items.Where(i => i.Closed).ToList()) {
                var entry = new ToolStripMenuItem(item.Title);
                entry.Click += delegate { ShowItem(item); };
                archive.DropDownItems.Add(entry);
            }
        };
        shell.Workspace.Controls.Add(bar);
        bar.BringToFront();
        shell.FractionChanged += delegate { Save(); };
        owner.FormClosing += delegate { Save(); };
    }

    public void SetHome(Control content)
    {
        if (content == null || home != null) return;
        home = new TabPage("공사 홈") { Name = "ArtCraftHomeTab" };
        content.Dock = DockStyle.Fill;
        home.Controls.Add(content);
        left.TabPages.Add(home);
        ShowHome();
    }
    public void ShowHome()
    {
        if (home != null) {
            if (!left.TabPages.Contains(home)) left.TabPages.Add(home);
            left.SelectTab(home);
        }
    }

    public void ShowCad()
    {
        ShowItem(new ArtCraftItem { Id = "cad", Kind = "CAD", Title = "CADCraft 도면",
            Body = "CADCraft 제어 모드에서 저장된 도면을 열고, 이 프로젝트에서 연결하세요." });
    }

    private void ApplyCompareRatio()
    {
        int width = compare.ClientSize.Width - compare.SplitterWidth;
        if (width < 52 || compare.Panel2Collapsed) return;
        bool previous = loading;
        loading = true;
        try { compare.SplitterDistance = Math.Max(25, Math.Min(width-25, (int)Math.Round(width * state.CompareFraction))); }
        finally { loading = previous; }
    }

    private void AddButton(string title, Action click)
    {
        var button = new ToolStripButton(title);
        button.Click += delegate { click(); };
        bar.Items.Add(button);
    }

    private void AddNote()
    {
        using (var dialog = new Form { Text = "검토 메모", StartPosition = FormStartPosition.CenterParent, Size = new Size(520, 350) }) {
            var text = new TextBox { Multiline = true, Dock = DockStyle.Fill, ScrollBars = ScrollBars.Vertical, MaxLength = 10000 };
            var add = new Button { Text = "저장", Dock = DockStyle.Bottom, DialogResult = DialogResult.OK };
            dialog.Controls.Add(text);
            dialog.Controls.Add(add);
            if (dialog.ShowDialog(owner) == DialogResult.OK && text.Text.Trim().Length > 0)
                ShowItem(new ArtCraftItem { Id = Guid.NewGuid().ToString("N"), Kind = "Memo", Title = "검토 메모", Body = text.Text });
        }
    }

    private void Configure(TabControl tabs)
    {
        tabs.Dock = DockStyle.Fill;
        tabs.AllowDrop = true;
        tabs.SelectedIndexChanged += delegate {
            if (!loading && tabs.SelectedTab != null) Select((ArtCraftItem)tabs.SelectedTab.Tag);
        };
        tabs.MouseDown += delegate(object sender, MouseEventArgs e) {
            int index = Hit(tabs, e.Location);
            dragItem = e.Button == MouseButtons.Left && index >= 0 ? (ArtCraftItem)tabs.TabPages[index].Tag : null;
            mouseDown = e.Location;
            if (dragItem != null) Select(dragItem);
        };
        tabs.MouseUp += delegate { dragItem = null; };
        tabs.MouseMove += delegate(object sender, MouseEventArgs e) {
            if (dragItem == null || e.Button != MouseButtons.Left ||
                (Math.Abs(e.X-mouseDown.X) < 8 && Math.Abs(e.Y-mouseDown.Y) < 8)) return;
            var item = dragItem;
            dragItem = null;
            Drag(tabs, item);
        };
        tabs.DragOver += delegate(object sender, DragEventArgs e) {
            e.Effect = DropItem(e) != null ? DragDropEffects.Move : DragDropEffects.None;
        };
        tabs.DragDrop += delegate(object sender, DragEventArgs e) {
            var item = DropItem(e);
            if (item == null) return;
            int index = Hit(tabs, tabs.PointToClient(new Point(e.X, e.Y)));
            var target = index < 0 ? null : (ArtCraftItem)tabs.TabPages[index].Tag;
            if (target != null && item != target) {
                state.Items.Remove(item);
                state.Items.Insert(state.Items.IndexOf(target), item);
            }
            item.Detached = false;
            item.Compare = tabs == right;
            active = item;
            Rebuild(); Save();
        };
    }

    private static int Hit(TabControl tabs, Point p)
    {
        for (int i = 0; i < tabs.TabCount; i++)
            if (tabs.GetTabRect(i).Contains(p)) return i;
        return -1;
    }

    private ArtCraftItem DropItem(DragEventArgs e)
    {
        if (!(e.Data.GetData("ArtCraft.Tab") is string)) return null;
        return state.Items.FirstOrDefault(i => i.Id == (string)e.Data.GetData("ArtCraft.Tab") && i == active);
    }

    private void Drag(Control source, ArtCraftItem item)
    {
        Select(item);
        var data = new DataObject();
        data.SetData("ArtCraft.Tab", false, item.Id);
        bool released = false;
        QueryContinueDragEventHandler query = delegate(object s, QueryContinueDragEventArgs e) {
            released = !e.EscapePressed && (e.KeyState & 1) == 0;
        };
        source.QueryContinueDrag += query;
        DragDropEffects result;
        try { result = source.DoDragDrop(data, DragDropEffects.Move); }
        finally { source.QueryContinueDrag -= query; }
        if (result == DragDropEffects.None && released && !owner.Bounds.Contains(Cursor.Position)) {
            item.Detached = true;
            item.Bounds = new Rectangle(Cursor.Position, new Size(620, 520));
            Rebuild(); Save();
        }
    }

    private void Select(ArtCraftItem item)
    {
        active = item;
        if (item != null && Viewing != null) Viewing(item);
        if (!loading) Save();
    }

    public void ShowItem(ArtCraftItem item) { OpenItem(item, true); }

    public void StoreItem(ArtCraftItem item) { OpenItem(item, false); }

    private void OpenItem(ArtCraftItem item, bool show)
    {
        var stored = state.Items.FirstOrDefault(i => i.Id == item.Id);
        if (stored == null) {
            if (state.Items.Count >= 300) throw new InvalidOperationException("프로젝트 보관함 한도에 도달했습니다.");
            item.Closed = !show;
            state.Items.Add(item);
            stored = item;
            if (!show) return;
        }
        if (!show) return;
        stored.Closed = false;
        if (PreferIntegratedViews && (item.Id == "cad" || item.Kind == "PdfPage")) {
            stored.Detached = false;
            stored.Compare = false;
            stored.Title = item.Title;
            if (item.Kind == "PdfPage") { stored.Keyword = item.Keyword; stored.Record = item.Record; }
        }
        active = stored;
        Rebuild();
        Form window;
        if (detached.TryGetValue(stored.Id, out window)) window.Activate();
        Select(stored);
    }

    private Control View(ArtCraftItem item)
    {
        if (ResourceView != null) {
            Control resource = ResourceView(item);
            if (resource != null) return resource;
        }
        var view = new Panel { Dock = DockStyle.Fill };
        var header = new FlowLayoutPanel { Dock = DockStyle.Top, AutoSize = true };
        var label = new Label { AutoSize = true, Text = item.Title + "  " + item.Locator };
        header.Controls.Add(label);
        if (!String.IsNullOrEmpty(item.DocumentId) || item.Kind == "CAD") {
            var open = new Button { Text = item.Kind == "CAD" ? "도면 제어" : "로컬 근거 열기", AutoSize = true };
            open.Click += delegate { if (OpeningResource != null) OpeningResource(item); };
            header.Controls.Add(open);
        }
        foreach (var id in (item.Related ?? new List<string>()).Take(12)) {
            var evidence = state.Items.FirstOrDefault(candidate => candidate.Id == id);
            if (evidence == null) continue;
            var link = new Button { Text = evidence.Title, AutoSize = true };
            link.Click += delegate { ShowItem(evidence); };
            header.Controls.Add(link);
        }
        var body = new TextBox {
            Text = item.Body ?? "", Dock = DockStyle.Fill, Multiline = true,
            ReadOnly = true, ScrollBars = ScrollBars.Vertical
        };
        view.Controls.Add(body);
        view.Controls.Add(header);
        return view;
    }

    private void Rebuild()
    {
        loading = true;
        try {
            foreach (var window in detached.Values.ToList()) window.Dispose();
            detached.Clear();
            if (home != null && left.TabPages.Contains(home)) left.TabPages.Remove(home);
            foreach (var tabs in new[] { left, right })
                while (tabs.TabCount > 0) tabs.TabPages[0].Dispose();
            if (home != null) left.TabPages.Add(home);
            compare.Panel2Collapsed = !state.Comparing;
            ApplyCompareRatio();
            foreach (var item in state.Items.Where(i => !i.Closed)) {
                var title = (item.Pinned ? "★ " : "") + item.Title;
                if (!item.Detached) {
                    var group = item.Compare && state.Comparing ? right : left;
                    var page = new TabPage(title) { Tag = item };
                    page.Controls.Add(View(item));
                    group.TabPages.Add(page);
                    if (item == active) group.SelectedTab = page;
                } else {
                    var window = new Form { Text = title, Font = owner.Font, StartPosition = FormStartPosition.Manual };
                    var area = Screen.FromControl(owner).WorkingArea;
                    var proposed = item.Bounds.IsEmpty ? new Rectangle(area.Left+40, area.Top+40, 620, 520) : item.Bounds;
                    int w = Math.Min(area.Width, Math.Max(320, proposed.Width));
                    int h = Math.Min(area.Height, Math.Max(240, proposed.Height));
                    window.Bounds = new Rectangle(Math.Max(area.Left, Math.Min(area.Right-w, proposed.X)),
                        Math.Max(area.Top, Math.Min(area.Bottom-h, proposed.Y)), w, h);
                    var dock = new Button { Text = "작업공간에 결합 · 드래그 가능", Dock = DockStyle.Top, Height = 34 };
                    Point anchor = Point.Empty;
                    dock.MouseDown += delegate(object s, MouseEventArgs e) { anchor = e.Location; };
                    dock.MouseMove += delegate(object s, MouseEventArgs e) {
                        if (e.Button == MouseButtons.Left && (Math.Abs(e.X-anchor.X)>8 || Math.Abs(e.Y-anchor.Y)>8)) Drag(dock, item);
                    };
                    dock.Click += delegate { item.Detached = false; active = item; Rebuild(); Save(); };
                    window.Controls.Add(View(item));
                    window.Controls.Add(dock);
                    window.Activated += delegate { if (!loading) Select(item); };
                    window.ResizeEnd += delegate { if (window.WindowState == FormWindowState.Normal) { item.Bounds = window.Bounds; Save(); } };
                    window.FormClosing += delegate { if (!loading && window.Visible) { item.Detached = false; active = item; owner.BeginInvoke(new Action(delegate { Rebuild(); Save(); })); } };
                    detached.Add(item.Id, window);
                    window.Show(owner);
                }
            }
            if (active == null && left.SelectedTab != null) active = (ArtCraftItem)left.SelectedTab.Tag;
        } finally { loading = false; }
    }

    public void LoadProject(string statePath)
    {
        if (path == statePath) return;
        Save();
        path = statePath;
        state = new ArtCraftState();
        status.Text = PreferIntegratedViews ? "도면·근거 탭" : "CADCraft · 별도 창";
        try {
            VerifyPath(false);
            if (File.Exists(path)) {
                if (new FileInfo(path).Length > 16 * 1024 * 1024) throw new IOException();
                var settings = new XmlReaderSettings { DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null };
                using (var reader = XmlReader.Create(path, settings)) {
                    var read = (ArtCraftState)new XmlSerializer(typeof(ArtCraftState)).Deserialize(reader);
                    if (read.Schema != 1 || read.Items == null || read.Items.Count > 300 ||
                        read.Items.Any(i => i == null || String.IsNullOrEmpty(i.Id) || String.IsNullOrEmpty(i.Title)) ||
                        read.Items.Select(i => i.Id).Distinct().Count() != read.Items.Count) throw new IOException();
                    if (!(read.CompareFraction >= .15 && read.CompareFraction <= .85)) read.CompareFraction = .5;
                    state = read;
                }
            }
        } catch (Exception) {
            status.Text = "배치 복원 실패 · 기본 화면";
        }
        if (PreferIntegratedViews && !state.Items.Any(i => i.Id == "cad") && state.Items.Count < 300)
            state.Items.Insert(0, new ArtCraftItem { Id = "cad", Kind = "CAD", Title = "CADCraft 도면" });
        active = state.Items.FirstOrDefault(i => !i.Closed && i.Id == state.Active);
        shell.Fraction = state.Fraction;
        Rebuild();
    }

    private void VerifyPath(bool create)
    {
        string folder = Path.GetDirectoryName(path);
        for (var parent = new DirectoryInfo(folder); parent != null; parent = parent.Parent)
            if (parent.Exists && (parent.Attributes & FileAttributes.ReparsePoint) != 0) throw new IOException();
        if (create) Directory.CreateDirectory(folder);
        if (File.Exists(path) && (File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0) throw new IOException();
    }

    private void Save()
    {
        if (loading || path == null) return;
        state.Fraction = shell.Fraction;
        state.Active = active == null ? null : active.Id;
        string temp = null;
        try {
            VerifyPath(true);
            temp = path + "." + Guid.NewGuid().ToString("N");
            using (var stream = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None)) {
                new XmlSerializer(typeof(ArtCraftState)).Serialize(stream, state);
                stream.Flush(true);
            }
            if (File.Exists(path)) File.Replace(temp, path, null);
            else File.Move(temp, path);
        } catch (Exception) {
            status.Text = "작업공간 배치 저장 실패";
        } finally {
            if (temp != null) {
                try { File.Delete(temp); }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }
        }
    }

    public void Dispose() {
        Save();
        loading = true;
        foreach (var window in detached.Values.ToList()) window.Dispose();
        bar.Dispose();
        compare.Dispose();
    }
}
