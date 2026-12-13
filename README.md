# Luma 1.0

适用于 Apple Silicon Mac 的独立菜单栏应用，最低编译目标为 macOS 14。运行 `./build.sh` 生成本地签名的应用，未做 Apple 公证。双击 Luma.app，点击菜单栏方框内的太阳。没有 Dock 图标。可在面板右下角退出。

- 点击「识别屏幕」显示编号。按桌面横坐标排列，点击名称切换下方设置。主屏默认选中。开启「亮度联动」后，拖动一块屏幕的亮度条会把其他就绪的屏幕设为同一百分比。
- 「系统」使用 DisplayServices，「DDC」通过显示器的 DDC/CI 调节硬件。「软件」使用黑色遮罩，亮度最低 15%。如果读数异常，确认显示器已打开 DDC/CI，点击「重新读取」。两款工具同时改亮度可能相互覆盖。
- 「显示模式」按 HiDPI 或标准分辨率、尺寸、刷新率分组。只列出 macOS 已提供的桌面模式。切换后需要确认，15 秒未确认会尝试恢复。若显示器断开或系统拒绝恢复，请使用系统显示设置。
- 「日间」和「夜间」是自定义位置。先调好后点保存，之后点击名称应用。更新会覆盖对应预设。按屏幕 UUID 和控制方式匹配，跳过不匹配的屏幕。不保存音量或显示模式。
- 快捷键默认关闭。勾选后 Control + Option + ↑ 或 ↓ 会让所有就绪屏幕分别增减 5 个百分点。外屏按最近读数调整。
- 退出后软件滤镜消失，硬件参数和显示模式保留。暖色滤镜是视觉叠加，不用于校色。
- 不含自定义显示驱动、虚拟屏、EDID 覆盖、XDR 增亮或画中画。部分接口为私有接口，系统升级可能影响兼容性。

## 构建和检查

在本目录运行 `./build.sh`，需要 Apple Command Line Tools。默认生成上一级目录中的 Luma.app，也可传入目标 .app 路径。重新构建前先退出旧版。运行 `../Luma.app/Contents/MacOS/Luma --check` 只读检查屏幕和界面控件范围。

## 来源与许可

Luma 独立开发，可单独运行。项目参考了 [BetterDisplay](https://github.com/waydabber/BetterDisplay) 的公开功能说明，与该产品及其开发者没有隶属或代言关系。仓库未包含该应用的二进制文件、图标或专有源码。

外接显示器的 DDC/CI 通信使用 [waydabber/m1ddc](https://github.com/waydabber/m1ddc/tree/13d3c78010cf0d6e04cbfd5875cf55c2eaa2d5c7)。原始代码、Makefile 和完整 [MIT 许可及版权声明](vendor/m1ddc/LICENSE) 位于 `vendor/m1ddc/`。构建脚本会将该声明一并放入应用的 Resources 目录。

上述 MIT 许可仅适用于 m1ddc。本仓库暂未为 Luma 自有部分另行授予开源许可。
