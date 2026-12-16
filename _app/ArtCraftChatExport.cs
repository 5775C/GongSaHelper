using System;
using System.Drawing;
using System.IO;
using System.Text;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

public sealed class ArtCraftLocalChatPdf
{
    private const string Page = "https://print.artcraft.invalid/current";
    private const string Headers = "Content-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\n"
        + "Content-Security-Policy: default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src data:; connect-src 'none'; frame-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none'";
    private const string Origin = "https://print.artcraft.invalid";
    private static readonly string[] AssetNames = { "chat.js", "chat.css", "markdown-it.min.js", "github-markdown-light.css" };
    private static void Cleanup(string profile)
    {
        try
        {
            if (Directory.Exists(profile) && (File.GetAttributes(profile) & FileAttributes.ReparsePoint) == 0)
                Directory.Delete(profile, true);
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }
    public static string Render(string html, string output, string profile, IWin32Window owner, string assetFolder, string[] events)
    {
        if (events == null || events.Length == 0 || !Directory.Exists(assetFolder)) return "render_failed";
        var assets = new System.Collections.Generic.Dictionary<string, byte[]>(StringComparer.Ordinal);
        foreach (string name in AssetNames) assets.Add(Origin + "/" + name, File.ReadAllBytes(Path.Combine(assetFolder, name)));
        if (html == null || html.Length == 0 || !Path.IsPathRooted(output) || File.Exists(output) ||
            !Path.IsPathRooted(profile) || Directory.Exists(profile)) return "render_failed";
        var bytes = Encoding.UTF8.GetBytes(html);
        var status = "cancelled";
        bool closed = false, printing = false, fed = false;
        using (var form = new Form())
        using (var view = new WebView2())
        using (var timer = new Timer())
        {
            form.Text = "대화 내보내기";
            form.StartPosition = owner == null ? FormStartPosition.CenterScreen : FormStartPosition.CenterParent;
            form.ShowInTaskbar = false;
            form.FormBorderStyle = FormBorderStyle.FixedDialog;
            form.ClientSize = new Size(380, 104);
            form.MaximizeBox = false;
            form.MinimizeBox = false;
            // The renderer is instantiated on the modal STA dispatcher but not shown to the user.
            view.Bounds = new Rectangle(0, 0, 372, 104);
            form.Controls.Add(view);
            var busy = new Label { Dock = DockStyle.Fill, BackColor = SystemColors.Control, Text = "현재 대화를 PDF로 만드는 중…", TextAlign = ContentAlignment.MiddleCenter };
            form.Controls.Add(busy);
            busy.BringToFront();
            Action<string> finish = result =>
            {
                if (closed) return;
                status = result;
                form.Close();
            };
            form.FormClosed += (sender, e) => { closed = true; timer.Stop(); };
            timer.Interval = 35000;
            timer.Tick += (sender, e) => finish("timeout");
            form.Shown += async (sender, e) =>
            {
                timer.Start();
                string startupFailure = "environment_failed";
                try
                {
                    // A fresh profile shares neither the chat renderer's state nor the system browser's login.
                    // Only the local renderer assets and trusted sanitized UI events are served; all network requests are blocked.
                    var opts = new CoreWebView2EnvironmentOptions("--disable-background-networking --disable-component-update --disable-domain-reliability --disable-sync --disable-breakpad --no-first-run --host-resolver-rules=\"MAP * ~NOTFOUND\"");
                    CoreWebView2Environment env = await CoreWebView2Environment.CreateAsync(null, profile, opts);
                    env.BrowserProcessExited += (o, a) => Cleanup(profile);
                    if (closed) { Cleanup(profile); return; }
                    startupFailure = "controller_failed";
                    await view.EnsureCoreWebView2Async(env);
                    if (closed) return;
                    startupFailure = "render_failed";
                    var core = view.CoreWebView2;
                    core.Settings.IsScriptEnabled = true;
                    core.Settings.IsWebMessageEnabled = true;
                    core.Settings.AreHostObjectsAllowed = false;
                    core.Settings.AreDevToolsEnabled = false;
                    core.Settings.AreDefaultContextMenusEnabled = false;
                    core.Settings.AreDefaultScriptDialogsEnabled = false;
                    core.Settings.AreBrowserAcceleratorKeysEnabled = false;
                    core.Settings.IsStatusBarEnabled = false;
                    core.NavigationStarting += (o, a) => { a.Cancel = a.Uri != Page; };
                    core.FrameNavigationStarting += (o, a) => { a.Cancel = true; };
                    core.NewWindowRequested += (o, a) => { a.Handled = true; };
                    core.PermissionRequested += (o, a) => { a.State = CoreWebView2PermissionState.Deny; };
                    core.DownloadStarting += (o, a) => { a.Cancel = true; a.Handled = true; };
                    core.AddWebResourceRequestedFilter("*", CoreWebView2WebResourceContext.All, CoreWebView2WebResourceRequestSourceKinds.All);
                    core.WebResourceRequested += (o, a) =>
                    {
                        if (a.Request.Method == "GET" && a.Request.Uri == Page && a.ResourceContext == CoreWebView2WebResourceContext.Document)
                            a.Response = env.CreateWebResourceResponse(new MemoryStream(bytes, false), 200, "OK", Headers);
                        else if (a.Request.Method == "GET" && assets.ContainsKey(a.Request.Uri) &&
                                 (a.ResourceContext == CoreWebView2WebResourceContext.Script || a.ResourceContext == CoreWebView2WebResourceContext.Stylesheet))
                            a.Response = env.CreateWebResourceResponse(new MemoryStream(assets[a.Request.Uri], false), 200, "OK",
                                "Content-Type: " + (a.Request.Uri.EndsWith(".js", StringComparison.Ordinal) ? "application/javascript" : "text/css") + "; charset=utf-8\r\nCache-Control: no-store");
                        else
                            a.Response = env.CreateWebResourceResponse(new MemoryStream(), 403, "Forbidden", "Cache-Control: no-store");
                    };
                    core.ProcessFailed += (o, a) => finish("render_failed");
                    core.NavigationCompleted += (o, a) =>
                    {
                        if (!a.IsSuccess || core.Source != Page) finish("render_failed");
                    };
                    core.WebMessageReceived += async (o, a) =>
                    {
                        if (closed || printing || a.Source != Page) return;
                        string state;
                        try { state = a.TryGetWebMessageAsString(); } catch { return; }
                        if (state == "ready" && !fed)
                        {
                            fed = true;
                            foreach (string item in events) core.PostWebMessageAsJson(item);
                            core.PostWebMessageAsJson("{\"op\":\"printReady\"}");
                            return;
                        }
                        if (!fed) return;
                        if (state == "print-failed") { finish("render_failed"); return; }
                        if (state != "print-ready") return;
                        printing = true;
                        try
                        {
                            var settings = env.CreatePrintSettings();
                            settings.ShouldPrintHeaderAndFooter = false;
                            settings.ShouldPrintBackgrounds = true;
                            settings.PageWidth = 8.2677165354;
                            settings.PageHeight = 11.6929133858;
                            settings.MarginTop = settings.MarginBottom = settings.MarginLeft = settings.MarginRight = 0;
                            bool written = await core.PrintToPdfAsync(output, settings);
                            finish(written ? "ok" : "print_failed");
                        }
                        catch { finish("print_failed"); }
                    };
                    core.Navigate(Page);
                }
                catch (WebView2RuntimeNotFoundException) { finish("runtime_missing"); }
                catch { finish(startupFailure); }
            };
            if (owner == null) form.ShowDialog(); else form.ShowDialog(owner);
            closed = true;
        }
        Cleanup(profile);
        return status;
    }
}
