# -*- coding: utf-8 -*-
import os

# 1. 你的 App 路径（可通过命令行 -D app=... 覆盖，也可直接改这里）
app_path = defines.get("app", "/Users/danim/Desktop/Ramdisque.app")
app_name = os.path.basename(app_path)

# 2. 放入 DMG 的文件
files = [app_path]

# 3. 创建 Applications 拖拽快捷方式
symlinks = {"Applications": "/Applications"}

# 4. 背景图路径
background = "/Users/danim/Desktop/bg.png"

# 5. 隐藏多余的 Finder 边栏/工具栏，只保留纯净内容区
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False

# 6. 窗口位置和大小：((x, y), (宽, 高))
# 背景图是 600x360，加上约 28px 标题栏，高度设为 388
window_rect = ((200, 150), (600, 388))

# 7. 图标大小与位置（内容区坐标，600x360 内的相对位置）
icon_size = 100
icon_locations = {
    app_name: (160, 180),        # 左侧 App 图标
    "Applications": (440, 180),  # 右侧 Applications 快捷方式
}