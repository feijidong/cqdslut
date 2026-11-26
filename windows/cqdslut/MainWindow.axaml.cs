using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Media.Imaging;
using Avalonia.Platform.Storage;
using Avalonia.Threading;

namespace cqdslut;

public partial class MainWindow : Window
{
    private readonly ObservableCollection<VideoTask> _tasks = new();
    private readonly ExportSettings _settings = new();
    private readonly List<string> _logs = new();

    private CancellationTokenSource? _batchCts;
    private bool _running;
    private readonly List<double> _fpsOptions = new();
    private bool _suppressEvents;
    private readonly HashSet<Guid> _selectedIds = new();

    private string? _previewOrigPath;
    private string? _previewGradedPath;
    private CancellationTokenSource? _previewCts;
    private string? _previewTaskId;

    private static readonly string AppDataDir =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "cqdslut");
    private static readonly string SettingsFile = Path.Combine(AppDataDir, "settings.json");
    private static readonly string PresetsFile = Path.Combine(AppDataDir, "presets.json");

    private List<Preset> _presets = new();
    private bool _suppressPreset;

    public MainWindow()
    {
        InitializeComponent();

        FFmpegEngine.Initialize();
        if (FFmpegEngine.ExePath == null)
        {
            Log("⚠️ 未找到 ffmpeg.exe，请确认它与程序在同一目录");
        }
        else
        {
            Log($"引擎：{FFmpegEngine.ExePath}");
        }

        QueueList.ItemsSource = _tasks;

        // 标题显示版本号，与 macOS 端一致
        var ver = System.Reflection.Assembly.GetExecutingAssembly().GetName().Version?.ToString(3) ?? "";
        AppTitle.Text = string.IsNullOrEmpty(ver) ? "cqdslut" : $"cqdslut {ver}";

        InitCombos();
        LoadSettings();
        LoadPresets();
        SyncControlsFromSettings();
        SettingsWindow.ApplyTheme(_settings.Theme);
        SettingsWindow.ApplyLanguage(_settings.Language);

        DragDrop.SetAllowDrop(this, true);
        AddHandler(DragDrop.DragOverEvent, OnDragOver);
        AddHandler(DragDrop.DropEvent, OnDropFiles);

        UpdateEmptyState();
        UpdateBitrateHint();
        UpdateRestoreControls();
        UpdatePreviewPlaceholder();
    }

    /// <summary>按机器给出并行建议：Apple Silicon / ARM 2 个即可吃满，x86 按核数递增</summary>
    public static int RecommendedConcurrency()
    {
        int cores = Environment.ProcessorCount;
        bool isArm = System.Runtime.InteropServices.RuntimeInformation.ProcessArchitecture
                     == System.Runtime.InteropServices.Architecture.Arm64;
        if (isArm) return 2;
        return cores >= 12 ? 4 : cores >= 8 ? 3 : 2;
    }

    // MARK: - 初始化

    private void InitCombos()
    {
        LogTypeCombo.ItemsSource = Enum.GetValues<LogType>().Select(t => t.Title()).ToList();
        ResolutionCombo.ItemsSource = Enum.GetValues<OutputResolution>().Select(r => r.Title()).ToList();
        BitrateCombo.ItemsSource = Enum.GetValues<BitrateMode>().Select(b => b.Title()).ToList();
        CodecCombo.ItemsSource = Enum.GetValues<VideoCodecChoice>().Select(c => c.Title()).ToList();

        LogTypeCombo.SelectedIndex = 0;
        ResolutionCombo.SelectedIndex = 0;
        BitrateCombo.SelectedIndex = 0;
        CodecCombo.SelectedIndex = 0;

        UpdateCodecHint();
    }

    private void SyncControlsFromSettings()
    {
        _suppressEvents = true;

        StrengthSlider.Value = _settings.Strength;
        StrengthText.Text = $"{Math.Round(_settings.Strength * 100)}%";

        LogTypeCombo.SelectedIndex = Array.IndexOf(Enum.GetValues<LogType>(), _settings.LogType);
        RestoreCheck.IsChecked = _settings.RestoreTo709;

        ResolutionCombo.SelectedIndex = Array.IndexOf(Enum.GetValues<OutputResolution>(), _settings.OutputResolution);
        BitrateCombo.SelectedIndex = Array.IndexOf(Enum.GetValues<BitrateMode>(), _settings.BitrateMode);
        Force420Check.IsChecked = _settings.Force420Bit;


        CodecCombo.SelectedIndex = Array.IndexOf(Enum.GetValues<VideoCodecChoice>(), _settings.CodecChoice);

        LutName.Text = string.IsNullOrEmpty(_settings.LutPath)
            ? "未选择"
            : Path.GetFileName(_settings.LutPath);
        LutPathHint.Text = string.IsNullOrEmpty(_settings.LutPath)
            ? "支持 .cube / .3dl / .dat / Hald CLUT (.png)"
            : _settings.LutPath;


        _suppressEvents = false;
    }

    // MARK: - 设置持久化

    private void LoadSettings()
    {
        try
        {
            if (!File.Exists(SettingsFile)) return;
            var json = File.ReadAllText(SettingsFile, Encoding.UTF8);
            var loaded = JsonSerializer.Deserialize<ExportSettings>(json);
            if (loaded == null) return;

            _settings.LutPath = File.Exists(loaded.LutPath) ? loaded.LutPath : "";
            _settings.Strength = Math.Clamp(loaded.Strength, 0, 1);
            _settings.LogType = loaded.LogType;
            _settings.RestoreTo709 = loaded.RestoreTo709;
            _settings.RestoreLutPath = File.Exists(loaded.RestoreLutPath) ? loaded.RestoreLutPath : "";
            _settings.NamingMode = loaded.NamingMode;
            _settings.Suffix = loaded.Suffix;
            _settings.BaseName = loaded.BaseName;
            _settings.Digits = loaded.Digits;
            _settings.StartIndex = loaded.StartIndex;
            _settings.OutputDir = loaded.OutputDir;
            _settings.Overwrite = loaded.Overwrite;
            _settings.OutputResolution = loaded.OutputResolution;
            _settings.BitrateMode = loaded.BitrateMode;
            _settings.Force420Bit = loaded.Force420Bit;
            _settings.ConcurrentJobs = loaded.ConcurrentJobs;
            _settings.CodecChoice = loaded.CodecChoice;

            if (!string.IsNullOrEmpty(_settings.LutPath))
                Log($"已恢复上次的 LUT：{Path.GetFileName(_settings.LutPath)}");
        }
        catch { }
    }

    private void SaveSettings()
    {
        try
        {
            Directory.CreateDirectory(AppDataDir);
            File.WriteAllText(SettingsFile, JsonSerializer.Serialize(_settings), Encoding.UTF8);
        }
        catch { }
    }

    // MARK: - 参数预设

    private void LoadPresets()
    {
        try
        {
            if (File.Exists(PresetsFile))
                _presets = JsonSerializer.Deserialize<List<Preset>>(File.ReadAllText(PresetsFile))
                           ?? new List<Preset>();
        }
        catch { _presets = new List<Preset>(); }
        RefreshPresetCombo();
    }

    private void SavePresets()
    {
        try
        {
            Directory.CreateDirectory(AppDataDir);
            File.WriteAllText(PresetsFile, JsonSerializer.Serialize(_presets));
        }
        catch { }
    }

    private void RefreshPresetCombo()
    {
        _suppressPreset = true;
        var items = new List<string> { "不使用预设" };
        items.AddRange(_presets.Select(p => p.Name));
        PresetCombo.ItemsSource = items;
        PresetCombo.SelectedIndex = 0;
        _suppressPreset = false;
    }

    private void OnPresetSelected(object? sender, SelectionChangedEventArgs e)
    {
        if (_suppressPreset) return;
        int idx = PresetCombo.SelectedIndex;
        if (idx <= 0 || idx - 1 >= _presets.Count) return;

        _presets[idx - 1].ApplyTo(_settings);
        SaveSettings();
        SyncControlsFromSettings();
        UpdateCodecHint();
        UpdateBitrateHint();
        RefreshPreview(force: true);
        Log($"已应用预设：{_presets[idx - 1].Name}");
    }

    private void OnSavePreset(object? sender, RoutedEventArgs e)
    {
        var p = Preset.From(_settings);
        int exist = _presets.FindIndex(x => x.Name == p.Name);
        if (exist >= 0) _presets[exist] = p;
        else _presets.Add(p);

        SavePresets();
        RefreshPresetCombo();
        Log($"已保存预设：{p.Name}" + (exist >= 0 ? "（覆盖同名）" : ""));
    }

    // MARK: - 队列

    private async void OnAddVideos(object? sender, RoutedEventArgs e)
    {
        if (_running) return;
        var files = await StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
        {
            Title = "选择要套 LUT 的视频",
            AllowMultiple = true,
            FileTypeFilter = new[]
            {
                new FilePickerFileType("视频文件")
                {
                    Patterns = new[] { "*.mp4", "*.mov", "*.m4v", "*.mkv", "*.avi", "*.mts", "*.m2ts", "*.mxf", "*.webm", "*.flv", "*.wmv" }
                }
            }
        });

        var paths = files.Select(f => f.TryGetLocalPath()).Where(p => !string.IsNullOrEmpty(p)).Cast<string>().ToList();
        AddFiles(paths);
    }

    private void OnDragOver(object? sender, DragEventArgs e)
    {
        e.DragEffects = e.Data.Contains(DataFormats.Files) && !_running
            ? DragDropEffects.Copy : DragDropEffects.None;
        EmptyHint.Text = e.Data.Contains(DataFormats.Files) ? "松手即可添加" : "支持 mp4 / mov / mkv / mts / mxf 等，可一次选多个";
    }

    private void OnDropFiles(object? sender, DragEventArgs e)
    {
        if (_running) return;
        var files = e.Data.GetFiles();
        if (files == null) return;

        var paths = files.Select(f => f.TryGetLocalPath()).Where(p => !string.IsNullOrEmpty(p)).Cast<string>().ToList();
        AddFiles(paths);
    }

    private static readonly string[] VideoExtensions =
    {
        ".mp4", ".mov", ".m4v", ".mkv", ".avi", ".mts", ".m2ts", ".mxf", ".webm", ".flv", ".wmv"
    };

    /// <summary>拖入文件夹时递归展开里面的视频文件</summary>
    private static List<string> ExpandPaths(IEnumerable<string> paths)
    {
        var result = new List<string>();
        foreach (var p in paths)
        {
            if (Directory.Exists(p))
            {
                try
                {
                    result.AddRange(Directory.EnumerateFiles(p, "*.*", SearchOption.AllDirectories)
                        .Where(f => VideoExtensions.Contains(Path.GetExtension(f).ToLowerInvariant()))
                        .OrderBy(f => f, StringComparer.OrdinalIgnoreCase));
                }
                catch { }
            }
            else result.Add(p);
        }
        return result;
    }

    private void AddFiles(List<string> paths)
    {
        if (paths.Count == 0) return;
        paths = ExpandPaths(paths);
        if (paths.Count == 0) { Log("所选文件夹里没有找到视频文件"); return; }

        var existing = _tasks.Select(t => t.Url).ToHashSet(StringComparer.OrdinalIgnoreCase);
        var added = new List<VideoTask>();

        foreach (var p in paths.Distinct())
        {
            if (existing.Contains(p)) continue;
            if (!File.Exists(p)) continue;
            var t = new VideoTask(p) { Status = TaskStatus.Probing };
            _tasks.Add(t);
            added.Add(t);
        }
        if (added.Count == 0) return;

        Log($"添加 {added.Count} 个视频");
        UpdateEmptyState();

        if (QueueList.SelectedItem == null && _tasks.Count > 0)
            QueueList.SelectedItem = _tasks[0];

        // 后台探测参数
        Task.Run(() =>
        {
            foreach (var t in added)
            {
                var info = FFmpegEngine.Probe(t.Url);
                Dispatcher.UIThread.Post(() =>
                {
                    t.Info = info;
                    t.Status = TaskStatus.Waiting;
                    if (QueueList.SelectedItem == t)
                    {
                        UpdateFpsOptions();
                        UpdateBitrateHint();
                        RefreshPreview(force: true);
                    }
                });
            }
        });
    }

    private void OnQueueSelectionChanged(object? sender, SelectionChangedEventArgs e)
    {
        _selectedIds.Clear();
        foreach (var item in QueueList.SelectedItems ?? new List<object>())
            if (item is VideoTask vt) _selectedIds.Add(vt.Id);

        UpdateStartButtonTitle();

        if (_running) return;
        if (QueueList.SelectedItem is VideoTask t)
        {
            UpdateFpsOptions();
            UpdateBitrateHint();
            SourceFpsText.Text = t.Info is { Fps: > 0 } ? $"源 {FrameRateCatalog.Label(t.Info.Fps)}" : "源 —";
            RefreshPreview(force: true);
        }
    }

    private void OnOpenSettings(object? sender, RoutedEventArgs e)
    {
        var win = new SettingsWindow(_settings, () =>
        {
            SaveSettings();
            SyncControlsFromSettings();
        SettingsWindow.ApplyTheme(_settings.Theme);
        SettingsWindow.ApplyLanguage(_settings.Language);
            UpdateCodecHint();
        });
        win.ShowDialog(this);
    }

    private void OnClear(object? sender, RoutedEventArgs e)
    {
        if (_running) return;
        _tasks.Clear();
        UpdateEmptyState();
        ClearPreview();
        UpdateFpsOptions();
    }

    /// 有选中就只处理选中
    private void UpdateStartButtonTitle()
    {
        if (_running) { StartBtn.Content = "处理中"; return; }
        if (_selectedIds.Count > 0)
            StartBtn.Content = $"处理选中（{_selectedIds.Count}）";
        else
            StartBtn.Content = _tasks.Count > 0 ? $"开始处理全部（{_tasks.Count}）" : "开始处理";
    }


    private void UpdateEmptyState()
    {
        bool empty = _tasks.Count == 0;
        EmptyDrop.IsVisible = empty;
        QueueList.IsVisible = !empty;
        ClearBtn.IsEnabled = !empty && !_running;
    }

    // MARK: - 设置事件

    private void OnPickLut(object? sender, RoutedEventArgs e) => PickLutFile();

    private async void PickLutFile()
    {
        var files = await StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
        {
            Title = "选择 LUT 文件",
            AllowMultiple = false,
            FileTypeFilter = new[]
            {
                new FilePickerFileType("LUT 文件") { Patterns = new[] { "*.cube", "*.3dl", "*.dat", "*.m3d", "*.png", "*.tif", "*.tiff" } }
            }
        });
        var path = files.FirstOrDefault()?.TryGetLocalPath();
        if (string.IsNullOrEmpty(path)) return;

        _settings.LutPath = path;
        LutName.Text = Path.GetFileName(path);
        LutPathHint.Text = path;
        SaveSettings();
        Log($"已载入 LUT：{Path.GetFileName(path)}");
        RefreshPreview(force: true);
    }

    private void OnStrengthChanged(object? sender, RangeBaseValueChangedEventArgs e)
    {
        if (_suppressEvents) return;
        _settings.Strength = StrengthSlider.Value;
        StrengthText.Text = $"{Math.Round(_settings.Strength * 100)}%";
        SaveSettings();
        _ = DebouncePreview();
    }

    private void OnStrengthPreset(object? sender, RoutedEventArgs e)
    {
        if (sender is Button b && b.Tag is string s &&
            double.TryParse(s, System.Globalization.NumberStyles.Float,
                            System.Globalization.CultureInfo.InvariantCulture, out var v))
        {
            StrengthSlider.Value = v;
        }
    }

    private void OnLogTypeChanged(object? sender, SelectionChangedEventArgs e)
    {
        if (_suppressEvents) return;
        var values = Enum.GetValues<LogType>();
        if (LogTypeCombo.SelectedIndex < 0 || LogTypeCombo.SelectedIndex >= values.Length) return;
        _settings.LogType = values[LogTypeCombo.SelectedIndex];
        SaveSettings();
        UpdateRestoreControls();
        RefreshPreview(force: true);
    }

    private void OnRestoreChanged(object? sender, RoutedEventArgs e)
    {
        if (_suppressEvents) return;
        _settings.RestoreTo709 = RestoreCheck.IsChecked == true;
        SaveSettings();
        UpdateRestoreControls();
        RefreshPreview(force: true);
    }

    private void UpdateRestoreControls()
    {
        bool needCustom = _settings.RestoreTo709;
        PickRestoreBtn.IsVisible = needCustom;
        RestoreLutName.IsVisible = needCustom && !string.IsNullOrEmpty(_settings.RestoreLutPath);
        RestoreLutName.Text = needCustom && !string.IsNullOrEmpty(_settings.RestoreLutPath)
            ? Path.GetFileName(_settings.RestoreLutPath) : "";

        RestoreHint.Text = !_settings.RestoreTo709
            ? "大多数 LUT 自带 Log→Rec.709 转换，保持关闭即可。"
            : "程序不再内置任何还原曲线，请选择厂商官方的 Log→Rec.709 转换 LUT。";
    }

    private async void OnPickRestoreLut(object? sender, RoutedEventArgs e)
    {
        var files = await StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
        {
            Title = $"选择 {_settings.LogType.ShortName()} → Rec.709 转换 LUT",
            AllowMultiple = false,
            FileTypeFilter = new[]
            {
                new FilePickerFileType("LUT 文件") { Patterns = new[] { "*.cube", "*.3dl", "*.dat", "*.m3d", "*.png" } }
            }
        });
        var path = files.FirstOrDefault()?.TryGetLocalPath();
        if (string.IsNullOrEmpty(path)) return;

        _settings.RestoreLutPath = path;
        SaveSettings();
        UpdateRestoreControls();
        RefreshPreview(force: true);
    }

    private void OnResolutionChanged(object? sender, SelectionChangedEventArgs e)
    {
        if (_suppressEvents) return;
        _settings.OutputResolution = Enum.GetValues<OutputResolution>()[Math.Max(ResolutionCombo.SelectedIndex, 0)];
        SaveSettings();
        UpdateBitrateHint();
        RefreshPreview(force: true);
    }

    private void OnFpsChanged(object? sender, SelectionChangedEventArgs e)
    {
        if (_suppressEvents) return;
        int idx = FpsCombo.SelectedIndex;
        _settings.OutputFps = idx <= 0 || idx - 1 >= _fpsOptions.Count ? 0 : _fpsOptions[idx - 1];
        SaveSettings();
        RefreshPreview(force: true);
    }

    private void OnBitrateChanged(object? sender, SelectionChangedEventArgs e)
    {
        if (_suppressEvents) return;
        _settings.BitrateMode = Enum.GetValues<BitrateMode>()[Math.Max(BitrateCombo.SelectedIndex, 0)];
        // 选「压缩」自动切 4:2:0 8bit（可手动关）
        _settings.Force420Bit = _settings.BitrateMode == BitrateMode.Compressed;
        _suppressEvents = true;
        Force420Check.IsChecked = _settings.Force420Bit;
        _suppressEvents = false;
        SaveSettings();
        UpdateBitrateHint();
        RefreshPreview(force: true);
    }

    private void OnForce420Changed(object? sender, RoutedEventArgs e)
    {
        if (_suppressEvents) return;
        _settings.Force420Bit = Force420Check.IsChecked == true;
        SaveSettings();
        UpdateBitrateHint();
    }

    private void UpdateFpsOptions()
    {
        _fpsOptions.Clear();
        var items = new List<string> { "原始" };

        var task = QueueList.SelectedItem as VideoTask ?? _tasks.FirstOrDefault();
        double srcFps = task?.Info?.Fps ?? 0;
        if (srcFps > 1)
        {
            _fpsOptions.AddRange(FrameRateCatalog.Options(srcFps));
            items.AddRange(_fpsOptions.Select(FrameRateCatalog.Label));
        }

        _suppressEvents = true;
        FpsCombo.ItemsSource = items;
        int idx = 0;
        if (_settings.OutputFps > 0)
        {
            int found = _fpsOptions.FindIndex(f => Math.Abs(f - _settings.OutputFps) < 0.01);
            if (found >= 0) idx = found + 1;
            else _settings.OutputFps = 0;
        }
        FpsCombo.SelectedIndex = idx;
        _suppressEvents = false;
    }

    private void UpdateBitrateHint()
    {
        var task = QueueList.SelectedItem as VideoTask ?? _tasks.FirstOrDefault();
        if (task?.Info == null) { BitrateHint.Text = ""; return; }

        var info = task.Info;
        var (w, h) = FFmpegEngine.OutputDimensions(info, _settings.OutputResolution);

        if (_settings.BitrateMode == BitrateMode.Original)
        {
            BitrateHint.Text = info.VideoBitrateKbps > 0
                ? $"跟随源：{info.VideoBitrateKbps / 1000.0:0.0} Mb/s · 输出 {w}×{h}"
                : "源码率未知，将按 CRF 18 恒定质量导出";
        }
        else
        {
            string encoder = CodecMap.Software(info.VideoCodec);
            double fps = _settings.OutputFps > 0 ? _settings.OutputFps : (info.Fps > 0 ? info.Fps : 30);
            int platform = FFmpegEngine.PlatformBitrate(w, h, fps, encoder);
            int final = info.VideoBitrateKbps > 0 ? Math.Min(info.VideoBitrateKbps, platform) : platform;
            BitrateHint.Text = $"压缩后约 {final / 1000.0:0.0} Mb/s · 输出 {w}×{h}";
        }
    }










    private void OnCodecChoiceChanged(object? sender, SelectionChangedEventArgs e)
    {
        if (_suppressEvents) return;
        _settings.CodecChoice = Enum.GetValues<VideoCodecChoice>()[Math.Max(CodecCombo.SelectedIndex, 0)];
        SaveSettings();
        UpdateCodecHint();
        UpdateBitrateHint();
    }

    private void UpdateCodecHint()
    {
        CodecHint.Text = _settings.CodecChoice switch
        {
            VideoCodecChoice.H264   => "兼容性最好，平台通吃；同画质体积比 H.265 大约 40%。",
            VideoCodecChoice.H265   => "体积小、画质好，但部分老设备/老播放器解不了。",
            VideoCodecChoice.AV1    => "压缩率最高，但软件编码极慢（4K 可能 0.1 倍速）；建议仅用于短片段。",
            VideoCodecChoice.ProRes => "剪辑中间格式，体积巨大（每分钟数 GB），不适合发平台。",
            _                       => "跟随源文件：源是 H.264 就输出 H.264，源是 HEVC 就输出 HEVC。"
        };
    }


    // MARK: - 预览

    private async Task DebouncePreview()
    {
        _previewCts?.Cancel();
        var cts = new CancellationTokenSource();
        _previewCts = cts;
        try
        {
            await Task.Delay(200, cts.Token);
            RefreshPreview(force: true);
        }
        catch (TaskCanceledException) { }
    }

    private void OnRefreshPreview(object? sender, RoutedEventArgs e) => RefreshPreview(force: true);

    private void OnPreviewSliderChanged(object? sender, RangeBaseValueChangedEventArgs e)
    {
        if (_suppressEvents || _running) return;
        _ = PreviewSeek();
    }

    private async Task PreviewSeek()
    {
        await Task.Delay(120);
        RefreshPreview(force: true);
    }

    private void ClearPreview()
    {
        PreviewOriginal.Source = null;
        PreviewGraded.Source = null;
        PreviewTitle.Text = "—";
        PreviewTime.Text = "0.0 / 0.0 s";
    }

    private void UpdatePreviewPlaceholder()
    {
        if (_tasks.Count == 0) ClearPreview();
    }

    private void RefreshPreview(bool force = false)
    {
        if (_running) return;
        if (QueueList.SelectedItem is not VideoTask task || task.Info == null) return;
        if (task.Info.Duration <= 0.1) return;

        var info = task.Info;
        double time = PreviewSlider.Maximum > 0 && PreviewSlider.Value > 0
            ? Math.Min(PreviewSlider.Value, Math.Max(info.Duration - 0.15, 0))
            : info.Duration * 0.35;

        _suppressEvents = true;
        PreviewSlider.Maximum = Math.Max(info.Duration, 0.1);
        PreviewSlider.Value = time;
        PreviewTime.Text = $"{time:0.0} / {info.Duration:0.0} s";
        _suppressEvents = false;

        PreviewTitle.Text = task.Name;
        _previewTaskId = task.Id.ToString();

        var cfg = _settings;
        string videoPath = task.Url;

        Task.Run(() =>
        {
            string tmpDir = Path.Combine(Path.GetTempPath(), "cqdslut_pv_" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(tmpDir);
            string origPath = Path.Combine(tmpDir, "o.jpg");
            string gradedPath = Path.Combine(tmpDir, "g.jpg");

            string? lutCopy = CopyToTemp(cfg.LutPath, tmpDir, "lut");
            string? restoreCopy = null;
            if (cfg.RestoreTo709)
                restoreCopy = CopyToTemp(cfg.RestoreLutPath, tmpDir, "restore");

            var (graph, hasGrade) = FFmpegEngine.BuildPreviewGraph(cfg, lutCopy, restoreCopy);

            var args = new List<string>
            {
                "-hide_banner", "-nostdin", "-y",
                "-ss", time.ToString("0.000", System.Globalization.CultureInfo.InvariantCulture),
                "-i", videoPath,
                "-filter_complex", graph,
                "-map", "[ov]", "-frames:v", "1", "-q:v", "3", origPath
            };
            if (hasGrade)
                args.AddRange(new[] { "-map", "[gv]", "-frames:v", "1", "-q:v", "3", gradedPath });

            var psi = new ProcessStartInfo(FFmpegEngine.ExePath!)
            {
                RedirectStandardError = true, RedirectStandardOutput = true,
                UseShellExecute = false, CreateNoWindow = true,
                WorkingDirectory = tmpDir   // 让滤镜里的 lut.cube 相对路径生效
            };
            foreach (var a in args) psi.ArgumentList.Add(a);

            try
            {
                using var p = Process.Start(psi);
                if (p != null)
                {
                    p.StandardError.ReadToEnd();
                    p.WaitForExit(20000);
                }
            }
            catch { }

            Dispatcher.UIThread.Post(() =>
            {
                if (_previewTaskId != task.Id.ToString()) return;
                try
                {
                    if (File.Exists(origPath)) PreviewOriginal.Source = new Bitmap(origPath);
                    if (hasGrade && File.Exists(gradedPath)) PreviewGraded.Source = new Bitmap(gradedPath);
                    else if (File.Exists(origPath)) PreviewGraded.Source = new Bitmap(origPath);
                }
                catch { }
            });

            // 延迟清理（Bitmap 已加载到内存）
            Task.Delay(3000).ContinueWith(_ =>
            {
                try { Directory.Delete(tmpDir, true); } catch { }
            });
        });
    }

    private static string? CopyToTemp(string src, string dir, string prefix)
    {
        if (string.IsNullOrWhiteSpace(src) || !File.Exists(src)) return null;
        try
        {
            string ext = Path.GetExtension(src);
            if (string.IsNullOrEmpty(ext)) ext = ".cube";
            string dst = Path.Combine(dir, prefix + ext);
            File.Copy(src, dst, true);
            return dst;
        }
        catch { return null; }
    }

    // MARK: - 批处理

    private async void OnStart(object? sender, RoutedEventArgs e) => await StartBatch(false);

    private async void OnRetryFailed(object? sender, RoutedEventArgs e) => await StartBatch(true);

    private async Task StartBatch(bool onlyFailed)
    {
        if (_running) return;

        var baseList = onlyFailed
            ? _tasks.Where(t => t.Status == TaskStatus.Failed).ToList()
            : _tasks.ToList();

        // 非重试场景下，队列有选中就只处理选中的
        var selected = (!onlyFailed && _selectedIds.Count > 0)
            ? baseList.Where(t => _selectedIds.Contains(t.Id)).ToList()
            : baseList;

        if (selected.Count == 0)
        {
            Log(onlyFailed ? "没有失败的任务需要重试" : "⚠️ 请先添加视频");
            return;
        }
        if (string.IsNullOrEmpty(_settings.LutPath) || !File.Exists(_settings.LutPath))
        {
            Log("⚠️ 请先选择一个 LUT 文件");
            return;
        }
        if (FFmpegEngine.ExePath == null)
        {
            Log("⚠️ 未找到 ffmpeg.exe");
            return;
        }

        _running = true;
        _batchCts = new CancellationTokenSource();
        StartBtn.IsVisible = false;
        StopBtn.IsVisible = true;
        AddBtn.IsEnabled = false;
        ClearBtn.IsEnabled = false;
        LogToggleBtn.IsEnabled = false;

        foreach (var t in selected)
        {
            t.Status = TaskStatus.Waiting;
            t.Progress = 0;
            t.OutputUrl = null;
            t.Message = "";
        }
        LogBox.Text = "";
        _logs.Clear();
        SetLogVisible(false);

        var cfg = _settings.Clone();
        var token = _batchCts.Token;

        string workDir = Path.Combine(Path.GetTempPath(), "cqdslut_" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(workDir);

        string? lut = CopyToTemp(cfg.LutPath, workDir, "lut");
        string? restore = null;
        if (cfg.RestoreTo709)
        {
            restore = CopyToTemp(cfg.RestoreLutPath, workDir, "restore");
            Log(restore != null
                ? $"还原方式：自定义 LUT · {Path.GetFileName(cfg.RestoreLutPath)}"
                : "⚠️ 未选择还原 LUT，将直接套用你的 LUT");
        }
        else
        {
            Log("还原方式：不还原（LUT 自带 Log→709 转换）");
        }

        // 磁盘空间预估：按目标码率 × 时长粗算，留 20% 余量
        try
        {
            double needMB = selected.Where(t => t.Info != null)
                                    .Sum(t => EstimateSizeMB(t.Info!, cfg));
            string probeDir = Path.GetDirectoryName(OutputPlanner.OutputPath(selected[0], 0, cfg)) ?? "C:\\";
            var root = Path.GetPathRoot(probeDir);
            if (!string.IsNullOrEmpty(root))
            {
                var drive = new DriveInfo(root);
                double freeMB = drive.AvailableFreeSpace / 1024.0 / 1024.0;
                Log($"预计输出约 {needMB:0} MB，目标盘可用 {freeMB:0} MB");
                if (needMB * 1.2 > freeMB)
                    Log($"⚠️ 磁盘空间可能不足（预计需要 {needMB * 1.2:0} MB）");
            }
        }
        catch { }

        int concurrency = Math.Clamp(cfg.ConcurrentJobs, 1, 4);
        Log($"—— 开始处理 {selected.Count} 个文件（并行 {concurrency}）——");

        int total = selected.Count;
        int finished = 0, success = 0, failed = 0;
        var running = new ConcurrentDictionary<Guid, double>();
        var gate = new object();

        using var semaphore = new SemaphoreSlim(concurrency, concurrency);

        var jobs = selected.Select(async (task, index) =>
        {
            await semaphore.WaitAsync(token);
            try
            {
                if (token.IsCancellationRequested) return;

                var info = task.Info ?? FFmpegEngine.Probe(task.Url);
                string outPath = OutputPlanner.OutputPath(task, index, cfg);

                // 跳过已处理：输出存在且不旧于源文件
                if (cfg.SkipExisting && File.Exists(outPath) &&
                    File.GetLastWriteTimeUtc(outPath) >= File.GetLastWriteTimeUtc(task.Url))
                {
                    Log($"  ⏭ 已存在，跳过：{Path.GetFileName(outPath)}");
                    Dispatcher.UIThread.Post(() =>
                    {
                        task.Status = TaskStatus.Done;
                        task.Progress = 1;
                        task.OutputUrl = outPath;
                    });
                    lock (gate) { finished++; success++; }
                    Dispatcher.UIThread.Post(() => UpdateOverall(selected.Count, finished, running));
                    return;
                }

                var taskCfg = cfg.Clone();
                if (cfg.OutputFps > 0)
                {
                    var allowed = FrameRateCatalog.Options(info.Fps);
                    if (!allowed.Any(f => Math.Abs(f - cfg.OutputFps) < 0.01))
                    {
                        taskCfg.OutputFps = 0;
                        Log($"  ⚠️ {task.Name}：{FrameRateCatalog.Label(info.Fps)}fps 不支持输出为 {FrameRateCatalog.Label(cfg.OutputFps)}fps，已保持原始帧率");
                    }
                }

                Dispatcher.UIThread.Post(() =>
                {
                    task.Status = TaskStatus.Running;
                    task.Progress = 0;
                });

                var (w, h) = FFmpegEngine.OutputDimensions(info, taskCfg.OutputResolution);
                string pix = taskCfg.Force420Bit ? "yuv420p" : CodecMap.SafePixelFormat(info.PixFmt, CodecMap.Software(info.VideoCodec));
                string fpsLabel = taskCfg.OutputFps > 0 ? FrameRateCatalog.Label(taskCfg.OutputFps) : FrameRateCatalog.Label(info.Fps);

                Log("");
                Log($"▶ [{index + 1}/{total}] {task.Name}");
                Log($"  源参数：{info.Summary} · 机型 {taskCfg.LogType.ShortName()}");
                Log($"  输出规格：{w}×{h} · {fpsLabel}fps · {pix} · {(taskCfg.BitrateMode == BitrateMode.Original ? "源码率" : "压缩码率")}");

                Directory.CreateDirectory(Path.GetDirectoryName(outPath)!);

                var args = FFmpegEngine.BuildArguments(task.Url, outPath, info, taskCfg, lut, restore);
                Log("  命令：ffmpeg " + string.Join(" ", args));

                var sw = Stopwatch.StartNew();
                int status = await Task.Run(() => FFmpegEngine.Run(
                    args, info.Duration,
                    p => Dispatcher.UIThread.Post(() =>
                    {
                        task.Progress = p;
                        running[task.Id] = p;
                        UpdateOverall(selected.Count, finished, running);
                    }),
                    msg => Log(msg),
                    token, workDir), token);

                // 硬件编码器可能因驱动原因初始化失败，自动回退软件编码重试一次
                bool usedHardware = args.Any(a => a.EndsWith("_qsv") || a.EndsWith("_amf") || a.EndsWith("_nvenc"));
                if (status != 0 && usedHardware && !token.IsCancellationRequested)
                {
                    FFmpegEngine.HardwareBroken = true;
                    Log("  ⚠️ 硬件编码初始化失败（可能是驱动问题），本批次剩余文件将直接使用软件编码");
                    Log("  ⚠️ 正在用软件编码重试当前文件…");
                    var swArgs = FFmpegEngine.BuildArguments(task.Url, outPath, info, taskCfg,
                                                             lut, restore, forceSoftware: true);
                    status = await Task.Run(() => FFmpegEngine.Run(
                        swArgs, info.Duration,
                        p => Dispatcher.UIThread.Post(() =>
                        {
                            task.Progress = p;
                            running[task.Id] = p;
                            UpdateOverall(selected.Count, finished, running);
                        }),
                        msg => Log(msg),
                        token, workDir), token);
                }

                sw.Stop();

                running.TryRemove(task.Id, out _);
                lock (gate)
                {
                    finished++;
                    if (!token.IsCancellationRequested)
                    {
                        if (status == 0) success++; else failed++;
                    }
                }

                Dispatcher.UIThread.Post(() =>
                {
                    if (token.IsCancellationRequested)
                    {
                        task.Status = TaskStatus.Cancelled;
                        try { if (File.Exists(outPath)) File.Delete(outPath); } catch { }
                    }
                    else if (status == 0)
                    {
                        task.Status = TaskStatus.Done;
                        task.Progress = 1;
                        task.OutputUrl = outPath;
                        Log($"  ✅ {task.Name} → {Path.GetFileName(outPath)}（{sw.Elapsed.TotalSeconds:0.0} 秒）");
                    }
                    else
                    {
                        task.Status = TaskStatus.Failed;
                        task.Message = $"编码失败，退出码 {status}";
                        Log($"  ❌ 失败：{task.Name}（退出码 {status}）");
                        SetLogVisible(true);
                    }
                    UpdateOverall(selected.Count, finished, running);
                });
            }
            finally
            {
                semaphore.Release();
            }
        }).ToList();

        try { await Task.WhenAll(jobs); }
        catch (OperationCanceledException) { }

        try { Directory.Delete(workDir, true); } catch { }

        Log($"—— 全部结束：成功 {success}，失败 {failed} ——");

        _running = false;
        StartBtn.IsVisible = true;
        StopBtn.IsVisible = false;
        RetryBtn.IsVisible = _tasks.Any(t => t.Status == TaskStatus.Failed);
        AddBtn.IsEnabled = true;
        ClearBtn.IsEnabled = _tasks.Count > 0;
        LogToggleBtn.IsEnabled = true;
        OverallBar.Value = 1;
        PercentText.Text = "100%";
        StatusText.Text = "处理完成";

        // 完成后自动定位到第一个成品
        if (cfg.OpenFolderAfterFinish)
        {
            try
            {
                var first = selected.FirstOrDefault(x => x.HasOutput);
                if (first?.OutputUrl is string p)
                    Process.Start(new ProcessStartInfo("explorer.exe", $"/select,\"{p}\"")
                    { UseShellExecute = true });
            }
            catch { }
        }

        _batchCts?.Dispose();
        _batchCts = null;
    }

    /// <summary>粗估单个文件的输出体积（MB）</summary>
    private static double EstimateSizeMB(MediaInfo info, ExportSettings s)
    {
        double sec = info.Duration;
        if (sec <= 0) return 0;

        var (w, h) = FFmpegEngine.OutputDimensions(info, s.OutputResolution);
        double fps = s.OutputFps > 0 ? s.OutputFps : (info.Fps > 0 ? info.Fps : 30);

        // ProRes 422 HQ 基准约 220 Mbps @1080p30，按像素与帧率线性缩放
        if (s.CodecChoice == VideoCodecChoice.ProRes)
        {
            double mbps = 220.0 * (w * (double)h) / (1920.0 * 1080.0) * (fps / 30.0);
            return mbps * sec / 8.0;
        }

        int kbps = (s.BitrateMode == BitrateMode.Original && info.VideoBitrateKbps > 0)
            ? info.VideoBitrateKbps
            : FFmpegEngine.PlatformBitrate(w, h, fps, CodecMap.Software(info.VideoCodec));

        double audioKbps = info.HasAudio ? Math.Max(info.AudioBitrateKbps, 256) : 0;
        return (kbps + audioKbps) * sec / 8.0 / 1024.0;
    }

    private void UpdateOverall(int total, int finished, ConcurrentDictionary<Guid, double> running)
    {
        double sum = running.Values.Sum();
        double overall = total > 0 ? (finished + sum) / total : 0;
        overall = Math.Clamp(overall, 0, 1);
        OverallBar.Value = overall;
        PercentText.Text = $"{Math.Round(overall * 100)}%";
        if (_running) StatusText.Text = $"正在处理：{running.Count} 个文件";
    }

    private void OnStop(object? sender, RoutedEventArgs e)
    {
        _batchCts?.Cancel();
        Log("已请求停止…");
    }

    // MARK: - 日志

    private void Log(string line)
    {
        Dispatcher.UIThread.Post(() =>
        {
            _logs.Add(line);
            if (_logs.Count > 800) _logs.RemoveRange(0, _logs.Count - 800);
            LogBox.Text = string.Join(Environment.NewLine, _logs);
            LogBox.CaretIndex = LogBox.Text?.Length ?? 0;
        });
    }

    private void SetLogVisible(bool visible)
    {
        LogPane.IsVisible = visible;
        LogToggleBtn.Content = visible ? "收起日志" : "日志";
    }

    private void OnToggleLog(object? sender, RoutedEventArgs e) => SetLogVisible(!LogPane.IsVisible);

    private async void OnCopyLog(object? sender, RoutedEventArgs e)
    {
        try
        {
            var clipboard = Clipboard;
            if (clipboard != null) await clipboard.SetTextAsync(string.Join(Environment.NewLine, _logs));
        }
        catch { }
    }
}
