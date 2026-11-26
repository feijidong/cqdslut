import Foundation

// MARK: - 正则小工具

private func captureGroups(_ pattern: String, in text: String) -> [String]? {
    guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
    let ns = text as NSString
    guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
    var out: [String] = []
    for i in 1..<m.numberOfRanges {
        let r = m.range(at: i)
        out.append(r.location == NSNotFound ? "" : ns.substring(with: r))
    }
    return out
}

// MARK: - ffmpeg -i 输出解析

enum MediaParser {

    static func parse(_ text: String) -> MediaInfo {
        var info = MediaInfo()

        // 总时长
        if let g = captureGroups(#"Duration:\s*(\d+):(\d+):([\d.]+)"#, in: text),
           g.count >= 3, let h = Double(g[0]), let m = Double(g[1]), let s = Double(g[2]) {
            info.duration = h * 3600 + m * 60 + s
        }

        // 逐行找首条视频/音频流
        for line in text.components(separatedBy: .newlines) where line.contains("Stream #") {

            if line.contains("Video:"), info.width == 0 {
                if let g = captureGroups(#"Video:\s*([a-zA-Z0-9_]+)"#, in: line) {
                    info.videoCodec = g[0].lowercased()
                }
                if let g = captureGroups(#"Video:\s*[a-zA-Z0-9_]+\s*\(([^)]*)\)"#, in: line) {
                    info.videoProfile = g[0]
                }
                // 像素格式 + 括号内色彩信息
                if let g = captureGroups(#"\s(yuv[a-z0-9]*|gbr[a-z0-9]*|rgb[a-z0-9]*|gray[a-z0-9]*|nv[0-9]+|p0[0-9]+[a-z]*)\b(?:\(([^)]*)\))?"#, in: line) {
                    info.pixFmt = g[0]
                    if g.count > 1, !g[1].isEmpty { parseColorDescription(g[1], into: &info) }
                }
                // 分辨率（避开 0x31637661 这类十六进制）
                if let g = captureGroups(#"[ ,](\d{2,5})x(\d{2,5})[ ,\[]"#, in: line) {
                    info.width = Int(g[0]) ?? 0
                    info.height = Int(g[1]) ?? 0
                }
                // 帧率
                if let g = captureGroups(#"([\d.]+)\s*fps"#, in: line), let f = Double(g[0]) {
                    info.fps = f
                }
                // 视频码率
                if let g = captureGroups(#"(\d+)\s*kb/s"#, in: line), let b = Int(g[0]) {
                    info.videoBitrateKbps = b
                }
            }

            if line.contains("Audio:"), !info.hasAudio {
                info.hasAudio = true
                if let g = captureGroups(#"Audio:\s*([a-zA-Z0-9_]+)"#, in: line) {
                    info.audioCodec = g[0].lowercased()
                }
                if let g = captureGroups(#"(\d+)\s*kb/s"#, in: line), let b = Int(g[0]) {
                    info.audioBitrateKbps = b
                }
            }
        }

        // 旋转角度
        if let g = captureGroups(#"rotate\s*:\s*(-?\d+)"#, in: text), let r = Int(g[0]) {
            info.rotate = abs(r) % 360
        }
        return info
    }

    /// 解析 "tv, bt709, progressive" / "tv, bt2020nc/bt2020/smpte2084, progressive"
    private static func parseColorDescription(_ desc: String, into info: inout MediaInfo) {
        let tokens = desc.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        for t in tokens {
            if t == "tv" || t == "limited" {
                info.colorRange = "tv"
            } else if t == "pc" || t == "full" {
                info.colorRange = "pc"
            } else if t.contains("/") {
                let p = t.split(separator: "/").map(String.init)
                if p.count >= 3 {
                    info.colorSpace = p[0]; info.colorPrimaries = p[1]; info.colorTrc = p[2]
                }
            } else if ["bt709", "bt2020nc", "bt2020c", "smpte170m", "bt470bg", "smpte240m", "fcc"].contains(t) {
                if info.colorSpace.isEmpty { info.colorSpace = t }
            } else if ["bt2020", "smpte170m", "bt470m", "smpte431", "smpte432", "film"].contains(t) {
                if info.colorPrimaries.isEmpty { info.colorPrimaries = t }
            } else if ["smpte2084", "arib-std-b67", "iec61966-2-1", "linear"].contains(t) {
                if info.colorTrc.isEmpty { info.colorTrc = t }
            }
        }
    }
}

// MARK: - 引擎

final class FFmpegEngine {

    static let shared = FFmpegEngine()

    let ffmpegURL: URL?

    private let processLock = NSLock()
    private var runningProcess: Process?

    /// 供「停止」按钮调用
    func terminateCurrent() {
        processLock.lock()
        let p = runningProcess
        processLock.unlock()
        p?.terminate()
    }

    private init() {
        // 1) App 包内自带引擎
        if let u = Bundle.main.url(forResource: "ffmpeg", withExtension: nil),
           FileManager.default.isExecutableFile(atPath: u.path) {
            ffmpegURL = u
            return
        }
        // 2) 系统已安装的 ffmpeg
        for path in ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"] {
            if FileManager.default.isExecutableFile(atPath: path) {
                ffmpegURL = URL(fileURLWithPath: path)
                return
            }
        }
        ffmpegURL = nil
    }

    // MARK: 探测媒体参数

    func probe(url: URL) -> MediaInfo {
        guard let exe = ffmpegURL else { return MediaInfo() }
        let p = Process()
        p.executableURL = exe
        p.arguments = ["-hide_banner", "-i", url.path]
        let errPipe = Pipe()
        p.standardError = errPipe
        p.standardOutput = Pipe()
        do {
            try p.run()
        } catch {
            return MediaInfo()
        }
        let data = errPipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let text = String(data: data, encoding: .utf8) ?? ""
        return MediaParser.parse(text)
    }

    // MARK: 构建滤镜链

    /// 返回 filter_complex 字符串；nil 表示不需要任何滤镜（直接 map 原视频流）
    func buildFilterChain(info: MediaInfo,
                          settings: ExportSettings,
                          lutFile: URL?,
                          builtinLUT: URL?,
                          outPixFmt: String) -> String? {

        // 前置：先缩放（减少后续 LUT 的像素量），再做 Log 还原
        var pre: [String] = []
        if let shortSide = settings.outputResolution.shortSide,
           let scale = scaleFilter(info: info, shortSide: shortSide) {
            pre.append(scale)
        }
        // 前置还原：内置曲线或用户提供的官方 Log→709 转换 LUT
        if settings.restoreTo709, let builtin = builtinLUT {
            pre.append("lut3d=file='\(builtin.path)':interp=tetrahedral")
        }

        // 后置：帧率转换 + 统一像素格式
        var post: [String] = []
        // 与源帧率一致时不挂 fps 滤镜：省掉一次无意义的重计时，也避免 VFR 素材被强制 CFR
        if settings.outputFPS > 0, abs(settings.outputFPS - info.fps) > 0.01 {
            post.append("fps=\(FrameRateCatalog.exactString(settings.outputFPS))")
        }
        post.append("format=\(outPixFmt)")

        let head = pre.isEmpty ? "[0:v]" : "[0:v]\(pre.joined(separator: ",")),"
        let tail = post.joined(separator: ",")

        let strength = min(max(settings.strength, 0), 1)
        guard let lut = lutFile, strength > 0.0005 else {
            // 没有用户 LUT：可能仍需要缩放 / 帧率转换
            if pre.isEmpty && post.count == 1 { return nil }
            return "\(head)\(tail)[vout]"
        }

        let lutFilter = "lut3d=file='\(lut.path)':interp=tetrahedral"

        // 100% 强度：单链直通，最精确最快
        if strength >= 0.9995 {
            return "\(head)\(lutFilter),\(tail)[vout]"
        }

        // 部分强度：split → 一路套 LUT → 与原画面按不透明度混合
        // 注意：blend 的 all_opacity 是「第一个输入」的权重，
        // 所以必须把调色结果放前面，否则 100% 强度会输出原图（曾经踩过的坑）
        let opacity = String(format: "%.4f", strength)
        return """
        \(head)split=2[base][tmp];\
        [tmp]\(lutFilter)[graded];\
        [graded][base]blend=all_mode=normal:all_opacity=\(opacity),\(tail)[vout]
        """
    }

    /// 预览用滤镜图：一次解码同时产出「原图」和「套 LUT 图」两路，最长边限 1920（1080p）
    /// 返回 (滤镜图, 是否带调色分支)
    func buildPreviewGraph(settings: ExportSettings,
                           lutFile: URL?,
                           builtinLUT: URL?) -> (graph: String, hasGrade: Bool) {

        let base = "[0:v]scale='min(1920,iw)':-2:flags=fast_bilinear,setsar=1"

        guard let lut = lutFile, settings.strength > 0.0005 else {
            return ("\(base),format=yuv420p[ov]", false)
        }

        var pre: [String] = []
        if settings.restoreTo709, let b = builtinLUT {
            pre.append("lut3d=file='\(b.path)':interp=tetrahedral")
        }
        let lutFilter = "lut3d=file='\(lut.path)':interp=tetrahedral"
        let opacity = String(format: "%.4f", min(max(settings.strength, 0), 1))

        var graph = "\(base),split=3[o][a][b];"
        graph += "[b]" + (pre.isEmpty ? "" : pre.joined(separator: ",") + ",") + lutFilter + "[l];"
        graph += "[l][a]blend=all_mode=normal:all_opacity=\(opacity),format=yuv420p[gv];"
        graph += "[o]format=yuv420p[ov]"
        return (graph, true)
    }

    /// 缩放滤镜：按短边对齐目标尺寸，自动处理竖屏与旋转标记
    private func scaleFilter(info: MediaInfo, shortSide: Int) -> String? {
        let rotated = (info.rotate == 90 || info.rotate == 270)
        let w = rotated ? info.height : info.width
        let h = rotated ? info.width : info.height
        guard w > 0, h > 0 else { return nil }

        if min(w, h) == shortSide { return nil }        // 已经是目标尺寸，不做无谓重采样

        return w >= h
            ? "scale=-2:\(shortSide):flags=lanczos,setsar=1"
            : "scale=\(shortSide):-2:flags=lanczos,setsar=1"
    }

    // MARK: 构建完整参数

    func buildArguments(input: URL,
                        output: URL,
                        info: MediaInfo,
                        settings: ExportSettings,
                        lutFile: URL?,
                        builtinLUT: URL?) -> [String] {

        var args: [String] = ["-hide_banner", "-nostdin"]
        args += settings.overwrite ? ["-y"] : ["-n"]
        args += ["-i", input.path]

        // 编码格式：可显式指定，也可跟随源
        let encoder: String
        switch settings.codecChoice {
        case .proRes: encoder = "prores_ks"
        case .av1:    encoder = "libsvtav1"
        case .h264:   encoder = "libx264"
        case .h265:   encoder = "libx265"
        case .follow: encoder = CodecMap.software(info.videoCodec)
        }
        // 4:2:0 8bit：x264 8bit 比 10bit 快 2~3 倍，4:2:0 又比 4:2:2 少一半色度运算
        var outPixFmt = settings.force420Bit
            ? "yuv420p"
            : CodecMap.safePixelFormat(info.pixFmt, encoder: encoder)

        // ProRes 标准只有 4:2:2 / 4:4:4，4:2:0 不合规
        if settings.codecChoice == .proRes { outPixFmt = "yuv422p10le" }

        // 视频滤镜
        if let chain = buildFilterChain(info: info, settings: settings, lutFile: lutFile,
                                        builtinLUT: builtinLUT, outPixFmt: outPixFmt) {
            args += ["-filter_complex", chain, "-map", "[vout]"]
        } else {
            args += ["-map", "0:v:0"]
        }
        if info.hasAudio { args += ["-map", "0:a?"] }

        // 视频编码器
        args += ["-c:v", encoder]

        // 码率：原始模式对齐源码率；压缩模式按平台推荐码率
        let targetKbps = targetBitrate(info: info, settings: settings, encoder: encoder)

        if encoder == "libsvtav1" {
            args += ["-preset", "10"]                        // 数字越大越快
        }

        if encoder.hasPrefix("prores") {
            args += ["-profile:v", "3"]                     // ProRes 422 HQ
        } else if encoder.contains("videotoolbox") {
            if let b = targetKbps { args += ["-b:v", "\(b)k"] }
        } else if let b = targetKbps {
            // 压缩模式收紧瞬时码率上限，体积更可控
            let maxRate = settings.bitrateMode == .compressed ? b * 4 / 3 : b * 3 / 2
            args += ["-b:v", "\(b)k",
                     "-maxrate", "\(maxRate)k",
                     "-bufsize", "\(b * 2)k"]
        } else {
            args += ["-crf", "18"]                           // 读不到码率时用固定质量
        }

        if encoder == "libx264" || encoder == "libx265" {
            args += ["-preset", "medium"]
        }
        if encoder == "libx265" {
            args += ["-x265-params", "log-level=error"]
        }
        // 与源一致的编码 profile
        // profile 必须按「输出编码格式」推导，不能沿用源文件的 codec：
        // 源是 H.264 却输出 H.265 时，把 high（H.264 的 profile）传给 x265 会直接报
        // "unknown profile <high>"
        let outCodecTag: String
        switch settings.codecChoice {
        case .h264:   outCodecTag = "h264"
        case .h265:   outCodecTag = "hevc"
        case .av1:    outCodecTag = "av1"
        case .proRes: outCodecTag = "prores"
        case .follow: outCodecTag = info.videoCodec.lowercased()
        }

        if let profile = profileArgument(codec: outCodecTag, profile: info.videoProfile,
                                         encoder: encoder, pixFmt: outPixFmt) {
            args += ["-profile:v", profile]
        }

        // 像素格式保持；分辨率不强制指定（LUT 不改尺寸，
        // 且竖拍视频会因 autorotate 改变宽高，强制 -s 会导致拉伸）
        args += ["-pix_fmt", outPixFmt]

        // 色彩标记跟随源文件
        if !info.colorRange.isEmpty     { args += ["-color_range", info.colorRange] }
        if !info.colorSpace.isEmpty     { args += ["-colorspace", info.colorSpace] }
        if !info.colorPrimaries.isEmpty { args += ["-color_primaries", info.colorPrimaries] }
        if !info.colorTrc.isEmpty       { args += ["-color_trc", info.colorTrc] }

        let ext = output.pathExtension.lowercased()

        // 音频：容器装得下就直通，装不下（典型是 MP4 + PCM）就转 AAC
        if info.hasAudio {
            if FFmpegEngine.audioCopySafe(info.audioCodec, container: ext) {
                args += ["-c:a", "copy"]
            } else {
                args += ["-c:a", "aac", "-b:a", "256k"]
            }
        } else {
            args += ["-an"]
        }

        if settings.keepMetadata {
            args += ["-map_metadata", "0"]
        }
        if ext == "mp4" || ext == "m4v" {
            args += ["-movflags", "+faststart"]
        }

        // 进度输出到 stdout
        args += ["-progress", "pipe:1", "-nostats", output.path]
        return args
    }

    /// 目标视频码率（kbps）；nil 表示源码率未知且无法估算
    private func targetBitrate(info: MediaInfo, settings: ExportSettings, encoder: String) -> Int? {
        switch settings.bitrateMode {
        case .original:
            return info.videoBitrateKbps > 0 ? info.videoBitrateKbps : nil

        case .compressed:
            let (w, h) = outputDimensions(info: info, resolution: settings.outputResolution)
            let fps = settings.outputFPS > 0 ? settings.outputFPS : (info.fps > 0 ? info.fps : 30)
            let platform = platformBitrate(width: w, height: h, fps: fps, encoder: encoder)
            // 源码率已经很低时不再反向拉高
            if info.videoBitrateKbps > 0 {
                return min(info.videoBitrateKbps, platform)
            }
            return platform
        }
    }

    /// 按输出分辨率 + 帧率 + 编码器估算「发平台够用又不过分」的码率
    func platformBitrate(width: Int, height: Int, fps: Double, encoder: String) -> Int {
        let pixels = Double(max(width, 1) * max(height, 1))
        let reference = 1920.0 * 1080.0
        var mbps = 8.0 * (pixels / reference)        // 1080p30 ≈ 8 Mbps 作为基准

        if fps > 60 { mbps *= 2.0 }
        else if fps > 30 { mbps *= 1.5 }

        if encoder.contains("265") || encoder.contains("hevc") {
            mbps *= 0.72                              // HEVC 同画质约省 28%
        }
        mbps *= 1.1                                   // 留 10% 余量，抵消平台二次压缩

        return max(Int(mbps * 1000), 2000)
    }

    /// 输出画面尺寸（已考虑旋转标记）
    func outputDimensions(info: MediaInfo, resolution: OutputResolution) -> (Int, Int) {
        let rotated = (info.rotate == 90 || info.rotate == 270)
        let w = rotated ? info.height : info.width
        let h = rotated ? info.width : info.height
        guard w > 0, h > 0 else { return (1920, 1080) }

        guard let shortSide = resolution.shortSide, min(w, h) != shortSide else {
            return (w, h)
        }
        let factor = Double(shortSide) / Double(min(w, h))
        var nw = Int((Double(w) * factor).rounded())
        var nh = Int((Double(h) * factor).rounded())
        nw -= nw % 2; nh -= nh % 2                    // 保持偶数，避免编码器报错
        return (max(nw, 2), max(nh, 2))
    }

    /// 推导编码 profile
    ///
    /// 关键点：profile 必须与像素格式匹配，否则编码器直接打不开。
    /// 例如 x264 的 high profile 只支持 4:2:0；10bit 4:2:2 素材必须用 high422，
    /// 而 8bit/10bit 共用一个 profile 名，组合情况太多，所以 4:2:2 / 4:4:4 一律不指定，
    /// 交给编码器按 pix_fmt 自动选择（实测输出 profile 与源完全一致）。
    /// 音频流能否直接复制进目标容器（MP4 不支持 PCM / FLAC / Opus 等）
    static func audioCopySafe(_ codec: String, container ext: String) -> Bool {
        let c = codec.lowercased()
        if c.isEmpty { return true }

        switch ext {
        case "mp4", "m4v":
            return ["aac", "mp3", "ac3", "eac3", "alac"].contains(c)
        case "webm":
            return ["opus", "vorbis"].contains(c)
        default:
            return true      // mov / mkv / avi 基本都能装
        }
    }

    private func profileArgument(codec: String, profile: String, encoder: String, pixFmt: String) -> String? {
        if encoder.contains("videotoolbox") || encoder.hasPrefix("prores") { return nil }

        let isHighBit = pixFmt.contains("10") || pixFmt.contains("12") || pixFmt.contains("16")
        let is422 = pixFmt.contains("422")
        let is444 = pixFmt.contains("444")

        if codec == "h264" {
            if is422 || is444 { return nil }          // 交给 x264 选 high422 / high444
            return isHighBit ? "high10" : "high"
        }
        if codec == "hevc" {
            if is422 || is444 { return nil }          // 交给 x265 选 Main 4:2:2 / 4:4:4
            return isHighBit ? "main10" : "main"
        }
        return nil
    }

    // MARK: 执行

    /// 同步执行 ffmpeg，返回退出码。进度通过闭包回传（0~1）
    func run(arguments: [String],
             duration: Double,
             onProgress: @escaping (Double) -> Void,
             onLog: @escaping (String) -> Void) -> Int32 {

        guard let exe = ffmpegURL else { return -1 }

        let process = Process()
        process.executableURL = exe
        process.arguments = arguments

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        let lock = NSLock()
        var lastReported: Double = -1
        var lastReportTime: TimeInterval = 0
        var errLines: [String] = []

        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            for raw in text.split(separator: "\n") {
                let line = String(raw)
                guard line.hasPrefix("out_time_us=") else { continue }
                let value = Double(line.dropFirst("out_time_us=".count)) ?? 0
                guard duration > 0 else { continue }
                let p = min(max(value / (duration * 1_000_000), 0), 1)
                // 节流：最多 12 次/秒。原来按 0.4% 步长推送，导出长片时每秒几十次
                // 会不断重建列表，导致滚动手势被打断、界面发卡
                let now = Date().timeIntervalSinceReferenceDate
                lock.lock()
                let shouldReport = (now - lastReportTime > 0.08) && (p - lastReported > 0.001)
                if shouldReport {
                    lastReportTime = now
                    lastReported = p
                }
                lock.unlock()
                if shouldReport { onProgress(p) }
            }
        }

        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            lock.lock()
            for line in text.split(separator: "\n") {
                errLines.append(String(line))
            }
            // 只保留最后 60 行，避免内存膨胀
            if errLines.count > 60 { errLines.removeFirst(errLines.count - 60) }
            lock.unlock()
        }

        do {
            try process.run()
        } catch {
            onLog("无法启动引擎：\(error.localizedDescription)")
            return -1
        }

        processLock.lock()
        runningProcess = process
        processLock.unlock()

        process.waitUntilExit()

        processLock.lock()
        runningProcess = nil
        processLock.unlock()

        outPipe.fileHandleForReading.readabilityHandler = nil
        errPipe.fileHandleForReading.readabilityHandler = nil

        let status = process.terminationStatus
        if status != 0 {
            lock.lock()
            let snapshot = errLines
            lock.unlock()

            // 关键错误行优先展示，避免被末尾的线程退出信息淹没
            let keys = ["[error]", "doesn't support", "error setting", "incompatible",
                        "not supported", "could not open", "invalid argument", "no such filter"]
            let important = snapshot.filter { line in
                let lower = line.lowercased()
                return keys.contains(where: { lower.contains($0) })
            }

            var report: [String] = []
            if !important.isEmpty {
                report.append("—— 关键错误 ——")
                report.append(contentsOf: important.suffix(6))
            }
            report.append("—— 末尾日志 ——")
            report.append(contentsOf: snapshot.suffix(8))
            onLog(report.joined(separator: "\n"))
        }
        return status
    }
}

// MARK: - 输出文件规划

enum OutputPlanner {

    /// 目标容器：优先与原文件一致，容器不支持该编码时回退
    static func outputExtension(sourceExt: String, codec: String, choice: VideoCodecChoice = .follow) -> String {
        if choice == .proRes { return "mov" }

        let e = sourceExt.lowercased()
        if choice == .av1 {
            return ["mp4", "mkv", "webm"].contains(e) ? e : "mp4"
        }
        if ["mp4", "mov", "m4v", "mkv", "webm"].contains(e) { return e }
        if codec.lowercased() == "prores" { return "mov" }
        return "mp4"
    }

    static func outputURL(for task: VideoTask,
                          sequenceIndex: Int,
                          settings: ExportSettings) -> URL {
        let ext = outputExtension(sourceExt: task.url.pathExtension, codec: task.info?.videoCodec ?? "h264")

        let directory: URL
        if settings.outputDir.isEmpty {
            directory = task.url.deletingLastPathComponent()
        } else {
            directory = URL(fileURLWithPath: settings.outputDir)
        }

        var baseName: String
        switch settings.namingMode {
        case .suffix:
            baseName = task.url.deletingPathExtension().lastPathComponent + settings.suffix
        case .sequence:
            let number = settings.startIndex + sequenceIndex
            let digits = max(1, min(settings.digits, 6))
            baseName = settings.baseName + "_" + String(format: "%0\(digits)d", number)
        }

        // 清理文件名中的非法字符
        baseName = baseName.replacingOccurrences(of: "/", with: "-")
                           .replacingOccurrences(of: ":", with: "-")

        var candidate = directory.appendingPathComponent("\(baseName).\(ext)")

        // 已存在且不覆盖时自动加序号，避免误覆盖
        if !settings.overwrite {
            var counter = 2
            while FileManager.default.fileExists(atPath: candidate.path) {
                candidate = directory.appendingPathComponent("\(baseName)_\(counter).\(ext)")
                counter += 1
                if counter > 999 { break }
            }
        }
        return candidate
    }
}
