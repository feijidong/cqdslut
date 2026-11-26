import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - 应用入口

@main
struct cqdslutApp: App {
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup("cqdslut") {
            ContentView()
                .environmentObject(store)
                .frame(minWidth: 980, idealWidth: 1080, minHeight: 700, idealHeight: 780)
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1080, height: 760)

        // ⌘, 打开设置
        Settings {
            SettingsView()
                .environmentObject(store)
        }
        .commands {
            CommandGroup(replacing: .newItem) { }
            CommandGroup(after: .appInfo) {
                Button(L.s("打开输出目录")) { store.openOutputFolder() }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .help) {
                Button(L.s("第三方组件与许可证")) {
                    if let url = Bundle.main.url(forResource: "THIRD-PARTY-NOTICES", withExtension: "txt") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
    }
}

// MARK: - 状态管理

final class AppStore: ObservableObject {

    @Published var tasks: [VideoTask] = []
    @Published var settings = ExportSettings()
    @Published var isRunning = false
    @Published var overallProgress: Double = 0
    @Published var currentLabel: String = ""
    @Published var logs: [String] = []
    @Published var alertMessage: String?
    @Published var showLog: Bool = false

    /// 可选输出帧率：以队列中第一个已探测素材为基准，只给整数分频
    var frameRateOptions: [Double] {
        guard let fps = tasks.first(where: { ($0.info?.fps ?? 0) > 1 })?.info?.fps else { return [] }
        return FrameRateCatalog.options(for: fps)
    }

    var sourceFrameRateLabel: String {
        guard let fps = tasks.first(where: { ($0.info?.fps ?? 0) > 1 })?.info?.fps else { return "—" }
        return FrameRateCatalog.label(fps)
    }

    /// 码率提示文案
    var bitrateHint: String {
        guard let info = tasks.first(where: { $0.info != nil })?.info else { return "" }
        let engine = FFmpegEngine.shared
        let (w, h) = engine.outputDimensions(info: info, resolution: settings.outputResolution)

        switch settings.bitrateMode {
        case .original:
            guard info.videoBitrateKbps > 0 else { return "源码率未知，将按 CRF 18 恒定质量导出" }
            return String(format: "跟随源：%.1f Mb/s · 输出 %d×%d", Double(info.videoBitrateKbps) / 1000, w, h)

        case .compressed:
            let encoder = CodecMap.software(info.videoCodec)
            let fps = settings.outputFPS > 0 ? settings.outputFPS : (info.fps > 0 ? info.fps : 30)
            let platform = engine.platformBitrate(width: w, height: h, fps: fps, encoder: encoder)
            let final = info.videoBitrateKbps > 0 ? min(info.videoBitrateKbps, platform) : platform
            return String(format: "压缩后约 %.1f Mb/s · 输出 %d×%d", Double(final) / 1000, w, h)
        }
    }

    // MARK: 预览窗口

    @Published var previewTaskID: UUID?

    /// 队列中被选中的行（交给 List 原生 selection 管理，避免手势抢滚动事件）
    /// 队列多选（用于「只处理选中」）
    @Published var selectedTaskIDs: Set<UUID> = [] {
        didSet {
            guard let id = selectedTaskIDs.first,
                  let _ = tasks.first(where: { $0.id == id }) else { return }
            if selectedTaskID != id { selectedTaskID = id }
        }
    }

    @Published var selectedTaskID: UUID? {
        didSet {
            guard let id = selectedTaskID,
                  let task = tasks.first(where: { $0.id == id }) else { return }
            selectPreview(task)
        }
    }
    @Published var previewOriginal: NSImage?
    @Published var previewGraded: NSImage?
    @Published var previewLoading = false
    @Published var previewTime: Double = 0
    @Published var previewDuration: Double = 0

    var previewTitle: String {
        guard let id = previewTaskID,
              let task = tasks.first(where: { $0.id == id }) else { return "没有可预览的视频" }
        return task.name
    }

    var previewSubtitle: String {
        guard let id = previewTaskID,
              let task = tasks.first(where: { $0.id == id }) else { return "" }
        let info = task.info
        var parts: [String] = []
        if let info, info.width > 0 { parts.append("\(info.width)×\(info.height)") }
        parts.append("\(settings.logType.shortName)")
        if !settings.lutPath.isEmpty {
            parts.append("LUT \((settings.lutPath as NSString).lastPathComponent)")
            parts.append("强度 \(Int((settings.strength * 100).rounded()))%")
        } else {
            parts.append("未选 LUT")
        }
        return parts.joined(separator: " · ")
    }

    /// 切换预览目标
    func selectPreview(_ task: VideoTask) {
        previewTaskID = task.id
        previewTime = 0
        previewOriginal = nil
        previewGraded = nil
        generatePreview(force: true)
    }

    private var previewToken: UUID?
    private var previewDebounce: DispatchWorkItem?

    /// 设置变化后延迟刷新，避免拖动强度滑块时反复起进程
    func schedulePreviewRefresh() {
        guard !isRunning else { return }   // 导出中不刷新预览
        previewDebounce?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.generatePreview(force: true)
        }
        previewDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    /// 抽一帧生成对比图（原片 vs 套 LUT 后），一次解码输出两张
    func generatePreview(force: Bool = false) {
        guard !isRunning else { return }   // 导出中不抽帧
        guard !previewLoading || force else { return }
        guard let id = previewTaskID,
              let task = tasks.first(where: { $0.id == id }) else { return }

        let info = task.info ?? FFmpegEngine.shared.probe(url: task.url)
        guard info.duration > 0.1 else { return }

        let time = previewTime > 0
            ? min(previewTime, max(info.duration - 0.15, 0))
            : info.duration * 0.35
        previewTime = time
        previewDuration = info.duration
        previewLoading = true

        let token = UUID()
        previewToken = token

        let videoURL = task.url
        let cfg = settings

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }

            let tmp = FileManager.default.temporaryDirectory
                .appendingPathComponent("cqdslut-pv-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
            let origURL = tmp.appendingPathComponent("o.jpg")
            let lutURL = tmp.appendingPathComponent("g.jpg")

            var lutCopy: URL?
            if !cfg.lutPath.isEmpty, FileManager.default.fileExists(atPath: cfg.lutPath) {
                lutCopy = try? self.makeTempCopy(of: URL(fileURLWithPath: cfg.lutPath), prefix: "pv")
            }
            var restoreCopy: URL?
            if cfg.restoreTo709, !cfg.restoreLUTPath.isEmpty {
                restoreCopy = try? self.makeTempCopy(of: URL(fileURLWithPath: cfg.restoreLUTPath),
                                                     prefix: "pvr")
            }

            let (graph, hasGrade) = FFmpegEngine.shared.buildPreviewGraph(settings: cfg,
                                                                          lutFile: lutCopy,
                                                                          builtinLUT: restoreCopy)

            var args = ["-hide_banner", "-nostdin", "-y",
                        "-ss", String(format: "%.3f", time),
                        "-i", videoURL.path,
                        "-filter_complex", graph,
                        "-map", "[ov]", "-frames:v", "1", "-update", "1", "-q:v", "3", origURL.path]
            if hasGrade {
                args += ["-map", "[gv]", "-frames:v", "1", "-update", "1", "-q:v", "3", lutURL.path]
            }
            self.runQuiet(args)

            if let l = lutCopy { try? FileManager.default.removeItem(at: l.deletingLastPathComponent()) }
            if let r = restoreCopy { try? FileManager.default.removeItem(at: r.deletingLastPathComponent()) }

            let original = NSImage(contentsOf: origURL)
            let graded = hasGrade ? NSImage(contentsOf: lutURL) : nil
            try? FileManager.default.removeItem(at: tmp)

            DispatchQueue.main.async {
                // 有更新的请求发出过，就丢弃这次结果
                guard self.previewToken == token else { return }
                self.previewOriginal = original
                self.previewGraded = graded ?? original
                self.previewLoading = false
            }
        }
    }

    /// 静默执行 ffmpeg（不占用批处理通道，输出全部丢弃）
    private func runQuiet(_ args: [String]) {
        guard let exe = FFmpegEngine.shared.ffmpegURL else { return }
        let p = Process()
        p.executableURL = exe
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
    }

    /// 文件修改时间
    static func fileModDate(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// 目标目录所在卷的可用空间（MB）
    static func freeSpaceMB(near dir: URL) -> Double? {
        guard let v = try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let bytes = v.volumeAvailableCapacityForImportantUsage else { return nil }
        return Double(bytes) / 1024 / 1024
    }

    /// 粗估输出体积（MB）
    static func estimateSizeMB(_ info: MediaInfo, _ s: ExportSettings) -> Double {
        guard info.duration > 0 else { return 0 }
        let dims = FFmpegEngine.shared.outputDimensions(info: info, resolution: s.outputResolution)
        let fps = s.outputFPS > 0 ? s.outputFPS : (info.fps > 0 ? info.fps : 30)

        if s.codecChoice == .proRes {
            let mbps = 220.0 * (Double(dims.0 * dims.1) / (1920.0 * 1080.0)) * (fps / 30.0)
            return mbps * info.duration / 8.0
        }

        let kbps = (s.bitrateMode == .original && info.videoBitrateKbps > 0)
            ? info.videoBitrateKbps
            : FFmpegEngine.shared.platformBitrate(width: dims.0, height: dims.1, fps: fps, encoder: CodecMap.software(info.videoCodec))
        let audioKbps = info.hasAudio ? max(info.audioBitrateKbps, 256) : 0
        return Double(kbps + audioKbps) * info.duration / 8.0 / 1024.0
    }

    // MARK: - 参数预设

    @Published var presets: [Preset] = []
    @Published var activePresetID: UUID?

    private static let presetsKey = "cqdslut.presets"

    func loadPresets() {
        guard let data = UserDefaults.standard.data(forKey: Self.presetsKey),
              let list = try? JSONDecoder().decode([Preset].self, from: data) else { return }
        presets = list
    }

    private func persistPresets() {
        if let data = try? JSONEncoder().encode(presets) {
            UserDefaults.standard.set(data, forKey: Self.presetsKey)
        }
    }

    /// 把当前设置存成一套预设
    func saveCurrentAsPreset(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let idx = presets.firstIndex(where: { $0.name == trimmed }) {
            presets[idx] = Preset(name: trimmed, from: settings)
            activePresetID = presets[idx].id
        } else {
            let p = Preset(name: trimmed, from: settings)
            presets.append(p)
            activePresetID = p.id
        }
        persistPresets()
        log("已保存预设：\(trimmed)")
    }

    /// 弹窗输入预设名并保存
    func promptSavePreset() {
        let alert = NSAlert()
        alert.messageText = "保存为预设"
        alert.informativeText = "只保存 LUT、强度、机型与输出规格，不含队列和输出目录。"
        alert.addButton(withTitle: L.s("保存"))
        alert.addButton(withTitle: L.s("取消"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = "例如：客户A-1080p"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        if alert.runModal() == .alertFirstButtonReturn {
            saveCurrentAsPreset(named: field.stringValue)
        }
    }

    func applyPreset(_ preset: Preset) {
        var updated = settings
        preset.apply(to: &updated)
        settings = updated
        activePresetID = preset.id
        saveRememberedSettings()
        log("已应用预设：\(preset.name)")
    }

    func deletePreset(_ preset: Preset) {
        presets.removeAll { $0.id == preset.id }
        if activePresetID == preset.id { activePresetID = nil }
        persistPresets()
    }

    /// 开始按钮文案：有选中就只处理选中
    var startButtonTitle: String {
        if isRunning { return L.s("处理中") }
        if !selectedTaskIDs.isEmpty {
            return L.lang == .en
                ? "Start selected (\(selectedTaskIDs.count))"
                : "处理选中（\(selectedTaskIDs.count)）"
        }
        if tasks.isEmpty { return L.s("开始处理") }
        return L.lang == .en
            ? "Start all (\(tasks.count))"
            : "开始处理全部（\(tasks.count)）"
    }

    /// 应用主题：SwiftUI 的 preferredColorScheme 在 macOS 窗口层级不生效，
    /// 必须直接设置 NSApp.appearance，才会连窗口背景、侧边栏一起变
    func applyTheme() {
        DispatchQueue.main.async {
            switch self.settings.theme {
            case .dark:
                NSApp.appearance = NSAppearance(named: .darkAqua)
            case .light:
                NSApp.appearance = NSAppearance(named: .aqua)
            case .system:
                NSApp.appearance = nil
            }
        }
    }

    /// 按机器给出并行建议：Apple Silicon 2 个即可吃满，Intel 按核数递增
    static var recommendedConcurrency: Int {
        let cores = ProcessInfo.processInfo.processorCount
        #if arch(arm64)
        return 2
        #else
        return cores >= 12 ? 4 : (cores >= 8 ? 3 : 2)
        #endif
    }

    var concurrencyHint: String {
        let rec = Self.recommendedConcurrency
        return settings.concurrentJobs == rec
            ? "本机建议 \(rec) 个，当前已是最优"
            : "本机建议 \(rec) 个（当前 \(settings.concurrentJobs) 个）"
    }

    /// 「先还原到 Rec.709」的说明文案
    var restoreHint: String {
        if !settings.restoreTo709 {
            return "大多数 LUT 自带 Log→Rec.709 转换，保持关闭即可。"
        }
        return "程序不再内置任何还原曲线，请选择厂商官方的 Log→Rec.709 转换 LUT。"
    }

    /// 选择「官方 Log→709 转换 LUT」
    func pickRestoreLUT() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.title = "选择 \(settings.logType.shortName) → Rec.709 转换 LUT"
        panel.allowedContentTypes = ["cube", "3dl", "dat", "m3d", "png", "tif", "tiff"]
            .compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK, let url = panel.url {
            settings.restoreLUTPath = url.path
            log("已载入还原 LUT：\(url.lastPathComponent)")
        }
    }

    /// 当前正在处理的任务数（并行时会有多个）
    var runningCount: Int {
        tasks.filter { $0.status == .running }.count
    }

    /// 素材变化后校正帧率选择，避免选中一个当前不存在的帧率
    func normalizeFrameRateSelection() {
        let options = frameRateOptions
        guard !options.isEmpty else { return }
        if settings.outputFPS > 0,
           !options.contains(where: { abs($0 - settings.outputFPS) < 0.01 }) {
            settings.outputFPS = 0
        }
    }

    // MARK: 记住上次的设置

    private enum PrefKey {
        static let lutPath = "lastLUTPath"
        static let strength = "lastLUTStrength"
        static let logType = "lastLogType"
        static let restore = "lastRestoreTo709"
        static let restoreLUT = "lastRestoreLUTPath"
    }

    init() {
        restoreRememberedSettings()
        loadPresets()
    }

    private func restoreRememberedSettings() {
        let d = UserDefaults.standard

        if let path = d.string(forKey: PrefKey.lutPath), !path.isEmpty {
            if FileManager.default.fileExists(atPath: path) {
                settings.lutPath = path
                logs.append("已恢复上次的 LUT：\((path as NSString).lastPathComponent)")
            } else {
                logs.append("⚠️ 上次的 LUT 已不可用（可能外置硬盘未挂载）：\(path)")
            }
        }

        if d.object(forKey: PrefKey.strength) != nil {
            let v = d.double(forKey: PrefKey.strength)
            if v >= 0 && v <= 1 { settings.strength = v }
        }
        if let raw = d.string(forKey: PrefKey.logType), let t = LogType(rawValue: raw) {
            settings.logType = t
        }
        settings.restoreTo709 = d.bool(forKey: PrefKey.restore)
        if let r = d.string(forKey: PrefKey.restoreLUT), !r.isEmpty,
           FileManager.default.fileExists(atPath: r) {
            settings.restoreLUTPath = r
        }
    }

    /// 命名示例文案（设置窗口与主界面共用）
    var namingExampleText: String {
        let sample = tasks.first?.url.lastPathComponent ?? "C0001.MP4"
        let base = (sample as NSString).deletingPathExtension
        var ext = (sample as NSString).pathExtension
        if ext.isEmpty { ext = "mp4" }

        if settings.namingMode == .suffix {
            return "示例：\(base)\(settings.suffix).\(ext)"
        }
        let width = max(1, min(settings.digits, 6))
        let idx = String(format: "%0\(width)d", settings.startIndex)
        return "示例：\(settings.baseName)_\(idx).\(ext)"
    }

    /// 导出当前设置到 JSON
    func exportSettings() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "cqdslut-settings.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(settings) else { return }
        try? data.write(to: url)
        log("设置已导出：\(url.lastPathComponent)")
    }

    /// 从 JSON 导入设置（保留界面偏好）
    func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url,
              let data = try? Data(contentsOf: url),
              let loaded = try? JSONDecoder().decode(ExportSettings.self, from: data) else {
            log("⚠️ 设置文件无法解析")
            return
        }
        var merged = loaded
        merged.theme = settings.theme
        merged.language = settings.language

        // 跨机器导入时 LUT 绝对路径常常不存在，这里显式清空并提示，
        // 避免导入后静默用不上又不报错
        if !merged.lutPath.isEmpty,
           !FileManager.default.fileExists(atPath: merged.lutPath) {
            log("⚠️ 导入的 LUT 路径在本机不存在，已清空，请重新选择：\(merged.lutPath)")
            merged.lutPath = ""
        }
        if !merged.restoreLUTPath.isEmpty,
           !FileManager.default.fileExists(atPath: merged.restoreLUTPath) {
            log("⚠️ 导入的还原 LUT 路径不存在，已清空")
            merged.restoreLUTPath = ""
        }

        settings = merged
        saveRememberedSettings()
        log("设置已导入：\(url.lastPathComponent)")
    }

    /// 恢复默认（保留主题与语言）
    func resetSettingsToDefault() {
        let theme = settings.theme
        let lang = settings.language
        settings = ExportSettings()
        settings.theme = theme
        settings.language = lang
        saveRememberedSettings()
        log("已恢复默认设置")
    }

    func saveRememberedSettings() {
        L.setLanguage(settings.language)
        let d = UserDefaults.standard
        d.set(settings.lutPath, forKey: PrefKey.lutPath)
        d.set(settings.strength, forKey: PrefKey.strength)
        d.set(settings.logType.rawValue, forKey: PrefKey.logType)
        d.set(settings.restoreTo709, forKey: PrefKey.restore)
        d.set(settings.restoreLUTPath, forKey: PrefKey.restoreLUT)
    }

    private let worker = DispatchQueue(label: "com.cqdslut.worker", qos: .userInitiated)
    private let cancelLock = NSLock()
    private var cancelFlag = false

    private var cancelRequested: Bool {
        get { cancelLock.lock(); defer { cancelLock.unlock() }; return cancelFlag }
        set { cancelLock.lock(); cancelFlag = newValue; cancelLock.unlock() }
    }

    // MARK: 文件操作

    func pickVideos() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.title = "选择要套 LUT 的视频"
        panel.allowedContentTypes = ["mp4", "mov", "m4v", "mkv", "avi", "mts", "m2ts", "mxf", "webm", "flv", "wmv", "mpg", "mpeg"]
            .compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK {
            addFiles(panel.urls)
        }
    }

    func pickLUT() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.title = "选择 LUT 文件"
        panel.allowedContentTypes = ["cube", "3dl", "dat", "m3d", "png", "tif", "tiff"]
            .compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK, let url = panel.url {
            settings.lutPath = url.path
            log("已载入 LUT：\(url.lastPathComponent)")
        }
    }

    func pickOutputDir() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.title = "选择输出目录"
        if panel.runModal() == .OK, let url = panel.url {
            settings.outputDir = url.path
        }
    }

    static let videoExtensions: Set<String> = [
        "mp4","mov","m4v","mkv","avi","mts","m2ts","mxf","webm","flv","wmv","mpg","mpeg"
    ]

    static func isVideoFile(_ url: URL) -> Bool {
        videoExtensions.contains(url.pathExtension.lowercased())
    }

    /// 拖入文件夹时递归展开其中的视频文件
    static func expandDirectories(_ urls: [URL]) -> [URL] {
        var result: [URL] = []
        for u in urls {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir), isDir.boolValue {
                if let e = FileManager.default.enumerator(at: u, includingPropertiesForKeys: nil) {
                    for case let f as URL in e where Self.isVideoFile(f) {
                        result.append(f)
                    }
                }
            } else {
                result.append(u)
            }
        }
        return result.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    func addFiles(_ urls: [URL]) {
        guard !isRunning else { return }
        let expanded = Self.expandDirectories(urls)
        let existing = Set(tasks.map { $0.url.standardizedFileURL.path })
        var fresh: [VideoTask] = []
        for u in expanded where !existing.contains(u.standardizedFileURL.path) {
            var t = VideoTask(url: u)
            t.status = .probing
            fresh.append(t)
        }
        guard !fresh.isEmpty else { return }
        tasks.append(contentsOf: fresh)
        log("添加 \(fresh.count) 个视频")

        // 自动选中第一个新视频（didSet 会驱动预览刷新）
        if let first = fresh.first {
            previewTime = 0
            previewOriginal = nil
            previewGraded = nil
            if selectedTaskID == first.id {
                previewTaskID = first.id
                generatePreview(force: true)
            } else {
                selectedTaskID = first.id
            }
        }

        // 后台读取每个文件的真实参数
        let ids = fresh.map { $0.id }
        let urlsToProbe = fresh.map { $0.url }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            for (id, url) in zip(ids, urlsToProbe) {
                let info = FFmpegEngine.shared.probe(url: url)
                DispatchQueue.main.async {
                    guard let self else { return }
                    if let i = self.tasks.firstIndex(where: { $0.id == id }) {
                        self.tasks[i].info = info
                        self.tasks[i].status = .waiting
                    }
                    self.normalizeFrameRateSelection()
                }
            }
        }
    }

    func remove(_ task: VideoTask) {
        guard !isRunning else { return }
        tasks.removeAll { $0.id == task.id }
        if selectedTaskID == task.id {
            selectedTaskID = tasks.first?.id
        }
        normalizeFrameRateSelection()
    }

    func clearAll() {
        guard !isRunning else { return }
        tasks.removeAll()
        selectedTaskID = nil
        previewTaskID = nil
        previewOriginal = nil
        previewGraded = nil
        overallProgress = 0
        currentLabel = ""
        settings.outputFPS = 0
    }

    func openOutputFolder() {
        let dir: URL
        if !settings.outputDir.isEmpty {
            dir = URL(fileURLWithPath: settings.outputDir)
        } else if let first = tasks.first {
            dir = first.url.deletingLastPathComponent()
        } else {
            dir = FileManager.default.homeDirectoryForCurrentUser
        }
        NSWorkspace.shared.open(dir)
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: 开始 / 停止

    func start(onlyFailed: Bool = false) {
        guard !isRunning else { return }
        guard !tasks.isEmpty else {
            alertMessage = "请先添加至少一个视频文件。"
            return
        }
        guard !settings.lutPath.isEmpty, FileManager.default.fileExists(atPath: settings.lutPath) else {
            alertMessage = "请先选择一个 LUT 文件（.cube / .3dl / Hald CLUT .png）。"
            return
        }
        guard FFmpegEngine.shared.ffmpegURL != nil else {
            alertMessage = "未找到 ffmpeg 引擎，应用可能不完整，请重新安装。"
            return
        }

        isRunning = true
        cancelRequested = false
        overallProgress = 0
        currentLabel = ""
        logs.removeAll()

        // 停掉预览相关的所有工作，把 CPU 全留给导出
        previewDebounce?.cancel()
        previewToken = nil
        previewLoading = false
        previewOriginal = nil
        previewGraded = nil

        for i in tasks.indices {
            tasks[i].status = .waiting
            tasks[i].progress = 0
            tasks[i].outputURL = nil
            tasks[i].message = ""
        }

        let snapshot = tasks
        let config = settings

        worker.async { [weak self] in
            self?.runBatch(snapshot, config)
        }
    }

    func stop() {
        guard isRunning else { return }
        cancelRequested = true
        FFmpegEngine.shared.terminateCurrent()
        log("已请求停止…")
    }

    // MARK: 批处理主循环（后台线程）

    private func runBatch(_ snapshot: [VideoTask], _ config: ExportSettings) {
        var lutCopy: URL?
        var builtinCopy: URL?

        do {
            lutCopy = try makeTempCopy(of: URL(fileURLWithPath: config.lutPath), prefix: "userlut")

            if config.restoreTo709 {
                if !config.restoreLUTPath.isEmpty,
                   FileManager.default.fileExists(atPath: config.restoreLUTPath) {
                    builtinCopy = try makeTempCopy(of: URL(fileURLWithPath: config.restoreLUTPath),
                                                   prefix: "restore")
                    log("还原方式：自定义 LUT · \((config.restoreLUTPath as NSString).lastPathComponent)")
                } else {
                    log("⚠️ 未选择还原 LUT，将直接套用你的 LUT")
                }
            } else {
                log("还原方式：不还原（LUT 自带 Log→709 转换）")
            }
        } catch {
            finish(with: "准备 LUT 失败：\(error.localizedDescription)")
            return
        }

        // 磁盘空间预估
        if let first = snapshot.first {
            let probe = OutputPlanner.outputURL(for: first, sequenceIndex: 0, settings: config)
            let needMB = snapshot.compactMap(\.info).reduce(0.0) { $0 + Self.estimateSizeMB($1, config) }
            if let free = Self.freeSpaceMB(near: probe.deletingLastPathComponent()) {
                log(String(format: "预计输出约 %.0f MB，目标盘可用 %.0f MB", needMB, free))
                if needMB * 1.2 > free {
                    log(String(format: "⚠️ 磁盘空间可能不足（预计需要 %.0f MB）", needMB * 1.2))
                }
            }
        }

        let total = snapshot.count
        // 单文件已吃满 6~7 核，并行数不宜超过 3，否则相互抢核反而变慢
        let concurrency = max(1, min(config.concurrentJobs, 4))
        log("—— 开始处理 \(total) 个文件（并行 \(concurrency)）——")

        let taskQueue = DispatchQueue(label: "com.cqdslut.task", attributes: .concurrent)
        let semaphore = DispatchSemaphore(value: concurrency)
        let group = DispatchGroup()
        let stateLock = NSLock()
        var finished = 0
        var successCount = 0
        var failCount = 0
        var running: [UUID: Double] = [:]

        for (index, task) in snapshot.enumerated() {
            group.enter()
            taskQueue.async { [weak self] in
                guard let self else { group.leave(); return }
                semaphore.wait()
                defer { semaphore.signal(); group.leave() }

                if self.cancelRequested {
                    self.updateTask(task.id) { $0.status = .cancelled }
                    return
                }

                let info = task.info ?? FFmpegEngine.shared.probe(url: task.url)
                let outputURL = OutputPlanner.outputURL(for: task, sequenceIndex: index, settings: config)

                self.updateTask(task.id) { t in
                    t.status = .running
                    t.progress = 0
                }

                // 该素材是否支持所选帧率（必须是它自己的整数分频）
                var taskSettings = config
                if config.outputFPS > 0 {
                    let allowed = FrameRateCatalog.options(for: info.fps)
                    if !allowed.contains(where: { abs($0 - config.outputFPS) < 0.01 }) {
                        taskSettings.outputFPS = 0
                        self.log("  ⚠️ \(task.name)：\(FrameRateCatalog.label(info.fps))fps 不支持输出为 "
                                 + "\(FrameRateCatalog.label(config.outputFPS))fps，已保持原始帧率")
                    }
                }

                let outDims = FFmpegEngine.shared.outputDimensions(info: info,
                                                                   resolution: taskSettings.outputResolution)
                let outFPS = taskSettings.outputFPS > 0 ? FrameRateCatalog.label(taskSettings.outputFPS)
                                                       : FrameRateCatalog.label(info.fps)
                let pixLabel = taskSettings.force420Bit
                    ? "yuv420p"
                    : CodecMap.safePixelFormat(info.pixFmt,
                                               encoder: CodecMap.software(info.videoCodec))

                self.log("")
                self.log("▶ [\(index + 1)/\(total)] \(task.name)")
                self.log("  源参数：\(info.summary) · 机型 \(taskSettings.logType.shortName)")
                self.log("  输出规格：\(outDims.0)×\(outDims.1) · \(outFPS)fps · \(pixLabel) · "
                         + (taskSettings.bitrateMode == .original ? "源码率" : "压缩码率"))

                // 跳过已处理：输出存在且不旧于源文件
                if taskSettings.skipExisting,
                   FileManager.default.fileExists(atPath: outputURL.path),
                   let outDate = Self.fileModDate(outputURL),
                   let srcDate = Self.fileModDate(task.url),
                   outDate >= srcDate {
                    self.log("  ⏭ 已存在，跳过：\(outputURL.lastPathComponent)")
                    DispatchQueue.main.async {
                        if let i = self.tasks.firstIndex(where: { $0.id == task.id }) {
                            self.tasks[i].status = .done
                            self.tasks[i].progress = 1
                            self.tasks[i].outputURL = outputURL
                        }
                    }
                    stateLock.lock(); finished += 1; successCount += 1; stateLock.unlock()
                    DispatchQueue.main.async { self.overallProgress = Double(finished) / Double(total) }
                    return
                }

                let dir = outputURL.deletingLastPathComponent()
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

                let args = FFmpegEngine.shared.buildArguments(input: task.url,
                                                              output: outputURL,
                                                              info: info,
                                                              settings: taskSettings,
                                                              lutFile: lutCopy,
                                                              builtinLUT: builtinCopy)
                self.log("  命令：ffmpeg " + args.joined(separator: " "))

                let started = Date()
                let status = FFmpegEngine.shared.run(
                    arguments: args,
                    duration: info.duration,
                    onProgress: { [weak self] p in
                        guard let self else { return }
                        stateLock.lock()
                        running[task.id] = p
                        let snapshotProgress = running
                        let done = finished
                        stateLock.unlock()

                        let sum = snapshotProgress.values.reduce(0, +)
                        let overall = (Double(done) + sum) / Double(total)

                        DispatchQueue.main.async {
                            if let i = self.tasks.firstIndex(where: { $0.id == task.id }) {
                                self.tasks[i].progress = p
                            }
                            self.overallProgress = min(max(overall, 0), 1)
                        }
                    },
                    onLog: { [weak self] line in
                        self?.log(line)
                    }
                )

                let elapsed = Date().timeIntervalSince(started)

                stateLock.lock()
                running.removeValue(forKey: task.id)
                finished += 1
                let doneNow = finished
                if self.cancelRequested {
                    // 取消后不计入成功/失败
                } else if status == 0 {
                    successCount += 1
                } else {
                    failCount += 1
                }
                stateLock.unlock()

                if self.cancelRequested {
                    self.updateTask(task.id) { $0.status = .cancelled }
                    try? FileManager.default.removeItem(at: outputURL)
                } else if status == 0 {
                    self.updateTask(task.id) { t in
                        t.status = .done
                        t.progress = 1
                        t.outputURL = outputURL
                    }
                    self.log("  ✅ \(task.name) → \(outputURL.lastPathComponent)"
                             + "（" + String(format: "%.1f", elapsed) + " 秒）")
                } else {
                    self.updateTask(task.id) { t in
                        t.status = .failed
                        t.message = "编码失败，退出码 \(status)"
                    }
                    self.log("  ❌ 失败：\(task.name)（退出码 \(status)）")
                    // 出错时自动把日志拉出来，否则用户看不到原因
                    DispatchQueue.main.async {
                        if !self.showLog {
                            withAnimation(.easeInOut(duration: 0.18)) { self.showLog = true }
                        }
                    }
                }

                DispatchQueue.main.async {
                    self.overallProgress = Double(doneNow) / Double(total)
                }
            }
        }

        group.wait()

        if let l = lutCopy { try? FileManager.default.removeItem(at: l.deletingLastPathComponent()) }
        if let b = builtinCopy { try? FileManager.default.removeItem(at: b.deletingLastPathComponent()) }

        log("—— 全部结束：成功 \(successCount)，失败 \(failCount) ——")

        if config.openFolderAfterFinish,
           let firstOut = snapshot.first(where: { $0.outputURL != nil })?.outputURL {
            NSWorkspace.shared.activateFileViewerSelecting([firstOut])
        }

        DispatchQueue.main.async {
            self.isRunning = false
            self.currentLabel = ""
            self.overallProgress = 1
            self.schedulePreviewRefresh()   // 导出完再把预览点亮
        }
    }

    private func finish(with message: String) {
        log("❌ \(message)")
        DispatchQueue.main.async {
            self.isRunning = false
            self.alertMessage = message
        }
    }

    /// 把 LUT 复制到临时目录，用纯 ASCII 短文件名，彻底避开 ffmpeg 滤镜路径转义问题
    private func makeTempCopy(of source: URL, prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cqdslut-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ext = source.pathExtension.isEmpty ? "cube" : source.pathExtension
        let dest = dir.appendingPathComponent("\(prefix).\(ext)")
        try FileManager.default.copyItem(at: source, to: dest)
        return dest
    }

    private func updateTask(_ id: UUID, _ block: @escaping (inout VideoTask) -> Void) {
        DispatchQueue.main.async {
            if let i = self.tasks.firstIndex(where: { $0.id == id }) {
                block(&self.tasks[i])
            }
        }
    }

    func log(_ line: String) {
        DispatchQueue.main.async {
            self.logs.append(line)
            if self.logs.count > 800 { self.logs.removeFirst(self.logs.count - 800) }
        }
    }
}

// MARK: - 主界面

struct ContentView: View {
    @EnvironmentObject var store: AppStore

    /// 软件版本号（构建脚本写入 Info.plist）
    static var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HSplitView {
                QueuePane()
                    .frame(minWidth: 520)
                SettingsPane()
                    .frame(minWidth: 360, idealWidth: 400, maxWidth: 460)
            }
            Divider()
            if store.showLog {
                Divider()
                LogPane()
                    .frame(height: 118)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            footer
        }
        .alert("提示", isPresented: Binding(
            get: { store.alertMessage != nil },
            set: { if !$0 { store.alertMessage = nil } }
        )) {
            Button(L.s("好")) { store.alertMessage = nil }
        } message: {
            Text(store.alertMessage ?? "")
        }
        .onAppear {
            SelfTest.runIfNeeded()
            store.applyTheme()
        }
        .onChange(of: store.settings.theme) { _ in
            store.applyTheme()
        }
        .onChange(of: store.settings) { _ in
            store.schedulePreviewRefresh()
            store.saveRememberedSettings()
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "camera.filters")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text("cqdslut \(Self.appVersion)")
                    .font(.system(size: 15, weight: .semibold))
                Text(L.s("多机型 Log 批量调色 · 一键套 LUT 导出"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(L.lang == .en ? "\(store.tasks.count) videos" : "\(store.tasks.count) 个视频")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            if store.isRunning {
                if !store.isRunning && store.tasks.contains(where: { $0.status == .failed }) {
                    Button {
                        store.start(onlyFailed: true)
                    } label: {
                        Label(L.s("重试失败"), systemImage: "arrow.clockwise")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.bordered)
                }

                Button {
                    store.stop()
                } label: {
                    Label(L.s("停止"), systemImage: "stop.fill")
                        .frame(width: 86)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.large)
            } else {
                Button {
                    store.start()
                } label: {
                    Label(L.s("开始处理"), systemImage: "play.fill")
                        .frame(width: 86)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(store.tasks.isEmpty || store.settings.lutPath.isEmpty)
            }

            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: store.overallProgress)
                    .progressViewStyle(.linear)
                Text(store.isRunning
                     ? (store.runningCount > 1 ? "并行处理中：\(store.runningCount) 个文件"
                        : (store.runningCount == 1 ? "正在处理：1 个文件" : "准备中…"))
                     : (store.overallProgress >= 1 ? "处理完成" : "等待开始"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Text("\(Int(store.overallProgress * 100))%")
                .font(.system(size: 13, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)

            Button {
                withAnimation(.easeInOut(duration: 0.18)) { store.showLog.toggle() }
            } label: {
                Label(L.s("日志"), systemImage: store.showLog ? "chevron.down" : "text.alignleft")
                    .font(.system(size: 11))
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("显示 / 隐藏运行日志")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

// MARK: - 队列面板

struct QueuePane: View {
    @EnvironmentObject var store: AppStore
    @State private var isTargeted = false
    @State private var isHovering = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L.s("视频队列"))
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button {
                    store.pickVideos()
                } label: {
                    Label(L.s("添加视频"), systemImage: "plus")
                }
                .disabled(store.isRunning)
                Button {
                    store.clearAll()
                } label: {
                    Label(L.s("清空"), systemImage: "trash")
                }
                .disabled(store.isRunning || store.tasks.isEmpty)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            if store.tasks.isEmpty {
                emptyDropZone
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
            } else {
                // 用 ScrollView + LazyVStack 而不是 List：
                // List 内部是 NSTableView，叠加 SwiftUI 手势/选择逻辑后，
                // 高频数据更新时容易让触控板滚动失灵。ScrollView 直接走 NSScrollView，
                // 滚动事件不会被上层拦截。
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 0) {
                        ForEach(store.tasks) { task in
                            TaskRow(task: task, isSelected: store.selectedTaskID == task.id)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(store.selectedTaskID == task.id
                                              ? Color.accentColor.opacity(0.11)
                                              : Color.clear)
                                )
                                .padding(.horizontal, 4)
                            Divider().opacity(0.3).padding(.leading, 10)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(maxHeight: .infinity)

                // 导出期间彻底隐藏预览：既不占界面，也不让预览抽帧抢 CPU
                if !store.isRunning {
                    Divider()
                    PreviewPanel()
                        .frame(height: 212)
                        .transition(.opacity)
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .animation(.easeInOut(duration: 0.2), value: store.isRunning)
    }

    private var emptyDropZone: some View {
        VStack(spacing: 10) {
            Image(systemName: isTargeted ? "arrow.down.doc.fill" : "film.stack")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(isTargeted ? Color.accentColor : Color.gray.opacity(0.55))
            Text(L.s(isTargeted ? "松手即可添加" : "把视频拖到这里，或点击选择"))
                .font(.system(size: 14, weight: .medium))
            Text(L.s("支持 mp4 / mov / mkv / mts / mxf 等，可一次选多个"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(isHovering
                      ? Color.accentColor.opacity(0.05)
                      : Color(nsColor: .textBackgroundColor).opacity(0.6))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
                .foregroundStyle(isTargeted || isHovering
                                 ? Color.accentColor
                                 : Color.gray.opacity(0.35))
        )
        .contentShape(RoundedRectangle(cornerRadius: 12))   // 让整块区域（含空白）可点击
        .onTapGesture {
            guard !store.isRunning else { return }
            store.pickVideos()
        }
        .onHover { inside in
            // 手型指针，避免重复 push 导致指针卡住
            if inside && !isHovering {
                isHovering = true
                NSCursor.pointingHand.push()
            } else if !inside && isHovering {
                isHovering = false
                NSCursor.pop()
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
            guard !store.isRunning else { return false }
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    DispatchQueue.main.async { store.addFiles([url]) }
                }
            }
            return true
        }
    }
}

struct TaskRow: View {
    @EnvironmentObject var store: AppStore
    let task: VideoTask
    var isSelected: Bool = false

    var body: some View {
        HStack(spacing: 10) {
            // 只有左侧这块可点击选中，右侧按钮保持独立，
            // 不会互相抢事件，也不影响 ScrollView 的滚动手势
            Button {
                store.selectedTaskID = task.id
            } label: {
                HStack(spacing: 11) {
                    Image(systemName: "film")
                        .font(.system(size: 15))
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        .frame(width: 20)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(task.name)
                            .font(.system(size: 12.5, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Text(task.info?.summary ?? L.s("读取参数…"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        if task.status == .running {
                            ProgressView(value: task.progress)
                                .progressViewStyle(.linear)
                                .frame(height: 3)
                        }
                        if !task.message.isEmpty {
                            Text(task.message)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.red)
                                .lineLimit(2)
                        }
                    }

                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            StatusBadge(status: task.status)

            if let out = task.outputURL {
                Button {
                    store.revealInFinder(out)
                } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(.borderless)
                .help("在访达中显示")
            }

            Button {
                store.remove(task)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .disabled(store.isRunning)
            .help("移除")
        }
        .padding(.vertical, 2)
    }
}

struct StatusBadge: View {
    let status: TaskStatus

    var body: some View {
        Text(status.text)
            .font(.system(size: 10.5, weight: .medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(color.opacity(0.14))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }

    private var color: Color {
        switch status {
        case .waiting:   return .gray
        case .probing:   return .blue
        case .running:   return .orange
        case .done:      return .green
        case .failed:    return .red
        case .cancelled: return .gray
        }
    }
}

// MARK: - 设置分组容器

struct SettingBox<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.5)
        )
    }
}

// MARK: - 设置面板

struct SettingsPane: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                lutSection
                strengthSection
                colorSection
                formatSection

                // 命名、输出位置、并行等已移入设置窗口（⌘,）
            }
            .padding(16)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // LUT 文件
    private var lutSection: some View {
        SettingBox(title: L.s("LUT 文件")) {
            VStack(alignment: .leading, spacing: 8) {

                // 预设切换
                HStack(spacing: 6) {
                    Picker("", selection: Binding(
                        get: { store.activePresetID },
                        set: { id in
                            guard let id, let p = store.presets.first(where: { $0.id == id }) else {
                                store.activePresetID = nil
                                return
                            }
                            store.applyPreset(p)
                        }
                    )) {
                        Text(L.lang == .en ? "No preset" : "不使用预设").tag(UUID?.none)
                        ForEach(store.presets) { p in
                            Text(p.name).tag(UUID?.some(p.id))
                        }
                    }
                    .labelsHidden()
                    .disabled(store.isRunning)

                    Button {
                        store.promptSavePreset()
                    } label: {
                        Image(systemName: "plus.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("把当前参数保存为预设")
                    .disabled(store.isRunning)
                }
                Button {
                    store.pickLUT()
                } label: {
                    HStack {
                        Image(systemName: "cube.transparent")
                        Text(L.s(store.settings.lutPath.isEmpty ? "选择 LUT…" : "更换 LUT…"))
                        Spacer()
                    }
                }
                .controlSize(.regular)
                .disabled(store.isRunning)

                if !store.settings.lutPath.isEmpty {
                    Text((store.settings.lutPath as NSString).lastPathComponent)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(store.settings.lutPath)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.head)
                } else {
                    Text(L.s("支持 .cube / .3dl / .dat / Hald CLUT (.png/.tif)"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // 强度
    private var strengthSection: some View {
        SettingBox(title: L.s("LUT 强度")) {
            VStack(spacing: 6) {
                HStack {
                    Slider(value: $store.settings.strength, in: 0...1)
                        .disabled(store.isRunning)
                    Text("\(Int((store.settings.strength * 100).rounded()))%")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .frame(width: 42, alignment: .trailing)
                }
                HStack(spacing: 6) {
                    ForEach([0.0, 0.25, 0.5, 0.75, 1.0], id: \.self) { v in
                        Button("\(Int(v * 100))%") {
                            store.settings.strength = v
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(store.isRunning)
                    }
                }
            }
        }
    }

    // 输入色彩
    private var colorSection: some View {
        SettingBox(title: L.s("输入色彩")) {
            VStack(alignment: .leading, spacing: 9) {

                Picker("", selection: $store.settings.logType) {
                    ForEach(LogType.allCases) { t in
                        Text(t.title).tag(t)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .disabled(store.isRunning)

                if store.settings.logType.isLog {
                    Toggle(L.s("先还原到 Rec.709 再套 LUT"), isOn: $store.settings.restoreTo709)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11.5))
                        .disabled(store.isRunning)

                    Text(store.restoreHint)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if store.settings.restoreTo709 && !store.settings.logType.hasBuiltinRestore {
                        HStack(spacing: 8) {
                            Button(L.s("选择还原 LUT…")) { store.pickRestoreLUT() }
                                .controlSize(.small)
                                .disabled(store.isRunning)
                            if !store.settings.restoreLUTPath.isEmpty {
                                Text((store.settings.restoreLUTPath as NSString).lastPathComponent)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer()
                        }
                    }
                } else {
                    Text(L.s("素材已经是正常画面，直接套风格 LUT 即可。"))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // 输出规格：分辨率 / 帧率 / 码率
    private var formatSection: some View {
        SettingBox(title: L.s("输出规格")) {
            VStack(alignment: .leading, spacing: 13) {

                VStack(alignment: .leading, spacing: 5) {
                    Text(L.s("分辨率"))
                        .font(.system(size: 11.5))
                    Picker("", selection: $store.settings.outputResolution) {
                        ForEach(OutputResolution.allCases) { r in
                            Text(r.title).tag(r)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .disabled(store.isRunning)
                }

                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(L.s("帧率"))
                            .font(.system(size: 11.5))
                        Spacer()
                        Text(L.lang == .en ? "Source \(store.sourceFrameRateLabel)" : "源 \(store.sourceFrameRateLabel)")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Picker("", selection: $store.settings.outputFPS) {
                        Text(L.s("原始")).tag(0.0)
                        ForEach(store.frameRateOptions, id: \.self) { fps in
                            Text("\(FrameRateCatalog.label(fps))").tag(fps)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .disabled(store.isRunning || store.tasks.isEmpty)

                    Text(L.s("仅提供源帧率的整数分频，避免出现非整倍帧率导致卡顿"))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text(L.s("编码格式"))
                        .font(.system(size: 11.5))
                    Picker("", selection: $store.settings.codecChoice) {
                        ForEach(VideoCodecChoice.allCases) { c in
                            Text(c.title).tag(c)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .disabled(store.isRunning)

                    Text(store.settings.codecChoice.hint)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text(L.s("码率"))
                        .font(.system(size: 11.5))
                    Picker("", selection: Binding(
                        get: { store.settings.bitrateMode },
                        set: { mode in
                            store.settings.bitrateMode = mode
                            // 选「压缩」即代表发平台，自动切 4:2:0 8bit 提速；仍可手动关掉
                            store.settings.force420Bit = (mode == .compressed)
                        }
                    )) {
                        ForEach(BitrateMode.allCases) { m in
                            Text(m.title).tag(m)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .disabled(store.isRunning)

                    Toggle(isOn: $store.settings.force420Bit) {
                        Text(L.s("输出 4:2:0 8bit"))
                            .font(.system(size: 11.5))
                    }
                    .toggleStyle(.checkbox)
                    .disabled(store.isRunning)

                    Text(L.s("编码快 2–3 倍、文件更小。视频平台最终都会转成 4:2:0 8bit，10bit 4:2:2 的额外色彩信息会被丢弃。选「压缩」会自动开启，也可手动关掉。"))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if !store.bitrateHint.isEmpty {
                        Text(store.bitrateHint)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

// MARK: - 日志面板

struct LogPane: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L.s("日志"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(store.logs.joined(separator: "\n"), forType: .string)
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .help("复制全部日志")

                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { store.showLog = false }
                } label: {
                    Image(systemName: "chevron.down")
                }
                .buttonStyle(.borderless)
                .help("收起日志")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(store.logs.enumerated()), id: \.offset) { _, line in
                            Text(line.isEmpty ? " " : line)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(line.hasPrefix("❌") ? Color.red
                                                 : line.hasPrefix("✅") ? Color.green
                                                 : line.hasPrefix("▶") ? Color.primary
                                                 : Color(nsColor: .secondaryLabelColor))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
                }
                .onChange(of: store.logs.count) { _ in
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor).opacity(0.7))
    }
}

// MARK: - 内置自检（打包验证用）

enum SelfTest {
    /// 设置环境变量 LUTFORGE_SELFTEST=1 启动时，会把引擎状态写到 /tmp/cqdslut_selftest.txt 后退出
    static func runIfNeeded() {
        guard ProcessInfo.processInfo.environment["LUTFORGE_SELFTEST"] == "1" else { return }

        var report = ""
        let engine = FFmpegEngine.shared
        report += "bundle=\(Bundle.main.bundlePath)\n"
        report += "engine_path=\(engine.ffmpegURL?.path ?? "NOT_FOUND")\n"

        if let exe = engine.ffmpegURL {
            let p = Process()
            p.executableURL = exe
            p.arguments = ["-version"]
            let pipe = Pipe()
            p.standardOutput = pipe
            do {
                try p.run()
                p.waitUntilExit()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                let first = (String(data: data, encoding: .utf8) ?? "").components(separatedBy: "\n").first ?? ""
                report += "version=\(first)\n"
                report += "exit=\(p.terminationStatus)\n"
            } catch {
                report += "exec_error=\(error.localizedDescription)\n"
            }
        }

        report += "builtin_lut=disabled\n"

        try? report.write(toFile: "/tmp/cqdslut_selftest.txt", atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }
}


// MARK: - 内嵌预览面板

struct PreviewPanel: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "eye")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Text(store.previewTitle)
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if store.previewLoading {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.7)
                }
                Spacer()
                Text(store.previewSubtitle)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Button {
                    store.generatePreview(force: true)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 9))
                }
                .buttonStyle(.borderless)
                .help("重新取帧")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)

            HStack(spacing: 1) {
                pane("原始", store.previewOriginal)
                pane("套 LUT 后", store.previewGraded)
            }

            HStack(spacing: 8) {
                Slider(value: $store.previewTime,
                       in: 0...max(store.previewDuration, 0.1)) { editing in
                    if !editing { store.generatePreview(force: true) }
                }
                .controlSize(.mini)

                Text(String(format: "%.1f/%.1fs", store.previewTime, store.previewDuration))
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 64, alignment: .trailing)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
        }
        .background(Color(nsColor: .textBackgroundColor).opacity(0.55))
    }

    private func pane(_ title: String, _ image: NSImage?) -> some View {
        ZStack {
            Color.black

            if let img = image {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else if store.previewLoading {
                ProgressView().controlSize(.mini)
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 16))
                    .foregroundStyle(.white.opacity(0.3))
            }

            VStack {
                HStack {
                    Text(title)
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Color.black.opacity(0.5), in: Capsule())
                    Spacer()
                }
                Spacer()
            }
            .padding(5)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }
}

// MARK: - 设置窗口（⌘, 打开）

struct SettingsView: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        TabView {
            generalTab
                .tabItem { Label(L.s("通用"), systemImage: "gearshape") }
            processTab
                .tabItem { Label(L.s("处理"), systemImage: "cpu") }
            outputTab
                .tabItem { Label(L.s("输出"), systemImage: "folder") }
            advancedTab
                .tabItem { Label(L.s("高级"), systemImage: "slider.horizontal.3") }
        }
        .frame(width: 600, height: 500)
        .padding(.top, 8)
    }

    private var generalTab: some View {
        Form {
            Section("界面语言") {
                Picker(L.s("语言"), selection: $store.settings.language) {
                    ForEach(Language.allCases) { l in
                        Text(l.title).tag(l)
                    }
                }
                .pickerStyle(.menu)
                Text(L.s("切换语言后需要重启程序生效。"))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("外观") {
                Picker(L.s("主题"), selection: $store.settings.theme) {
                    ForEach(ThemeMode.allCases) { t in
                        Text(t.title).tag(t)
                    }
                }
                .pickerStyle(.segmented)
                Text(L.s("深色模式只影响界面，不影响导出结果。"))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("完成后行为") {
                Toggle(L.s("处理完成后在访达中定位到成品"), isOn: $store.settings.openFolderAfterFinish)
            }
        }
        .formStyle(.grouped)
    }

    private var processTab: some View {
        Form {
            Section("并发") {
                Picker(L.s("同时处理"), selection: $store.settings.concurrentJobs) {
                    Text(L.s("1 个")).tag(1)
                    Text(L.s("2 个")).tag(2)
                    Text(L.s("3 个")).tag(3)
                    Text(L.s("4 个")).tag(4)
                }
                .pickerStyle(.segmented)
                Text(store.concurrencyHint)
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("重复处理") {
                Toggle(L.s("跳过已处理的文件"), isOn: $store.settings.skipExisting)
                Text(L.s("批量重跑时只处理新增或源文件已更新的素材，避免重复编码。输出文件比源文件新即视为已处理。"))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("同名文件") {
                Toggle(L.s("覆盖已存在的同名输出文件"), isOn: $store.settings.overwrite)
                Text(L.s("关闭时，重名文件会自动加 _2、_3 后缀。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var outputTab: some View {
        Form {
            Section("输出位置") {
                Picker(L.s("位置"), selection: $store.settings.outputLocation) {
                    ForEach(OutputLocation.allCases) { l in
                        Text(l.title).tag(l)
                    }
                }
                .pickerStyle(.menu)

                if store.settings.outputLocation == .sourceSubfolder {
                    HStack {
                        Text(L.s("子文件夹名"))
                        TextField("_lut", text: $store.settings.outputSubfolderName)
                            .frame(width: 140)
                    }
                }
                if store.settings.outputLocation == .custom {
                    HStack {
                        Button(L.s("选择目录…")) { store.pickOutputDir() }
                        Text(store.settings.outputDir.isEmpty
                             ? "未选择"
                             : (store.settings.outputDir as NSString).lastPathComponent)
                            .font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
            }

            Section("命名方式") {
                Picker("", selection: $store.settings.namingMode) {
                    ForEach(NamingMode.allCases) { m in
                        Text(m.title).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if store.settings.namingMode == .suffix {
                    HStack {
                        Text(L.s("后缀"))
                        TextField("_lut", text: $store.settings.suffix)
                            .frame(width: 130)
                    }
                } else {
                    HStack {
                        Text(L.s("文件名"))
                        TextField("output", text: $store.settings.baseName)
                            .frame(width: 130)
                        Text(L.s("起始"))
                        TextField("1", value: $store.settings.startIndex, format: .number)
                            .frame(width: 56)
                        Text(L.s("位数"))
                        TextField("3", value: $store.settings.digits, format: .number)
                            .frame(width: 46)
                    }
                }
                Text(store.namingExampleText)
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onChange(of: store.settings) { _ in store.saveRememberedSettings() }
    }

    private var advancedTab: some View {
        Form {
            Section("配置备份") {
                HStack(spacing: 10) {
                    Button(L.s("导出设置…")) { store.exportSettings() }
                    Button(L.s("导入设置…")) { store.importSettings() }
                }
                Text(L.s("导出的 JSON 包含 LUT 路径、强度、输出规格等参数，可在另一台 Mac 上导入。"))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("恢复默认") {
                Button(L.s("恢复默认设置")) { store.resetSettingsToDefault() }
                Text(L.s("只重置参数，不会清空视频队列。"))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("关于") {
                Text(L.lang == .en
                 ? "cqdslut \(ContentView.appVersion) · Fully offline, nothing uploaded"
                 : "cqdslut \(ContentView.appVersion) · 本地离线运行，不上传任何素材")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
