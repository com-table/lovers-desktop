# 圣诞桌面

把冬天带进桌面的节日特效应用：桌面飘雪、窗口积雪、推雪车、滚雪球、堆雪人、种圣诞树、挂彩灯，安静地待在菜单栏里。

官网：**https://table.parrots.top**

## 功能

- **桌面降雪**：细雪、团雪、结晶三种形态，风向、速度与密度可调
- **积雪与推雪车**：雪花会停在窗口上沿慢慢堆高，积满后有推雪车开过来清走
- **滚雪球 · 堆雪人**：拖动雪球在桌面上滚动变大，两颗满球相遇叠成雪人，还能戴上帽子、围巾、烟斗
- **圣诞树与挂饰**：把树种在窗口上或屏幕底部，挂上彩球、蝴蝶结与彩灯
- **圣诞彩灯**：沿窗口顶部挂起灯串，多种闪烁方式与灯泡样式
- **壁纸与音乐**：自动切换冬季壁纸，下雪时播放安静的节日音乐

## 下载

- 官网：https://table.parrots.top
- macOS 直接下载：https://dl.parrots.top/app/Christmas-1.0.0.dmg

## 系统要求

- macOS 12 及以上

## 仓库结构

| 目录 | 说明 |
| --- | --- |
| `lovers_desktop_mac/` | macOS 客户端（Swift · AppKit + SwiftUI） |
| `lovers_desktop_win/` | Windows 客户端（开发中） |

## 从源码构建

macOS 端需要 Xcode 14 及以上：

```bash
open lovers_desktop_mac/LoversDesktop.xcodeproj
```

选择 `LoversDesktop` scheme 运行即可，命令行构建：

```bash
cd lovers_desktop_mac
xcodebuild -project LoversDesktop.xcodeproj -scheme LoversDesktop -configuration Release build
```

## 说明

应用常驻菜单栏，不占用 Dock；启动后默认开始下雪。

## 版权

Copyright © 2025-2026 table.parrots.top
