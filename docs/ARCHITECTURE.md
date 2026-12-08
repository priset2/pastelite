# 架构说明

```
PasteLite/
├── Package.swift                 # SPM：可执行产品 PasteLite（App）、pastelite-mcp
├── Sources/
│   ├── PasteCore/                # 领域层：纯 Swift，无 UI / AppKit 依赖
│   │   ├── ClipItem.swift        #   条目模型、指纹、同内容判定、遮罩正文
│   │   ├── ClipPayload.swift / ClipKindClassifier.swift / ColorHex.swift
│   │   ├── HistoryPolicy.swift   #   插入去重（合并标记）、限额淘汰、按天保留
│   │   ├── SyncMerge.swift       #   多设备合并纯函数（指纹去重、墓碑、保留时长）
│   │   ├── TombstoneKey.swift    #   墓碑键：指纹的 SHA-256
│   │   ├── PasteStack.swift      #   粘贴队列（纯数据结构），含 relink
│   │   ├── AutomationRule.swift  #   规则模型与 RuleEngine（不记录 / Secret / 内容正则 / 所有应用）
│   │   ├── TextTransform.swift / TextTransform+More.swift   # 粘贴前的文本变换（带分组）；链接净化、行操作、简繁、转义
│   │   ├── OrderedJSON.swift     #   保序 JSON 解析与输出
│   │   ├── SnippetExpander.swift #   片段变量展开、{ask:字段} 填空、{cursor} 光标
│   │   ├── ClipSearchQuery.swift / SearchIndex.swift   # 搜索语法 + 相关度打分；索引缓存与拼音
│   │   ├── SmartEntity.swift     #   预览里的验证码 / 快递单号 / 手机号 / 邮箱识别
│   │   ├── TrashEntry.swift      #   废纸篓条目（保留时长、容量）
│   │   ├── ClipCategory.swift / RelativeTime.swift / URLMiner.swift / UsageStats.swift
│   │   ├── Action.swift          #   一切皆卡片：定义 / 参数 / 模块协议 / ModuleRegistry（状态批量读取）
│   │   ├── AgentAPI.swift        #   Agent 接口的 DTO 与请求 / 响应模型（与网络实现解耦）
│   │   ├── AppVersion.swift      #   版本号：读 .app 的 Info.plist，裸跑时退回默认值
│   │   └── AIChat.swift / HistoryPersisting.swift
│   ├── PasteInfra/               # 基础设施层：AppKit / Carbon / Security / Vision
│   │   ├── ClipboardReader.swift / ClipboardWatcher.swift    # 读取分两步（取数据 / 转码）；0.1 秒轮询 changeCount，可暂停记录
│   │   ├── ClipItemFactory.swift / ImageStore.swift
│   │   ├── HistoryRepository.swift#  items + actionCards + 墓碑 + 废纸篓；去抖保存（串行队列）；onReplace
│   │   ├── JSONHistoryStore.swift #   历史落盘；Secret 字段经 SecretCiphering 加解密
│   │   ├── SecretCipher.swift    #   AES-GCM；钥匙串密钥延迟取、缓存、读不到也不覆盖
│   │   ├── SecretPayload.swift   #   Secret 明文字段 ↔ 密文的封 / 解
│   │   ├── JSONActionStore.swift #   动作卡持久化 + JSONFileStore
│   │   ├── SyncStore.swift       #   TombstoneStore（哈希墓碑，兼容旧明文格式）、SyncSnapshot
│   │   ├── BackupService.swift / BackupCipher.swift   # zip 备份；Secret 用口令加密
│   │   ├── PasteService.swift    #   写回剪贴板、模拟 ⌘V、粘贴为文件（文件承诺）
│   │   ├── QRCode.swift          #   二维码生成（Core Image）与识别（Vision）
│   │   ├── AgentRouter.swift / AgentServer.swift       # 本地 HTTP 接口
│   │   ├── AppSettings.swift / HotkeyManager.swift / Accessibility.swift
│   │   ├── RuleStore.swift / CategoryStore.swift / StackStore.swift
│   │   ├── ICloudSync.swift      #   iCloud 云盘同步 + inbox 收件箱
│   │   ├── KeychainStore.swift / AIClient.swift
│   │   └── Actions/              #   Appearance / Audio / Power / Storage / Connectivity / SystemSettings / Scene
│   │                             #   CommandRunner：统一超时、边跑边读两路输出
│   ├── PasteUI/                  # 界面层：SwiftUI
│   │   ├── SecretGate.swift      #   Touch ID 验证；SecretAuthenticator 可注入（测试里直接放行）
│   │   ├── CardEntry.swift       #   统一卡片模型：遮罩正文、点击语义、能否转文件 / 二维码
│   │   ├── PanelController / PanelViewModel / PanelView / PanelFilter / ClipCard
│   │   ├── SearchHighlight.swift #   搜索命中高亮（环境值 highlightTerms → 卡片正文）
│   │   ├── WindowPrivacy.swift   #   屏幕共享 / 录屏时不显示窗口（sharingType = .none）
│   │   ├── MenuBarIcon.swift     #   菜单栏图标：三种状态的模板图，代码绘制
│   │   ├── StatusMenuModel.swift #   菜单栏右键菜单的内容（顺序、图标、文案随状态变化）
│   │   ├── PinnedCardView.swift  #   悬浮置顶卡片：落位、初始尺寸、卡片界面
│   │   ├── PinnedCardsController.swift  # 悬浮置顶的窗口与协调者（去重、跟随历史、重启恢复）
│   │   ├── PreviewOverlay / PreviewControls / QRCodeSheet
│   │   ├── StackWindowController / StackWindowViewModel / StackWindowView
│   │   ├── HomeView / StatsView / SettingsView / SettingsViewModel / SettingsWindowController
│   │   ├── RulesSettingsView / ImageWorkbenchView / ImageEditing / ImageOCR
│   │   ├── AIChatController / AIChatView / AIChatViewModel / NativeTranslateView / LinkPreviewView
│   │   └── Theme / PaperCardStyle / HotkeyShortcut / ScreenTargeting / MainWindowController / QuickLookImageView
│   ├── PasteMCPKit/              # MCPServer（一行进、一行出的纯逻辑）+ AgentTransport
│   ├── PasteLiteMCP/             # pastelite-mcp 可执行入口（stdio）
│   └── PasteLite/                # 应用层
│       ├── AppDelegate.swift     #   状态栏图标（左键面板 / 右键菜单）、热键、采集、保留时长、URL scheme
│       ├── AppContainer.swift    #   依赖组装 + 注册 ActionModule（唯一 new 的地方）
│       └── AppIntents.swift      #   快捷指令动作
├── Tests/
│   ├── PasteCoreTests/           # swift-testing
│   ├── PasteInfraTests/          # AppKit 相关 suite 需 .serialized
│   ├── PasteUITests/
│   └── PasteMCPKitTests/
├── Resources/                    # Info.plist（版本号的唯一来源）、AppIcon.icns
├── scripts/
│   ├── build-app.sh              # swift build → .app bundle → codesign；PASTELITE_ARCHS 出通用二进制
│   ├── test.sh                   # 为 CLT 环境注入 swift-testing 框架路径
│   ├── pastelite-agent           # Agent 接口的命令行封装
│   ├── gen-icon.swift             # 用 AppKit 绘制图标 → iconset → icns
│   └── preview-menubar-icon.swift # 菜单栏图标的预览图（要先和 MenuBarIcon.swift 一起编译）
├── .github/workflows/            # ci.yml（构建 + 测试）· release.yml（v* 标签 → Release）
├── CHANGELOG.md                  # 更新日志，Release 说明从这里取
└── docs/
```

## 依赖方向

```
PasteLite (App) ──▶ PasteUI ──▶ PasteInfra ──▶ PasteCore
      └──────────────────────────┴───────────────┘
```

Core 不知道 AppKit；Infra 不知道 SwiftUI；UI 通过协议/回调和 Infra 交互；App 层只做组装。

## 一切皆卡片（Action 模型）

剪贴板内容与"可执行的操作"共用同一条卡片流：搜索、⌘N 选中、回车"粘贴=执行"。

| 概念 | 说明 |
|---|---|
| `ActionDefinition` | 模块声明的动作模板：id、名称、符号、分类、`ActionParameter`（范围、步长、默认值） |
| `ActionInstance` | 用户调好参数的一次实例（如 音量 = 50%），可保存、可再次"粘贴"执行 |
| `ActionCard` | 卡片流里的动作卡（模板卡永远排最前；执行过的实例卡进入历史） |
| `ActionModule` | 模块协议：`definitions` + `execute(instance)`；在 `AppContainer` 注册到 `ModuleRegistry` |
| `SystemActionsModule` | 内置示例：`system.volume` → osascript `set volume` |

新增一个动作 = 新建一个 `ActionModule` 实现 + 在 `AppContainer` 注册一行，UI 零改动。

## 内容类型与写回（`ClipboardReader` / `PasteService`）

读取优先级：文件 → 颜色 → PDF → 链接 → 富文本 → 位图 → 文本。

| 类型 | 读取 | 写回 |
|---|---|---|
| 文本 / 链接 | `string` / `URL` | 原样；链接同时写 `URL` 类型 |
| 富文本 | `string` + `rtf` / `html` 数据（各 ≤ 1 MB） | 声明类型后写回；纯文本模式只写 `string` |
| 颜色 | `NSColor`（`com.apple.cocoa.pasteboard.color`） | `writeObjects([NSColor])` + 十六进制文本 |
| 位图 | PNG 直接用；TIFF/JPEG/GIF/HEIC/BMP 经 `NSImage` 重编码 PNG；超 8 MB 降采样 | PNG + `NSImage` |
| PDF | `public.pdf` 数据 ≤ 20 MB，落盘到附件目录，Core Graphics 取页数 | 文件 URL + PDF 数据 |
| 文件 / 文件夹 | `NSURL`（仅 file URL） | `writeObjects(urls)` |

**读取分两步：`draft` 取数据，`finish` 做计算。**
- `draft`（只能在主线程调用）把数据从剪贴板取到手。所有碰 `NSPasteboard` 的调用都留在主线程：它没有承诺线程安全，数据还可能要等来源应用提供。好在取数据只是拷贝，文字类 0.1–0.3 ms。
- `finish` 是纯计算，可以在任何线程上调用：TIFF 等格式转 PNG、超限的降采样、PDF 数页数。这部分很慢——实测一张 19 MB 的 TIFF 要转 135 ms，超限的大图降采样 500 ms，5K 截图 900 ms。放在主线程上，热键和面板都会跟着卡住，所以监听器把它放到后台队列。
- `read` 是两步连着做完的同步版本。读文字这类轻内容用它。

**剪贴板的变化序号只在「清空」和「声明类型」时跳，之后往这些类型里填数据不会再跳。**
应用写剪贴板的常见顺序是「清空 → 声明类型 → 一样一样地填」，所以轮询到的时候剪贴板可能是空的、只有类型没有数据、或者只有纯文本（富文本要晚一点才补上）。只看序号、读一次就定结果，这三种情况都会漏或者记不全。`ClipboardWatcher` 的做法：

- 每 0.1 秒看一次序号（读一次约 1 µs，开销可以忽略）。
- 序号变了就试着读。**读不出来不当场放弃**：空的、没数据的都留作待办，下一轮再试，最多等 `giveUpAfter`（2 秒）。
- 读出来之后再盯 `settleWindow`（0.5 秒）：这期间内容变了（哈希不一样），就是同一次复制补上了更多，回调里带上 `refines: <那次复制的编号>`，`AppDelegate` 用 `HistoryRepository.replaceContent(of:with:)` 更新已经加进去的那张卡片，不新增。id、复制时间、已有的标记都沿用。
- 图片、PDF 的 `finish` 放到一条串行后台队列上算；算完之前读到的东西排队，仍然按复制的先后交出去。

## iCloud 同步（`ICloudSyncService`）

目录 `~/Library/Mobile Documents/com~apple~CloudDocs/PasteLite/`：

```
devices/<设备ID>.json   本机快照（≤1000 条可同步卡片 + 本机墓碑）
Images/<摘要>.png       ≤ 2 MB 图片按内容摘要命名，多设备共享
inbox/                  iPhone「快捷指令」投递箱，导入后移入 done/
```

- 触发：启动、历史变化去抖 5 s、每 60 s。
- 流程：读其它设备快照 → 拉取远端附件 → `SyncMerge.merge` → 写本机快照并导出小附件 → 导入 inbox。
- 附件：图片 ≤ 2 MB、PDF ≤ 5 MB（`ICloudSyncService.maxSyncPDFBytes`），都按内容摘要放进 `Images/`；太大或已丢失的附件不进 iCloud，宁可不同步这张卡，也不让别的设备收到打不开的空壳。
- 快照内容没变就不重写文件（`updatedAt` 每次都不同，所以单独比对不含它的内容）。
- 删除用墓碑传播；重新复制同内容视为恢复。墓碑只存指纹的 SHA-256（见下文「墓碑」）。
- Secret 卡片、文件卡不参与同步。早于「保留时长」的远端卡片在合并时直接丢弃，不写墓碑。
- 废纸篓不参与同步：它只是本机的后悔药。删除本身照常通过墓碑传给其它设备。
- 未登录 iCloud 时 `iCloudRoot()` 为 nil，功能自动关闭并在设置页提示。
- 通用剪贴板：PasteLite 不干预系统 Handoff，iPhone 内容在 Mac 粘贴一次后即进入历史。

## Liquid Glass 适配（`Theme.swift`）

- macOS 26+：`glassEffect(_:in:)` + `GlassEffectContainer`，搜索框 / 面板 / 卡片均为系统玻璃。
- 旧系统：回退到 `NSVisualEffectView` 材质。
- 经验：`GlassEffectContainer` 内所有玻璃在同一层渲染，`zIndex` 无效；玻璃形状距离小于容器 spacing 会融合。因此来源图标等"贴在玻璃上的小元素"使用实色圆片而非玻璃。

## 动画（`Motion`）

面板弹出：从底部 +0.2 alpha 滑入，`spring(response 0.42, damping 0.82)`；卡片悬浮 -6pt 抬起 + 阴影加深；按下 0.965 缩放回弹；选中环 3.5pt 发光；预览层缩放 0.96→1 淡入；动作卡数值 `numericText` 过渡、图标 `breathe` 符号效果。

## 扩展点

| 未来需求 | 改动位置 |
|---|---|
| 新动作（亮度、窗口、快捷指令、AppleScript） | 新 `ActionModule`，`AppContainer` 注册 |
| SQLite / 全文检索 | 新增 `SQLiteHistoryStore: HistoryPersisting`，`AppContainer` 换一行 |
| 富文本保留 | `ClipItem` 增加原始类型数据字段；`PasteService.write` 回写全部类型 |
| 纯文本粘贴 | `PasteService.write(_:plainText:)` 已预留 |
| 多设备同步 | 在 Infra 新增 `SyncService`，监听 `HistoryRepository` 变化 |
| 片段 / 板块 | UI 新增 `SnippetProvider` 协议，卡片流按 section 合并渲染 |

## AI 对话分层

- `PasteCore/AIChat.swift`：纯逻辑。`AIProvider`（默认地址/模型/是否要 Key）、`AIConfiguration`、`AIChatMessage`、`AIPromptTemplate`、`AIRequestBuilder`（endpoint 补全、请求体、SSE 解析）、`AIChatStreamParser`。
- `PasteInfra/KeychainStore.swift`、`AIClient.swift`：`URLSession.bytes(for:)` 流式读取、非 2xx 错误体映射中文、`AIConfigurationStore`（`ai.json` + 锁）、`AISettingsStore`（配置 + 钥匙串薄封装）。
- `PasteUI/AIChatViewModel.swift`、`AIChatView.swift`、`AIChatController.swift`：会话状态、气泡渲染、NSPanel 容器与 `AIChatModule`。
- 入口与装配都在 `AppContainer`：热键、状态栏菜单、面板胶囊、卡片右键菜单共用同一个 `AIChatViewModel`。

## 屏幕定位（`ScreenTargeting`）

`PasteInfo` 层不需要感知屏幕；`PasteUI/ScreenTargeting.swift` 提供 `screen(preferredName:)`、`center(_:preferredName:)`、`bottomCenter(...)`。所有窗口（面板、AI、设置、主界面）都从这里取 rect，`AppSettings.preferredScreenName` 为空时跟随鼠标。

## 卡片分类

- `PasteCore/ClipCategory.swift`：分类模型 + 色板；`ClipItem.categoryIDs` 为可选多选字段，旧历史解码后为空。
- `PasteInfra/CategoryStore.swift`：`categories.json` 读写；`HistoryRepository.setCategories` 负责改归属并去抖落盘。
- `PasteUI/PanelViewModel`：`categories`、`selectedCategoryID`、`filteredEntries` 过滤、`toggle/create/deleteCategory`、`assignCategory(index:)`。
- `PasteUI/PanelView`：`categoryBar` 胶囊条；`ClipCard` 用分类色作为卡片头部主色，右键「分类」多选。

## 粘贴栈

- `PasteCore/PasteStack.swift`：纯数据结构，先进先出，容量 20；只存 `clipID` + `addedAt`，不复制卡片内容，避免双份数据和同步冲突。
- `PasteInfra/StackStore.swift`：`stack.json` 持久化，`push/popNext/restore/prune/clear`；损坏文件由 `JSONFileStore` 自动备份。
- `PanelViewModel`：`stackItems` 按栈顺序从仓库解析（历史里删掉的自动跳过），`filter == .stack` 复用同一套筛选/搜索；`pendingStackRestoreID` 配合 `PanelController` 在粘贴失败时把队首放回去。
- 入口：⌘S / ⌘⇧S、卡片右键、分类条「队列」胶囊、面板右上角胶囊、菜单栏「粘贴队列」、⇧⌘C、`pastelite://stack`。
- 边界：栈是本机队列，不参与 iCloud 同步；卡片被删除时同步清理栈里的引用；卡片被同内容的新卡片取代时 `relink` 把位置让给新卡片。
- Secret 卡片在队列浮窗里只显示锁图标和类型（标题遮罩、不显示缩略图、不露链接域名和文件路径）；点行粘贴、全部粘贴都要先过 Touch ID（`StackWindowController.secretGate`）。

### 队列浮窗（`StackWindowController` / `StackWindowView`）

队列是独立的一块，不占用面板的筛选位。

- 窗口：无边框 `NSPanel` + `.nonactivatingPanel`，`hidesOnDeactivate = false`。呼出时不激活 App，焦点留在目标应用；`NSWorkspace.didActivateApplicationNotification` 记录「用户最后一次真正在用的 App」作为粘贴目标，粘完由 `PasteService` 把焦点还回去。
- 快捷键：⇧⌘C 固定（`Hotkey.stack` + `HotkeyManager.ID.stack`），菜单栏与 URL scheme 也是同一入口。
- 布局：312pt 宽，标题 / 关闭 / 排序按钮一行，下面是编号队列；空态 78pt，超过 7 行滚动，窗口高度随行数变化（保持顶边不动）。
- 交互：点行＝立刻粘贴并出队；拖动行＝按跨越的行数重排（`DragGesture`，拖动时整行跟手）；右上角 ↑↓ 进入排序模式，行内出现上移 / 下移 / 移出；右键菜单同样有这三项与「立即粘贴」。
- 两个容易踩的坑：① 窗口的 `isMovableByWindowBackground` 必须关掉，否则整窗拖动会吞掉行拖拽，改由标题栏里的 `WindowDragArea` 调 `performDrag`；② 7 行以内不要用 `ScrollView`，它会把手势当滚动抢走，超过 7 行才套滚动。
- 失败还原：出队时记下原下标，粘贴失败按原位置 `restore`，不会把卡片一律扔回队首。

## 自动化规则

- `PasteCore/AutomationRule.swift`：`RuleDirection`（复制时 / 粘贴时）、`RuleAction`（归入分类 / 转纯文本 / 去空白 / 标记为 Secret / 不记录，后两种只在复制方向）、`AppTarget`（Bundle ID 精确 + 应用名模糊）、`RuleEngine` 纯函数执行器。
- 作用范围有三种：指定应用、`appliesToAllApps`（所有应用）、再加一层 `contentRegex`（只有正文匹配这个正则才命中；图片按 OCR 文字匹配）。三者都没有指定应用的规则不生效——「忘了填」不能变成全局生效，`isUsable` 据此拦住保存。
- 典型用法：所有应用 + `^\d{6}$` + 不记录 = 复制过的短信验证码不会留在历史里。
- `PasteInfra/RuleStore.swift`：`rules.json` 读写；首次启动写入两条示例（终端纯文本、豆包归档），并让 `AppContainer` 保证「豆包」分类存在。
- 执行点只有三处：`AppDelegate.capture` 进来时先问 `RuleEngine.isIgnored`（命中就不进历史），再 `applyCapture` 改写条目；`PanelController.paste` / `StackWindowController` 出去时用 `preparePaste` 决定 `plainText` 与 trim。规则不侵入仓库和同步。
- `PasteUI/RulesSettingsView.swift`：设置 → 规则，列表 + 编辑 sheet；分类在 sheet 内可直接新建，并通知面板刷新胶囊条。

## 链接预览与拆分

- 链接卡预览用系统 `LinkPresentation`：`LPMetadataProvider` 抓标题 / 站点图标 / 题图，再用紧凑卡片自绘（图标、标题、域名，题图做缩略图），不自己解析 HTML，也不用 `LPLinkView` 把预览撑成大块空白。
- 元数据按 URL 在内存里缓存（`LinkPreviewStore`），同一会话只抓一次；失败显示站点名与「重试」，不阻塞链接本身的使用。
- 链接卡保留完整 URL 与「打开」「编辑」，复制统一走底部操作栏；编辑后写回同一条历史。
- `URLMiner` 用 `NSDataDetector` 找 http/https/ftp 链接：纯链接列表（换行 / 逗号 / 竖线分隔）在采集时自动拆成多张链接卡，顺序与原文一致；正文里夹着链接时不拆原文，只在预览里给出域名胶囊和「提取链接」。
- 提取时链接从正文里移除，剩余文字写回原卡；如果整段都是链接就删掉原卡。来源应用与分类会复制到新链接卡。

## 预览与简单编辑

- 图片预览用系统 `QLPreviewView`（`QuickLookImageView`）：缩放、滚动、色彩管理交给 Quick Look，不再自己缩图。没编辑时显示 QL 视图；进入裁剪/标注/缩放后切到内存里的 `NSImage`，保存后 QL 重新指向新文件。
- 图片能力（`ImageWorkbenchView`）：
  - 裁剪：归一化选框 + 四角手柄，按像素矩形裁；
  - 标注：画笔 / 箭头 / 矩形，三种颜色，可撤销，保存时用 Core Graphics 烧进原分辨率位图；
  - 调整大小：宽高输入 + 保持比例，Core Graphics 重采样；
  - 提取文字：Vision `VNRecognizeTextRequest`（accurate，中英），结果可直接复制或存成新的文本卡片。
- 文本：`text` / `link` 可编辑并写回同一条历史（链接同步 `urlString`）；富文本只读纯文本编辑入口，避免丢格式。
- 翻译：系统 `Translation` 框架（macOS 15+），语言包由系统管理；失败时在面板里提示，不阻塞预览。
- AI 优化：复用已有的 AI 对话/模板（`AIPromptTemplate.polish`），不另起一套模型配置。
- 所有编辑都是「先改内存、后写历史」，关闭预览不影响原卡片；图片保存由 `HistoryRepository.replaceImage` 写新文件并清理旧文件。

## 纸片材质（拟物化）

卡片不是"彩色圆角块"，而是一张有厚度的纸；这是刻意的质感层，不能靠改一两个颜色实现。

- `PasteUI/PaperCardStyle.swift`：`PaperStyle` 按卡片类型给纸色（便签暖米、链接冷白、图片相纸、PDF 纯白、文件浅牛皮、动作浅灰），深色模式给对应深纸色；`footer` / `separator` / `underlay` 由纸色派生。
- `PaperTexture.grain`：128×128 离屏生成的纸纹，1800 个 1px 深灰点（alpha 0.018–0.058）+ 70 条横向纤维，只生成一次后平铺；浅色 `.multiply`、深色 `.softLight`。强度必须压在"几乎看不见、放大才认得出"的区间，过了就像撒雪点。
- `PaperUnderlay`：中性底纸，水平内收 7、顶部内收 7、按卡片序号交替 ±0.45°，只在底部和左右露出一点"一叠纸"的边缘；用中性纸色而不是分类色，否则看起来像一圈彩色描边。
- `PaperSurface`：纸色 + 纸纹 + 左上柔光 + 内边缘暗角；便签类（文本 / 链接 / 富文本）叠 16pt 间距的浅点阵，模拟点格本。
- `ClipCard`：`ZStack { 底纸; VStack(页头/内容/页脚) }`。页头保留分类色但加纸纹与顶部受光，底部两道 0.8pt 亮/暗线做"压槽"，标题用 1pt 亮/暗位移做 letterpress；页头再向纸面投 12pt 渐变影子，纸张才有厚度。
- 装饰：便签类顶边贴一条 78×16、白色 0.24→0.09、旋转 -5° 的胶带，两端用 `TornTapeShape` 做撕口，从卡片顶边压过来；图片类只保留相纸留白，不加角贴（四个三角会被误读成裁剪手柄）。

## 视觉与动效约定（高级感基线）

改动 UI 时沿用下面这组约定，避免每轮各写一套。

**层级（elevation）**
- 底面：`liquidGlass` + 面板 0.8pt 渐变描边（上亮下暗），承载"实体玻璃"。
- 卡片：常态一层贴地阴影（radius 2–3, y 1）+ 悬停/选中一层扩散阴影（radius 14–18, y 6）；阴影颜色用 `black.opacity(0.06~0.10)`，不要纯黑。
- 高光：卡片内描边 1pt `white.opacity(0.16~0.22)`，只在顶部亮起（`edgeLight`），模拟玻璃边缘折射。
- 选中：抬升 8–12pt + 轻微放大（1.02–1.04）+ 细环，不要用粗描边或强色块。

**动效（`Motion` 令牌，见 Theme.swift）**
- `spring` 交互动效（选中、切换分类、滚动定位）
- `softSpring` 预览层这类大块内容的进出
- `quick` / `snappy` 反馈（悬停、按钮按下）
- `ambient` 长时间循环 / 渐隐（空状态光晕、背景压暗）
- 面板自己的进出不走这些令牌，见下面的「窗口与 AppKit 的边界」。
- 原则：卡片、胶囊这些小东西动 transform / opacity；时长 0.24–0.38s。不要给整块面板的内容挂逐帧动画。

**面板的进出（`PanelController`）**
- 进场是**窗口级**的淡入（0.16s）+ 从落点下方 12pt 升到位；退场是 0.12s 淡出，然后才 `orderOut`。只动窗口的透明度和位置，这两样由窗口服务器合成，面板里的 SwiftUI 内容一帧都不用重画。
- 以前是让内容自己缩放、模糊、逐张错开（`presenceProgress` 0→1 驱动）。只要内容在动，每一帧都要整棵树重新光栅化，连带里面的玻璃效果——这是弹出卡顿的主因，所以删掉了。
- 动画用一个 120 Hz 的 `Timer` 逐帧改 `alphaValue` / `setFrameOrigin`，不交给 CA 的隐式动画：定时器被别的事拖住，下一拍也会接着算，最后一定停在目标值上。另有一道保险：显示后 0.5s 如果动画还没跑完，直接跳到终点。
- 粘贴路径用 `hide(animated: false)`，立刻让位给目标应用。
- 启动后空闲时 `prewarm()`：先布局一遍（第一次布局上百毫秒），再让面板以透明度 0 在屏幕上渲染两帧（第一次渲染要编译着色器、上传纹理）。预热期间面板在 `isVisible` 意义上是「可见」的，所以 `toggle` / `show` / `hide` 都先看 `isWarming`。
- 面板收起后如果 PasteLite 还占着前台、又没有别的窗口需要键盘（按 Esc 关面板就是这种情况），把前台还给打开面板之前的那个应用（`returnFocusIfIdle`）。

**窗口与 AppKit 的边界**
- CA 的隐式窗口动画（`NSAnimationContext`、`animator()`）在应用非活跃、全屏 Space、后台上下文里可能整段不执行，表现为"面板打开但全透明"。窗口级动画要自己做：逐帧直接赋值、一定收尾。
- 焦点相关逻辑（失焦收起）必须用时间守卫（`shownAt` + 0.35s），否则弹起瞬间会自我关闭。

**动效性能（横向卡片流）**
- 只对 transform / opacity 做动画：卡片的 scale、offset 由 `isSelected` 驱动；阴影半径**不参与插值**（静态两层贴地阴影 + 选中阴影单独一层，只淡入淡出），否则每帧都要重算高斯模糊。
- 一张卡只挂一个动画入口（`isSelected`）。曾经 hover 与 selected 各挂一个 `Motion.spring`，同一批属性被两套动画抢，观感就是顿。
- 便签点阵烘进 128×128 纹理 tile，不再每张卡一次 `Canvas`。
- 卡片上不随交互改变的东西全部预先烘成位图，卡片动的时候只是贴图：
  - 投影（`CardShadow`）：轮廓固定（200×262、圆角 18），启动时让 SwiftUI 自己渲染一次 `resting`（接触阴影 + 环境阴影）和 `lifted`（选中抬起的柔影），选中时只对后者做透明度。
  - 纸面、页头的彩色卡纸、底纸（`CardDecor`）：按「种类 / 颜色 × 深浅」各烘一张，按需生成后一直复用（每张不到 3 ms）。
  - 烘投影要用 `ImageRenderer` 让 SwiftUI 画，不要用 Core Graphics 的 `setShadow(blur:)`：它的模糊半径小得多，而且不随缩放变化（2 倍图上等于又减半）。
  - 这里刻意没用 `drawingGroup()`：它在 GPU 路径上会缓存贴图，但在 CPU 光栅化路径上反而让每次绘制都变慢，行为依赖渲染上下文。
- `ClipCard` 实现了 `Equatable`，比较时**不含回调**。不这么做的话闭包每次都是新的，SwiftUI 会认定每一张卡片都变了——选中项一动（鼠标扫过、按方向键），屏幕上所有卡片全部重新求值。
- 卡片列表只按 id 枚举（`filteredIDs`），卡片本身交给 `LazyHStack` 按需构造；列表有没有变看 `listRevision`，不要每次求值都把全部 id 拼一遍。
- 鼠标悬停只改选中、**不触发滚动**；方向键导航时暂停"悬停改选中"（`hoverSelectionSuppressed`），等鼠标真的移动再恢复，避免卡片滑到静止指针下反复改选中、来回抢滚动。
- 方向键只在卡片将要离开安全区时才 `scrollTo(.center)`，且用 `Motion.quick`；连续按方向键时不会整条横移。
- **内容卡片的纸面和正文整张画成位图**（`CardBitmap`）：卡片出现时用 `ImageRenderer` 按内容渲染一次（2 倍图，约 3 ms），之后滚动、抬升只是在挪一张图，不用每帧重排文字。缓存键是「内容 + 单双位 + 搜索高亮词 + 深浅 + 有无缩略图」，只记单双位不记序号，否则新复制一张、后面全部顺延就得整条重画。会动的部分（选中环、边缘高光、胶带、悬停按钮）留在位图外面实时画。动作卡片有实时读数，不走位图。
- **卡片在滚进屏幕之前就画好**：`PanelView.prefetchAroundVisible()` 由滚动位置算出屏幕上是第几张到第几张，把两边各 6 张也交给 `CardBitmap.prefetch`，一次画一张、画完歇 3 ms，范围变了就作废重来。卡片自己的位图先查同步缓存（`CardBitmap.cached`），命中的话第一帧就是现成的图。
- **看不见的图层不存在**：选中环（带模糊）、抬起的柔影、悬停的边缘高光都用 `if` 挂载，靠 `.animation(value:)` + `.transition(.opacity)` 淡入淡出；滑动时屏幕上的卡片每张少两三个图层。
- **常驻的 `blur(radius: 0)` 会让 SwiftUI 不停重绘**（主线程空闲时 15–37% CPU）。只在预览打开时才加 `blur` / `scaleEffect`，用 `.tuned(PanelTuning.contentEffects && 条件)`。
- **液态玻璃容器只包顶部一排小件**，不包整条卡片流：容器里的内容每帧都要在离屏层里重画。
- **滚动方向显式设定**：横向弹回、纵向不弹（在 `ScrollOriginReset` 里改底层 `NSScrollView`），触控板横滑时手上带的上下抖动不会让卡片流跟着晃。
- 调试开关：`PASTELITE_TUNING=noglass,nobg,noshadow,nofx,nohover`（见 `PanelTuning`），用来逐层排除卡顿来源；`noglass` 去掉玻璃容器、`nobg` 去掉玻璃背景、`noshadow` 去掉窗口阴影、`nofx` 去掉预览时的模糊、`nohover` 让边缘高光常驻。

**卡片上的鼠标语义（Linux 式）**
- 单击只选中，不粘贴；双击复制到剪贴板，面板不关、面板内轻提示「已复制」。
- 动作卡片没有正文可复制，双击按「执行」处理。
- 鼠标粘贴走悬停时出现的「粘贴」胶囊（或右键、回车、⌘1–9）；这样双击才有机会被识别，不需要为单击加延迟。
- 语义集中在 `CardEntry.clickIntent(doubleClick:singleClickPastes:extending:)`，视图只负责分发。设置 → 通用 →「单击卡片直接粘贴」打开后，单击内容卡片即粘贴；⌘ / ⇧ 点选仍是多选，动作卡片仍是单击选中、双击执行（手滑点到破坏性动作不能直接跑）。

**设置窗口**
- 用侧栏（`List(selection:)` + `.listStyle(.sidebar)`）+ 右侧 `Form` 的分栏结构，不用 `TabView`：模块变多时标签会挤成一排，侧栏可以一直加。

**面板里的键盘约定**

按键的分派在 `PanelViewModel.handleKey`，外层 `PanelController` 的本地按键监听先过两道：输入法正在组词（`hasMarkedText()`）时按键原样留给输入法；没被面板消费、交给输入框打字的按键记一笔「用户正在打字」（`noteTyping`）。

- `←` `→`（和 `↑` `↓`）永远是换卡片。
- `↑` `↓` 在选中的是数值卡片（亮度、音量）时先当「调整」：`↑` 调大、`⇧` 一次 10 格；到头了或者不是数值卡片，再拿来换卡片。
- 空格是预览。搜索框空着时永远算预览；有字的时候看是不是还在连续输入（`isTyping`，1 秒内还打过别的字）——是就当词间的空格留给搜索框（「发票 2026」），停下来了才是预览。
- 预览打开时四个方向键都归预览：调数值、拨开关、换选项，改一下就 `applyLive` 实时生效；`Esc` / `回车` 收起预览。没有取值的动作（锁屏）和破坏性动作仍然靠「执行」按钮和回车。
- `applyLive` 只对「设成多少」这类动作开放（破坏性动作不走）：卡片读数立刻变，系统那头按住连发时节流（刚打过的不重复打，停手 0.12 秒后补上最后一个值），面板收起时 `flushLiveAdjustment()` 补发。实时调整不往历史里加动作卡片，免得整条卡片流在调整时跳动。

## 去重：内容相同就沿用标记

`HistoryPolicy.insert` 发现新卡片与某张旧卡片内容相同（`ClipItem.hasSameContent`，按类型逐字段比较、不拼字符串）时，**用新卡片取代旧卡片**：id、时间、来源、正文取新的，但下面这些是用户整理的结果，从旧卡片继承——

- `isSecret`、`isPinned`、`isSnippet`（取或）
- `categoryIDs`（取并集，旧顺序在前）
- `ocrText`（新卡片没有就用旧的）

不然再复制一次密码，Secret 卡就变成普通卡并被同步上云；板块里的卡片也会悄悄掉出板块。

`HistoryRepository.add` 返回**最终存下的那张**，并触发 `onReplace(old, new)`。`AppContainer` 把它接到 `StackStore.relink` 上，粘贴队列只存 id，不跟着改挂就会少一格。调用方（采集、OCR 入队）都要用 `add` 的返回值，不能用自己手里那张。

## 墓碑（删除的跨设备传播）

- `tombstones.json` 里每条是 `Tombstone { key, deletedAt }`，`key = "sha256:" + SHA256(指纹)`（`TombstoneKey.compute`）。**不存明文指纹**：这个文件会落盘并随快照上传 iCloud，存明文等于把删掉的内容原文永久留在那里。
- 兼容：旧版本的明文指纹数组读入时即转成哈希，下次写回就是新格式；别的设备同步来的明文键也做同样归一化（幂等）。
- 寿命 90 天、上限 2000 条（先丢最旧的）。只要覆盖「某台设备最长离线时间」就够了：各设备都同步到这次删除之后，快照里已经没有这张卡，墓碑就不再起作用。
- Secret 卡片不写墓碑——它不参与同步，更不能让它的内容（哪怕只是指纹）进入任何会上云的文件。
- 重新复制已删除的内容 = 恢复：墓碑立刻移除并落盘，否则重启后这张卡又会被墓碑删掉。从废纸篓恢复走的是同一条路径（`add`）。
- 恢复只在本机生效：其它设备已经学到这条墓碑，要等它过期（90 天）后才会重新接受这张卡。协议里没有「撤销删除」的消息。
- 混合版本提示：旧版本设备看不懂哈希墓碑，可能把自己快照里的那张卡再发布一次；新版本设备仍然会过滤掉它。升级完所有设备后这个问题自然消失。

## 废纸篓

- `trash.json`（`JSONFileStore<[TrashEntry]>`）里每条是 `{ item, deletedAt }`，只在本机。保留 30 天（`TrashEntry.lifetime`）、上限 500 张（`capacity`），超了先丢最早删掉的。
- 进：`remove(_:)`、`removeAll()` 把非 Secret 卡片放进废纸篓最前面，附件文件先留着。Secret 卡片不进废纸篓——删除就是彻底删除，不留任何痕迹。
- 出：`restore(fromTrash:)`（回到历史最前面、撤掉墓碑）、`deletePermanently(fromTrash:)`、`emptyTrash()`、过期清理。只有后面三条会删附件。
- 启动时 `load()` 读入废纸篓 → 清掉过期的 → 按上限裁剪 → 清理孤儿附件。**孤儿附件的引用集合必须包含废纸篓里的卡片**，否则被删卡片的图片在下次启动时就没了，恢复出来是空壳。
- 删除附件前要同时看历史和废纸篓（`deleteAttachments(of:)`、`cleanupImages`）：同一张图可能还被别处的卡片引用。
- 界面：`PanelFilter.trash` 筛选下回车是恢复、右键只有「恢复 / 彻底删除」；`PanelViewModel.lastTrashedIDs` 记着最近一次删除（单张、多选、清空历史都算），`⌘Z` 在没有队列粘贴可撤销时恢复它们。彻底删除之后 `lastTrashedIDs` 清空，`⌘Z` 找不回。

## 粘贴次数（「常用」）

- `ClipItem.useCount` / `lastUsedAt` 是可选字段，旧数据里没有（当作 0）。
- 记账点只有一个：`PasteService.onPasteCompleted`，在 ⌘V 发出去之后调用，由 `AppContainer` 接到 `HistoryRepository.markUsed`。面板、粘贴队列、Agent 接口都经过 `PasteService`，所以都会被记到。`markUsed` 不触发 `onChange`——粘贴次数不值得为此同步一轮。
- 保留：重新复制同内容（`HistoryPolicy.merging`）和同步合并（`SyncMerge`）都取较大的次数和较晚的时间。同步快照里带这两个字段。
- `PanelFilter.frequentlyUsed` 按次数从多到少排，没粘贴过的卡片不出现。

## 搜索（索引、拼音、容错）

- `SearchIndexCache` 给每张卡片建一份 `ClipSearchIndex`（小写字符数组、拼音、出现过的字符集合），键是卡片 id，值里带着当时的正文 / OCR / 来源应用——任何一项变了才重算。主线程读、后台队列预热（启动后 `prewarm`），所以加了锁。
- 拼音用 Foundation 自带的 ICU 转换（`StringTransform("Han-Latin")` + 去声调），没有汉字时不算（省一次转换，约 7.5 ms / 1700 字）。全拼连写（`fapiao`）和首字母（`fp`）各存一份；繁体同样能转。
- 打分：正文精确子串 80（开头 +15、词边界 +8）> 拼音 60 ≥ 两个字母以上的首字母 45 > 容错 30 − 每处改动 6。多词查询里每个词都要命中，各用各的方式。动作卡走 `matchAction(searchableText:)`，同一套打分。
- 容错（`approximate`）是近似子串匹配的动态规划，只对 4 个字母以上的词开放，最多容 1–2 处改动；跑之前先用「出现过的字符集合」排除明显不含这些字母的卡片。次数相同时取长度最接近原词的那一处——「pas」和「pass」跟「pasw」都只差一步，高亮该标的是「pass」。
- `ClipItem.searchableText` 由正文、`searchableFooter`、来源应用、OCR 拼成。`searchableFooter` 不含字数统计：否则搜「字符」或某个数字会把所有卡片都翻出来。
- 动作卡片的匹配比内容卡片紧（`matchAction`）：按整行匹配，`searchableText` 的一行是一个词（标题、分类、一个关键词），不能跨行拼出一个词；不到三个字母的英文词要落在一个英文单词的开头（拼音全拼的开头或整个词的首字母也算）。不这么做的话，打字的第一个字母就会让动作卡片挤满列表——`a` 命中「AI」，`c`、`h` 命中「chat」。
- 单个英文字母不算搜索词（`matchingTerms`）：一个字母在什么里都找得到，用输入法打拼音时它更只是个开头。所有词都被丢掉时不筛选。
- `PanelViewModel.filteredEntries` 在有搜索词时按（全是精确命中, 分数, 新旧）排序；`highlightTerms` 是切好的词，卡片正文用 `SearchHighlight` 标出命中的区间（只标正文，命中来源应用 / OCR 的不算）。

## 保留时长

- `AppSettings.retentionDays`：0（不限）/ 7 / 30 / 90 / 180 / 365。每台设备各自生效，不通过墓碑传播——「太旧」不是「删掉」，不能让别的设备也删。
- 实施点两处：`HistoryPolicy.trim`（加载、插入、`purgeExpired`）与 `SyncMerge.merge(cutoff:)`（合并时丢弃更早的远端卡片）。置顶的卡片不受影响。
- `AppDelegate` 每小时调一次 `HistoryRepository.purgeExpired()`，应用常驻也不用等重启。改设置立即生效（`AppContainer` 订阅 `$retentionDays`）。

## Secret 的边界

| 环节 | 行为 |
|---|---|
| 内存 | 明文。`ClipItem.displayBody` 遮罩，界面一律展示它；`body` 只在真正要写出内容时取 |
| 落盘 | 文本类字段（正文、链接、RTF / HTML、文件路径、OCR）封进 `secretPayload`，AES-GCM 加密，密钥在登录钥匙串 |
| 同步 | 不参与 |
| 备份 | 默认不含；可选口令加密后放入 |
| Agent / MCP | 完全不可见（列表、搜索、详情一律没有；按 id 操作返回 404） |
| 面板 / 队列 | 复制、粘贴、粘贴为文件之前 `SecretGate` 验证（Touch ID 或登录密码） |
| 搜索 | 正文不参与匹配，只匹配类型和来源 |

- `SecretCiphering` 是协议：生产用 `KeychainSecretCipher`，测试用随机密钥的 `AESGCMSecretCipher`。
- `KeychainSecretCipher` **第一次加解密时才碰钥匙串**（没有 Secret 卡片的机器永远不会弹授权框），密钥取到后缓存。
- 只有「钥匙串里确实没有条目」才会新建密钥。读取被拒绝、钥匙串锁着、条目损坏——这些情况下一律报错并保留现有条目。老逻辑是「读不到就删掉重建」，钥匙串弹窗点一次「拒绝」就会让所有已存的 Secret 永远解不开。
- 解不开的 Secret（换了机器、钥匙串被清空）保留密文、正文为空，卡片本身还在；之后的保存也不会用空内容覆盖它，等钥匙回来还能解开。
- 已知限制：Secret 的图片 / PDF **附件文件本身没有加密**（只有卡片的文字字段加密），界面上是遮罩的。要做到完整需要加密附件目录，见 ROADMAP。

## 备份里的 Secret

- `BackupService.export(secrets:)`：`.exclude`（默认）或 `.encrypt(passphrase:)`。
- 口令派生：PBKDF2-HMAC-SHA256 120 000 轮 → AES-GCM；布局 `magic(1) + salt(16) + nonce(12) + ciphertext + tag(16)`，salt 参与认证。口令至少 6 位。
- 导入：`BackupPackage.importableItems(passphrase:)`。带口令时解不开就整包报 `wrongPassphrase`（不会悄悄丢卡片）；不带口令时加密的 Secret 被跳过并回报数量；旧版本导出的明文 Secret 照常按 Secret 导入，落盘时重新加密。
- 流程（`SettingsViewModel`）：历史里有 Secret 时先问「用口令加密 / 不含 Secret」；导入含加密 Secret 的包时问口令，不对就重问。打包 / 解包在后台线程，主线程只转圈。

## Agent 接口与 MCP

- `PasteCore/AgentAPI.swift`：DTO（`AgentClip` / `AgentAction` / `AgentStats` / `AgentHealth` / `AgentRecording`）、`AgentRequest`、`AgentFailure`。路由层不碰网络。
- `PasteInfra/AgentRouter.swift`：`handle(AgentRequest) async -> AgentHTTPResponse`，全部在主线程。`AgentServer` 只负责 HTTP 与鉴权。
- 路由表里**集合类分支都带 `parts.count == n` 的约束**。少了它，`/v1/clips/{id}/copy`、`/v1/actions/{id}` 会被「列出全部」先接走，返回 200 和整个列表，调用方还以为成功了（这是一个存在了很久的 bug）。
- 记录开关：`router.recording` 是 `AppContainer` 注入的闭包，接到 `ClipboardWatcher.isPaused` 上；路由本身不认识监听器。
- `PasteMCPKit/MCPServer.swift`：JSON-RPC 2.0，一行进一行出；`tools/call` 映射到上面的 HTTP 路径。查询参数用 RFC 3986 未保留字符集转义——`.urlQueryAllowed` 不转义 `&` `=` `+`，搜索词里带一个 `&` 就会把参数拆坏。

## 暂停记录

- 状态只在 `ClipboardWatcher.isPaused`（`@Published`），**不持久化**：重启后总是恢复记录，免得用户忘了自己曾经暂停过。
- 暂停期间剪贴板变化照常被消费掉（`changeCount` 跟上），恢复后不会补录。
- 入口：菜单栏图标与菜单项（暂停时图标换成带暂停标记的样式）、主界面开关、设置 → 通用、`pastelite://recording?paused=1|0`（不带参数为切换）、快捷指令「暂停或恢复记录」、Agent 接口 `GET/POST /v1/recording`、MCP `recording_get` / `recording_set`。
- 面板打开时会显示「已暂停记录」胶囊。

## 粘贴为文件

- `PasteService.writeFile`：图片 → `PasteLite-yyyyMMdd-HHmmss.png`，文本 / 富文本 → `.txt`。链接、颜色、PDF、文件卡没有文件形态。
- 用 `NSFilePromiseProvider` 实现：内容在接收方（访达、邮件）真正取用时才写进它的目标目录，本地不留临时文件。delegate 由 `PasteService` 持有 300 秒，保证活到对方取走为止。
- 这条路径同样调用 `onWrite`，监听器会跳过这次自己写入的变化。
- 坑：在主线程上 `readObjects` 文件承诺、或读它的「文件名」类型，系统会回头在主线程向 delegate 要文件名，自己等自己直到超时。测试里只看 `types`，文件名 / 类型 / 数据直接断言 `fileProposal(for:)`。

## 二维码

- `QRCode.generate`：`CIQRCodeGenerator` + CGContext 最近邻放大（每个模块占整数像素，四周 4 个模块静区），自动纠正个别环境的反色输出。
- `QRCode.scan`：`VNDetectBarcodesRequest`（只开 `.qr`）。
- 入口：预览层操作栏的二维码按钮（文本 / 富文本 / 链接）→ `QRCodeSheet`，可复制图片、存 PNG；图片工作台的「识别二维码」，结果可复制、打开（是网页链接时）或存成卡片（链接会存成链接卡）。

## 文本变换与片段变量

- `TextTransform` 共 34 种，`Group` 分五组（清理 / 大小写 / 标记 / 编码 / 日期），右键菜单按组加分隔线。`TextTransform+More.swift` 里是后来补的 15 种：净化链接、行操作、简繁与全半角、HTML / Shell 转义、MD5 / SHA-256。
- 净化链接只去掉跟踪参数（`utm_*`、`spm*`、`share_*` 前缀，以及 `fbclid` `gclid` 这类名单）；`from`、`source` 这类可能有业务含义的参数留着。全部参数都是跟踪参数时，问号一起去掉。不是链接的文本原样返回。
- JSON 格式化 / 压缩走 `OrderedJSON`：自己解析成保序的树再输出，**键的先后和数字写法原样保留**。系统的 `JSONSerialization` 解析后键是按哈希乱序的，只去掉 `.sortedKeys` 并不能保序。嵌套超过 512 层的原样返回，不会把栈打爆。
- 时间戳只认 10 位（秒）和 13 位（毫秒）。
- 片段变量见 `SnippetExpander` 文件头注释的表格：`{date}` `{date+N}` `{date-N}` `{date:格式}`、`{time}`、`{datetime}`、`{year}` … `{weekday}`、`{clipboard}`、`{uuid}` `{uuid:lower}` `{uuid:hex}`。认不出的 `{...}` 原样保留。日期类变量随时区无关的方式测试（固定日历 + 固定「现在」）。
- 片段填空：模板里的 `{ask:字段}` 由 `SnippetExpander.fields(in:)` 按出现顺序列出（重名只算一次）。面板粘贴时 `PanelViewModel.snippetForm` 让 `PanelController` 弹一张表单（`NSAlert` sheet），答案带进 `expand(_:answers:)`；没有接表单的入口（粘贴队列、Agent 接口）直接展开，没填的空位是空字符串。
- `expandWithCursor` 另外返回 `{cursor}` 的字符偏移，结果里不带这个标记。`PanelViewModel.pendingCursorBack` 把它换算成「粘贴后光标往左移几格」，`PasteService.paste(into:cursorBack:)` 在 ⌘V 之后逐个发 ←（最多 200 下）。
- **表单回调会带着答案再次进入 `performPaste`。** 靠「答案非空」判断是否问过，在用户全部留空时会变成无限递归；所以要显式传 `formAsked`。

## 智能识别与屏幕共享隐私

- `SmartEntityDetector.detect(in:)` 在预览打开时（`.task(id: item.text)`）跑在主线程外的任务里，识别验证码、快递单号、手机号、邮箱。区间按出现顺序排，互相重叠的只保留先匹配到的一类（验证码优先）。快递单号只认前缀明确的那几家，纯数字的订单号不猜。
- 胶囊动作：验证码和单号 → 复制；手机号 → `tel://`；邮箱 → `mailto:`；快递单号 → 复制，并打开百度快递查询。
- `WindowPrivacy` 在「屏幕正被别人看着」的时候把每个窗口的 `sharingType` 设成 `.none`，会议共享、录屏时窗口内容是空的；其余时候是 `.readOnly`，自己截图拍得到。系统没有公开「正在被共享 / 录制」的接口，所以 `ScreenCaptureDetector` 每秒看一眼屏幕上有没有开着窗口的会议、录屏软件（按 bundle id 认），结果变了才 `applyToAllWindows()`。这是尽力而为的判断：浏览器里的会议、没列到的软件认不出来。窗口建好后调一次 `apply(window)`；临时弹出的 sheet 没人替它调用，所以另外监听 `didBecomeKeyNotification` 补上；开关变化时 `applyToAllWindows()` 重刷一遍。

## 菜单栏图标与菜单

- `MenuBarIcon` 用代码画模板图（`isTemplate = true`），深浅菜单栏由系统上色。不用 SF Symbols 的 `clipboard`，免得和别的工具撞脸。三种状态共用一个轮廓：正常是三行内容，暂停是暂停键，已勾「不记录下一次复制」时右下角多一个圆点；暂停优先。
- 左键打开 / 收起面板（`AppSettings.statusItemLeftClick`，可以改成显示菜单），右键或按住 `⌥` 点显示菜单。所以菜单**不**挂在 `NSStatusItem.menu` 上（那样左键只能弹菜单），而是 `sendAction(on: [.leftMouseUp, .rightMouseUp])` 之后自己 `popUp`。
- 自己弹菜单时锚点用**屏幕坐标**：x 取图标窗口的左缘，y 取状态栏窗口的底边。传 `in: nil` 就不用猜按钮坐标系的方向，菜单的顶边正好贴着菜单栏底边。
- 菜单的内容在 `StatusMenuModel`：条目的标签 = 偏移 + `Action`，AppDelegate 按标签分派，不用维护一排 outlet。菜单里不放剪贴板内容——菜单是系统画的，没法像面板那样对屏幕共享隐藏。
- 点击处理和 `menuNeedsUpdate` 都会先 `refreshMenu()`：热键文案、记录状态，以及面板开着时「显示面板」变成「收起面板」。
- 面板开着时图标保持高亮：`PanelController.onVisibilityChanged` 接到 `button.highlight(_:)`。面板是点图标打开的时候，AppKit 会在同一轮事件里把高亮收回去，所以显示后的通知晚一轮再发。
- `refreshMenu()` 在 `applicationWillFinishLaunching` 里就会跑，不去碰懒加载的面板控制器；面板是否可见由回调记在 `panelIsVisible` 里。
- 改了图标之后出一张预览图：`swiftc Sources/PasteUI/MenuBarIcon.swift scripts/preview-menubar-icon.swift -o /tmp/preview`，再运行它。深浅两种菜单栏、放大和实际大小各看一遍。

## 悬浮置顶卡片

- 入口：卡片右键菜单「悬浮置顶」和预览操作栏的图钉，都走 `PanelViewModel.toggleFloatingPin`。Secret 卡片先过 `authorize`。`AppContainer` 把它接到 `PinnedCardsController`。
- `PinnedCardsController` 管所有钉着的卡片，不直接依赖窗口：它只认 `PinnedCardsWindow` 协议，真窗口是 `PinnedCardWindow`，测试里换成不建窗口的假实现。
  - 去重：同一张卡片钉两次只是提到前面。上限 20 张（`limit`）。
  - 跟随历史：订阅 `repository.$items`。`@Published` 发出的是赋值**之前**的 willSet 通知，所以要用回调里带过来的新数组，不能回读 `repository.items`。卡片被改 → `update`；被删 → 关窗；被同内容的新卡片取代（重新复制了一遍）→ 窗口换到新 id 上。粘贴次数变了不算内容变了。
  - 持久化：`pinned.json`（`[PinnedCardRecord]`，卡片 id + 位置），拖动 / 缩放后 0.5 秒去抖写入，退出时 `flush`。Secret 卡片不写进去。`restore()` 在 `repository.load()` 之后调用：卡片还在历史里才恢复，位置跑到屏幕外就重新落位。
- 窗口是 `NSPanel`（`.nonactivatingPanel` + `.floating` + `canJoinAllSpaces` + `fullScreenAuxiliary`），所有桌面可见、盖在全屏应用上。`becomesKeyOnlyIfNeeded = true`：点按钮、拖动都不成为 key，用户正在别的应用里打字不会被打断；只有点可选中的文字才成为 key。粘贴目标就是此刻的前台应用。
- 悬停不能用 SwiftUI 的 `onHover`：非 key 窗口里它收不到事件。`HoverTracker` 用 `.activeAlways` 的 `NSTrackingArea` 自己监听。`Esc` / `⌘W` 的快捷键只在窗口成为 key 之后生效。
- 拖动靠 `PinnedCardDragArea`（`performDrag`），不依赖 `isMovableByWindowBackground`；右下角的 `ResizeCornerView` 自己跟踪鼠标，左上角不动。
- 落位（`PinnedCardLayout`）全是纯函数，传屏幕的可视区域进来：从右上角起按卡片自己的大小往左一格格排，排到头换下一行，避开已有的卡片；都放不下就回到起点。初始尺寸按内容算（短文本收紧、折行的撑满、大图等比缩小、小图不放大、文件多的高一些）。
- 背景是接近不透明的纸面而不是材质：卡片是拿来看内容的，压在杂乱的桌面上也要读得清。屏幕共享时同样隐藏（`WindowPrivacy.apply`）。

## 命令执行（`CommandRunner`）

- 标准输出和标准错误**边跑边读**：管道缓冲区约 64 KB，写满后子进程会阻塞在写上，先等它退出再读就会互相等到超时。
- 超时先 `terminate()`，2 秒后仍不退出再 `SIGKILL`；之后不再等读取——命令派生的子进程也握着管道，等下去只会被拖很久。
- 进程正常退出后最多再等 2 秒把输出读完（守护进程化的命令会把管道留给子进程）。读取按块累积，所以等不到 EOF 也能拿到已读到的部分。

## 性能约定

改这些地方前先看一眼，都是踩过的坑：

- **每加一张卡只扫一遍历史。** 计算「哪些旧卡片被移除」用 id 集合求差（`HistoryRepository.removed(from:to:)`）。逐张在新列表里线性查找是 O(n²)：历史接近 2000 张时，200 次连续写入要跑好几分钟。
- **去抖保存不持有数组副本。** 排队中的 `DispatchWorkItem` 只捕获一个快照盒子，每次更新替换引用；连续快速写入（导入、agent 批量创建）时不会同时攒着几百份完整历史。历史、动作卡、墓碑都写在一个串行队列上，去抖保存和 `flush` 不会交错。
- **界面按数据版本缓存。** `PanelViewModel.count(for:)`、`HomeViewModel.stats`、`StatsViewModel.stats` 都只在仓库变化时重算；以前是每次重绘都扫一遍历史、还从磁盘读一次 `categories.json`。
- **动作状态批量读取。** 打开面板时 `ModuleRegistry.currentValues(for:)` 按模块分组、组间并发，模块内可合并系统调用（音量与静音共用一条 `osascript`）。`currentValues` 必须是**协议要求**（带默认实现）——只写在 extension 里的方法通过协议类型调用不会动态派发，模块的合并实现永远执行不到。
- **密钥、分类、统计不要在视图的 getter 里读磁盘。**
- **搜索索引不重复算。** 拼音转换约 7.5 ms / 1700 字，2000 张卡片每敲一个字母都现算就是几百毫秒。索引进 `SearchIndexCache`，启动后在后台预热。
- **主线程不等剪贴板里的重活。** 读剪贴板分 `draft` / `finish` 两步（见上）：取数据留在主线程，转码、降采样、数页数放后台。实测 TIFF 转码 135 ms、超限大图降采样 500 ms，以前都在主线程上。
- **卡片列表的 id、下标、代次和 `filteredEntries` 一起缓存。** 2000 张卡片时每次求值现拼 id 要一两毫秒；`ForEach` 改成只枚举 id 之后，屏幕外的卡片也不用构造。
- **只做一遍的事情放到启动预热里。** 面板第一次布局要上百毫秒（卡片多、每张图层不少），`PanelController.prewarm()` 在启动后空闲时做掉。

## 测试约定

`scripts/test.sh` 直接跑全部测试，不需要任何跳过参数。要守住四条：

1. **不写真实的系统剪贴板。** 开发机上往往正跑着 PasteLite，测试往 `NSPasteboard.general` 写的东西会被记进真实历史并同步到 iCloud。需要 pasteboard 的用例用 `NSPasteboard(name:)`；视图模型的测试只接 `onPaste` / `onPasteFile` 回调，不调 `copy`、`copyMerged`。
2. **不碰登录钥匙串。** 测试里建 `JSONHistoryStore` 时显式传 `cipher: AESGCMSecretCipher()`（随机密钥）。同一个文件「写后再读」的用例要复用同一个 cipher 实例。
3. **Secret 验证要注入。** `PanelViewModel.secretGate` / `StackWindowController.secretGate` 默认会弹系统的 Touch ID；测试里换成直接放行或拒绝的闭包。
4. **不留偏好设置残留。** 测试用 `UserDefaults(suiteName: "pastelite.tests.<uuid>")` 起随机名字的域，系统会为它在用户的偏好设置目录里落一个文件、永不清理。`scripts/test.sh` 跑完会删掉 `PasteLiteTests-*` 和 `pastelite.tests.*` 两种前缀的文件；新的测试请沿用这两个前缀。

另外：涉及异步结果时等「结果出现」（如 `notice != nil`），不要等「某个函数被调用了」——门禁返回和后续处理之间还隔一次调度。

带表单的流程要测「填完之后」：表单回调会同步再进同一个函数，这种无限递归不会让测试失败，而是让整个测试进程栈溢出崩掉（表现为 `unexpected signal code 11`，且没有任何一条用例报错）。定位办法是按用例名逐个 `scripts/test.sh --filter "套件/用例"` 跑。

## 版本与发布

- 版本号的唯一来源是 `Resources/Info.plist` 的 `CFBundleShortVersionString`。`AppVersion.current` 在打包成 .app 后读它；裸跑（`swift run`、测试）时用 `AppVersion.fallback` 兜底，所以 `AgentRouter` 的 health 不用跟着发版改。
- `scripts/build-app.sh` 默认只编本机架构；设了 `PASTELITE_ARCHS="arm64 x86_64"` 就逐个架构 `swift build --triple` 再用 `lipo` 合并——不依赖 Xcode 的 xcbuild，只有 Command Line Tools 也能出通用二进制。
- `.github/workflows/ci.yml` 在 Apple Silicon（macOS 26 / 15）和 Intel（macOS 26）上构建、测试、打包；`release.yml` 在推送 `v*` 标签时先校验「标签 = Info.plist 版本 = CHANGELOG 小节」，再出包发布。两条流水线都只用 `GITHUB_TOKEN`，没有仓库 Secret。
- 发布包是 ad-hoc 签名（没有 Developer ID，也没有公证），所以 Release 附带 `SHA256SUMS`，README 里写了首次打开的放行步骤。
