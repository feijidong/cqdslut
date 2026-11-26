using System;
using System.Diagnostics;
using System.IO;
using System.Threading.Tasks;
using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Threading;

namespace cqdslut;

public partial class UninstallWindow : Window
{
    private string InstallDir =>
        Path.GetDirectoryName(Environment.ProcessPath) ?? AppContext.BaseDirectory;

    public UninstallWindow()
    {
        InitializeComponent();
        Subtitle.Text = $"安装位置：{InstallDir}";
    }

    private void OnCancel(object? sender, RoutedEventArgs e) => Close();

    private void OnClose(object? sender, RoutedEventArgs e) => Close();

    private async void OnUninstall(object? sender, RoutedEventArgs e)
    {
        StepConfirm.IsVisible = false;
        StepProgress.IsVisible = true;

        bool removeSettings = DeleteSettingsCheck.IsChecked == true;
        string installDir = InstallDir;

        // 局部函数：跨线程更新进度
        void Report(int percent, string text)
        {
            Dispatcher.UIThread.Post(() =>
            {
                ProgressBar.Value = percent;
                ProgressDetail.Text = text;
            });
        }

        try
        {
            await Task.Run(() =>
            {
                // 1) 快捷方式
                Report(8, "正在删除桌面和开始菜单快捷方式…");
                TryDelete(Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), "cqdslut.lnk"));
                TryDeleteDir(Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.Programs), "cqdslut"));

                // 2) 注册表
                Report(30, "正在清理注册表…");
                RunHidden("powershell.exe",
                    "-NoProfile -ExecutionPolicy Bypass -Command \"" +
                    "Remove-Item 'HKLM:\\Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\cqdslut' -Recurse -Force -ErrorAction SilentlyContinue; " +
                    "Remove-Item 'HKLM:\\Software\\cqdslut' -Recurse -Force -ErrorAction SilentlyContinue\"");

                // 3) 程序文件（跳过自身，否则删不掉）
                Report(55, "正在删除程序文件…");
                try
                {
                    foreach (var file in Directory.GetFiles(installDir))
                    {
                        if (string.Equals(Path.GetFileName(file), "cqdslut.exe",
                                          StringComparison.OrdinalIgnoreCase))
                            continue;
                        TryDelete(file);
                    }
                }
                catch { }

                // 4) 个人设置（可选）
                if (removeSettings)
                {
                    Report(75, "正在删除个人设置…");
                    TryDeleteDir(Path.Combine(
                        Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "cqdslut"));
                }
                else
                {
                    Report(75, "已保留个人设置。");
                }

                // 5) 延迟删除自身所在目录（程序退出后由 cmd 执行）
                Report(92, "正在清理安装目录…");
                try
                {
                    string cmd = $"/c timeout /t 3 >nul & rmdir /s /q \"{installDir}\"";
                    Process.Start(new ProcessStartInfo("cmd.exe", cmd)
                    {
                        CreateNoWindow = true,
                        UseShellExecute = false
                    });
                }
                catch { }

                Report(100, "清理完成。");
            });

            ProgressTitle.Text = "卸载完成";
            ProgressDetail.Text = "程序文件、快捷方式和注册表项都已清理。\n" +
                                  "关闭本窗口后，安装目录会在几秒内自动删除。";
            CloseBtn.IsVisible = true;
            UninstallBtn.IsEnabled = false;
        }
        catch (Exception ex)
        {
            ProgressTitle.Text = "卸载未完成";
            ProgressDetail.Text = ex.Message + "\n\n你可以手动删除该目录：" + installDir;
            CloseBtn.IsVisible = true;
        }
    }

    private static void TryDelete(string path)
    {
        try { if (File.Exists(path)) File.Delete(path); } catch { }
    }

    private static void TryDeleteDir(string path)
    {
        try { if (Directory.Exists(path)) Directory.Delete(path, true); } catch { }
    }

    private static void RunHidden(string exe, string args)
    {
        try
        {
            Process.Start(new ProcessStartInfo(exe, args)
            {
                CreateNoWindow = true,
                UseShellExecute = false
            })?.WaitForExit();
        }
        catch { }
    }
}
