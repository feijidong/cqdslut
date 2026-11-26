#!/usr/bin/env python3
"""
为 dmg 安装盘写入 .DS_Store：固定窗口尺寸、图标大小与位置。

这样用户双击 dmg 后看到的是标准安装盘布局（左边 app、右边 Applications），
不依赖 Finder 的 AppleScript 自动化权限（本机构建环境里该权限被拒绝）。

用法：python3 make_dsstore.py <stage目录> <app名>
"""

import os
import sys

try:
    from ds_store import DSStore
except ImportError:
    print("✗ 缺少 ds_store 库，请执行：python3 -m pip install --user ds_store")
    sys.exit(1)

stage = sys.argv[1] if len(sys.argv) > 1 else "."
app_name = sys.argv[2] if len(sys.argv) > 2 else "cqdslut.app"

path = os.path.join(stage, ".DS_Store")
if os.path.exists(path):
    os.remove(path)

with DSStore.open(path, "w+") as d:
    # 窗口：位置 (240,150)，尺寸 620×400
    d["."]["bwsp"] = {
        "WindowBounds": "{{240, 150}, {620, 400}}",
        "ShowSidebar": False,
        "ShowStatusBar": False,
        "ShowPathbar": False,
        "ShowTabView": False,
        "ShowToolbar": False,
        "ContainerShowSidebar": False,
        "PreviewPaneVisibility": False,
        "SidebarWidth": 0,
    }

    # 图标视图：浅灰底、132px 大图标、名称在下方
    d["."]["icvp"] = {
        "viewOptionsVersion": 1,
        "backgroundType": 1,
        "backgroundColorRed": 0.961,
        "backgroundColorGreen": 0.961,
        "backgroundColorBlue": 0.973,
        "iconSize": 132.0,
        "textSize": 13.0,
        "arrangeBy": "none",
        "showIconPreview": True,
        "showItemInfo": False,
        "labelOnBottom": True,
        "gridOffsetX": 0.0,
        "gridOffsetY": 0.0,
        "gridSpacing": 100.0,
    }

    # 图标坐标：左 = 应用本体，右 = 应用程序文件夹
    d[app_name]["Iloc"] = (155, 175)
    d["Applications"]["Iloc"] = (465, 175)

size = os.path.getsize(path)
print(f"✓ .DS_Store 已写入（{size} 字节）：{app_name} 在左，Applications 在右")
