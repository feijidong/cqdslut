using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;

namespace cqdslut;

/// <summary>ffmpeg 探测、命令构建与执行（与 macOS 版逻辑一致）</summary>
public static class FFmpegEngine
{
    public static string? ExePath { get; private set; }

    public static void Initialize(string? overridePath = null)
    {
        if (!string.IsNullOrWhiteSpace(overridePath) && File.Exists(overridePath))
        {
            ExePath = overridePath;
            return;
        }

        var local = Path.Combine(AppContext.BaseDirectory, "ffmpeg.exe");
        if (File.Exists(local)) { ExePath = local; return; }

        var pathEnv = Environment.GetEnvironmentVariable("PATH") ?? "";
        foreach (var dir in pathEnv.Split(Path.PathSeparator))
        {
            if (string.IsNullOrWhiteSpace(dir)) continue;
            try
            {
                var p = Path.Combine(dir.Trim(), "ffmpeg.exe");
                if (File.Exists(p)) { ExePath = p; return; }
            }
            catch { }
        }
        ExePath = null;
    }

    /// <summary>
    /// ffmpeg 滤镜参数里的 LUT 路径。
    /// 只返回文件名，由调用方把进程工作目录设为 LUT 所在目录。
    /// 原因：FFmpeg 4.1 无法正确解析滤镜参数里的 "C:/..."（冒号是参数分隔符），
    /// 会报 "Unable to parse option value ... as image size"。
    /// </summary>
    private static string FilterPath(string path) => Path.GetFileName(path);

    // MARK: - 探测

    public static MediaInfo Probe(string file)
    {
        var info = new MediaInfo();
        if (ExePath == null || !File.Exists(file)) return info;

        try
        {
            var psi = new ProcessStartInfo(ExePath)
            {
                RedirectStandardError = true,
                RedirectStandardOutput = true,
                UseShellExecute = false,
                CreateNoWindow = true,
                StandardErrorEncoding = Encoding.UTF8,
            };
            psi.ArgumentList.Add("-hide_banner");
            psi.ArgumentList.Add("-i");
            psi.ArgumentList.Add(file);

            using var p = Process.Start(psi);
            if (p == null) return info;
            string err = p.StandardError.ReadToEnd();
            p.WaitForExit();
            return MediaParser.Parse(err);
        }
        catch
        {
            return info;
        }
    }

    // MARK: - 滤镜链

    public static string? BuildFilterChain(MediaInfo info, ExportSettings s,
                                           string? lutFile, string? builtinLut, string outPixFmt)
    {
        var pre = new List<string>();

        if (s.OutputResolution.ShortSide() is int shortSide)
        {
            if (ScaleFilter(info, shortSide) is string scale) pre.Add(scale);
        }

        if (s.RestoreTo709 && builtinLut != null)
            pre.Add($"lut3d=file='{FilterPath(builtinLut)}':interp=tetrahedral");

        var post = new List<string>();
        if (s.OutputFps > 0 && Math.Abs(s.OutputFps - info.Fps) > 0.01)
            post.Add($"fps={FrameRateCatalog.ExactString(s.OutputFps)}");
        post.Add($"format={outPixFmt}");

        string head = pre.Count == 0 ? "[0:v]" : $"[0:v]{string.Join(",", pre)},";
        string tail = string.Join(",", post);

        double strength = Math.Clamp(s.Strength, 0, 1);

        if (lutFile == null || strength <= 0.0005)
        {
            if (pre.Count == 0 && post.Count == 1) return null;
            return $"{head}{tail}[vout]";
        }

        string lut = $"lut3d=file='{FilterPath(lutFile)}':interp=tetrahedral";

        if (strength >= 0.9995)
            return $"{head}{lut},{tail}[vout]";

        // blend 的 all_opacity 是「第一个输入」的权重，
        // 所以调色结果必须放前面，否则 100% 强度会输出原图
        string opacity = strength.ToString("0.0000", CultureInfo.InvariantCulture);
        return $"{head}split=2[base][tmp];[tmp]{lut}[graded];" +
               $"[graded][base]blend=all_mode=normal:all_opacity={opacity},{tail}[vout]";
    }

    private static string? ScaleFilter(MediaInfo info, int shortSide)
    {
        bool rotated = info.Rotate == 90 || info.Rotate == 270;
        int w = rotated ? info.Height : info.Width;
        int h = rotated ? info.Width : info.Height;
        if (w <= 0 || h <= 0) return null;
        if (Math.Min(w, h) == shortSide) return null;

        return w >= h
            ? $"scale=-2:{shortSide}:flags=lanczos,setsar=1"
            : $"scale={shortSide}:-2:flags=lanczos,setsar=1";
    }

    /// <summary>预览用：一次解码输出「原图」和「套 LUT 图」两路，最长边限 1920</summary>
    public static (string graph, bool hasGrade) BuildPreviewGraph(
        ExportSettings s, string? lutFile, string? builtinLut)
    {
        string baseScale = "[0:v]scale='min(1920,iw)':-2:flags=fast_bilinear,setsar=1";

        if (lutFile == null || s.Strength <= 0.0005)
            return ($"{baseScale},format=yuv420p[ov]", false);

        var pre = new List<string>();
        if (s.RestoreTo709 && builtinLut != null)
            pre.Add($"lut3d=file='{FilterPath(builtinLut)}':interp=tetrahedral");

        string lut = $"lut3d=file='{FilterPath(lutFile)}':interp=tetrahedral";
        string opacity = Math.Clamp(s.Strength, 0, 1).ToString("0.0000", CultureInfo.InvariantCulture);

        var sb = new StringBuilder();
        sb.Append($"{baseScale},split=3[o][a][b];");
        sb.Append("[b]");
        if (pre.Count > 0) sb.Append(string.Join(",", pre)).Append(',');
        sb.Append(lut).Append("[l];");
        sb.Append($"[l][a]blend=all_mode=normal:all_opacity={opacity},format=yuv420p[gv];");
        sb.Append("[o]format=yuv420p[ov]");
        return (sb.ToString(), true);
    }

    // MARK: - 参数构建

    public static List<string> BuildArguments(string input, string output, MediaInfo info,
                                              ExportSettings s, string? lutFile, string? builtinLut,
                                              bool forceSoftware = false)
    {
        var args = new List<string> { "-hide_banner", "-nostdin" };
        args.Add(s.Overwrite ? "-y" : "-n");
        args.Add("-i"); args.Add(input);

        string outPixFmt = s.Force420Bit ? "yuv420p" : CodecMap.SafePixelFormat(info.PixFmt,
            CodecMap.Software(info.VideoCodec));

        // ProRes 标准只有 4:2:2 / 4:4:4，4:2:0 是不合规的
        if (s.CodecChoice == VideoCodecChoice.ProRes)
            outPixFmt = "yuv422p10le";
        string encoder = forceSoftware
            ? CodecMap.Software(info.VideoCodec)
            : SelectEncoder(info, s, outPixFmt);

        string? chain = BuildFilterChain(info, s, lutFile, builtinLut, outPixFmt);
        if (chain != null)
        {
            args.Add("-filter_complex"); args.Add(chain);
            args.Add("-map"); args.Add("[vout]");
        }
        else
        {
            args.Add("-map"); args.Add("0:v:0");
        }
        if (info.HasAudio) { args.Add("-map"); args.Add("0:a?"); }

        args.Add("-c:v"); args.Add(encoder);

        int? target = TargetBitrate(info, s, encoder);
        if (encoder.StartsWith("prores"))
        {
            args.Add("-profile:v"); args.Add("3");
        }
        else if (target is int b)
        {
            int maxRate = s.BitrateMode == BitrateMode.Compressed ? b * 4 / 3 : b * 3 / 2;
            args.Add("-b:v"); args.Add($"{b}k");
            args.Add("-maxrate"); args.Add($"{maxRate}k");
            args.Add("-bufsize"); args.Add($"{b * 2}k");
        }
        else
        {
            args.Add("-crf"); args.Add("18");
        }

        if (encoder is "libx264" or "libx265")
        {
            args.Add("-preset"); args.Add("medium");
        }
        else if (IsHardwareEncoder(encoder))
        {
            // 硬件编码器码率控制：QSV/AMF/NVENC 都认 b:v，preset 名各不相同就不传了
            if (encoder.EndsWith("_nvenc")) { args.Add("-rc"); args.Add("vbr"); }
        }
        else if (encoder == "libsvtav1")
        {
            args.Add("-preset"); args.Add("10");        // 数字越大越快
        }
        else if (encoder == "libaom-av1")
        {
            args.Add("-cpu-used"); args.Add("8");       // 尽量快，否则慢到不可用
            args.Add("-row-mt"); args.Add("1");
        }
        if (encoder == "libx265")
        {
            args.Add("-x265-params"); args.Add("log-level=error");
        }

        // profile 必须按「输出编码格式」推导：源 H.264 输出 H.265 时，
        // 把 high（H.264 的 profile）传给 x265 会报 "unknown profile <high>"
        string outCodecTag = s.CodecChoice switch
        {
            VideoCodecChoice.H264   => "h264",
            VideoCodecChoice.H265   => "hevc",
            VideoCodecChoice.AV1    => "av1",
            VideoCodecChoice.ProRes => "prores",
            _                       => (info.VideoCodec ?? "h264").ToLowerInvariant()
        };

        if (ProfileArgument(outCodecTag, info.VideoProfile, encoder, outPixFmt) is string profile)
        {
            args.Add("-profile:v"); args.Add(profile);
        }

        args.Add("-pix_fmt"); args.Add(outPixFmt);

        if (!string.IsNullOrEmpty(info.ColorRange))     { args.Add("-color_range");     args.Add(info.ColorRange); }
        if (!string.IsNullOrEmpty(info.ColorSpace))     { args.Add("-colorspace");      args.Add(info.ColorSpace); }
        if (!string.IsNullOrEmpty(info.ColorPrimaries)) { args.Add("-color_primaries"); args.Add(info.ColorPrimaries); }
        if (!string.IsNullOrEmpty(info.ColorTrc))       { args.Add("-color_trc");       args.Add(info.ColorTrc); }

        string ext = Path.GetExtension(output).TrimStart('.').ToLowerInvariant();

        // 音频：容器装得下就直通，装不下（典型是 MP4 + PCM）就转 AAC
        if (info.HasAudio)
        {
            if (AudioCopySafe(info.AudioCodec, ext))
            {
                args.Add("-c:a"); args.Add("copy");
            }
            else
            {
                args.Add("-c:a"); args.Add("aac");
                args.Add("-b:a"); args.Add("256k");
            }
        }
        else { args.Add("-an"); }

        if (s.KeepMetadata) { args.Add("-map_metadata"); args.Add("0"); }

        if (ext is "mp4" or "m4v") { args.Add("-movflags"); args.Add("+faststart"); }

        args.Add("-progress"); args.Add("pipe:1");
        args.Add("-nostats");
        args.Add(output);
        return args;
    }

    /// <summary>profile 必须与像素格式匹配，否则编码器直接打不开（4:2:2 交给编码器自动选）</summary>
    private static string? ProfileArgument(string codec, string profile, string encoder, string pixFmt)
    {
        if (encoder.StartsWith("prores")) return null;

        bool highBit = pixFmt.Contains("10") || pixFmt.Contains("12") || pixFmt.Contains("16");
        bool is422 = pixFmt.Contains("422");
        bool is444 = pixFmt.Contains("444");

        if (codec == "h264")
        {
            if (is422 || is444) return null;
            return highBit ? "high10" : "high";
        }
        if (codec == "hevc")
        {
            if (is422 || is444) return null;
            return highBit ? "main10" : "main";
        }
        return null;
    }

    private static HashSet<string>? _hwEncoders;

    /// <summary>硬件编码本次会话已确认不可用（驱动缺失等），后续直接走软编</summary>
    public static bool HardwareBroken { get; set; }

    private static HashSet<string>? _allEncoders;

    /// <summary>ffmpeg -encoders 的完整列表（用于判断 libsvtav1 之类是否存在）</summary>
    public static HashSet<string> AllEncoders()
    {
        if (_allEncoders != null) return _allEncoders;
        _allEncoders = new HashSet<string>();
        if (ExePath == null) return _allEncoders;
        try
        {
            var psi = new ProcessStartInfo(ExePath)
            {
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                UseShellExecute = false,
                CreateNoWindow = true
            };
            psi.ArgumentList.Add("-hide_banner");
            psi.ArgumentList.Add("-encoders");
            using var p = Process.Start(psi);
            if (p == null) return _allEncoders;
            string output = p.StandardOutput.ReadToEnd() + p.StandardError.ReadToEnd();
            p.WaitForExit();
            foreach (var line in output.Split('\n'))
            {
                var t = line.Trim();
                if (t.Length < 8 || t[0] != 'V') continue;
                var parts = t.Split(new[] { ' ' }, StringSplitOptions.RemoveEmptyEntries);
                if (parts.Length >= 2) _allEncoders.Add(parts[1]);
            }
        }
        catch { }
        return _allEncoders;
    }

    /// <summary>检测本机 ffmpeg 支持哪些硬件编码器（只表示编译进去了，驱动是否可用需实测）</summary>
    public static HashSet<string> AvailableHardwareEncoders()
    {
        if (_hwEncoders != null) return _hwEncoders;
        _hwEncoders = new HashSet<string>();
        if (ExePath == null) return _hwEncoders;

        try
        {
            var psi = new ProcessStartInfo(ExePath)
            {
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                UseShellExecute = false,
                CreateNoWindow = true
            };
            psi.ArgumentList.Add("-hide_banner");
            psi.ArgumentList.Add("-encoders");
            using var p = Process.Start(psi);
            if (p == null) return _hwEncoders;
            string output = p.StandardOutput.ReadToEnd() + p.StandardError.ReadToEnd();
            p.WaitForExit();

            foreach (var name in new[] { "h264_qsv", "h264_amf", "h264_nvenc",
                                          "hevc_qsv", "hevc_amf", "hevc_nvenc" })
                if (output.Contains(name)) _hwEncoders.Add(name);
        }
        catch { }
        return _hwEncoders;
    }

    /// <summary>选择编码器：硬件只支持 8bit 4:2:0，其他像素格式自动回退软编</summary>
    public static string SelectEncoder(MediaInfo info, ExportSettings s, string outPixFmt)
    {
        // 显式指定了编码格式时，先定下目标 codec
        if (s.CodecChoice == VideoCodecChoice.ProRes) return "prores_ks";

        if (s.CodecChoice == VideoCodecChoice.AV1)
        {
            var all = AllEncoders();
            if (all.Contains("libsvtav1")) return "libsvtav1";
            if (all.Contains("libaom-av1")) return "libaom-av1";
            return CodecMap.Software(info.VideoCodec);   // 没有 AV1 编码器就回退
        }

        string codec = s.CodecChoice switch
        {
            VideoCodecChoice.H264 => "h264",
            VideoCodecChoice.H265 => "hevc",
            _                     => (info.VideoCodec ?? "h264").ToLowerInvariant()
        };
        bool isHevc = codec == "hevc";
        string software = CodecMap.Software(codec);

        // 固定策略：能用硬件就用（快 3~5 倍），驱动异常时自动回退软件
        if (HardwareBroken) return software;

        // 硬件编码器基本只吃 nv12 / p010，10bit 4:2:2 之类直接回退
        bool hwPixelOk = outPixFmt is "yuv420p" or "nv12" or "p010le";
        if (!hwPixelOk) return software;

        var hw = AvailableHardwareEncoders();
        string prefix = isHevc ? "hevc" : "h264";
        foreach (var candidate in new[] { $"{prefix}_qsv", $"{prefix}_amf", $"{prefix}_nvenc" })
            if (hw.Contains(candidate)) return candidate;

        return software;
    }

    public static bool IsHardwareEncoder(string encoder)
        => encoder.EndsWith("_qsv") || encoder.EndsWith("_amf") || encoder.EndsWith("_nvenc");

    /// <summary>音频流能否直接复制进目标容器（MP4 不支持 PCM / FLAC / Opus 等）</summary>
    public static bool AudioCopySafe(string codec, string ext)
    {
        var c = (codec ?? "").ToLowerInvariant();
        if (string.IsNullOrEmpty(c)) return true;

        if (ext is "mp4" or "m4v")
            return c is "aac" or "mp3" or "ac3" or "eac3" or "alac";

        if (ext == "webm")
            return c is "opus" or "vorbis";

        return true;   // mov / mkv / avi 基本都能装
    }

    private static int? TargetBitrate(MediaInfo info, ExportSettings s, string encoder)
    {
        if (s.BitrateMode == BitrateMode.Original)
            return info.VideoBitrateKbps > 0 ? info.VideoBitrateKbps : null;

        var (w, h) = OutputDimensions(info, s.OutputResolution);
        double fps = s.OutputFps > 0 ? s.OutputFps : (info.Fps > 0 ? info.Fps : 30);
        int platform = PlatformBitrate(w, h, fps, encoder);

        if (info.VideoBitrateKbps > 0) return Math.Min(info.VideoBitrateKbps, platform);
        return platform;
    }

    public static int PlatformBitrate(int width, int height, double fps, string encoder)
    {
        double pixels = Math.Max(width, 1) * (double)Math.Max(height, 1);
        double reference = 1920.0 * 1080.0;
        double mbps = 8.0 * (pixels / reference);

        if (fps > 60) mbps *= 2.0;
        else if (fps > 30) mbps *= 1.5;

        if (encoder.Contains("265") || encoder.Contains("hevc")) mbps *= 0.72;
        mbps *= 1.1;

        return Math.Max((int)(mbps * 1000), 2000);
    }

    public static (int w, int h) OutputDimensions(MediaInfo info, OutputResolution res)
    {
        bool rotated = info.Rotate == 90 || info.Rotate == 270;
        int w = rotated ? info.Height : info.Width;
        int h = rotated ? info.Width : info.Height;
        if (w <= 0 || h <= 0) return (1920, 1080);

        if (res.ShortSide() is not int shortSide) return (w, h);
        if (Math.Min(w, h) == shortSide) return (w, h);

        double factor = shortSide / (double)Math.Min(w, h);
        int nw = (int)Math.Round(w * factor);
        int nh = (int)Math.Round(h * factor);
        nw -= nw % 2; nh -= nh % 2;
        return (Math.Max(nw, 2), Math.Max(nh, 2));
    }

    // MARK: - 执行

    public static int Run(List<string> args, double duration,
                          Action<double>? onProgress = null,
                          Action<string>? onLog = null,
                          CancellationToken ct = default,
                          string? workingDirectory = null)
    {
        if (ExePath == null) return -1;

        var psi = new ProcessStartInfo(ExePath)
        {
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            UseShellExecute = false,
            CreateNoWindow = true,
            StandardOutputEncoding = Encoding.UTF8,
            StandardErrorEncoding = Encoding.UTF8,
        };
        if (!string.IsNullOrEmpty(workingDirectory))
            psi.WorkingDirectory = workingDirectory;
        foreach (var a in args) psi.ArgumentList.Add(a);

        using var proc = new Process { StartInfo = psi };
        var errLines = new List<string>();
        var gate = new object();
        double lastP = -1;
        DateTime lastReport = DateTime.MinValue;

        proc.OutputDataReceived += (_, e) =>
        {
            if (e.Data == null) return;
            if (!e.Data.StartsWith("out_time_us=")) return;
            if (!double.TryParse(e.Data.AsSpan(12), NumberStyles.Any, CultureInfo.InvariantCulture, out var us)) return;
            if (duration <= 0) return;

            double p = Math.Clamp(us / (duration * 1_000_000.0), 0, 1);
            DateTime now = DateTime.UtcNow;
            bool report;
            lock (gate)
            {
                report = (now - lastReport).TotalMilliseconds > 80 && p - lastP > 0.001;
                if (report) { lastReport = now; lastP = p; }
            }
            if (report) onProgress?.Invoke(p);
        };

        proc.ErrorDataReceived += (_, e) =>
        {
            if (e.Data == null) return;
            lock (gate)
            {
                errLines.Add(e.Data);
                if (errLines.Count > 80) errLines.RemoveRange(0, errLines.Count - 80);
            }
        };

        try
        {
            proc.Start();
            proc.BeginOutputReadLine();
            proc.BeginErrorReadLine();
        }
        catch (Exception ex)
        {
            onLog?.Invoke($"无法启动引擎：{ex.Message}");
            return -1;
        }

        using (ct.Register(() => { try { proc.Kill(true); } catch { } }))
        {
            proc.WaitForExit();
        }

        int status = proc.ExitCode;
        if (status != 0)
        {
            List<string> snapshot;
            lock (gate) snapshot = errLines.ToList();

            var keys = new[] { "[error]", "doesn't support", "error setting", "incompatible",
                               "not supported", "could not open", "invalid argument", "no such filter" };
            var important = snapshot.Where(l =>
            {
                var lower = l.ToLowerInvariant();
                return keys.Any(k => lower.Contains(k));
            }).TakeLast(6).ToList();

            var report = new List<string>();
            if (important.Count > 0)
            {
                report.Add("—— 关键错误 ——");
                report.AddRange(important);
            }
            report.Add("—— 末尾日志 ——");
            report.AddRange(snapshot.TakeLast(8));
            onLog?.Invoke(string.Join(Environment.NewLine, report));
        }
        return status;
    }
}

// MARK: - ffmpeg -i 输出解析

public static class MediaParser
{
    public static MediaInfo Parse(string text)
    {
        var info = new MediaInfo();

        var dur = Regex.Match(text, @"Duration:\s*(\d+):(\d+):([\d.]+)");
        if (dur.Success)
        {
            double h = double.Parse(dur.Groups[1].Value, CultureInfo.InvariantCulture);
            double m = double.Parse(dur.Groups[2].Value, CultureInfo.InvariantCulture);
            double sec = double.Parse(dur.Groups[3].Value, CultureInfo.InvariantCulture);
            info.Duration = h * 3600 + m * 60 + sec;
        }

        foreach (var line in text.Split('\n'))
        {
            if (!line.Contains("Stream #")) continue;

            if (line.Contains("Video:") && info.Width == 0)
            {
                var c = Regex.Match(line, @"Video:\s*([a-zA-Z0-9_]+)");
                if (c.Success) info.VideoCodec = c.Groups[1].Value.ToLowerInvariant();

                var p = Regex.Match(line, @"Video:\s*[a-zA-Z0-9_]+\s*\(([^)]*)\)");
                if (p.Success) info.VideoProfile = p.Groups[1].Value;

                var pf = Regex.Match(line, @"\s(yuv[a-z0-9]*|gbr[a-z0-9]*|rgb[a-z0-9]*|gray[a-z0-9]*|nv[0-9]+|p0[0-9]+[a-z]*)\b(?:\(([^)]*)\))?");
                if (pf.Success)
                {
                    info.PixFmt = pf.Groups[1].Value;
                    if (pf.Groups[2].Success && pf.Groups[2].Value.Length > 0)
                        ParseColorDesc(pf.Groups[2].Value, info);
                }

                var res = Regex.Match(line, @"[ ,](\d{2,5})x(\d{2,5})[ ,\[]");
                if (res.Success)
                {
                    info.Width = int.Parse(res.Groups[1].Value);
                    info.Height = int.Parse(res.Groups[2].Value);
                }

                var fps = Regex.Match(line, @"([\d.]+)\s*fps");
                if (fps.Success) info.Fps = double.Parse(fps.Groups[1].Value, CultureInfo.InvariantCulture);

                var br = Regex.Match(line, @"(\d+)\s*kb/s");
                if (br.Success) info.VideoBitrateKbps = int.Parse(br.Groups[1].Value);
            }

            if (line.Contains("Audio:") && !info.HasAudio)
            {
                info.HasAudio = true;
                var a = Regex.Match(line, @"Audio:\s*([a-zA-Z0-9_]+)");
                if (a.Success) info.AudioCodec = a.Groups[1].Value.ToLowerInvariant();
                var abr = Regex.Match(line, @"(\d+)\s*kb/s");
                if (abr.Success) info.AudioBitrateKbps = int.Parse(abr.Groups[1].Value);
            }
        }

        var rot = Regex.Match(text, @"rotate\s*:\s*(-?\d+)");
        if (rot.Success && int.TryParse(rot.Groups[1].Value, out var r))
            info.Rotate = Math.Abs(r) % 360;

        return info;
    }

    private static void ParseColorDesc(string desc, MediaInfo info)
    {
        foreach (var raw in desc.Split(','))
        {
            var t = raw.Trim().ToLowerInvariant();
            if (t is "tv" or "limited") info.ColorRange = "tv";
            else if (t is "pc" or "full") info.ColorRange = "pc";
            else if (t.Contains('/'))
            {
                var p = t.Split('/');
                if (p.Length >= 3)
                {
                    info.ColorSpace = p[0];
                    info.ColorPrimaries = p[1];
                    info.ColorTrc = p[2];
                }
            }
            else if (t is "bt709" or "bt2020nc" or "bt2020c" or "smpte170m" or "bt470bg" or "smpte240m" or "fcc")
            {
                if (string.IsNullOrEmpty(info.ColorSpace)) info.ColorSpace = t;
            }
            else if (t is "bt2020" or "smpte431" or "smpte432" or "film")
            {
                if (string.IsNullOrEmpty(info.ColorPrimaries)) info.ColorPrimaries = t;
            }
            else if (t is "smpte2084" or "arib-std-b67" or "iec61966-2-1" or "linear")
            {
                if (string.IsNullOrEmpty(info.ColorTrc)) info.ColorTrc = t;
            }
        }
    }
}

// MARK: - 输出命名

public static class OutputPlanner
{
    public static string OutputExtension(string sourceExt, string codec, VideoCodecChoice choice)
    {
        var e = sourceExt.TrimStart('.').ToLowerInvariant();

        // ProRes 只能装进 mov/mkv，mp4 装不下（会报 could not find tag for codec prores）
        if (choice == VideoCodecChoice.ProRes) return "mov";

        // AV1 限制在支持它的容器里
        if (choice == VideoCodecChoice.AV1)
            return e is "mp4" or "mkv" or "webm" ? e : "mp4";

        if (e is "mp4" or "mov" or "m4v" or "mkv" or "webm") return e;
        if (codec.Equals("prores", StringComparison.OrdinalIgnoreCase)) return "mov";
        return "mp4";
    }

    public static string OutputPath(VideoTask task, int sequenceIndex, ExportSettings s)
    {
        string ext = OutputExtension(Path.GetExtension(task.Url),
                                     task.Info?.VideoCodec ?? "h264",
                                     s.CodecChoice);

        string sourceDir = Path.GetDirectoryName(task.Url)
                           ?? Environment.GetFolderPath(Environment.SpecialFolder.MyVideos);

        string directory = s.OutputLocation switch
        {
            OutputLocation.SourceSubfolder => Path.Combine(sourceDir,
                string.IsNullOrWhiteSpace(s.OutputSubfolderName) ? "_lut" : s.OutputSubfolderName),
            OutputLocation.Custom => string.IsNullOrWhiteSpace(s.OutputDir) ? sourceDir : s.OutputDir,
            _ => sourceDir
        };

        string baseName = s.NamingMode == NamingMode.Suffix
            ? Path.GetFileNameWithoutExtension(task.Url) + s.Suffix
            : $"{s.BaseName}_{(s.StartIndex + sequenceIndex).ToString(new string('0', Math.Clamp(s.Digits, 1, 6)))}";

        foreach (var ch in Path.GetInvalidFileNameChars())
            baseName = baseName.Replace(ch, '-');

        string candidate = Path.Combine(directory, $"{baseName}.{ext}");

        if (!s.Overwrite)
        {
            int counter = 2;
            while (File.Exists(candidate) && counter <= 999)
            {
                candidate = Path.Combine(directory, $"{baseName}_{counter}.{ext}");
                counter++;
            }
        }
        return candidate;
    }
}
