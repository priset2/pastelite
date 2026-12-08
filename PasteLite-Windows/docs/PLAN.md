# PasteLite Windows — 迁移规划

> 状态：M0 / M1 已实施（Core、Win32 平台层、面板 UI、构建产物）。
> 本文件解释**为什么这样迁**，以及和 macOS 端如何保持同一套产品逻辑。

## 1. 目标

把 macOS 的 PasteLite 迁到 Windows，保留三件事：

1. **同一套产品哲学**：内容、配置、执行状态都是同一种卡片；粘贴一张卡片 = 执行它。
2. **同一套数据模型**：卡片字段、搜索语法、文本变换、片段变量、历史策略与 macOS 端一一对应，将来可以互相导入。
3. **同一套观感**：底部横向卡片流、纸片质感、玻璃背景、单击选中 / 双击复制。

不追求像素级复刻 macOS 端的 SwiftUI 实现——两个系统的原生控件、字体渲染、圆角与阴影机制不同，硬套会得到"像但不像"的界面。Windows 版按 Fluent 的度量重新排，但保留卡片流的节奏。

## 2. 技术选型

| 层 | 选型 | 理由 |
| --- | --- | --- |
| 运行时 | .NET 8（LTS） | 单文件发布、AOT 可选、Windows 自带运行时更新通道 |
| 核心逻辑 | 纯 C# 类库，零平台依赖 | 可单元测试，可被未来的 CLI / MCP / 服务复用 |
| UI | Avalonia 11（XAML + Skia） | 同一份 UI 能在 macOS 上跑起来做视觉验证；Windows 上用 Fluent 主题；比 Electron 轻一个数量级 |
| Windows 集成 | 直接 P/Invoke Win32 | 剪贴板监听、热键、托盘都用系统原生机制，不引入 shell 钩子 |

**为什么不是 WinUI 3**：WinUI 3 更"原生"，但只能在 Windows 上编译，而本机没有 Windows 环境，等于交付一堆无法验证的 XAML。Avalonia 让我们能在这台 Mac 上把同一套界面真正跑起来、截图、修 bug，再把 `win-x64` 产物交叉发布出来。平台层单独抽成 `PasteLite.Windows`，将来若改用 WinUI 3，只需换 UI 外壳，Core 与平台层不动。

**为什么不是 Electron**：内存与安装体积是 PasteLite 的核心约束，macOS 版 App 只有 4 MB。

## 3. 与 macOS 端的分层对应

```
macOS 版                              Windows 版
Sources/PasteCore        ────────►    src/PasteLite.Core
  ClipItem / ClipKind                  同名字段，camelCase JSON
  HistoryPolicy                        同一套插入 / 去重 / 淘汰规则
  ClipSearchQuery                      同样的操作符语法
  TextTransform                        同样的变换集合
  SnippetExpander                      同样的 {date} {clipboard} {ask:x} 变量
Sources/PasteInfra       ────────►    src/PasteLite.Windows
  ClipboardWatcher (NSPasteboard)      AddClipboardFormatListener + 消息窗口
  HotkeyManager (Carbon)               RegisterHotKey
  Actions/*.swift                       Actions/*.cs（CoreAudio、注册表、PowerShell 兜底）
  JSONHistoryStore                     JsonHistoryStore（同一份 schema）
Sources/PasteUI          ────────►    src/PasteLite.App
  PanelView / ClipCard                 PanelWindow / ClipCardView
Sources/PasteLite        ────────►    src/PasteLite.App/Program.cs + Tray
```

## 4. 迁移取舍

**照搬**
- 卡片模型与所有字段（含 `ocrText`、`isSecret`、`isSnippet`、`useCount`）。
- 历史策略：新条目置顶、相同内容合并、置顶不淘汰、按条数与天数裁剪。
- 搜索语法：`kind:` `app:` `before:` `after:` `pinned:` `snippet:` 以及中文别名。
- 文本变换与片段变量。
- 粘贴队列（FIFO + 撤销 + 调整顺序）。
- 自动化规则：来源应用 → 归入板块；目标应用 → 粘贴为纯文本。

**换实现**
- 剪贴板格式：macOS 的 `NSPasteboard` 类型换成 `CF_UNICODETEXT` / `HTML Format` / `Rich Text` / `DIB` / `HDROP`。Windows 的 `CF_DIB` 需要转成 PNG 落盘，`CF_HDROP` 读文件路径。
- 全局热键：Carbon 换成 `RegisterHotKey`，同样支持 ⇧⌘V 在 Windows 上映射为 `Ctrl+Shift+V`（避开系统占用的 `Win+V`）。
- 动作模块：`osascript` / 私有框架换成 CoreAudio COM、注册表、`SetSuspendState`、`SHEmptyRecycleBin`。不再有"蓝牙"这类需要私有 API 的动作。
- 托盘：`NSStatusItem` 换成 `Shell_NotifyIcon`。

**暂缓**
- iCloud 同步：Windows 没有 iCloud 云盘客户端，改为"局域网/网盘目录同步"预留接口（`ISyncFolder`），v0.1 不实现。
- Handoff / 通用剪贴板：Windows 无对应机制；跨设备走 Pushbullet 式的 HTTP 中继会更重，暂不做。
- Secret 卡片的 Touch ID：Windows Hello 通过 `UserConsentVerifier`（WinRT）实现，v0.2 再补。
- OCR：macOS 用 Vision；Windows 预留 `IOcrEngine`，v0.2 接 Windows.Media.Ocr。

## 5. 里程碑

| 阶段 | 内容 | 状态 |
| --- | --- | --- |
| M0 | 仓库、解决方案、Core 模型与单元测试 | 完成 |
| M1 | Win32 剪贴板监听、热键、托盘、JSON 持久化、面板 UI、动作卡首批 | 完成 |
| M2 | 截图 OCR、Secret 卡片（Windows Hello）、备份导入导出 | 计划 |
| M3 | 局域网同步、MCP / Agent HTTP 接口对齐 | 计划 |
| M4 | MSIX 安装包、自动更新、代码签名 | 计划 |

## 6. 验收标准（M1）

- `dotnet test` 全绿。
- `dotnet publish -r win-x64` 产出可双击的 `PasteLite.exe`。
- 面板：`Ctrl+Shift+V` 呼出，横向卡片流，搜索、板块、回车粘贴、Esc 关闭。
- 托盘图标常驻，退出走托盘菜单。
- 剪贴板：文本、链接、富文本、图片、文件五类都能进历史并原样粘回。

## 7. 首个 Windows 上机验证清单

macOS 上只能验证"能编译、Core 测试全绿、界面离屏渲染正确"，以下几条必须在真机上过一遍：

1. 双击 `PasteLite.exe` 后托盘出现图标，右键菜单有 打开面板 / 设置 / 退出。
2. 按 `Ctrl+Shift+V` 面板出现在当前屏幕底部居中，再按一次收起。
3. 在记事本、浏览器、VS Code 各复制一次，卡片能立刻进历史（150 ms 去抖 + 自写抑制）。
4. 从浏览器复制一段带格式的文字，Enter 粘贴应保留粗体/链接；Alt+Enter 粘贴为纯文本。
5. 粘贴后焦点回到原窗口（`Win32Paster.Target` 记录呼出前的 `GetForegroundWindow`），不会粘进面板搜索框。
6. 资源管理器复制多个文件，卡片显示文件数，粘回应得到多个文件。
7. 截图工具复制图片，卡片出缩略图，粘回仍为位图。
8. 动作卡：音量/静音、浅色深色切换、六个 `ms-settings:` 页面、场景组合各执行一次。
9. 开启"开机自启"后重启一次，确认 `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` 有项且在托盘。
10. 以管理员权限运行的目标窗口粘贴失败属预期（UIPI），记入后续 UI Automation 兜底。

界面在 macOS 上的离屏渲染结果放在 `shots/`（`tools/PasteLite.Shots` 生成，不进仓库）。
