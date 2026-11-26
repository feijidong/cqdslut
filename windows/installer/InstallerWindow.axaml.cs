using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Reflection;
using System.Text;
using System.Threading.Tasks;
using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Platform.Storage;
using Avalonia.Threading;

namespace cqdslutinstaller;

public partial class InstallerWindow : Window
{
    private const string AppName = "cqdslut";
    // 版本号由构建脚本通过 -p:Version 注入，这里从程序集读取，避免手工维护两份
    private static readonly string AppVersion =
        System.Reflection.Assembly.GetExecutingAssembly().GetName().Version?.ToString(3) ?? "1.0.0";

    public InstallerWindow()
    {
        InitializeComponent();

        PathBox.Text = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), AppName);

        LoadDisclaimer();
    }

    private void LoadDisclaimer()
    {
        try
        {
            var asm = Assembly.GetExecutingAssembly();
            using var s = asm.GetManifestResourceStream("cqdslutinstaller.DISCLAIMER.txt");
            if (s != null)
            {
                using var r = new StreamReader(s, Encoding.UTF8);
                DisclaimerText.Text = r.ReadToEnd();
                return;
            }
        }
        catch { }
        DisclaimerText.Text = "免责声明加载失败，请查看安装目录下的 DISCLAIMER.txt。";
    }

    private void OnAgreeChanged(object? sender, RoutedEventArgs e)
        => NextBtn.IsEnabled = AgreeCheck.IsChecked == true;

    private void OnNext(object? sender, RoutedEventArgs e)
    {
        StepDisclaimer.IsVisible = false;
        StepPath.IsVisible = true;
    }

    private void OnBack(object? sender, RoutedEventArgs e)
    {
        StepPath.IsVisible = false;
        StepDisclaimer.IsVisible = true;
    }

    private async void OnBrowse(object? sender, RoutedEventArgs e)
    {
        var dirs = await StorageProvider.OpenFolderPickerAsync(new FolderPickerOpenOptions
        {
            Title = "选择安装位置",
            AllowMultiple = false
        });
        var p = dirs.FirstOrDefault()?.TryGetLocalPath();
        if (!string.IsNullOrEmpty(p)) PathBox.Text = p;
    }

    private async void OnInstall(object? sender, RoutedEventArgs e)
    {
        string target = (PathBox.Text ?? "").Trim();
        if (string.IsNullOrWhiteSpace(target))
        {
            ProgressTitle.Text = "安装位置无效";
            return;
        }

        StepPath.IsVisible = false;
        StepProgress.IsVisible = true;

        try
        {
            Directory.CreateDirectory(target);

            var asm = Assembly.GetExecutingAssembly();
            using var stream = asm.GetManifestResourceStream("cqdslutinstaller.data.zip")
                               ?? throw new Exception("安装数据缺失，请重新下载安装包");
            using var zip = new ZipArchive(stream, ZipArchiveMode.Read);

            var entries = zip.Entries.Where(x => !string.IsNullOrEmpty(x.Name)).ToList();
            int total = entries.Count;
            int done = 0;

            await Task.Run(() =>
            {
                foreach (var entry in entries)
                {
                    string dest = Path.Combine(target,
                        entry.FullName.Replace('/', Path.DirectorySeparatorChar));
                    Directory.CreateDirectory(Path.GetDirectoryName(dest)!);
                    entry.ExtractToFile(dest, true);

                    done++;
                    int pct = done * 100 / total;
                    string name = entry.Name;
                    Dispatcher.UIThread.Post(() =>
                    {
                        ProgressBar.Value = pct;
                        ProgressDetail.Text = $"{pct}%  ·  正在写入 {name}";
                    });
                }
            });

            ProgressDetail.Text = "正在创建快捷方式并注册卸载信息…";
            await Task.Run(() => CreateShortcutsAndRegistry(target));

            ProgressBar.Value = 100;
            ProgressTitle.Text = "安装完成";
            ProgressDetail.Text = $"已安装到：{target}\n" +
                "桌面和开始菜单已创建快捷方式，可在「设置 → 应用」中卸载。";
            FinishBtn.IsVisible = true;
        }
        catch (Exception ex)
        {
            ProgressTitle.Text = "安装失败";
            ProgressDetail.Text = ex.Message;
            FinishBtn.Content = "关闭";
            FinishBtn.IsVisible = true;
        }
    }

    private void OnFinish(object? sender, RoutedEventArgs e)
    {
        if ((FinishBtn.Content as string) == "完成")
        {
            try
            {
                string exe = Path.Combine((PathBox.Text ?? "").Trim(), "cqdslut.exe");
                if (File.Exists(exe))
                    Process.Start(new ProcessStartInfo(exe) { UseShellExecute = true });
            }
            catch { }
        }
        Close();
    }

    private static void CreateShortcutsAndRegistry(string target)
    {
        try
        {
            string exe = Path.Combine(target, "cqdslut.exe");
            // ---------- 安装脚本：重建快捷方式 + 写注册表 + 刷图标缓存 ----------
            string ps = @"
$ErrorActionPreference = 'SilentlyContinue'
$target = '{TARGET}'
$exe = '{EXE}'
$programs = [Environment]::GetFolderPath('Programs')
$startMenu = Join-Path $programs 'cqdslut'
$lnkDesktop = Join-Path ([Environment]::GetFolderPath('Desktop')) 'cqdslut.lnk'
$lnkStart = Join-Path $startMenu 'cqdslut.lnk'
$ico = Join-Path $target 'app.ico'

# 覆盖安装标志（用于决定是否重建图标缓存）
$isUpgrade = Test-Path $lnkDesktop

# 先删掉旧快捷方式：覆盖安装时若复用旧 .lnk，图标会停留在旧版本
Remove-Item $lnkDesktop -Force
Remove-Item $startMenu -Recurse -Force
New-Item -ItemType Directory -Path $startMenu -Force | Out-Null

$ws = New-Object -ComObject WScript.Shell
$s1 = $ws.CreateShortcut($lnkDesktop)
$s1.TargetPath = $exe
$s1.WorkingDirectory = $target
$iconLoc = $exe + ',0'
if (Test-Path $ico) { $iconLoc = $ico + ',0' }
$s1.IconLocation = $iconLoc
$s1.Description = 'cqdslut 批量 LUT 调色'
$s1.Save()

$s2 = $ws.CreateShortcut($lnkStart)
$s2.TargetPath = $exe
$s2.WorkingDirectory = $target
$s2.IconLocation = $iconLoc
$s2.Description = 'cqdslut 批量 LUT 调色'
$s2.Save()

$key = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\cqdslut'
New-Item -Path $key -Force | Out-Null
Set-ItemProperty -Path $key -Name DisplayName -Value 'cqdslut'
Set-ItemProperty -Path $key -Name DisplayVersion -Value '{VERSION}'
Set-ItemProperty -Path $key -Name Publisher -Value 'cqdslut'
Set-ItemProperty -Path $key -Name InstallLocation -Value $target
Set-ItemProperty -Path $key -Name DisplayIcon -Value ($exe + ',0')
Set-ItemProperty -Path $key -Name UninstallString -Value ('""' + $exe + '"" --uninstall')
Set-ItemProperty -Path $key -Name NoModify -Value 1 -Type DWord
Set-ItemProperty -Path $key -Name NoRepair -Value 1 -Type DWord
Set-ItemProperty -Path $key -Name EstimatedSize -Value 165000 -Type DWord

# 清掉旧版本遗留的卸载脚本
Remove-Item (Join-Path $target 'uninstall.cmd') -Force

# 覆盖安装时彻底重建图标缓存：
# Windows 按路径缓存图标，光删程序文件或调 ie4uinit 常常无效，
# 必须删掉 IconCache.db 并重启资源管理器才会重新读取
if ($isUpgrade) {
    Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 700
    Remove-Item (Join-Path $env:LOCALAPPDATA 'IconCache.db') -Force -ErrorAction SilentlyContinue
    Remove-Item (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Explorer\iconcache_*.db') -Force -ErrorAction SilentlyContinue
    Start-Process explorer.exe
} else {
    Start-Process ie4uinit.exe -ArgumentList '-ClearIconCache' -NoNewWindow -Wait
    Start-Process ie4uinit.exe -ArgumentList '-show' -NoNewWindow -Wait
}
"
                .Replace("{TARGET}", target)
                .Replace("{EXE}", exe)
                .Replace("{VERSION}", AppVersion);

            string psPath = Path.Combine(Path.GetTempPath(), "cqdslut_setup.ps1");
            File.WriteAllText(psPath, ps, new UnicodeEncoding(false, true));

            var psi = new ProcessStartInfo("powershell.exe",
                $"-NoProfile -ExecutionPolicy Bypass -File \"{psPath}\"")
            {
                CreateNoWindow = true,
                UseShellExecute = false
            };
            Process.Start(psi)?.WaitForExit();
            try { File.Delete(psPath); } catch { }
        }
        catch { }
    }
}
