using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.IO;
using System.Linq;
using System.Runtime.CompilerServices;

namespace cqdslut;

// MARK: - 枚举

public enum NamingMode { Suffix, Sequence }

public enum BitrateMode { Original, Compressed }

/// <summary>输出视频编码格式</summary>
public enum VideoCodecChoice { Follow, H264, H265, AV1, ProRes }

/// <summary>输出位置策略</summary>
public enum OutputLocation { SourceFolder, SourceSubfolder, Custom }

/// <summary>界面外观</summary>
public enum ThemeMode { System, Light, Dark }

/// <summary>界面语言</summary>
public enum Language { Zh, En }

public static class VideoCodecChoiceExt
{
    public static string Title(this VideoCodecChoice c) => c switch
    {
        VideoCodecChoice.H264   => "H.264 (AVC)",
        VideoCodecChoice.H265   => "H.265 (HEVC)",
        VideoCodecChoice.AV1    => "AV1",
        VideoCodecChoice.ProRes => "ProRes 422 HQ",
        _                       => "跟随源"
    };
}

public enum OutputResolution { Original, P720, P1080, P4K }

public enum LogType
{
    SonySLog3, SonySLog2, CanonCLog3, CanonCLog, NikonNLog,
    PanasonicVLog, FujiFLog, FujiFLog2, DjiDLog, DjiDLogM,
    AppleLog, XiaomiLog, Rec709
}

public static class LogTypeExt
{
    public static string Title(this LogType t) => t switch
    {
        LogType.SonySLog3    => "Sony S-Log3 / S-Gamut3",
        LogType.SonySLog2    => "Sony S-Log2 / S-Gamut",
        LogType.CanonCLog3   => "Canon C-Log3 / Cinema Gamut",
        LogType.CanonCLog    => "Canon C-Log / Cinema Gamut",
        LogType.NikonNLog    => "Nikon N-Log",
        LogType.PanasonicVLog=> "Panasonic V-Log / V-Gamut",
        LogType.FujiFLog     => "Fujifilm F-Log",
        LogType.FujiFLog2    => "Fujifilm F-Log2",
        LogType.DjiDLog      => "DJI D-Log",
        LogType.DjiDLogM     => "DJI D-Log M",
        LogType.AppleLog     => "Apple Log（iPhone 15 Pro 及以后）",
        LogType.XiaomiLog    => "小米 Log（Xiaomi）",
        _                    => "已是 Rec.709（普通视频）"
    };

    public static string ShortName(this LogType t) => t switch
    {
        LogType.SonySLog3    => "S-Log3",
        LogType.SonySLog2    => "S-Log2",
        LogType.CanonCLog3   => "C-Log3",
        LogType.CanonCLog    => "C-Log",
        LogType.NikonNLog    => "N-Log",
        LogType.PanasonicVLog=> "V-Log",
        LogType.FujiFLog     => "F-Log",
        LogType.FujiFLog2    => "F-Log2",
        LogType.DjiDLog      => "D-Log",
        LogType.DjiDLogM     => "D-Log M",
        LogType.AppleLog     => "Apple Log",
        LogType.XiaomiLog    => "小米 Log",
        _                    => "Rec.709"
    };

    /// 不再内置任何还原曲线：一律由用户提供厂商官方的 Log→Rec.709 LUT。
    /// 内置近似曲线的色彩与官方不符，容易被误用。
    public static bool HasBuiltinRestore(this LogType t) => false;

    public static bool IsLog(this LogType t) => t != LogType.Rec709;
}

public static class NamingModeExt
{
    public static string Title(this NamingMode m) => m switch
    {
        NamingMode.Suffix   => "原文件名 + 后缀",
        _                   => "统一文件名 + 编号"
    };
}

public static class BitrateModeExt
{
    public static string Title(this BitrateMode m) => m == BitrateMode.Original ? "原始" : "压缩";
}

public static class ResolutionExt
{
    public static string Title(this OutputResolution r) => r switch
    {
        OutputResolution.Original => "原始",
        OutputResolution.P720     => "720p",
        OutputResolution.P1080    => "1080p",
        _                         => "4K"
    };

    /// 目标短边像素；null 表示保持原始
    public static int? ShortSide(this OutputResolution r) => r switch
    {
        OutputResolution.Original => null,
        OutputResolution.P720     => 720,
        OutputResolution.P1080    => 1080,
        _                         => 2160
    };
}

// MARK: - 帧率规则

public static class FrameRateCatalog
{
    public static readonly double[] Standard =
    {
        23.976, 24, 25, 29.97, 30, 47.952, 48, 50, 59.94, 60, 100, 119.88, 120
    };

    /// 源帧率 → 可选的合法输出帧率（整数分频且落在标准帧率表内）
    /// 60 不能被误配成 59.94，所以要取「距离最近」的那个
    public static List<double> Options(double sourceFps)
    {
        var result = new List<double>();
        if (sourceFps <= 1) return result;

        for (int n = 1; n <= 4; n++)
        {
            double candidate = sourceFps / n;
            if (candidate < 10) continue;

            double best = Standard.OrderBy(s => Math.Abs(s - candidate)).First();
            if (Math.Abs(best - candidate) / candidate >= 0.012) continue;
            if (!result.Any(r => Math.Abs(r - best) < 0.001)) result.Add(best);
        }
        return result;
    }

    public static string Label(double fps)
    {
        if (Math.Abs(fps - Math.Round(fps)) < 0.005)
            return Math.Round(fps).ToString("0");
        return fps.ToString("0.###").TrimEnd('0').TrimEnd('.');
    }

    /// NTSC 系列用精确分数，避免长时间素材累积漂移
    public static string ExactString(double fps)
    {
        if (Math.Abs(fps - 23.976) < 0.005) return "24000/1001";
        if (Math.Abs(fps - 29.97)  < 0.005) return "30000/1001";
        if (Math.Abs(fps - 47.952) < 0.005) return "48000/1001";
        if (Math.Abs(fps - 59.94)  < 0.005) return "60000/1001";
        if (Math.Abs(fps - 119.88) < 0.005) return "120000/1001";
        return fps.ToString("0.######", System.Globalization.CultureInfo.InvariantCulture);
    }
}

// MARK: - 设置

public class ExportSettings
{
    public string LutPath { get; set; } = "";
    public double Strength { get; set; } = 1.0;
    public LogType LogType { get; set; } = LogType.SonySLog3;
    public bool RestoreTo709 { get; set; }
    public string RestoreLutPath { get; set; } = "";

    public NamingMode NamingMode { get; set; } = NamingMode.Suffix;
    public string Suffix { get; set; } = "_lut";
    public string BaseName { get; set; } = "output";
    public int Digits { get; set; } = 3;
    public int StartIndex { get; set; } = 1;

    public string OutputDir { get; set; } = "";
    public OutputLocation OutputLocation { get; set; } = OutputLocation.SourceFolder;
    public string OutputSubfolderName { get; set; } = "_lut";
    public bool SkipExisting { get; set; } = false;
    public bool OpenFolderAfterFinish { get; set; } = false;
    public bool Overwrite { get; set; } = true;
    public bool KeepMetadata { get; set; } = true;

    public OutputResolution OutputResolution { get; set; } = OutputResolution.Original;
    public double OutputFps { get; set; } = 0;          // 0 = 保持原始
    public BitrateMode BitrateMode { get; set; } = BitrateMode.Original;
    public bool Force420Bit { get; set; }
    public VideoCodecChoice CodecChoice { get; set; } = VideoCodecChoice.Follow;
    public int ConcurrentJobs { get; set; } = 2;

    // 界面偏好（与处理参数分开存，避免导入导出时互相污染）
    public ThemeMode Theme { get; set; } = ThemeMode.System;
    public Language Language { get; set; } = Language.Zh;

    public ExportSettings Clone() => (ExportSettings)MemberwiseClone();
}

// MARK: - 媒体信息

public class MediaInfo
{
    public double Duration { get; set; }
    public int Width { get; set; }
    public int Height { get; set; }
    public double Fps { get; set; }
    public string VideoCodec { get; set; } = "";
    public string VideoProfile { get; set; } = "";
    public string PixFmt { get; set; } = "yuv420p";
    public int VideoBitrateKbps { get; set; }
    public bool HasAudio { get; set; }
    public string AudioCodec { get; set; } = "";
    public int AudioBitrateKbps { get; set; }
    public string ColorRange { get; set; } = "";
    public string ColorSpace { get; set; } = "";
    public string ColorPrimaries { get; set; } = "";
    public string ColorTrc { get; set; } = "";
    public int Rotate { get; set; }

    public string Summary
    {
        get
        {
            if (Width <= 0) return "读取中…";
            var parts = new List<string> { $"{Width}×{Height}" };
            if (Fps > 0) parts.Add($"{Fps:0.##} fps");
            if (!string.IsNullOrEmpty(VideoCodec)) parts.Add(VideoCodec.ToUpperInvariant());
            parts.Add(PixFmt);
            if (VideoBitrateKbps > 0) parts.Add($"{VideoBitrateKbps / 1000.0:0.0} Mb/s");
            if (HasAudio) parts.Add($"音频 {AudioCodec}");
            return string.Join(" · ", parts);
        }
    }
}

// MARK: - 队列任务

public enum TaskStatus { Waiting, Probing, Running, Done, Failed, Cancelled }

public static class TaskStatusExt
{
    public static string Text(this TaskStatus s) => s switch
    {
        TaskStatus.Waiting   => "等待",
        TaskStatus.Probing   => "分析",
        TaskStatus.Running   => "处理中",
        TaskStatus.Done      => "完成",
        TaskStatus.Failed    => "失败",
        _                    => "已取消"
    };
}

public class VideoTask : INotifyPropertyChanged
{
    public Guid Id { get; } = Guid.NewGuid();
    public string Url { get; }
    public string Name => Path.GetFileName(Url);

    public VideoTask(string url) { Url = url; }

    private MediaInfo? _info;
    public MediaInfo? Info
    {
        get => _info;
        set { _info = value; Raise(); Raise(nameof(Summary)); }
    }

    private TaskStatus _status = TaskStatus.Waiting;
    public TaskStatus Status
    {
        get => _status;
        set { _status = value; Raise(); Raise(nameof(StatusText)); Raise(nameof(IsRunning)); }
    }

    public string StatusText => Status.Text();
    public bool IsRunning => Status == TaskStatus.Running;

    private double _progress;
    public double Progress
    {
        get => _progress;
        set { _progress = value; Raise(); }
    }

    private string _message = "";
    public string Message
    {
        get => _message;
        set { _message = value; Raise(); }
    }

    private string? _outputUrl;
    public string? OutputUrl
    {
        get => _outputUrl;
        set { _outputUrl = value; Raise(); Raise(nameof(HasOutput)); }
    }

    public bool HasOutput => !string.IsNullOrEmpty(OutputUrl);
    public string Summary => Info?.Summary ?? "读取参数…";

    public event PropertyChangedEventHandler? PropertyChanged;
    private void Raise([CallerMemberName] string? name = null)
        => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
}

// MARK: - 编码器映射

public static class CodecMap
{
    public static string Software(string codec) => codec.ToLowerInvariant() switch
    {
        "h264"   => "libx264",
        "hevc"   => "libx265",
        "prores" => "prores_ks",
        "mpeg4"  => "mpeg4",
        "vp9"    => "libvpx-vp9",
        "av1"    => "libsvtav1",
        _        => "libx264"
    };

    private static readonly Dictionary<string, HashSet<string>> Supported = new()
    {
        ["libx264"] = new() { "yuv420p","yuvj420p","yuv422p","yuvj422p","yuv444p","yuvj444p",
                              "nv12","nv16","nv21","yuv420p10le","yuv422p10le","yuv444p10le",
                              "gray","gray10le" },
        ["libx265"] = new() { "yuv420p","yuvj420p","yuv422p","yuvj422p","yuv444p","yuvj444p",
                              "gbrp","yuv420p10le","yuv422p10le","yuv444p10le","gbrp10le",
                              "yuv420p12le","yuv422p12le","yuv444p12le","gbrp12le","gray","gray10le" },
        ["prores_ks"] = new() { "yuv422p10le","yuv444p10le","yuva444p10le","yuv420p10le",
                                "yuv422p","yuv444p","yuv420p" },
    };

    public static string SafePixelFormat(string source, string encoder)
    {
        if (!Supported.TryGetValue(encoder, out var list)) return "yuv420p";
        if (list.Contains(source)) return source;

        bool highBit = source.Contains("10") || source.Contains("12") || source.Contains("16");
        if (highBit)
        {
            foreach (var c in new[] { "yuv422p10le", "yuv420p10le" })
                if (list.Contains(c)) return c;
        }
        foreach (var c in new[] { "yuv422p", "yuv420p" })
            if (list.Contains(c)) return c;
        return "yuv420p";
    }
}

// MARK: - 参数预设

/// 一套可复用的调色参数（不含队列、输出目录等环境相关项）
public class Preset
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string Name { get; set; } = "";
    public string LutPath { get; set; } = "";
    public double Strength { get; set; } = 1.0;
    public LogType LogType { get; set; }
    public bool RestoreTo709 { get; set; }
    public string RestoreLutPath { get; set; } = "";
    public OutputResolution OutputResolution { get; set; }
    public double OutputFps { get; set; }
    public BitrateMode BitrateMode { get; set; }
    public VideoCodecChoice CodecChoice { get; set; }
    public bool Force420Bit { get; set; }

    public static Preset From(ExportSettings s, string? name = null)
    {
        string auto = string.IsNullOrEmpty(s.LutPath)
            ? "未命名预设"
            : $"{Path.GetFileNameWithoutExtension(s.LutPath)} · {Math.Round(s.Strength * 100)}%";
        return new Preset
        {
            Name = string.IsNullOrWhiteSpace(name) ? auto : name!,
            LutPath = s.LutPath,
            Strength = s.Strength,
            LogType = s.LogType,
            RestoreTo709 = s.RestoreTo709,
            RestoreLutPath = s.RestoreLutPath,
            OutputResolution = s.OutputResolution,
            OutputFps = s.OutputFps,
            BitrateMode = s.BitrateMode,
            CodecChoice = s.CodecChoice,
            Force420Bit = s.Force420Bit
        };
    }

    public void ApplyTo(ExportSettings s)
    {
        s.LutPath = LutPath;
        s.Strength = Strength;
        s.LogType = LogType;
        s.RestoreTo709 = RestoreTo709;
        s.RestoreLutPath = RestoreLutPath;
        s.OutputResolution = OutputResolution;
        s.OutputFps = OutputFps;
        s.BitrateMode = BitrateMode;
        s.CodecChoice = CodecChoice;
        s.Force420Bit = Force420Bit;
    }
}
