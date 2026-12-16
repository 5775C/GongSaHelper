using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Windows.Forms;

[assembly: AssemblyTitle("Construction Review Assistant Launcher")]
[assembly: AssemblyDescription("Starts the local review assistant without a console")]
[assembly: AssemblyVersion("1.0.0.0")]

internal static class ArtCraftGuiLauncher
{
    [STAThread]
    private static int Main()
    {
        try
        {
            string app = AppDomain.CurrentDomain.BaseDirectory;
            string script = Path.Combine(app, "Start-ArtCraftHidden.ps1");
            string windows = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
            string relative = @"WindowsPowerShell\v1.0\powershell.exe";
            string ps = Path.Combine(Path.Combine(windows, "Sysnative"), relative);
            if (Environment.Is64BitProcess || !File.Exists(ps))
                ps = Path.Combine(Path.Combine(windows, "System32"), relative);
            if (!File.Exists(script) || !File.Exists(ps))
                return Fail("실행에 필요한 파일을 찾지 못했어요. 압축을 모두 풀었는지 확인해 주세요.");

            ProcessStartInfo info = new ProcessStartInfo(ps);
            info.WorkingDirectory = app;
            // This is the same process-scoped PowerShell policy as the existing launcher.
            // No console is created or attached even when Windows Terminal is the default host.
            info.Arguments = "-NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File \"" + script + "\" -Target App";
            info.UseShellExecute = false;
            info.CreateNoWindow = true;
            using (Process child = Process.Start(info))
            {
                if (child == null)
                    return Fail("도우미를 시작하지 못했어요.");
            }
            return 0;
        }
        catch (Exception)
        {
            return Fail("도우미를 시작하지 못했어요. 전체 압축을 로컬 폴더에 푼 뒤 다시 실행해 주세요.");
        }
    }

    private static int Fail(string text)
    {
        MessageBox.Show(text, "공사자료 AI 검토 도우미", MessageBoxButtons.OK, MessageBoxIcon.Error);
        return 1;
    }
}
