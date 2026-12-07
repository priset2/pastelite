# 架构说明

```
PasteLite/
├── Package.swift                 # SPM 清单：4 个产品 target + 2 个测试 target
├── Sources/
│   ├── PasteCore/                # 领域层：纯 Swift，无 UI / AppKit 依赖
│   │   ├── ClipItem.swift        #   剪贴板条目模型 + 派生展示文本
│   │   ├── ClipPayload.swift     #   从剪贴板读出的原始载荷
│   │   ├── ClipKindClassifier.swift  # 文本 / 链接 / 图片 / 文件 判定
│   │   ├── HistoryPolicy.swift   #   去重、置顶保留、限额淘汰
│   │   ├── RelativeTime.swift    #   相对时间文案
│   │   ├── HistoryPersisting.swift   # 历史持久化协议（扩展点）
│   │   ├── ColorHex.swift        #   sRGB 十六进制解析 / 格式化
│   │   ├── SyncMerge.swift       #   ★ 多设备合并纯函数（指纹去重、墓碑、置顶取或、限额）
│   │   └── Action.swift          #   ★ 一切皆卡片：ActionDefinition / ActionParameter /
│   │                             #     ActionInstance / ActionCard / ActionError /
│   │                             #     ActionModule 协议 / ModuleRegistry
│   ├── PasteInfra/               # 基础设施层：AppKit / Carbon / ServiceManagement
│   │   ├── ClipboardReader.swift #   NSPasteboard 读取、敏感类型过滤、类型优先级
│   │   ├── ClipboardWatcher.swift#   轮询 changeCount，记录来源应用
│   │   ├── ClipItemFactory.swift #   Payload → ClipItem（图片落盘、SHA256 去重）
│   │   ├── ImageStore.swift      #   图片目录管理
│   │   ├── JSONHistoryStore.swift#   JSON 原子写入（实现 HistoryPersisting）
│   │   ├── JSONActionStore.swift #   动作卡持久化 + 通用 JSONFileStore（带写锁）
│   │   ├── SyncStore.swift       #   ★ TombstoneStore 删除记录、SyncSnapshot 设备快照
│   │   ├── HistoryRepository.swift#  items + actionCards + tombstones，去抖保存，mergeSynced
│   │   ├── PasteService.swift    #   写回剪贴板 + CGEvent 模拟 ⌘V（PasteExecuting）
│   │   ├── AppSettings.swift     #   UserDefaults：热键 / 限额 / 开机启动 / 排除应用
│   │   ├── HotkeyManager.swift   #   Carbon 全局热键 + KeyCharacter 键帽显示
│   │   ├── ICloudSync.swift      #   ★ iCloud 云盘同步服务 + inbox 收件箱导入
│   │   └── SystemActionsModule.swift  # ★ 内置模块：system.volume（osascript）
│   ├── PasteUI/                  # 界面层：SwiftUI
│   │   ├── Theme.swift           #   调色板、来源图标、缩略图、liquidGlass 适配、Motion 动画常量
│   │   ├── CardEntry.swift       # ★ 统一卡片模型：clip / actionTemplate / actionCard
│   │   ├── PanelController.swift #   NSPanel 贴底弹出、键盘监听、失焦隐藏
│   │   ├── PanelViewModel.swift  #   搜索 / 选择 / ⌘1-9 / 预览 / 动作执行
│   │   ├── PanelView.swift       #   搜索栏 + 横向卡片流 + 底部快捷键提示（GlassEffectContainer）
│   │   ├── ClipCard.swift        #   卡片：类型色头部、来源图标、正文、页脚 ⌘N、按压回弹
│   │   ├── PreviewOverlay.swift  #   预览层（动作卡含参数滑块与执行）
│   │   ├── SettingsView.swift    #   设置：通用 / 快捷键 / 隐私 / 模块 / 关于
│   │   ├── SettingsViewModel.swift
│   │   ├── HomeView.swift        #   ★ 主界面：状态、统计、最近记录、模块、权限
│   │   ├── MainWindowController.swift
│   │   └── SettingsScene (PasteLiteApp)
│   └── PasteLite/                # 应用层
│       ├── PasteLiteApp.swift    #   @main、Settings 场景
│       ├── AppDelegate.swift     #   状态栏菜单、热键注册、监听启动、reopen
│       └── AppContainer.swift     #   依赖组装 + 注册 ActionModule（唯一 new 的地方）
├── Tests/
│   ├── PasteCoreTests/           # swift-testing
│   └── PasteInfraTests/          # AppKit 相关 suite 需 .serialized
├── Resources/                    # Info.plist、AppIcon.icns
├── scripts/
│   ├── build-app.sh              # swift build → .app bundle → codesign（--run 直接运行）
│   ├── test.sh                   # 为 CLT 环境注入 swift-testing 框架路径
│   └── gen-icon.swift            # 用 AppKit 绘制图标 → iconset → icns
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
| PDF | `public.pdf` 数据 ≤ 20 MB，落盘到附件目录，PDFKit 取页数 | 文件 URL + PDF 数据 |
| 文件 / 文件夹 | `NSURL`（仅 file URL） | `writeObjects(urls)` |

## iCloud 同步（`ICloudSyncService`）

目录 `~/Library/Mobile Documents/com~apple~CloudDocs/PasteLite/`：

```
devices/<设备ID>.json   本机快照（≤1000 条可同步卡片 + 本机墓碑）
Images/<摘要>.png       ≤ 2 MB 图片按内容摘要命名，多设备共享
inbox/                  iPhone「快捷指令」投递箱，导入后移入 done/
```

- 触发：启动、历史变化去抖 5 s、每 60 s。
- 流程：读其它设备快照 → 拉取远端图片 → `SyncMerge.merge` → 写本机快照并导出小图片 → 导入 inbox。
- 删除用墓碑（`tombstones.json`）传播；重新复制同内容视为恢复。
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
- 边界：栈是本机队列，不参与 iCloud 同步；卡片被删除时同步清理栈里的引用。

### 队列浮窗（`StackWindowController` / `StackWindowView`）

队列是独立的一块，不占用面板的筛选位。

- 窗口：无边框 `NSPanel` + `.nonactivatingPanel`，`hidesOnDeactivate = false`。呼出时不激活 App，焦点留在目标应用；`NSWorkspace.didActivateApplicationNotification` 记录「用户最后一次真正在用的 App」作为粘贴目标，粘完由 `PasteService` 把焦点还回去。
- 快捷键：⇧⌘C 固定（`Hotkey.stack` + `HotkeyManager.ID.stack`），菜单栏与 URL scheme 也是同一入口。
- 布局：312pt 宽，标题 / 关闭 / 排序按钮一行，下面是编号队列；空态 78pt，超过 7 行滚动，窗口高度随行数变化（保持顶边不动）。
- 交互：点行＝立刻粘贴并出队；拖动行＝按跨越的行数重排（`DragGesture`，拖动时整行跟手）；右上角 ↑↓ 进入排序模式，行内出现上移 / 下移 / 移出；右键菜单同样有这三项与「立即粘贴」。
- 两个容易踩的坑：① 窗口的 `isMovableByWindowBackground` 必须关掉，否则整窗拖动会吞掉行拖拽，改由标题栏里的 `WindowDragArea` 调 `performDrag`；② 7 行以内不要用 `ScrollView`，它会把手势当滚动抢走，超过 7 行才套滚动。
- 失败还原：出队时记下原下标，粘贴失败按原位置 `restore`，不会把卡片一律扔回队首。

## 自动化规则

- `PasteCore/AutomationRule.swift`：`RuleDirection`（复制时 / 粘贴时）、`RuleAction`（归入分类 / 转纯文本 / 去空白）、`AppTarget`（Bundle ID 精确 + 应用名模糊）、`RuleEngine` 纯函数执行器。
- `PasteInfra/RuleStore.swift`：`rules.json` 读写；首次启动写入两条示例（终端纯文本、豆包归档），并让 `AppContainer` 保证「豆包」分类存在。
- 执行点只有两处：`AppDelegate.capture` 进来时改写条目，`PanelController.paste` 出去时决定 `plainText` 与 trim。规则只影响这两个方向，不侵入仓库、同步和 Agent 接口。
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
- `softSpring` 面板/浮卡入场
- `quick` / `snappy` 反馈（悬停、按钮按下）
- `exit` 面板收起（0.22s，比入场快但不至于看不见）
- `ambient` 长时间循环（空状态光晕）
- 原则：入场用"位移 12–30pt + 模糊 6–10pt + 透明度"，时长 0.25–0.45s，错峰 0.03s/项；退场比入场快一半。
- 面板进出由 `PanelViewModel.presenceProgress`（0→1）驱动 SwiftUI 插值：窗口先上屏并以收起态渲染一帧，再切到 1；收起时先播退场，`0.20s` 后才 `orderOut`。粘贴路径用 `hide(animated: false)`，立刻让位给目标应用。

**窗口与 AppKit 的边界**
- 窗口级 alpha / frame 动画在应用非活跃、全屏 Space、后台上下文里可能整段不执行（表现为"面板打开但全透明"）。因此：窗口显隐只做"到位/收起"，所有观感动画交给 SwiftUI 内容层。
- 焦点相关逻辑（失焦收起）必须用时间守卫（`shownAt` + 0.35s），否则弹起瞬间会自我关闭。

**动效性能（横向卡片流）**
- 只对 transform / opacity 做动画：卡片的 scale、offset 由 `isSelected` 驱动；阴影半径**不参与插值**（静态两层贴地阴影 + 选中阴影单独一层，只淡入淡出），否则每帧都要重算高斯模糊。
- 一张卡只挂一个动画入口（`isSelected`）。曾经 hover 与 selected 各挂一个 `Motion.spring`，同一批属性被两套动画抢，观感就是顿。
- 便签点阵烘进 128×128 纹理 tile，不再每张卡一次 `Canvas`；卡片先 `compositingGroup()` 再上阴影，缩放只重采样一次。
- 鼠标悬停只改选中、**不触发滚动**；方向键导航时暂停"悬停改选中"（`hoverSelectionSuppressed`），等鼠标真的移动再恢复，避免卡片滑到静止指针下反复改选中、来回抢滚动。
- 方向键只在卡片将要离开安全区时才 `scrollTo(.center)`，且用 `Motion.quick`；连续按方向键时不会整条横移。

**卡片上的鼠标语义（Linux 式）**
- 单击只选中，不粘贴；双击复制到剪贴板，面板不关、底部提示「已复制」。
- 动作卡片没有正文可复制，双击按「执行」处理。
- 鼠标粘贴走悬停时出现的「粘贴」胶囊（或右键、回车、⌘1–9）；这样双击才有机会被识别，不需要为单击加延迟。
- 语义集中在 `CardEntry.clickIntent(doubleClick:)`，视图只负责分发，方便以后加「单击粘贴」开关。

**设置窗口**
- 用侧栏（`List(selection:)` + `.listStyle(.sidebar)`）+ 右侧 `Form` 的分栏结构，不用 `TabView`：模块变多时标签会挤成一排，侧栏可以一直加。
