# Windows 迁移设计

> 状态：设计稿（2026-12-07）。还没有写任何 Windows 代码；文中的工期是单人全职的粗估。
> 标了「待验证」的地方，是我查了公开资料仍然没能确认的，动工前要先用实验定下来（见 §4 的验证清单）。

## 1. 结论

- **界面重写，核心共享。** 现有代码里只有约 21% 能原样带到 Windows（`PasteCore` + `PasteMCPKit`，都是纯 Swift + Foundation）；其余 79%（SwiftUI 界面、AppKit / Carbon / Vision 基础设施）无论走哪条路线都要重写。迁移要解决的是：别让核心逻辑写第二遍，更别让它走样。
- **推荐架构：两个进程。** 界面用 C#（WPF）写成 `PasteLite.exe`；核心用 Swift 编成 `pastelite-engine.exe`，两者之间走「一行一个 JSON」的本地管道。不把核心做成 DLL，也就不用写 C ABI 和 P/Invoke。
- **先花一周验证，再决定核心是「共享」还是「重写」。** Swift 在 Windows 上的工具链有 5 个具体的不确定点。验证通过就走上面的方案；不通过就退到「核心用 C# 再写一遍，靠共享的测试样本对齐」，界面、协议、样本、工期都不变。
- **与 Mac 互通靠现有协议。** 同步是「每台设备往同一个文件夹写自己的一份快照」，本身不依赖 iCloud；文件格式、Agent 接口、MCP 工具定义都不变。
- **总量 10–13 周**，第 5 周前后能出可以自己天天用的内测版。

## 2. 目标与非目标

目标：

- Windows 10 22H2+ / 11，x64 与 ARM64。
- 第一版功能对等：采集与历史、面板与搜索（拼音 / 容错 / 相关度 / 高亮）、板块与规则、片段（含填空与 `{cursor}`）、34 种文字工具、粘贴队列、废纸篓、常用、Secret、屏幕共享隐私；Agent 接口 / MCP / 命令行；与 Mac 同步、互相导入导出备份。
- 同一份数据在两端读写都不坏：卡片、删除记录、备份包。
- Mac 版不回归：不加依赖、不改交互。

非目标（第一版）：

- 不把 Mac 版改成跨平台界面框架（Flutter / Tauri / Avalonia / Qt）。
- 不做 Linux、iOS。
- 不追求逐项对等。系统动作卡片、系统翻译、链接预览、图片工作台按「有对应能力才做」处理，见 §7。
- 不自己写更新器，交给商店或包管理器。

## 3. 现状盘点

| 模块 | 行数 | 占比 | 依赖 | 去向 |
|---|---:|---:|---|---|
| `PasteCore` | 3,650 | 19% | Foundation、CryptoKit、ICU 转换 | 共享 |
| `PasteInfra` | 4,473 | 24% | AppKit、Carbon、Security、Vision、Network、ServiceManagement | 重写（Mac 专有的系统动作模块不迁移） |
| `PasteUI` | 9,530 | 50% | SwiftUI、AppKit、Translation、LinkPresentation、QuickLook | 重写 |
| `PasteLite` | 777 | 4% | AppKit、AppIntents | 重写 |
| `PasteMCPKit` | 407 | 2% | Foundation | 共享 |
| `PasteLiteMCP` | 26 | 0% | Foundation | 共享 |
| 合计 | 18,863 | | | |

测试 351 个用例、64 个套件，其中 `PasteCore` 177 个、`PasteMCPKit` 12 个。

无论走哪条路线都能带走的资产：

| 资产 | 现在在哪 | Windows 上怎么用 |
|---|---|---|
| 数据模型与文件格式 | `ClipItem: Codable`；`history.json` `trash.json` `categories.json` `rules.json` `stack.json` `actions.json` `tombstones.json` | 键名、可选字段、ISO-8601 日期都不变 |
| 同步协议 | `ICloudSyncService`：`devices/<设备ID>.json` 各写各的快照，`Images/<摘要>` 按内容寻址，删除靠哈希墓碑 | 原样搬到任意同步目录 |
| Agent 接口 | [AGENT-API.md](AGENT-API.md)：本地 HTTP + JSON | 路由与响应结构不变，现有客户端不用改 |
| MCP | [MCP.md](MCP.md)：13 个工具 + 2 类资源 | `PasteMCPKit` 共享，或按定义重写 |
| 行为规格 | 搜索语法与打分、规则语义、片段语法、34 种变换、废纸篓与撤销 | 照着实现或直接共享 |
| 测试 | 351 个用例 | 改写成跨语言的共享样本 |
| 密码学方案 | AES-GCM、PBKDF2-HMAC-SHA256 备份、SHA-256 墓碑键 | .NET 标准库都有对应物 |

## 4. 路线选择

| 路线 | 做法 | 省下什么 | 代价 | 判断 |
|---|---|---|---|---|
| **A 共享 Swift 核心** | `PasteCore` 在 Windows 上编成引擎进程，界面用 C# 写 | 核心逻辑只写一遍；177 个核心测试直接在 Windows 上跑 | Swift 的 Windows 工具链有不确定性；要维护两套工具链 | **推荐，先过一道验证** |
| B 共享 Rust / Kotlin 核心 | 核心改写，Mac 端再绑回去 | 同 A，还顺带 Linux / 移动端 | 核心和 Mac 端接入都要重写，前期投入最大 | 等到要做第三个平台再说 |
| C 共享契约、各自原生 | 核心用 C# 再写一遍，靠共享样本对齐 | 单一工具链，最稳 | 核心逻辑永远写两遍；跨端一致性只能靠测试保证 | A 验证不过时的退路 |
| D 跨平台界面重写两端 | Flutter / Tauri / Avalonia / Qt | 一套界面 | Mac 版推倒重来，放弃 SwiftUI | 不做 |

为什么是 A：跨平台最怕的不是功能少，而是**数据走样**——同一张卡片在两端算出不同的指纹，在 Mac 上删掉的东西从 Windows 上又冒出来。指纹、墓碑键、同步合并、编解码这些逻辑，最好是同一段代码跑在两端。`PasteCore` 本来就没有 AppKit 依赖，这是把它直接带上 Windows 的底气。

为什么不干脆用 Swift 写界面：The Browser Company 用 Swift 写了 Windows 版的 Arc 和 Dia，把 `swift-winrt`、`swift-winui` 开了源，证明可行；但那是一个团队的投入，而且界面反正要重写。剪贴板工具要常驻、要秒开，WPF 更轻、更稳。

### 验证清单（路线 A 的前置条件，约 3 天）

在 GitHub Actions 的 `windows-latest`（或一台 Windows 虚拟机）上，让 `PasteCore` 和 `PasteMCPKit` `swift build` 通过、`swift test` 全过。预期要处理的就是这 5 处：

| # | 不确定点 | 现在的用法 | 过不了怎么办 |
|---|---|---|---|
| 1 | 汉字转拼音、简繁转换 | `StringTransform("Han-Latin")` 等 ICU 转换 | 自带一张「汉字 → 拼音」表（从 ICU 导出一次，约 200 KB），顺带让两端结果完全一致 |
| 2 | 电话 / 邮箱识别 | `NSDataDetector` | 非 Apple 平台没有这个类；换成正则，现在本来就有正则兜底 |
| 3 | 本地化排序 | `localizedStandardCompare` | 退回 `compare(options: [.caseInsensitive, .numeric])` |
| 4 | 日志 | `OSLog` | 抽一个日志协议，Windows 上写 stderr 和文件 |
| 5 | 摘要与加密 | `CryptoKit` | 换 `swift-crypto`，API 同名 |

通过的标准：改动不超过 5 处 `#if os(Windows)`，测试数量与 macOS 上一致。过不了就走 C：界面、引擎协议、共享样本、里程碑都不用改，只是引擎从「Swift 编译产物」换成「C# 实现」。

## 5. 推荐架构

```
PasteLite.exe（C# / WPF）                          pastelite-engine.exe（Swift）
┌────────────────────────────────────┐           ┌────────────────────────────────────┐
│ 托盘、全局热键、面板、预览、设置、队列窗口 │  本地管道   │ PasteCore：                         │
│ Win32：剪贴板监听与读写、SendInput、  │ ◀───────▶ │   模型、历史策略、搜索、变换、片段、    │
│       开机自启、屏幕共享隐藏、DPAPI    │ 一行一个   │   规则、废纸篓、同步合并、墓碑、备份    │
│ Agent 接口的 HTTP 监听（同一套路由）    │   JSON    │ 落盘：与 Mac 相同的文件布局            │
└────────────────────────────────────┘           └────────────────────────────────────┘
          │                                                          ▲
          ▼                                                          │
  127.0.0.1:47820 ◀── pastelite-mcp.exe（共享的 PasteMCPKit）、PowerShell 命令行、其它 agent
```

为什么是两个进程而不是 DLL：

- 不用写 C ABI、不用管跨语言的内存归属、不用 P/Invoke。
- 核心崩了界面不跟着崩，界面退出了核心看到管道关闭就落盘退出。
- 管道协议本身就是文档，也能脱离界面做自动化测试。`PasteMCPKit` 已经是「一行进、一行出」的写法。
- 以后换界面框架、做 Linux、做无界面模式，引擎不用动。
- 代价：多一个可执行文件；每次调用多 0.1–0.3 ms；启动多 50–100 ms（常驻后无感）。

职责划分：

| 归壳（C#） | 归引擎（Swift） |
|---|---|
| 所有窗口与交互 | 卡片模型、指纹、编解码 |
| 剪贴板监听与读写、粘贴按键注入 | 历史策略：去重、合并标记、限额、按天保留 |
| 托盘、热键、单实例、开机自启 | 搜索：索引、拼音、容错、打分、高亮区间 |
| Windows Hello 验证、DPAPI 密钥保护 | 文字工具、片段展开、智能识别 |
| Agent 接口的 HTTP 监听与鉴权 | 规则引擎、板块、粘贴队列、废纸篓、粘贴计数 |
| OCR 调用、系统动作卡片 | 同步（快照、合并、墓碑）、备份导入导出 |
| | `history.json` 等所有文件的读写 |

边界上的六条规则：

1. **粗粒度调用。** 敲一个字母就是一次 `search`，引擎内部跑完打分、排序、高亮区间再返回；不要跨边界循环。
2. **数据只在引擎里落盘。** 壳只拿「用来显示的卡片」和「用来粘贴的载荷」。
3. **剪贴板只在壳里碰。** 采集到的内容交给引擎入库；粘贴时向引擎要载荷。
4. **图片和 PDF 走文件。** 壳把文件写进 `Images/`，只把路径和摘要交给引擎。
5. **协议带版本号。** 每个请求带 `id`，可以并发、可以取消；壳与引擎的 `protocolVersion` 对不上时提示升级，而不是带着错位继续跑。
6. **Secret 的明文只在粘贴或复制的一瞬间经过壳**，而且必须先过 Windows Hello：壳验证通过后拿一张引擎发的一次性票据，再凭票据换明文。

引擎方法表（初稿，完整版另立 `engine-protocol.md`）：

| 分组 | 方法 |
|---|---|
| 会话 | `hello`（版本、能力、协议版本） |
| 历史 | `list`（筛选、搜索词、条数；返回卡片 + 高亮区间 + 各筛选计数）· `upsert` · `update`（置顶、板块、正文、Secret、片段、OCR 文字）· `remove` · `removeAll` · `markUsed` |
| 废纸篓 | `list` · `restore` · `deletePermanently` · `empty` |
| 规则与板块 | `rules.list` / `rules.save` · `categories.list` / `categories.save` |
| 粘贴队列 | `list` · `push` · `pop` · `remove` · `reorder` |
| 纯函数 | `transform.apply` · `snippet.expand` · `entity.detect` · `digest.compute` |
| Secret | `secret.unseal`（凭票据） |
| 同步与备份 | `sync.run` · `sync.status` · `backup.export` / `backup.import` |
| Agent 接口的数据操作 | 与 [AGENT-API.md](AGENT-API.md) 的路由一一对应，HTTP 传输留在壳里 |

性能预算（决定选型用）：壳冷启动到托盘图标出现 < 400 ms；按下热键到面板可见 < 100 ms（窗口预先建好）；2000 张卡片下每次按键出结果 < 16 ms；壳空载内存 < 80 MB，引擎 < 30 MB。

## 6. 平台映射表

| 能力 | Mac 上的做法 | Windows 上的做法 | 备注 |
|---|---|---|---|
| 监听剪贴板 | 轮询 `NSPasteboard.changeCount`（0.3 s） | `AddClipboardFormatListener` + `WM_CLIPBOARDUPDATE` | 事件驱动，不用轮询 |
| 读剪贴板 | `NSPasteboard` 类型优先级 | `CF_UNICODETEXT` · `CF_HDROP` · `CF_DIBV5` · `PNG` · `Rich Text Format` · `HTML Format` | 优先级照搬 |
| 写剪贴板 | `declareTypes` + 惰性提供 | `SetClipboardData`；图片同时放 `PNG` 和 `CF_DIBV5` | 兼容不认 PNG 的老程序 |
| 文本、链接 | `NSPasteboardTypeString` | `CF_UNICODETEXT`，按内容判定是否链接 | 换行符归一 |
| 富文本 | `public.rtfd` / `public.rtf` | `Rich Text Format` | RTF 由各应用自己生成，两端字节不同，见 §8 |
| HTML | `public.html` | `HTML Format`（`CF_HTML`） | 要带 `StartHTML` / `EndHTML` / `StartFragment` / `EndFragment` 头 |
| 图片 | `NSBitmapImageRep` → PNG | WPF `BitmapEncoder` → PNG | HEIC 解码依赖系统的 HEIF 扩展，没有就显示占位 |
| PDF、文件 | 文件 URL / 文件承诺 | `CF_HDROP`；「粘贴为文件」放临时文件 | 虚拟文件（`CFSTR_FILEDESCRIPTOR`）以后再说 |
| 颜色 | `NSColor` 类型 | 自有格式 `PasteLite.Color` + 十六进制文本 | Windows 没有通用的颜色格式 |
| 忽略密码管理器 | `ConcealedType` / `TransientType` / `AutoGeneratedType` | 各密码管理器在 Windows 上的标记各不相同 | 待逐个验证；规则（应用 + 正则）是更可靠的兜底 |
| 粘贴 | `CGEvent` 发 ⌘V | `SendInput` 发 Ctrl+V；先把前台还给目标窗口 | 目标以管理员身份运行时系统会拦（UIPI），提示手动 Ctrl+V |
| 辅助功能授权 | `AXIsProcessTrusted` | 不需要授权 | `SendInput` 开箱可用；但要写明「不发按键监听，只向当前前台窗口发 Ctrl+V」 |
| 全局热键 | Carbon `RegisterEventHotKey` | `RegisterHotKey` | 被别的程序或系统占用（如 Win+V）时注册失败，要提示改键 |
| 面板窗口 | `NSPanel`，不激活应用 | 普通顶层窗口拿焦点，关闭时把焦点还给原窗口 | Windows 上启动器的通行做法 |
| 屏幕共享隐藏 | `NSWindow.sharingType = .none` | `SetWindowDisplayAffinity(WDA_EXCLUDEFROMDISPLAY)` | 截图工具同样截不到，与 Mac 一致 |
| 生物识别 | Touch ID（`LAContext`） | Windows Hello（`UserConsentVerifier`） | 待验证：不打成 MSIX 的应用能不能直接调 |
| Secret 密钥 | 登录钥匙串 | DPAPI（`CryptProtectData`，当前用户）保护一把 AES-256 密钥 | 也能用 TPM 封存，第一版不必 |
| 开机自启 | `SMAppService` | 注册表 `HKCU\…\Run` 或「启动」文件夹 | MSIX 用 `StartupTask` |
| 托盘 | `NSStatusItem` | 通知区域图标（`Shell_NotifyIcon`）+ 跳转列表 | |
| OCR | Vision | `Windows.Media.Ocr`（要装中文 OCR 语言包）；没有就用已配置的 AI 模型 | 中文效果待实测，通常不如 Vision |
| 系统翻译 | Translation 框架 | 没有对应物，用 AI 模型 | 功能降级 |
| 链接预览 | LinkPresentation | 自己抓 Open Graph 标签 | 轻量实现 |
| 二维码 | Core Image 生成、Vision 识别 | 生成：内置一份 MIT 许可的 QR 编码器；识别第一版不做 | 「无第三方依赖」→ 单文件内置并保留署名 |
| PDF 预览 | PDFKit / Quick Look | `Windows.Data.Pdf` 渲染成位图 | |
| 系统动作卡片 | AppleScript、私有 API | 音量、深色模式、锁屏、睡眠、保持唤醒、清空回收站、亮度、设置页等，逐个用 Win32 和注册表实现 | 只做有公开接口的子集，见 §7 |
| 快捷指令 | App Intents | 没有对应物；用命令行和 Agent 接口代替 | PowerToys Command Palette 的 SDK 待验证 |
| Agent 接口 | `NWListener` | C# 里起一个只监听 `127.0.0.1` 的监听器 | 用 `TcpListener` 或 Kestrel；`HttpListener` 可能要管理员登记地址前缀 |
| MCP | `pastelite-mcp`（stdio） | `pastelite-mcp.exe`（共享的 `PasteMCPKit`） | 工具定义不变 |
| 命令行 | `scripts/pastelite-agent`（bash） | `pastelite-agent.ps1`（PowerShell） | |
| 数据目录 | `~/Library/Application Support/PasteLite/` | `%APPDATA%\PasteLite\` | 文件名与格式不变 |
| AI 对话 | `URLSession`，OpenAI 兼容协议 | `HttpClient` | 协议本身跨平台 |
| 单实例 | — | 命名互斥量 | |

按键映射：`⌘ → Ctrl`、`⌥ → Alt`、`⇧ → Shift`。`⌘⌫` 在 Windows 上改成 `Delete`——搜索框获得焦点时 `Ctrl+Backspace` 是删一个词，不能拿来删卡片。默认全局热键避开 Win+V（系统自己的剪贴板历史）。

## 7. 第一版的功能对等表

| 等级 | 功能 |
|---|---|
| 完整对等 | 采集（文本、链接、富文本、HTML、图片、PDF、文件、颜色）；历史限额与按天保留；暂停记录；不记录下一次复制；面板与键盘导航；搜索（操作符、拼音、容错、相关度、高亮）；板块与自定义板块；自动化规则；片段（变量、填空、光标）；34 种文字工具；粘贴队列；废纸篓与撤销删除；常用；多选批量操作；Secret；屏幕共享隐藏；备份；Agent 接口、MCP、命令行；AI 对话；二维码生成；粘贴为文件；统计；多屏；同步 |
| 子集 | 系统动作卡片与场景卡片（只做有公开接口的）；OCR；图片编辑（旋转、翻转、裁剪、缩放、标注）；链接预览；「快捷指令」用命令行和 Agent 接口替代 |
| 第一版不做 | 系统翻译（改走 AI）；二维码识别；夜灯、专注模式这类没有公开接口的系统动作；Touch ID（换成 Windows Hello）；App Intents |

## 8. 数据、同步与互通

- **本地文件**：同一套布局、文件名和 JSON 键。两台机器各有一份 `history.json`，格式一致是为了备份包能互相导入导出。
- **与 Mac 同步**：Mac 写的是 iCloud 云盘里的 `PasteLite/`，每台设备只写自己的快照。协议不依赖 iCloud，任何「两端都看得到的文件夹」都行。三个选项：
  1. **iCloud for Windows**（微软商店里苹果的客户端）。Windows 直接读 iCloud 云盘目录下的 `PasteLite/`，Mac 端零改动。缺点是要装一个不小的客户端；具体路径待验证。
  2. **自定义同步目录**。Mac 端把同步位置做成可选（iCloud 云盘或自定义文件夹），两端指到同一个 OneDrive / Dropbox / 坚果云目录。Mac 端的改动很小。**建议作为选项 1 的补充一起做。**
  3. **局域网直连 + 配对码**。CrossPaste、Ditto、KDE Connect、LocalSend 的路子，不依赖任何云盘。要另做配对、加密和设备发现，是独立的一个项目，排在这之后；它才是「没有共同云盘」时真正的解法。
- **云盘目录的坑**：OneDrive 和 iCloud for Windows 都有「按需下载」的占位文件，读到占位符会触发下载甚至失败，要识别（`FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS`）并跳过或超时；云盘冲突时生成的「-冲突」副本要忽略；原子写的临时文件别被同步上去。
- **指纹与去重**：文本、链接、颜色的指纹就是内容本身，两端一致。图片、PDF 的指纹是字节摘要，两端的编码器不同，同一张图在两端会是两张卡，可以接受；富文本同理。`ClipItemFactory.digest` 现在在 `PasteInfra`，要下沉到 `PasteCore`，让摘要算法只有一份。
- **日期**：全部 ISO-8601。C# 侧用 `DateTimeOffset` 加自定义转换器，不要用 `System.Text.Json` 的默认日期格式。
- **墓碑**：`"sha256:" + SHA256(指纹)`，由引擎算，Windows 侧不自己实现。
- **Secret**：每台设备自己的密钥，不参与同步，与 Mac 一致。备份里的 Secret 用口令派生密钥（PBKDF2-HMAC-SHA256 + AES-GCM），.NET 的 `Rfc2898DeriveBytes` 和 `AesGcm` 能互通。**从 Mac 换到 Windows 的路径就是：Mac 导出（带口令）→ Windows 导入。**
- **向前兼容**：同步快照加 `producer`（平台与版本）和 `formatVersion`。两端的解码都要忽略不认识的字段（Swift 的 `Codable` 本来就这样，C# 侧要显式配置）。

## 9. 安全与隐私（Windows 特有的）

- **系统自己的剪贴板历史（Win+V）和云剪贴板会记下我们写进剪贴板的一切**，包括粘贴 Secret 那一瞬间的明文。每次写剪贴板都附带两个格式：`CanIncludeInClipboardHistory = 0`、`CanUploadToCloudClipboard = 0`，告诉系统别记、别上传。
- 我们拦不住 Win+V 记录「别的应用里的复制」，那是系统功能。只能在文档和首次运行时提醒用户关掉它。
- **杀毒软件误报**：常驻 + 监听剪贴板 + 全局热键 + 模拟按键，正好是行为引擎眼里可疑的组合。未签名的版本在 Defender、360、火绒下更容易被拦，所以签名在 Windows 上比 Mac 上更要紧（见 §11）。商店版由商店签名，没有这个问题。
- Agent 接口只监听回环地址，Windows 防火墙对回环监听不弹窗。token 文件放在 `%APPDATA%\PasteLite\agent-token.txt`，用当前用户的访问控制列表限制（等价于 Mac 上的 600 权限）。
- 屏幕共享隐藏是默认开启的，与 Mac 一致。它会让截图工具也截不到面板，文档里要写明。

## 10. 仓库结构与工程实践

```
PasteLite/
├── Sources/                 Mac 版，不动
├── windows/
│   ├── Engine/              Swift：pastelite-engine.exe（PasteCore + 方法表 + 管道）
│   ├── Shell/               C#：PasteLite.exe（WPF）
│   ├── Win32/               P/Invoke 与封装：剪贴板、SendInput、WDA、DPAPI、热键
│   ├── Shell.Tests/         xUnit
│   └── PasteLite.sln
├── Shared/
│   ├── schema/              JSON Schema：历史、废纸篓、墓碑、规则、同步快照
│   ├── fixtures/            共享样本：输入 → 期望输出
│   └── agent-api/           Agent 接口的请求与响应样本
├── engine-protocol.md       壳与引擎的方法表
└── .github/workflows/ci-windows.yml · release-windows.yml
```

界面框架的取舍：

| 框架 | 好处 | 代价 | 判断 |
|---|---|---|---|
| **WPF** | 成熟、轻、启动快；P/Invoke 顺手；系统自带，不带运行时 | Mica / Acrylic 要自己调 DWM；Fluent 风格要自己写样式 | **默认** |
| WinUI 3 | 系统级的 Fluent、Mica | 要带 Windows App SDK；启动慢、占内存；打包更复杂 | 第二版再评估 |
| Avalonia | 以后能顺带 Linux | 多一个依赖 | 除非 Linux 提上日程 |
| Swift + swift-winui | 只用一种语言 | 不成熟；团队要重新学 | 不做 |

测试策略：

1. 引擎在 Windows 上跑 `PasteCore` 的 177 个测试和 `PasteMCPKit` 的 12 个（CI 的 `windows-latest`）。
2. **共享样本**：一个 Swift 测试工具把用例的「输入 → 期望输出」写进 `Shared/fixtures/`，xUnit 读同一批文件。CI 检查样本没过期（重新生成后 `git diff --exit-code`）。走路线 C 时，这批样本就是 C# 核心的验收标准。
3. **协议测试**：用脚本驱动引擎（往 stdin 喂 JSON，比对 stdout），不依赖界面。
4. **手测矩阵**：微信、QQ、钉钉、飞书、Office、WPS、Chrome / Edge、资源管理器、Windows Terminal 和老式 conhost。每个都过一遍「复制后粘贴原样」「粘贴为纯文本」「粘贴为文件」。
5. 剪贴板的自动化测试用自己建的两个窗口做源和目标，不依赖真实应用。

开发环境：Apple Silicon 上用 Parallels 装 ARM64 Windows 就能日常开发和调试（x64 应用能靠模拟运行，但 x64 的原生测试要靠 CI）。

## 11. 发布与分发

- **包的形态**
  - MSIX（微软商店或 App Installer）：自动更新、卸载干净。WPF 不需要 Windows App SDK，只要在包里声明依赖 .NET 桌面运行时。
  - 便携 zip（GitHub Releases）：依赖运行时约 6 MB，自包含约 60–100 MB。
- **签名**
  - 商店版不需要自己买证书，商店代签。
  - 直接下载的版本要 Authenticode 证书。最便宜的是 Azure Trusted Signing（约 10 美元一个月），但中国大陆的个人开发者能不能通过它的身份验证，待验证；传统的 OV 证书要配硬件 U 盾。
  - 没有签名时 SmartScreen 会拦（「更多信息 → 仍要运行」），和 Mac 上 Gatekeeper 的量级差不多，README 里照样写放行步骤。
- **winget**：提交清单（安装包地址 + SHA256），不强制签名，但 SmartScreen 信誉会影响首次运行的体验。
- **自动更新**：商店和 App Installer 负责；zip 版启动时查 GitHub Releases，提示手动更新。
- **版本号**：两端共用一套版本号和 [CHANGELOG.md](../CHANGELOG.md)。在 `release.yml` 之外加一条 `release-windows.yml`，同样校验「标签 = 版本号 = CHANGELOG 小节」。

## 12. 里程碑

| 阶段 | 内容 | 出口条件 | 粗估 |
|---|---|---|---|
| M0 冻结契约 + 验证 | §4 的验证；JSON Schema；共享样本导出器；§14 的 Mac 侧前置改动 | 验证结论出来，定 A 还是 C | 1 周 |
| M1 引擎 | `pastelite-engine.exe`：方法表、管道、落盘、同步 | 核心测试在 Windows 全绿；协议测试通过 | 1–2 周 |
| M2 最小可用的壳 | 托盘、热键、采集、面板 + 搜索 + 高亮 + 键盘导航、粘贴、自启、单实例、基础设置 | 自己能天天用（内测版） | 2 周 |
| M3 功能对等 | 板块、规则、片段、文字工具、粘贴队列、废纸篓、常用、多选、Secret、屏幕共享隐藏 | §7 里「完整对等」的功能都能用 | 2 周 |
| M4 互联 | Agent 接口、MCP、命令行、与 Mac 同步、备份互通 | Mac 与 Windows 之间同步、互导备份跑通 | 1–2 周 |
| M5 多媒体与系统卡片 | 预览、图片编辑、PDF、二维码、OCR、系统卡片子集、AI 对话窗口 | — | 2 周 |
| M6 发布 | MSIX + zip、签名、商店 / winget、文档 | 第一版发布 | 1 周 |

合计 10–13 周。想尽早验证有没有人要，就把 M2 的内测版当第一个检查点，在第 5 周前后。

## 13. 风险与对策

| 风险 | 可能性 | 影响 | 对策 |
|---|---|---|---|
| Swift 在 Windows 上编不过或测试不过 | 中 | 路线要换 | M0 先验证，一周内有结论；退路 C 的代价是已知的 |
| 各应用写进剪贴板的格式五花八门，粘贴过去丢格式 | 高 | 体验 | 手测矩阵逐个过；粘贴失败时自动退回「已复制，请按 Ctrl+V」 |
| 粘贴按键发不出去（前台切换失败、管理员窗口、远程桌面、个别游戏） | 中 | 体验 | 检测目标是管理员窗口时直接提示；永远保留手动粘贴这条退路 |
| 未签名被杀毒软件拦 | 高 | 没人敢用 | 先上商店；预算一笔签名费用；被误报就提交申诉 |
| 云盘的占位文件、冲突副本把同步搞坏 | 中 | 数据 | §8 的三条防护；同步目录里的异常文件只跳过、不删 |
| Secret 明文被系统剪贴板历史记下 | 中 | 隐私 | 排除格式 + 文档提醒；这是 Windows 平台的固有限制，要如实说明 |
| 范围失控，想做的比 Mac 版还多 | 高 | 工期 | §7 的对等表就是范围；「第一版不做」的几项要顶住 |
| 两端长期各写一遍界面 | 必然 | 维护成本 | 核心共享已经把最贵的部分省掉；界面本来就该各平台原生 |

## 14. Mac 侧的前置改动

都不大，不管最后走 A 还是 C 都值得做：

1. `PasteCore` 保持「Windows 干净」：处理 §4 那 5 处；验证通过后给 CI 加一条 Windows 腿，防止以后又引进 Mac 专有的 API。
2. `ClipItemFactory.digest` 下沉到 `PasteCore`。
3. 同步位置做成可选（iCloud 云盘或自定义文件夹）。
4. 同步快照加 `producer` 和 `formatVersion`。
5. 抽出 JSON Schema 和共享样本。对 Mac 自己来说，这也是一层回归保护。
6. 拼音改成自带表（可选）。结果不再随系统版本变，两端完全一致。

## 15. 需要你定的事

| 事项 | 我的默认 | 说明 |
|---|---|---|
| 核心是共享还是重写 | 共享（路线 A），以 M0 的验证为准 | 验证不过就重写，其余不变 |
| 界面框架 | WPF | 要更「系统原生」的观感，第二版再考虑 WinUI 3 |
| 第一版的范围 | §7 的对等表 | 系统动作卡片只做有公开接口的那部分 |
| 与 Mac 同步的方式 | iCloud for Windows + 自定义同步目录 | 局域网直连单独立项 |
| 默认全局热键 | `Ctrl+Shift+V` | 和不少应用的「无格式粘贴」冲突，首次运行时提示可改；也可以换成 `Alt+Shift+V` |
| 代码放哪 | 同一个仓库的 `windows/` 目录 | 共享的样本和协议才跟得上；也可以另开仓库 |
| 签名 | 先上商店，直接下载的版本等有用户再买证书 | 证书费用和大陆个人开发者的资格见 §11 |
| 什么时候开始 | Mac 版这一轮（P9）发版之后 | 迁移期间 Mac 版只修问题 |

## 16. 待验证清单

动工前要确认的事实，按影响大小排：

1. PasteCore 的 5 处平台依赖在 Windows 上的实际情况（§4）。
2. iCloud for Windows 的本地目录路径，以及它有没有按需下载的占位文件。
3. 不打成 MSIX 的应用能不能直接调用 Windows Hello 的 `UserConsentVerifier`。
4. Azure Trusted Signing 对中国大陆个人开发者的支持情况；微软商店个人开发者注册的当前费用。
5. 各密码管理器（1Password、Bitwarden、KeePass、Enpass）在 Windows 上会不会给剪贴板打「不要记录」的标记。
6. 微信、QQ、钉钉等国内常用软件写进剪贴板的格式（富文本、图片、文件各自是什么样）。
7. 只监听 `127.0.0.1` 时 Windows 防火墙是否确实不弹窗。

## 参考

- Swift on Windows：[swift.org 的介绍](https://www.swift.org/blog/swift-on-windows/)
- 用 Swift 写 Windows 应用的先例：[swift-winui](https://github.com/thebrowsercompany/swift-winui)、[Swift, meet WinRT](https://speakinginswift.substack.com/p/swift-meet-winrt)
- ICU 转换在 Foundation 里的来源：[applyingTransform(_:reverse:)](https://developer.apple.com/documentation/foundation/nsstring/applyingtransform(_:reverse:))、[ICU Text Transforms in Foundation](https://oleb.net/blog/2016/01/icu-text-transforms)
