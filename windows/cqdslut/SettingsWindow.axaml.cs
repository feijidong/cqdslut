using System;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Serialization;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Platform.Storage;
using Avalonia.Styling;

namespace cqdslut;

public partial class SettingsWindow : Window
{
    private readonly ExportSettings _settings;
    private readonly Action _onChanged;
    private bool _suppress;

    private static readonly JsonSerializerOptions JsonOpts = new()
    {
        WriteIndented = true,
        Converters = { new JsonStringEnumConverter() }
    };

    public SettingsWindow(ExportSettings settings, Action onChanged)
    {
        _settings = settings;
        _onChanged = onChanged;

        InitializeComponent();
        SyncFromSettings();
    }

    // MARK: - 同步

    private void SyncFromSettings()
    {
        _suppress = true;

        LanguageCombo.ItemsSource = new[] { "简体中文", "English" };
        LanguageCombo.SelectedIndex = _settings.Language == Language.Zh ? 0 : 1;

        ThemeCombo.ItemsSource = new[] { "跟随系统", "浅色", "深色" };
        ThemeCombo.SelectedIndex = _settings.Theme switch
        {
            ThemeMode.Light => 1,
            ThemeMode.Dark => 2,
            _ => 0
        };

        OpenFolderCheck.IsChecked = _settings.OpenFolderAfterFinish;

        int rec = MainWindow.RecommendedConcurrency();
        ConcurrentCombo.ItemsSource = new[]
        {
            $"1 个", $"2 个（建议 {rec}）", "3 个", "4 个"
        };
        ConcurrentCombo.SelectedIndex = Math.Clamp(_settings.ConcurrentJobs - 1, 0, 3);
        ConcurrentHint.Text = $"本机 {Environment.ProcessorCount} 线程，建议同时处理 {rec} 个。" +
                              (Environment.ProcessorCount <= 8 ? "并行过多会因内存/磁盘竞争变慢。" : "");

        SkipExistingCheck.IsChecked = _settings.SkipExisting;
        OverwriteCheck.IsChecked = _settings.Overwrite;

        LocationCombo.ItemsSource = new[] { "源视频同目录", "源目录下的子文件夹", "指定目录" };
        LocationCombo.SelectedIndex = _settings.OutputLocation switch
        {
            OutputLocation.SourceSubfolder => 1,
            OutputLocation.Custom => 2,
            _ => 0
        };
        SubfolderBox.Text = _settings.OutputSubfolderName;
        UpdateLocationHint();

        NamingSuffix.IsChecked = _settings.NamingMode == NamingMode.Suffix;
        NamingSequence.IsChecked = _settings.NamingMode == NamingMode.Sequence;
        SuffixBox.Text = _settings.Suffix;
        BaseNameBox.Text = _settings.BaseName;
        StartBox.Text = _settings.StartIndex.ToString();
        DigitsBox.Text = _settings.Digits.ToString();
        UpdateNamingExample();

        AboutText.Text = $"cqdslut {AppVersion} · 本地离线运行，不上传任何素材\n" +
                         $"FFmpeg 引擎：{(FFmpegEngine.ExePath ?? "未找到")}";

        _suppress = false;
    }

    private static string AppVersion =>
        System.Reflection.Assembly.GetExecutingAssembly().GetName().Version?.ToString(3) ?? "1.0.0";

    private void UpdateLocationHint()
    {
        LocationHint.Text = _settings.OutputLocation switch
        {
            OutputLocation.SourceSubfolder =>
                $"成品会放进每个素材所在的 “{_settings.OutputSubfolderName}” 文件夹，原片不受影响。",
            OutputLocation.Custom =>
                string.IsNullOrWhiteSpace(_settings.OutputDir)
                    ? "尚未选择目录，将回退到源视频同目录。"
                    : $"输出到：{_settings.OutputDir}",
            _ => "成品与源视频放在同一目录，文件名靠后缀区分。"
        };
    }

    private void UpdateNamingExample()
    {
        string ext = "mp4";
        if (_settings.NamingMode == NamingMode.Suffix)
            NamingExample.Text = $"示例：C0001{_settings.Suffix}.{ext}";
        else
        {
            int width = Math.Clamp(_settings.Digits, 1, 6);
            string idx = (_settings.StartIndex).ToString(new string('0', width));
            NamingExample.Text = $"示例：{_settings.BaseName}_{idx}.{ext}";
        }
    }

    private void Commit()
    {
        _onChanged();
    }

    // MARK: - 事件

    private void OnLanguageChanged(object? sender, SelectionChangedEventArgs e)
    {
        if (_suppress) return;
        _settings.Language = LanguageCombo.SelectedIndex == 1 ? Language.En : Language.Zh;
        ApplyLanguage(_settings.Language);
        SaveHint.Text = "语言已切换";
        Commit();
    }

    /// <summary>切换界面语言：替换 Application 资源字典，界面即时刷新</summary>
    public static void ApplyLanguage(Language lang)
    {
        if (Application.Current == null) return;
        try
        {
            var uri = new Uri($"avares://cqdslut/Localization/{(lang == Language.En ? "en" : "zh")}.axaml");
            var dict = (Avalonia.Markup.Xaml.AvaloniaXamlLoader.Load(uri)) as Avalonia.Controls.ResourceDictionary;
            if (dict == null) return;
            var merged = Application.Current.Resources.MergedDictionaries;
            if (merged.Count > 0) merged[0] = dict;
            else merged.Add(dict);
        }
        catch { }
    }

    private void OnThemeChanged(object? sender, SelectionChangedEventArgs e)
    {
        if (_suppress) return;
        _settings.Theme = ThemeCombo.SelectedIndex switch
        {
            1 => ThemeMode.Light,
            2 => ThemeMode.Dark,
            _ => ThemeMode.System
        };
        ApplyTheme(_settings.Theme);
        SaveHint.Text = "外观已应用";
        Commit();
    }

    /// <summary>深色模式：Avalonia 需设置 Application.RequestedThemeVariant</summary>
    public static void ApplyTheme(ThemeMode mode)
    {
        if (Application.Current == null) return;
        Application.Current.RequestedThemeVariant = mode switch
        {
            ThemeMode.Light => ThemeVariant.Light,
            ThemeMode.Dark => ThemeVariant.Dark,
            _ => ThemeVariant.Default
        };
    }

    private void OnOpenFolderChanged(object? sender, RoutedEventArgs e)
    {
        if (_suppress) return;
        _settings.OpenFolderAfterFinish = OpenFolderCheck.IsChecked == true;
        Commit();
    }

    private void OnConcurrentChanged(object? sender, SelectionChangedEventArgs e)
    {
        if (_suppress) return;
        _settings.ConcurrentJobs = Math.Clamp(ConcurrentCombo.SelectedIndex + 1, 1, 4);
        Commit();
    }

    private void OnSkipExistingChanged(object? sender, RoutedEventArgs e)
    {
        if (_suppress) return;
        _settings.SkipExisting = SkipExistingCheck.IsChecked == true;
        Commit();
    }

    private void OnOverwriteChanged(object? sender, RoutedEventArgs e)
    {
        if (_suppress) return;
        _settings.Overwrite = OverwriteCheck.IsChecked == true;
        Commit();
    }

    private void OnLocationChanged(object? sender, SelectionChangedEventArgs e)
    {
        if (_suppress) return;
        _settings.OutputLocation = LocationCombo.SelectedIndex switch
        {
            1 => OutputLocation.SourceSubfolder,
            2 => OutputLocation.Custom,
            _ => OutputLocation.SourceFolder
        };
        UpdateLocationHint();
        Commit();
    }

    private void OnSubfolderChanged(object? sender, TextChangedEventArgs e)
    {
        if (_suppress) return;
        _settings.OutputSubfolderName = string.IsNullOrWhiteSpace(SubfolderBox.Text)
            ? "_lut" : SubfolderBox.Text!.Trim();
        UpdateLocationHint();
        Commit();
    }

    private async void OnPickCustomDir(object? sender, RoutedEventArgs e)
    {
        var dirs = await StorageProvider.OpenFolderPickerAsync(new FolderPickerOpenOptions
        {
            Title = "选择输出目录",
            AllowMultiple = false
        });
        var p = dirs.FirstOrDefault()?.TryGetLocalPath();
        if (string.IsNullOrEmpty(p)) return;
        _settings.OutputDir = p;
        UpdateLocationHint();
        Commit();
    }

    private void OnNamingChanged(object? sender, RoutedEventArgs e)
    {
        if (_suppress) return;
        _settings.NamingMode = NamingSuffix.IsChecked == true ? NamingMode.Suffix : NamingMode.Sequence;
        UpdateNamingExample();
        Commit();
    }

    private void OnSuffixChanged(object? sender, TextChangedEventArgs e)
    {
        if (_suppress) return;
        _settings.Suffix = SuffixBox.Text ?? "";
        UpdateNamingExample();
        Commit();
    }

    private void OnBaseNameChanged(object? sender, TextChangedEventArgs e)
    {
        if (_suppress) return;
        _settings.BaseName = string.IsNullOrWhiteSpace(BaseNameBox.Text) ? "output" : BaseNameBox.Text!.Trim();
        UpdateNamingExample();
        Commit();
    }

    private void OnStartChanged(object? sender, TextChangedEventArgs e)
    {
        if (_suppress) return;
        if (int.TryParse(StartBox.Text, out var v)) _settings.StartIndex = Math.Max(v, 0);
        UpdateNamingExample();
        Commit();
    }

    private void OnDigitsChanged(object? sender, TextChangedEventArgs e)
    {
        if (_suppress) return;
        if (int.TryParse(DigitsBox.Text, out var v)) _settings.Digits = Math.Clamp(v, 1, 6);
        UpdateNamingExample();
        Commit();
    }

    // MARK: - 高级

    private async void OnExportSettings(object? sender, RoutedEventArgs e)
    {
        var file = await StorageProvider.SaveFilePickerAsync(new FilePickerSaveOptions
        {
            Title = "导出设置",
            SuggestedFileName = "cqdslut-settings.json",
            DefaultExtension = "json",
            FileTypeChoices = new[]
            {
                new FilePickerFileType("JSON") { Patterns = new[] { "*.json" } }
            }
        });
        if (file == null) return;
        try
        {
            var json = JsonSerializer.Serialize(_settings, JsonOpts);
            await File.WriteAllTextAsync(file.Path.LocalPath, json);
            SaveHint.Text = "设置已导出";
        }
        catch (Exception ex)
        {
            SaveHint.Text = "导出失败：" + ex.Message;
        }
    }

    private async void OnImportSettings(object? sender, RoutedEventArgs e)
    {
        var files = await StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
        {
            Title = "导入设置",
            AllowMultiple = false,
            FileTypeFilter = new[]
            {
                new FilePickerFileType("JSON") { Patterns = new[] { "*.json" } }
            }
        });
        var path = files.FirstOrDefault()?.TryGetLocalPath();
        if (string.IsNullOrEmpty(path)) return;

        try
        {
            var json = await File.ReadAllTextAsync(path);
            var loaded = JsonSerializer.Deserialize<ExportSettings>(json, JsonOpts);
            if (loaded == null) { SaveHint.Text = "文件无法解析"; return; }

            // 保留界面偏好
            loaded.Theme = _settings.Theme;
            loaded.Language = _settings.Language;

            // LUT 路径校验：跨机器导入时路径常常不存在
            if (!string.IsNullOrEmpty(loaded.LutPath) && !File.Exists(loaded.LutPath))
                loaded.LutPath = "";
            if (!string.IsNullOrEmpty(loaded.RestoreLutPath) && !File.Exists(loaded.RestoreLutPath))
                loaded.RestoreLutPath = "";

            CopyInto(_settings, loaded);
            SyncFromSettings();
            Commit();
            SaveHint.Text = "设置已导入";
        }
        catch (Exception ex)
        {
            SaveHint.Text = "导入失败：" + ex.Message;
        }
    }

    private static void CopyInto(ExportSettings dst, ExportSettings src)
    {
        dst.LutPath = src.LutPath;
        dst.Strength = Math.Clamp(src.Strength, 0, 1);
        dst.LogType = src.LogType;
        dst.RestoreTo709 = src.RestoreTo709;
        dst.RestoreLutPath = src.RestoreLutPath;
        dst.OutputResolution = src.OutputResolution;
        dst.OutputFps = src.OutputFps;
        dst.BitrateMode = src.BitrateMode;
        dst.CodecChoice = src.CodecChoice;
        dst.Force420Bit = src.Force420Bit;
        dst.SkipExisting = src.SkipExisting;
        dst.OpenFolderAfterFinish = src.OpenFolderAfterFinish;
        dst.OutputLocation = src.OutputLocation;
        dst.OutputSubfolderName = src.OutputSubfolderName;
        dst.OutputDir = src.OutputDir;
        dst.NamingMode = src.NamingMode;
        dst.Suffix = src.Suffix;
        dst.BaseName = src.BaseName;
        dst.StartIndex = src.StartIndex;
        dst.Digits = src.Digits;
        dst.Overwrite = src.Overwrite;
        dst.ConcurrentJobs = src.ConcurrentJobs;
    }

    private void OnResetDefaults(object? sender, RoutedEventArgs e)
    {
        var theme = _settings.Theme;
        var lang = _settings.Language;
        var fresh = new ExportSettings { Theme = theme, Language = lang };
        CopyInto(_settings, fresh);
        SyncFromSettings();
        Commit();
        SaveHint.Text = "已恢复默认设置";
    }

    private void OnClose(object? sender, RoutedEventArgs e) => Close();
}
