import Foundation

/// 极简本地化：以中文原文为 key，英文查表。
/// 源码保留可读中文，缺翻译时自动回退中文，不会出现空白。
enum L {
    /// 当前语言（存 UserDefaults，避免依赖 SwiftUI 环境）
    static var lang: Language {
        let raw = UserDefaults.standard.string(forKey: "cqdslut.language") ?? "zh"
        return Language(rawValue: raw) ?? .zh
    }

    static func setLanguage(_ l: Language) {
        UserDefaults.standard.set(l.rawValue, forKey: "cqdslut.language")
    }

    /// 翻译入口：`L.s("开始处理")`
    static func s(_ zh: String) -> String {
        guard lang == .en else { return zh }
        return en[zh] ?? zh
    }
}

private let en: [String: String] = [
    // ===== 顶部 =====
    "多机型 Log 批量调色 · 一键套 LUT 导出": "Multi-camera Log batching · one-click LUT export",

    // ===== 队列 =====
    "视频队列": "Queue",
    "添加视频": "Add videos",
    "清空": "Clear",
    "把视频拖到这里，或点击选择": "Drop videos here, or click to choose",
    "松手即可添加": "Release to add",
    "支持 mp4 / mov / mkv / mts / mxf 等，可一次选多个": "mp4 / mov / mkv / mts / mxf · multiple files supported",
    "等待开始": "Ready",
    "处理完成": "Completed",
    "准备中…": "Preparing…",
    "处理中": "Processing",
    "已取消": "Cancelled",
    "源 —": "Source —",
    "不使用预设": "No preset",

    // ===== 设置分组 =====
    "LUT 文件": "LUT file",
    "LUT 强度": "LUT strength",
    "输入色彩": "Input color",
    "输出规格": "Output format",
    "输出命名": "File naming",
    "输出位置": "Output location",
    "其他": "Others",

    // ===== LUT =====
    "未选择": "Not selected",
    "更换 LUT…": "Change LUT…",
    "选择 LUT…": "Choose LUT…",
    "支持 .cube / .3dl / .dat / Hald CLUT (.png/.tif)": ".cube / .3dl / .dat / Hald CLUT (.png/.tif)",

    // ===== 输入色彩 =====
    "先还原到 Rec.709 再套 LUT": "Convert to Rec.709 before applying LUT",
    "大多数 LUT 自带 Log→Rec.709 转换，保持关闭即可。": "Most LUTs already include Log→Rec.709. Leave this off.",
    "程序不再内置任何还原曲线，请选择厂商官方的 Log→Rec.709 转换 LUT。": "No built-in conversion curves. Please pick the vendor's official Log→Rec.709 LUT.",
    "素材已经是正常画面，直接套风格 LUT 即可。": "Footage is already Rec.709 — just apply your look LUT.",
    "选择还原 LUT…": "Choose conversion LUT…",

    // ===== 输出规格 =====
    "分辨率": "Resolution",
    "帧率": "Frame rate",
    "编码格式": "Codec",
    "码率": "Bitrate",
    "原始": "Original",
    "压缩": "Compressed",
    "跟随源": "Follow source",
    "输出 4:2:0 8bit": "Output 4:2:0 8-bit",
    "编码快 2–3 倍、文件更小。视频平台最终都会转成 4:2:0 8bit，10bit 4:2:2 的额外色彩信息会被丢弃。选「压缩」会自动开启，也可手动关掉。":
        "2–3× faster and smaller files. Platforms transcode to 4:2:0 8-bit anyway, so the extra 10-bit 4:2:2 data is discarded. Turns on automatically with Compressed.",
    "仅提供源帧率的整数分频，避免出现非整倍帧率导致卡顿": "Only integer divisions of the source rate, to avoid non-integer judder",

    // ===== 命名 =====
    "原文件名 + 后缀": "Original name + suffix",
    "统一文件名 + 编号": "Base name + index",
    "后缀": "Suffix",
    "文件名": "Base name",
    "起始号": "Start",
    "起始": "Start",
    "位数": "Digits",

    // ===== 输出位置 =====
    "源视频同目录": "Same folder as source",
    "源目录下的子文件夹": "Subfolder under source",
    "指定目录": "Custom folder",
    "子文件夹名": "Subfolder name",
    "选择目录…": "Choose folder…",
    "恢复默认": "Reset to default",
    "默认与源视频同目录": "Same folder as source by default",

    // ===== 其他 =====
    "同时处理": "Concurrent files",
    "1 个": "1 file",
    "2 个": "2 files",
    "3 个": "3 files",
    "4 个": "4 files",
    "关闭时，重名文件会自动加 _2、_3 后缀。": "When off, duplicates get _2, _3 suffixes.",

    // ===== 底部 =====
    "开始处理": "Start",
    "开始处理全部": "Start all",
    "停止": "Stop",
    "重试失败": "Retry failed",
    "日志": "Log",

    // ===== 预览 =====
    "预览": "Preview",
    "原始画面": "Original",
    "套 LUT 后": "Graded",
    "重新取帧": "Refresh",

    // ===== 设置窗口 =====
    "设置": "Settings",
    "通用": "General",
    "处理": "Processing",
    "输出": "Output",
    "高级": "Advanced",
    "界面语言": "Language",
    "语言": "Language",
    "切换语言后需要重启程序生效。": "Restart the app for the language change to take effect.",
    "外观": "Appearance",
    "主题": "Theme",
    "跟随系统": "System",
    "浅色": "Light",
    "深色": "Dark",
    "深色模式只影响界面，不影响导出结果。": "Dark mode only affects the UI, not the export.",
    "完成后行为": "After finishing",
    "处理完成后在访达中定位到成品": "Reveal the first output in Finder when done",
    "处理完成后在资源管理器中定位到成品": "Reveal the first output in Explorer when done",
    "并发": "Concurrency",
    "重复处理": "Re-processing",
    "跳过已处理的文件": "Skip already processed files",
    "批量重跑时只处理新增或源文件已更新的素材，避免重复编码。输出文件比源文件新即视为已处理。":
        "Only process new or updated footage on re-runs. A file counts as processed when the output is newer than the source.",
    "同名文件": "Name conflicts",
    "覆盖已存在的同名输出文件": "Overwrite existing output files",
    "配置备份": "Configuration backup",
    "导出设置…": "Export settings…",
    "导入设置…": "Import settings…",
    "导出的 JSON 包含 LUT 路径、强度、输出规格等参数，可在另一台 Mac 上导入。":
        "The exported JSON contains LUT path, strength and output settings.",
    "只重置参数，不会清空视频队列。": "Resets parameters only; the queue is kept.",
    "恢复默认设置": "Restore defaults",
    "关于": "About",
    "修改即时生效并自动保存": "Changes apply immediately and are saved automatically",
    "完成": "Done",

    // ===== 日志 =====
    "复制": "Copy",
    "收起": "Hide",
    "显示 / 隐藏运行日志": "Show or hide the log",

    // ===== 状态 =====
    "同时处理文件数": "Concurrent files",
    "编码方式": "Encoder",
    "待处理": "Pending",
    "失败": "Failed",
    "读取参数…": "Reading…",
    "保存": "Save",
    "取消": "Cancel",
    "位置": "Location",
]
