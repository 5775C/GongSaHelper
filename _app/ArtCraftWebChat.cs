using System;
using System.Collections.Generic;
using System.IO;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

public sealed class ArtCraftWebChatAction : EventArgs
{
    public readonly string Key;
    public ArtCraftWebChatAction(string key) { Key = key; }
}
public sealed class ArtCraftWebChat : Panel
{
    private const string Origin = "https://chat.artcraft.invalid";
    private const string Page = Origin + "/index.html";
    private static readonly HashSet<string> Assets = new HashSet<string>(StringComparer.Ordinal) {
        Page, Origin + "/chat.js", Origin + "/chat.css", Origin + "/markdown-it.min.js", Origin + "/github-markdown-light.css"
    };
    private readonly string folder;
    private readonly string profile;
    private readonly string runtimeFolder;
    private readonly Control fallback;
    private readonly List<string> transcript = new List<string>();
    private WebView2 web;
    private Timer loadTimer;
    private string appearance, pendingActivity;
    private bool started, ready, broken;
    public event EventHandler<ArtCraftWebChatAction> ReferenceClicked;
    public event EventHandler<ArtCraftWebChatAction> ShortcutPressed;
    public event EventHandler WebReadyChanged;

    public ArtCraftWebChat(Control fallback, string folder, string profile, string runtimeFolder)
    {
        this.fallback = fallback;
        this.folder = folder;
        this.profile = profile;
        this.runtimeFolder = String.IsNullOrEmpty(runtimeFolder) ? null : runtimeFolder;
        Dock = DockStyle.Fill;
        fallback.Dock = DockStyle.Fill;
        Controls.Add(fallback);
    }
    public string Failure { get; private set; }
    public string Phase { get; private set; }
    public bool WebReady { get { return ready; } }
    protected override void OnVisibleChanged(EventArgs e)
    {
        base.OnVisibleChanged(e);
        if (Visible && IsHandleCreated && !started && !DesignMode) Start();
    }
    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        if (Visible && !started && !DesignMode) Start();
    }
    private async void Start()
    {
        started = true;
        Phase = "runtime";
        try
        {
            web = new WebView2 { Dock = DockStyle.Fill, Name = "ArtCraftLocalWebTranscript", TabStop = true };
            Controls.Add(web);
            fallback.BringToFront();
            loadTimer = new Timer { Interval = 18000 };
            loadTimer.Tick += (s, e) => Fail();
            loadTimer.Start();
            Phase = "environment";
            var env = await CoreWebView2Environment.CreateAsync(runtimeFolder, profile);
            if (broken || IsDisposed || web == null) return;
            Phase = "controller";
            await web.EnsureCoreWebView2Async(env);
            if (broken || IsDisposed || web == null) return;
            Phase = "settings";
            var core = web.CoreWebView2;
            core.Settings.AreHostObjectsAllowed = false;
            core.Settings.AreDevToolsEnabled = false;
            core.Settings.AreDefaultContextMenusEnabled = false;
            core.Settings.AreDefaultScriptDialogsEnabled = false;
            core.Settings.AreBrowserAcceleratorKeysEnabled = false;
            core.Settings.IsStatusBarEnabled = false;
            core.Settings.IsWebMessageEnabled = true;
            core.SetVirtualHostNameToFolderMapping("chat.artcraft.invalid", folder, CoreWebView2HostResourceAccessKind.Deny);
            core.NavigationStarting += (s, e) => { e.Cancel = !String.Equals(e.Uri, Page, StringComparison.Ordinal); };
            core.FrameNavigationStarting += (s, e) => { e.Cancel = true; };
            core.NewWindowRequested += (s, e) => { e.Handled = true; };
            core.PermissionRequested += (s, e) => { e.State = CoreWebView2PermissionState.Deny; };
            core.DownloadStarting += (s, e) => { e.Cancel = true; e.Handled = true; };
            core.AddWebResourceRequestedFilter("*", CoreWebView2WebResourceContext.All, CoreWebView2WebResourceRequestSourceKinds.All);
            core.WebResourceRequested += (s, e) => {
                if (e.Request.Method != "GET" || !Assets.Contains(e.Request.Uri))
                    e.Response = env.CreateWebResourceResponse(new MemoryStream(), 403, "Blocked", "Cache-Control: no-store");
            };
            core.ProcessFailed += (s, e) => { Failure = e.ProcessFailedKind.ToString(); Fail(); };
            core.NavigationCompleted += (s, e) => { if (!e.IsSuccess && !ready) { Failure = e.WebErrorStatus.ToString(); Fail(); } };
            core.WebMessageReceived += Message;
            Phase = "navigate";
            core.Navigate(Page);
        }
        catch (Exception ex) { Failure = ex.GetType().Name + " / " + ex.HResult.ToString("X8"); Fail(); }
    }
    private void Message(object sender, CoreWebView2WebMessageReceivedEventArgs e)
    {
        if (broken || IsDisposed || !String.Equals(e.Source, Page, StringComparison.Ordinal)) return;
        string msg;
        try { msg = e.TryGetWebMessageAsString(); }
        catch { return; }
        if (msg == "ready" && !ready)
        {
            ready = true;
            if (loadTimer != null) { loadTimer.Stop(); loadTimer.Dispose(); loadTimer = null; }
            Send("{\"op\":\"reset\"}");
            if (appearance != null) Send(appearance);
            foreach (string json in transcript) Send(json);
            if (pendingActivity != null) Send(pendingActivity);
            if (!broken) {
                web.BringToFront(); fallback.Visible = false;
                if (WebReadyChanged != null) WebReadyChanged(this, EventArgs.Empty);
            }
            return;
        }
        if (ready && (msg == "shortcut:F" || msg == "shortcut:T" || msg == "shortcut:Q"))
        {
            var shortcut = ShortcutPressed;
            if (shortcut != null) shortcut(this, new ArtCraftWebChatAction(msg.Substring(9)));
            return;
        }
        Guid token;
        if (!ready || msg == null || msg.Length != 36 || !msg.StartsWith("ref:", StringComparison.Ordinal)
            || !Guid.TryParseExact(msg.Substring(4), "N", out token)) return;
        var callback = ReferenceClicked;
        if (callback != null) callback(this, new ArtCraftWebChatAction(msg.Substring(4)));
    }
    public void SetAppearance(string settings)
    {
        appearance = settings;
        if (ready) Send(appearance);
    }
    public void ResetTranscript()
    {
        transcript.Clear();
        pendingActivity = null;
        if (ready) Send("{\"op\":\"reset\"}");
    }
    // One live UI event, never appended to transcript or export history.
    public void SetPendingActivity(string json, bool clear)
    {
        pendingActivity = clear ? null : json;
        if (ready) Send(json);
    }
    public void AppendTranscript(string json)
    {
        transcript.Add(json);
        if (ready) Send(json);
    }
    private void Send(string json)
    {
        if (!ready || web == null || web.CoreWebView2 == null) return;
        try { web.CoreWebView2.PostWebMessageAsJson(json); }
        catch { Fail(); }
    }
    private void Fail()
    {
        if (broken || IsDisposed) return;
        if (Failure == null) Failure = "startup_timeout";
        broken = true;
        ready = false;
        if (loadTimer != null) { loadTimer.Stop(); loadTimer.Dispose(); loadTimer = null; }
        fallback.Visible = true;
        fallback.BringToFront();
        // Avoid disposing the control from inside its own browser event.
        if (web != null) web.Visible = false;
        if (WebReadyChanged != null) WebReadyChanged(this, EventArgs.Empty);
    }
    protected override void Dispose(bool disposing)
    {
        if (disposing && loadTimer != null) { loadTimer.Dispose(); loadTimer = null; }
        base.Dispose(disposing);
    }
}