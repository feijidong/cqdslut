import Foundation

// MARK: - 命名模式

enum NamingMode: String, CaseIterable, Identifiable, Codable {
    case suffix     // 原文件名 + 后缀
    case sequence   // 统一文件名 + 编号

    var id: String { rawValue }

    var title: String {
        switch self {
        case .suffix:   return L.s("原文件名 + 后缀")
        case .sequence: return L.s("统一文件名 + 编号")
        }
    }
}

// MARK: - 相机 Log 类型

enum LogType: String, CaseIterable, Identifiable, Codable {
    case sonySLog3
    case sonySLog2
    case canonCLog3
    case canonCLog
    case nikonNLog
    case panasonicVLog
    case fujiFLog
    case fujiFLog2
    case djiDLog
    case djiDLogM
    case appleLog
    case xiaomiLog
    case rec709

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sonySLog3:     return "Sony S-Log3 / S-Gamut3"
        case .sonySLog2:     return "Sony S-Log2 / S-Gamut"
        case .canonCLog3:    return "Canon C-Log3 / Cinema Gamut"
        case .canonCLog:     return "Canon C-Log / Cinema Gamut"
        case .nikonNLog:     return "Nikon N-Log"
        case .panasonicVLog: return "Panasonic V-Log / V-Gamut"
        case .fujiFLog:      return "Fujifilm F-Log"
        case .fujiFLog2:     return "Fujifilm F-Log2"
        case .djiDLog:       return "DJI D-Log"
        case .djiDLogM:      return "DJI D-Log M"
        case .appleLog:      return L.s("Apple Log（iPhone 15 Pro 及以后）")
        case .xiaomiLog:     return L.s("小米 Log（Xiaomi）")
        case .rec709:        return L.s("已是 Rec.709（普通视频）")
        }
    }

    /// 短名，用于日志
    var shortName: String {
        switch self {
        case .sonySLog3:     return "S-Log3"
        case .sonySLog2:     return "S-Log2"
        case .canonCLog3:    return "C-Log3"
        case .canonCLog:     return "C-Log"
        case .nikonNLog:     return "N-Log"
        case .panasonicVLog: return "V-Log"
        case .fujiFLog:      return "F-Log"
        case .fujiFLog2:     return "F-Log2"
        case .djiDLog:       return "D-Log"
        case .djiDLogM:      return "D-Log M"
        case .appleLog:      return "Apple Log"
        case .xiaomiLog:     return L.s("小米 Log")
        case .rec709:        return "Rec.709"
        }
    }

    var isLog: Bool { self != .rec709 }

    /// 是否带内置的 Log → Rec.709 还原曲线
    /// 只对公式完全公开且经过验证的机型开放；其余机型请用官方转换 LUT，
    /// 凭记忆硬写公式会把用户素材颜色做废。
    var hasBuiltinRestore: Bool { false }   // 不再内置还原曲线，一律用厂商官方 LUT
}

// MARK: - 输出分辨率

enum OutputResolution: String, CaseIterable, Identifiable, Codable {
    case original
    case p720
    case p1080
    case p4k

    var id: String { rawValue }

    var title: String {
        switch self {
        case .original: return L.s("原始")
        case .p720:     return "720p"
        case .p1080:    return "1080p"
        case .p4k:      return "4K"
        }
    }

    /// 目标短边像素；nil 表示保持原始
    var shortSide: Int? {
        switch self {
        case .original: return nil
        case .p720:     return 720
        case .p1080:    return 1080
        case .p4k:      return 2160
        }
    }
}

// MARK: - 输出位置 / 外观 / 语言

enum OutputLocation: String, CaseIterable, Identifiable, Codable {
    case sourceFolder, sourceSubfolder, custom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .sourceFolder:    return L.s("源视频同目录")
        case .sourceSubfolder: return L.s("源目录下的子文件夹")
        case .custom:          return L.s("指定目录")
        }
    }
}

enum ThemeMode: String, CaseIterable, Identifiable, Codable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return L.s("跟随系统")
        case .light:  return L.s("浅色")
        case .dark:   return L.s("深色")
        }
    }
}

enum Language: String, CaseIterable, Identifiable, Codable {
    case zh, en
    var id: String { rawValue }
    var title: String {
        switch self {
        case .zh: return L.s("简体中文")
        case .en: return "English"
        }
    }
}

// MARK: - 编码格式

enum VideoCodecChoice: String, CaseIterable, Identifiable, Codable {
    case follow, h264, h265, av1, proRes

    var id: String { rawValue }

    var title: String {
        switch self {
        case .follow: return L.s("跟随源")
        case .h264:   return "H.264 (AVC)"
        case .h265:   return "H.265 (HEVC)"
        case .av1:    return "AV1"
        case .proRes: return "ProRes 422 HQ"
        }
    }

    var hint: String {
        switch self {
        case .h264:   return L.s("兼容性最好，平台通吃；同画质体积比 H.265 大约 40%。")
        case .h265:   return L.s("体积小、画质好，但部分老设备/老播放器解不了。")
        case .av1:    return L.s("压缩率最高，但软件编码很慢；建议仅用于短片段。")
        case .proRes: return L.s("剪辑中间格式，体积巨大（每分钟数 GB），不适合发平台。")
        default:      return L.s("跟随源文件：源是 H.264 就输出 H.264，源是 HEVC 就输出 HEVC。")
        }
    }
}

// MARK: - 码率模式

enum BitrateMode: String, CaseIterable, Identifiable, Codable {
    case original       // 按源视频平均码率
    case compressed     // 按视频平台推荐码率适当压缩

    var id: String { rawValue }

    var title: String {
        switch self {
        case .original:   return L.s("原始")
        case .compressed: return L.s("压缩")
        }
    }
}

// MARK: - 帧率目录

enum FrameRateCatalog {

    /// 广播/影视标准帧率表
    static let standard: [Double] = [
        23.976, 24, 25, 29.97, 30, 47.952, 48, 50, 59.94, 60, 100, 119.88, 120
    ]

    /// 源帧率 → 可选的合法输出帧率
    ///
    /// 规则：只能取源帧率的整数分频（1/1、1/2、1/3、1/4），且结果必须落在标准帧率表里。
    /// 例：59.94 → 59.94、29.97；50 → 50、25；25 → 25（12.5 不合法，不出现）。
    static func options(for sourceFPS: Double) -> [Double] {
        guard sourceFPS > 1 else { return [] }
        var result: [Double] = []
        for n in 1...4 {
            let candidate = sourceFPS / Double(n)
            guard candidate >= 10 else { continue }
            // 必须取「距离最近」的标准帧率：否则 60 会被误配成 59.94、30 会被配成 29.97
            guard let match = standard.min(by: { abs($0 - candidate) < abs($1 - candidate) }),
                  abs(match - candidate) / candidate < 0.012 else { continue }
            if !result.contains(where: { abs($0 - match) < 0.001 }) {
                result.append(match)
            }
        }
        return result
    }

    /// 显示用标签：整数不带小数，其余保留两位
    static func label(_ fps: Double) -> String {
        if abs(fps - fps.rounded()) < 0.005 {
            return String(format: "%.0f", fps)
        }
        var text = String(format: "%.3f", fps)      // 23.976 / 29.970 / 119.880
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// 传给 ffmpeg 的精确值（NTSC 系列用分数表达，避免累积漂移）
    static func exactString(_ fps: Double) -> String {
        let table: [(Double, String)] = [
            (23.976, "24000/1001"),
            (29.97,  "30000/1001"),
            (47.952, "48000/1001"),
            (59.94,  "60000/1001"),
            (119.88, "120000/1001"),
        ]
        for (value, text) in table where abs(value - fps) < 0.005 {
            return text
        }
        return String(format: "%.6f", fps)
    }
}

// MARK: - 导出设置

struct ExportSettings: Equatable, Codable {
    var lutPath: String = ""
    var strength: Double = 1.0          // 0.0 ~ 1.0
    var logType: LogType = .sonySLog3   // 素材用的 Log 类型
    var restoreTo709: Bool = false      // 是否先做 Log→Rec.709 还原再套 LUT
    var restoreLUTPath: String = ""     // 非 S-Log3 机型用官方转换 LUT 做还原

    var namingMode: NamingMode = .suffix
    var suffix: String = "_lut"          // 原文件名模式的后缀
    var baseName: String = "output"      // 统一文件名模式的基名
    var digits: Int = 3                  // 编号位数
    var startIndex: Int = 1              // 起始编号

    var outputDir: String = ""
    var outputLocation: OutputLocation = .sourceFolder
    var outputSubfolderName: String = "_lut"
    var skipExisting: Bool = false
    var openFolderAfterFinish: Bool = false

    // 界面偏好
    var theme: ThemeMode = .system
    var language: Language = .zh           // 空 = 与源文件同目录
    var overwrite: Bool = true           // 覆盖已存在文件
    var keepMetadata: Bool = true        // 保留元数据

    // 输出规格
    var outputResolution: OutputResolution = .original
    var outputFPS: Double = 0            // 0 = 保持原始帧率
    var bitrateMode: BitrateMode = .original
    var codecChoice: VideoCodecChoice = .follow
    var force420Bit: Bool = false        // 统一输出 4:2:0 8bit（压缩模式自动开启，大幅提速）
    var concurrentJobs: Int = 2          // 同时处理的文件数（单文件已到 CPU 极限，靠并行提吞吐）
}

// MARK: - 媒体信息（由 ffmpeg -i 解析得到）

struct MediaInfo {
    var duration: Double = 0
    var width: Int = 0
    var height: Int = 0
    var fps: Double = 0
    var videoCodec: String = ""
    var videoProfile: String = ""
    var pixFmt: String = "yuv420p"
    var videoBitrateKbps: Int = 0
    var hasAudio: Bool = false
    var audioCodec: String = ""
    var audioBitrateKbps: Int = 0
    var colorRange: String = ""
    var colorSpace: String = ""
    var colorPrimaries: String = ""
    var colorTrc: String = ""
    var rotate: Int = 0

    /// 给用户看的一行摘要
    var summary: String {
        guard width > 0 else { return L.s("读取中…") }
        var parts: [String] = []
        parts.append("\(width)×\(height)")
        if fps > 0 { parts.append(String(format: "%.2f fps", fps)) }
        parts.append(videoCodec.uppercased())
        parts.append(pixFmt)
        if videoBitrateKbps > 0 {
            parts.append(String(format: "%.1f Mb/s", Double(videoBitrateKbps) / 1000.0))
        }
        if hasAudio { parts.append("音频 \(audioCodec)") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - 任务状态

enum TaskStatus {
    case waiting
    case probing
    case running
    case done
    case failed
    case cancelled

    var text: String {
        switch self {
        case .waiting:   return L.s("等待")
        case .probing:   return L.s("分析")
        case .running:   return L.s("处理中")
        case .done:      return L.s("完成")
        case .failed:    return L.s("失败")
        case .cancelled: return L.s("已取消")
        }
    }
}

struct VideoTask: Identifiable {
    let id = UUID()
    var url: URL
    var info: MediaInfo?
    var status: TaskStatus = .waiting
    var progress: Double = 0
    var outputURL: URL?
    var message: String = ""

    var name: String { url.lastPathComponent }
    var folder: String { url.deletingLastPathComponent().path }
}

// MARK: - 编码器映射

enum CodecMap {
    /// 源编码 → 软件编码器
    static func software(_ codec: String) -> String {
        switch codec.lowercased() {
        case "h264":            return "libx264"
        case "hevc":            return "libx265"
        case "prores":          return "prores_ks"
        case "mpeg4":           return "mpeg4"
        case "vp9":             return "libvpx-vp9"
        case "av1":             return "libsvtav1"
        default:                return "libx264"
        }
    }

    /// 源编码 → 硬件编码器（VideoToolbox）
    static func hardware(_ codec: String) -> String {
        switch codec.lowercased() {
        case "hevc":  return "hevc_videotoolbox"
        default:      return "h264_videotoolbox"
        }
    }

    /// 编码器支持的像素格式白名单，不在列表内则降级，避免 ffmpeg 报错
    private static let supported: [String: Set<String>] = [
        "libx264": ["yuv420p", "yuvj420p", "yuv422p", "yuvj422p", "yuv444p", "yuvj444p",
                    "nv12", "nv16", "nv21", "yuv420p10le", "yuv422p10le", "yuv444p10le",
                    "gray", "gray10le"],
        "libx265": ["yuv420p", "yuvj420p", "yuv422p", "yuvj422p", "yuv444p", "yuvj444p",
                    "gbrp", "yuv420p10le", "yuv422p10le", "yuv444p10le", "gbrp10le",
                    "yuv420p12le", "yuv422p12le", "yuv444p12le", "gbrp12le", "gray", "gray10le"],
        "prores_ks": ["yuv422p10le", "yuv444p10le", "yuva444p10le", "yuv420p10le",
                      "yuv422p", "yuv444p", "yuv420p"],
        "h264_videotoolbox": ["nv12", "yuv420p"],
        "hevc_videotoolbox": ["nv12", "yuv420p", "p010le"],
    ]

    /// 返回编码器可接受的像素格式；源格式不支持时按位深降级
    static func safePixelFormat(_ source: String, encoder: String) -> String {
        guard let list = supported[encoder] else { return "yuv420p" }
        if list.contains(source) { return source }

        // 位深不丢失优先：10bit 源优先保留 10bit
        let isHighBit = source.contains("10") || source.contains("12") || source.contains("16")
        if isHighBit {
            for candidate in ["yuv422p10le", "yuv420p10le", "p010le"] where list.contains(candidate) {
                return candidate
            }
        }
        for candidate in ["yuv422p", "yuv420p", "nv12"] where list.contains(candidate) {
            return candidate
        }
        return "yuv420p"
    }

    /// ffmpeg 色彩参数名 → 文件后缀（用于容器兼容）
    static func containerOK(_ ext: String) -> Bool {
        ["mp4", "mov", "m4v", "mkv"].contains(ext.lowercased())
    }
}

// MARK: - 参数预设

/// 一套可复用的调色参数（不含队列、输出目录等环境相关项）
struct Preset: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var name: String
    var lutPath: String
    var strength: Double
    var logType: LogType
    var restoreTo709: Bool
    var restoreLUTPath: String
    var outputResolution: OutputResolution
    var outputFPS: Double
    var bitrateMode: BitrateMode
    var codecChoice: VideoCodecChoice
    var force420Bit: Bool

    init(name: String, from s: ExportSettings) {
        self.name = name
        self.lutPath = s.lutPath
        self.strength = s.strength
        self.logType = s.logType
        self.restoreTo709 = s.restoreTo709
        self.restoreLUTPath = s.restoreLUTPath
        self.outputResolution = s.outputResolution
        self.outputFPS = s.outputFPS
        self.bitrateMode = s.bitrateMode
        self.codecChoice = s.codecChoice
        self.force420Bit = s.force420Bit
    }

    /// 应用到当前设置（只覆盖调色与规格相关项）
    func apply(to s: inout ExportSettings) {
        s.lutPath = lutPath
        s.strength = strength
        s.logType = logType
        s.restoreTo709 = restoreTo709
        s.restoreLUTPath = restoreLUTPath
        s.outputResolution = outputResolution
        s.outputFPS = outputFPS
        s.bitrateMode = bitrateMode
        s.codecChoice = codecChoice
        s.force420Bit = force420Bit
    }
}
