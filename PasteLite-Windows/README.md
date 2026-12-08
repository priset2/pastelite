# PasteLite for Windows

PasteLite 的 Windows 移植版：轻量、原生观感的剪贴板工具，核心哲学与 macOS 版一致——
**能复制粘贴的不只是内容，还有配置和状态**（把"音量 40"做成一张卡，粘贴它等于把音量调回 40）。

- 纯 C#，无 Electron、无 WebView；UI 用 Avalonia 11 + Skia 渲染，窗口与剪贴板、热键、托盘全部走 Win32 API。
- 安装包体积：自包含 41.8 MB（解压后 97 MB，含 .NET 运行时）；依赖运行时版 10.2 MB。
- 目前为 **0.1.0**，对标 macOS 版 0.2.0 的核心能力。

> 本目录是 [priset2/pastelite](https://github.com/priset2/pastelite) 仓库里的 Windows 实现；同一仓库根目录是 macOS 版（Swift / SwiftUI），两者共用同一套产品概念，代码互不依赖。

## 已实现

| 模块 | 说明 |
| --- | --- |
| 剪贴板采集 | `CF_UNICODETEXT` / `CF_DIB` / `PNG` / `HTML Format` / `Rich Text Format` / `CF_HDROP`，150 ms 去抖，同内容去重 |
| 卡片类型 | 文本、富文本、链接、图片、文件、颜色；保留来源应用名 |
| 板块分类 | 自定义板块（分类）与颜色，卡片可多板块；面板顶部胶囊切换 |
| 搜索 | 全文 + 语法：`kind:image` `app:豆包` `before:今天` `after:2026-11-01` `pinned:` `snippet:`，支持中文别名与引号词组 |
| 粘贴 | Enter 粘贴保留格式，Alt+Enter 纯文本；来自终端类窗口按规则自动纯文本 |
| 粘贴队列 | Ctrl+Shift+C 打开，可调顺序、逐条或全部粘贴，粘完自动出队 |
| 动作卡 | 音量/静音（CoreAudio）、浅色深色（注册表 + 广播）、保持唤醒、锁屏、睡眠、清回收站、打开数据目录、六个系统设置页、场景组合（会议/专注/演示） |
| 自动化规则 | 例如"来源是豆包 → 归入 AI 对话板块"、"粘贴到终端 → 纯文本" |
| 存储 | `%LOCALAPPDATA%\PasteLite` 下 JSON + 图片目录，原子写、坏文件自动改名，可用 `PASTELITE_DATA_DIR` 覆盖 |
| 热键 / 托盘 | `RegisterHotKey`、`Shell_NotifyIcon`，左键开面板、右键菜单、任务栏重建后自动恢复 |
| 开机自启 | `HKCU\...\Run` |

## 未实现（计划）

OCR 索引、Secret 卡片解锁（Windows Hello）、备份导出、云同步、AI/Agent 接口、MSIX 签名分发。

## 目录结构

```
src/PasteLite.Core        纯逻辑，无平台依赖：模型/历史策略/搜索/变换/片段/队列/动作模型/JSON 编解码
src/PasteLite.Windows     Win32 平台层：剪贴板、热键与托盘、DPAPI、开机自启、动作模块
src/PasteLite.App         Avalonia UI：面板、设置、粘贴队列、视图模型
tests/PasteLite.Core.Tests MSTest，62 个用例，全部平台可跑
tools/PasteLite.Shots     离屏渲染截图工具（Headless + Skia），用于不打扰桌面的视觉迭代
docs/PLAN.md              技术选型、分层对应、里程碑与取舍
```

## 构建

需要 .NET SDK 8。

```bat
dotnet build src/PasteLite.App/PasteLite.App.csproj
dotnet test tests/PasteLite.Core.Tests/PasteLite.Core.Tests.csproj
```

发布（在任意平台交叉编译均可）：

```powershell
pwsh scripts/publish-win.ps1            # 自包含 + 依赖运行时 两个 zip，输出到 build/
```

推送到 `main` 且改动命中 `PasteLite-Windows/**` 时，仓库根的 `.github/workflows/windows.yml` 会在 windows-latest 上编译、跑测试并产出产物。

## 开发预览

本机没有 Windows 时，用离屏渲染看界面，不会弹窗、不抢焦点：

```bash
PASTELITE_DATA_DIR=/tmp/pastelite-demo dotnet run --project tools/PasteLite.Shots -- shots
```

生成 `panel.png` / `settings.png` / `stack.png`。演示数据目录里放一份 `history.json` 即可。

在 Windows 上直接 `dotnet run --project src/PasteLite.App` 调试，热键与托盘生效。

## 下载

[Releases](https://github.com/priset2/pastelite/releases/tag/windows-v0.1.0) 有两个包：

- `PasteLite-0.1.0-win-x64.zip`：自包含，解压后双击 `PasteLite.exe` 即用。
- `PasteLite-0.1.0-win-x64-fx.zip`：体积小，需要 .NET 8 Desktop Runtime。
- `SHA256SUMS.txt`：`certutil -hashfile <zip> SHA256` 比对。

## 使用

- `Ctrl+Shift+V` 打开面板，`Ctrl+Shift+C` 打开粘贴队列。
- 面板内：方向键选择、Enter 粘贴、Alt+Enter 纯文本、Delete 删除、Esc 收起。

## 安全与隐私

完全离线，不联网、无遥测；剪贴板内容只落本机 `%LOCALAPPDATA%\PasteLite`。密码管理器默认不进历史，Secret 卡片由 DPAPI 加密。
完整的数据清单、审查结论与已知风险见 [docs/SECURITY.md](docs/SECURITY.md)。

## 已知限制

- 0.1.0 的界面在 macOS 上通过离屏渲染校验，尚未在真实 Windows 机器上跑过键鼠全流程；
  首次上机请重点确认热键注册、托盘图标与粘贴焦点回填。
- 粘贴采用"合成 Ctrl+V"方式，对以管理员权限运行的目标窗口无效（UIPI 限制），后续接 UI Automation 兜底。
