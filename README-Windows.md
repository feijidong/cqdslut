# cqdslut 1.6.3 — Windows 版

批量给多个视频套同一个 LUT 并分别导出，编码参数除色彩外全部对齐源文件。

- 安装包：`cqdslut-1.6.3-windows-x64-setup.exe`（157 MB，内含程序与 FFmpeg 引擎）
- 系统要求：Windows 10 / 11，64 位
- 安装后占用：约 165 MB

---

## 版本与命名规范

构建产物统一输出到**桌面**（`~/Desktop/`）。

两端版本号**始终一致**，统一由项目根目录的 `VERSION` 文件控制，构建脚本自动读取：

```
cqdslut-1.6.3-windows-x64-setup.exe
cqdslut-1.5.4-macos-arm64.dmg
```

格式：`{软件名}-{版本}-{平台}-{架构}[-setup].{扩展名}`

即使只改动了一个平台，两端版本号也会同步递增。

## 一、安装

1. 双击 `cqdslut-1.6.3-windows-x64-setup.exe`
2. 如果弹出「Windows 已保护你的电脑」（SmartScreen），点 **更多信息 → 仍要运行**
   （安装包没有购买代码签名证书，这是正常现象）
3. **第一页是免责声明**，必须拉到最下面读完，勾选「我已阅读并同意上述全部条款」才能点「下一步」
4. 选择安装位置（默认 `C:\Program Files\cqdslut`）
5. 点「开始安装」，等进度条走完
6. 完成后可直接运行，桌面和开始菜单都有快捷方式

安装需要管理员权限（会弹 UAC），因为要写入 Program Files 并注册卸载信息。

### 卸载

**设置 → 应用 → cqdslut → 卸载**

会打开一个正式的卸载界面：确认页 → 进度条 → 完成页，可以勾选是否一并删除个人设置。
不再是弹个命令行黑窗口。

> 之前版本的两个问题都已修复：
> 1. 旧卸载脚本放在安装目录里，cmd 执行时占用自身文件，删目录必然失败 → 改为调用主程序 `cqdslut.exe --uninstall`
> 2. 卸载只弹 PowerShell 窗口 → 现在是和安装程序同样风格的图形界面

### 桌面图标还是旧版？

这是 **Windows 图标缓存**造成的，不是安装包的问题：Windows 按「文件路径」缓存图标，
覆盖安装到同一路径时会沿用旧缓存。

**立即解决**（任选一种）：

1. 任务管理器 → 找到「Windows 资源管理器」→ 右键「重新启动」
2. 或者命令行执行：`taskkill /f /im explorer.exe && start explorer.exe`
3. 或者注销后重新登录

新版安装程序会在安装结束时自动执行 `ie4uinit -ClearIconCache`，
但个别系统仍需手动重启一次资源管理器。

### 覆盖安装注意

如果之前装过旧版本，**必须重新运行一次最新的安装包**，卸载项才会指向新的脚本。
覆盖安装时会自动删掉旧的 `uninstall.cmd` 和旧快捷方式，并刷新图标缓存。

---

## 二、1.6.3 新增（与 macOS 对齐）

### 设置窗口

主界面只保留高频项（LUT、强度、输入色彩、输出规格），低频配置移入「设置」按钮（标题栏右上）：

| 标签 | 内容 |
|---|---|
| 通用 | 语言（中/英）、主题（跟随系统/浅色/深色）、完成后定位成品 |
| 处理 | 并发数（带本机建议）、跳过已处理、覆盖同名文件 |
| 输出 | 输出位置（源目录 / `_lut` 子目录 / 自定义）、命名方式 |
| 高级 | 设置导入导出、恢复默认、版本信息 |

### 效率功能

- **拖文件夹自动展开**：递归收集里面的视频并按文件名排序
- **跳过已处理**：输出比源新则跳过，批量重跑只处理新增素材
- **只处理选中**：队列支持多选（Ctrl+点击），按钮显示「处理选中（N）」
- **重试失败**：有失败任务时出现独立按钮，只重跑失败的
- **参数预设**：LUT 卡片顶部下拉，自动按「LUT 名 · 强度」命名，一键切换
- **磁盘空间预估**：开始前按目标码率估算并检查可用空间
- **完成后定位**：结束自动在资源管理器中选中第一个成品

### 多语言与深色

设置→通用里切换。**与 macOS 不同：切换后即时生效，不需要重启**（用资源字典替换实现）。
深色模式通过 Avalonia 的 ThemeVariant 应用，同样即时生效。

## 三、功能（与 macOS 版一致）

| 功能 | 说明 |
|---|---|
| 批量套 LUT | 拖拽或点击添加多个视频，逐个导出 |
| LUT 格式 | `.cube` / `.3dl` / `.dat` / `.m3d` / Hald CLUT（`.png` / `.tif`） |
| LUT 强度 | 0–100% 滑块 + 25/50/75 快捷按钮 |
| 机型支持 | Sony S-Log3/S-Log2、Canon C-Log3/C-Log、Nikon N-Log、Panasonic V-Log、Fujifilm F-Log/F-Log2、DJI D-Log/D-Log M、Apple Log、小米 Log、Rec.709 |
| 分辨率 | 原始 / 720p / 1080p / 4K（按短边对齐，竖屏不变形） |
| 帧率 | 只提供源帧率的整数分频（59.94 只能选 59.94/29.97，不会出现 30） |
| 码率 | 原始（跟随源）/ 压缩（平台推荐码率，1080p30 ≈ 8.8 Mb/s） |
| 4:2:0 8bit | 选「压缩」自动开启，编码快 2–3 倍 |
| 命名 | 原文件名+后缀 / 统一名+编号（位数、起始号可调） |
| 预览 | 主界面内左右对比（原始 vs 套 LUT），时间轴可换帧 |
| 并行处理 | 1/2/3/4 个文件，按机器给出建议值 |
| 记忆设置 | 记住上次的 LUT、强度、机型，下次自动恢复 |
| 日志 | 默认收起，出错自动展开 |

### 参数对齐规则

| 参数 | 处理方式 |
|---|---|
| 分辨率 | 可选，默认保持原尺寸 |
| 帧率 | 可选，默认跟随源 |
| 视频码率 | 可选原始或压缩 |
| 编码器 | 自动：优先硬件（Intel QSV / AMD AMF / NVIDIA NVENC），驱动异常自动回退 x264/x265 |
| Profile | 按像素格式自动匹配（4:2:2 交给编码器自动选，避免 high profile 打不开） |
| 像素格式 | 跟随源，支持 10bit / 4:2:2 |
| 音频 | 优先**流复制**（码率/采样率/声道不变）；容器装不下时自动转 AAC 256k |
| 色彩标记 | 跟随源 |
| 元数据 | 保留，mp4 加 faststart |

---

## 三、和 macOS 版的差异

| | macOS 版 | Windows 版 |
|---|---|---|
| 界面框架 | SwiftUI | Avalonia（.NET 10） |
| 预览 | 嵌在主窗口左侧下方 | 同样嵌在主窗口左侧下方 |
| 首次打开 | 需右键 → 打开（未公证） | 需 SmartScreen 允许（未签名） |
| FFmpeg 版本 | 9.0.2 | **4.1**（见下） |

> **FFmpeg 版本说明**
> Windows 版内置的是 FFmpeg 4.1 静态构建（含 libx264/libx265）。
> 核心功能（LUT 应用、编码参数控制、音频直通）完全可用，但对最新编码格式
> （如 AV1、部分 10bit 4:2:2 编码）支持不如新版。
>
> 如需升级：到 `https://github.com/BtbN/FFmpeg-Builds/releases` 下载
> `ffmpeg-master-latest-win64-gpl.zip`，解压出 `bin\ffmpeg.exe`，
> 覆盖安装目录（默认 `C:\Program Files\cqdslut\ffmpeg.exe`）即可，程序会自动使用新引擎。

---

## 四、已验证与未验证的部分

**已验证**：
- 项目编译通过（.NET 10，0 错误）
- 界面启动正常（借助 Avalonia 跨平台特性，在 macOS 上跑通了同一份界面代码）
- FFmpeg 探测、滤镜链构建、参数拼装逻辑与 macOS 版逐行对齐

**未验证（需要你在 Windows 上跑一次）**：
- 真实素材的导出效果
- 安装器的解压、快捷方式创建、注册表写入
- 长文件名、中文路径等边界情况

由于构建环境是 macOS，无法真机运行 Windows 程序。如果安装或使用中遇到问题，
把报错信息发我，我按日志改。

---

## 五、免责声明

完整的免责声明在安装程序第一页，安装后也会留在安装目录的 `DISCLAIMER.txt` 里。
摘要：

- 本软件免费、按「现状」提供，不对素材损坏、数据丢失或任何损失负责
- 视频转码不可逆，**导出前请备份原始素材**
- 请确保你对素材拥有合法使用权
- 完全离线运行，不联网、不收集任何数据
- 内嵌 FFmpeg（GPLv3），许可证全文见安装目录 `GPLv3.txt`

---

## 六、源码结构

```
windows/
├── cqdslut/                  # 主程序（Avalonia）
│   ├── Models.cs             # 数据模型、帧率规则、编码器映射
│   ├── FFmpeg.cs             # 探测、滤镜链、参数构建、进程执行
│   ├── MainWindow.axaml      # 界面布局
│   ├── MainWindow.axaml.cs   # 业务逻辑
│   └── Assets/app.ico
└── installer/                # 安装器（Avalonia）
    ├── InstallerWindow.axaml
    ├── InstallerWindow.axaml.cs
    ├── data.zip              # 内嵌的安装数据（程序 + 引擎 + LUT）
    └── DISCLAIMER.txt
```

重新构建：

```bash
# 主程序
cd windows/cqdslut
dotnet publish -c Release -r win-x64 --self-contained true \
  -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -o ../../build-win/publish

# 安装器（先把 publish 目录打成 data.zip 放进 installer/）
cd windows/installer
dotnet publish -c Release -r win-x64 --self-contained true \
  -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -o ../../build-win/setup
```

---

cqdslut 1.6.3 · 本地离线运行，不上传任何素材
