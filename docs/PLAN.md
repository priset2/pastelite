# PasteLite 开发计划

> 一款面向 macOS 的轻量剪贴板历史工具。交互形态参考 Paste（底部横向卡片流），
> 技术路线坚持 Swift 原生 + SwiftUI，不依赖 Xcode 工程与第三方库。

## 0. 总体原则

| 原则 | 落地方式 |
|---|---|
| 轻量化 | Swift Package Manager 直接构建，SwiftUI + AppKit，无第三方依赖；打包后的可执行文件约 3 MB，`.app` 约 4 MB |
| 简洁、符合 Apple 设计语言 | 底部浮层面板、材质背景（NSVisualEffectView / `.ultraThinMaterial`）、SF Symbols、系统字体、原生 Settings 窗口 |
| 长周期开发 | Git 管线：每个功能点一次 conventional commit；`docs/ROADMAP.md` 维护阶段规划 |
| 模块可扩展 | 按 Core / Infra / UI / App 分层，外加 PasteMCPKit（MCP 逻辑）与 pastelite-mcp（stdio 入口）；边界处用协议解耦（存储、粘贴执行、热键、Secret 加密、Secret 验证） |

## 1. 技术决策

- **最低系统**：macOS 14 Sonoma（`NSRunningApplication.activate(from:)`、SwiftUI 新式 `onChange` 等 API 可直接使用）。
- **剪贴板监听**：`Timer` 每 0.3 s 轮询 `NSPasteboard.general.changeCount`。无需事件tap、无需辅助功能权限，开销极小。可以随时暂停记录（菜单栏、设置、快捷指令、`pastelite://recording`、Agent 接口）；暂停不持久化，重启后总是恢复。
- **粘贴到其他应用**：把条目写回剪贴板 → 激活面板弹出前的应用 → 通过 `CGEvent` 模拟 ⌘V。需要「辅助功能」权限，首次粘贴时引导授权。
- **全局热键**：Carbon `RegisterEventHotKey`（默认 ⇧⌘V），稳定且无需 Accessibility 以外权限。
- **持久化**：JSON（`history.json`）+ 图片 PNG 文件目录，原子写入、去抖保存。后续可替换为 SQLite 而不影响上层（`HistoryPersisting` 协议）。
- **面板**：`NSPanel` 子类（可成为 key window），底部滑入，失焦即隐藏。
- **打包**：`scripts/build-app.sh` 生成 `.app` 包（Info.plist + 图标 + ad-hoc 签名），可直接拖入「应用程序」。

## 2. 第一阶段范围（本轮）

- [x] 项目脚手架、Git 初始化、打包脚本、应用图标
- [x] Core：`ClipItem` 模型、类型分类器、去重/限额策略、相对时间
- [x] Infra：剪贴板监听与读取、图片存储、JSON 持久化、`HistoryRepository`、粘贴执行、热键、设置
- [x] UI：底部面板、横向卡片流（类型色头、来源 App 图标、相对时间、字数/尺寸、序号）、搜索、键盘导航、预览层、设置窗口
- [x] App：入口、状态栏菜单、依赖组装、辅助功能权限引导
- [x] 单元测试（Core + Infra）+ 构建验证 + 运行截图验收

## 3. 实施顺序

1. `chore` 脚手架：Package.swift、目录、.gitignore、docs
2. `feat(core)` 领域层 + 测试
3. `feat(infra)` 基础设施层 + 测试
4. `feat(ui)` 界面层
5. `feat(app)` 应用入口、状态栏、打包脚本、图标
6. `docs` README、验收

## 4. 验收标准

- `swift test` 全绿；`scripts/build-app.sh` 产出可启动的 `build/PasteLite.app`
- 复制文本/链接/图片/文件后，面板中出现对应卡片，颜色、图标、字数/尺寸正确
- ⇧⌘V 呼出/隐藏；搜索实时过滤；←→ 切换；↵ 粘贴到上一个应用；⌘1–9 快速粘贴；⌘⌫ 删除；⌘ 点击菜单可置顶/复制
- 重启应用后历史仍在；超过上限自动淘汰；连续复制相同内容不重复
- 密码管理器等标记 `Concealed` 的内容不记录；排除列表中的应用不记录

## 5. 第二阶段：文件类型 / 跨设备 / iCloud 同步

### 5.1 目标与范围

| 需求 | 方案 | 本期范围 |
|---|---|---|
| 支持尽可能多的文件类型 | 读取时保留原始 pasteboard 类型，写回时原样还原 | 文本、链接、RTF/HTML 富文本、颜色、PNG/TIFF/JPEG/GIF/WebP/HEIC 等位图、PDF、多文件/文件夹；声音/影片以文件形式支持 |
| 苹果跨设备粘贴 | ① 兼容系统「通用剪贴板」；② iCloud `inbox/` 收件箱 + iPhone 快捷指令 | 通用剪贴板内容照常入历史；inbox 文本/文件自动导入 |
| iCloud 同步 | iCloud Drive 文件夹多设备快照合并（ad-hoc 签名下无 CloudKit 权限，因此不用 CloudKit） | 文本/链接/富文本/颜色 + ≤2 MB 图片 + ≤5 MB PDF 同步；文件卡（本机路径）与 Secret 卡片不同步 |

### 5.2 关键设计

- **富内容**：`ClipKind` 新增 `richText / color / pdf`；`ClipPayload` 新增 `.rich(.rtf/.html 数据)`、`.color(hex)`、`.pdf(data)`；`ClipItem` 新增 `richTextData / htmlData / colorHex`（JSON 内 base64）。粘贴时按 `声明类型 → 写入` 顺序还原，纯文本模式只写 `public.utf8-plain-text`。
- **通用剪贴板**：系统限制，iPhone 复制的内容只有 Mac 上实际粘贴一次后才会出现在本地 pasteboard，PasteLite 随即入历史；PasteLite 自己写回剪贴板时用 `sync()` 避免自记录，不干扰 Handoff。
- **iCloud 同步（无服务器、无 CloudKit）**：目录 `~/Library/Mobile Documents/com~apple~CloudDocs/PasteLite/`
  - `devices/<设备ID>.json`：每台 Mac 只写自己的快照（最近 N 条、去文件卡），不覆盖他人文件，天然无写冲突。
  - `Images/<digest>.<ext>`：小图片与 PDF 按内容摘要命名，多设备共享去重。
  - `tombstones.json`：删除记录，合并时跳过，解决"删了又被同步回来"。每条是「指纹的 SHA-256 + 删除时间」，不存明文——这个文件会上云；保留 90 天、最多 2000 条。Secret 卡片不写墓碑。
  - 合并算法在 Core（`SyncMerge`，纯函数可测）：按指纹去重，保留更早的 `createdAt`，置顶取或，受本机限额与保留时长约束（按天保留是每台设备各自的策略，不写墓碑）。
  - 触发：启动、历史变化去抖 5 s、每 60 s 轮询目录、面板呼出。目录不存在（未登录 iCloud）则功能自动禁用并在设置里提示。
- **inbox 收件箱**：iPhone「快捷指令」→ 接收共享表单/文本 → 「存储文件」到 iCloud 云盘 `PasteLite/inbox/`。Mac 端扫描 `*.txt / *.rtf / *.html / *.png / *.jpg / *.pdf`，导入后移入 `inbox/done/`。形成 iPhone → Mac 的单向推送通道。

### 5.3 实施顺序

1. `feat(core)` 富内容模型 + `SyncMerge` 纯函数 + 测试
2. `feat(infra)` 读取器/写回/工厂支持新类型；`ICloudSyncService`、`TombstoneStore`、`InboxImporter`
3. `feat(ui)` 卡片/预览/主题支持新类型；设置新增「同步」页；主界面同步状态
4. `docs` 更新架构与路线图

## 6. 第三阶段：系统调控卡片（借鉴 OnlySwitch）

目标：把 OnlySwitch 能调整的系统状态，全部变成可搜索、可保存、可「粘贴=执行」的动作卡片。

### 6.1 参数模型升级

原模型只有单个数值滑块。升级为 `ActionParameter.kind`：

| 类型 | 交互 | 例子 |
|---|---|---|
| `number` | 滑块 | 音量 0–100、亮度 0–100 |
| `toggle` | 开关（卡片显示当前开/关） | 深色模式、蓝牙、静音、麦克风静音、桌面图标、程序坞自动隐藏、夜览 |
| `choice` | 选项 | 保持唤醒 15 分钟 / 1 小时 / 2 小时 / 不限 / 关闭；打开系统设置的具体面板 |

`ActionValue` 同步扩展为 `.number/.toggle/.choice`；`ActionInstance` 自定义解码兼容旧的 `value: Double`，历史 `actions.json` 无需迁移。
模块可选实现 `ActionStateProviding`，面板打开时异步读取真实系统状态并显示在卡片上；执行成功后即时刷新。

### 6.2 模块与动作清单

| 模块 | 动作 | 实现方式 |
|---|---|---|
| 外观与桌面 | 深色模式 | AppleScript → System Events appearance |
| | 显示/隐藏桌面图标 | `defaults write com.apple.finder CreateDesktop` + 重启访达 |
| | 程序坞自动隐藏 | `defaults write com.apple.dock autohide` + 重启程序坞 |
| | 夜览 | 私有框架 CoreBrightness（不可用则提示） |
| 声音与显示 | 音量 | osascript（沿用） |
| | 静音 | osascript `set volume output muted` |
| | 麦克风静音 | CoreAudio 输入音量置 0 / 恢复 |
| | 屏幕亮度 | 私有框架 DisplayServices |
| 电源与会话 | 保持唤醒 | `caffeinate -dims [-t 秒]`，进程由模块托管 |
| | 启动屏幕保护 | `open -a ScreenSaverEngine` |
| | 锁定屏幕 / 睡眠 | `pmset displaysleepnow` / `pmset sleepnow` |
| 存储与磁盘 | 清空废纸篓（二次确认） | AppleScript → Finder |
| | 推出所有磁盘 | AppleScript → Finder ejectable disks |
| 连接 | 蓝牙开关 | 私有框架 IOBluetooth |
| 系统设置 | 打开显示器/声音/网络/蓝牙/电池/外观/隐私/键盘/桌面与程序坞 | `x-apple.systempreferences:` URL |

说明：低电量模式需管理员权限（`pmset`），勿扰/专注需 Shortcuts 自动化，隐藏菜单栏需重新登录——这三项列入后续路线图，不在本轮强行实现。

### 6.3 交互

- 卡片：开关型显示「已开启/已关闭」药丸；选项型显示当前选项；数值型显示数值。
- 预览：数值→滑块，开关→大开关，选项→分段选择。
- 破坏性动作（清空废纸篓）需连续按两次回车确认。
- 搜索同时匹配中文名、英文名与同义词（如「夜间」「dark」「dock」）。

## 7. 第四阶段：AI 对话（chatbox 卡片化）

目标：AI 不是外挂窗口，而是"卡片宇宙"里的一个模块——任何内容卡片都能被 AI 处理，AI 也能被当成一张卡片粘贴执行。

- **入口三处**：面板搜索栏右侧的 AI 胶囊（打开对话）、卡片右键"用 AI 处理"（解释/译中/译英/总结/润色/提炼）、全局热键 ⌥⌘A。
- **两张动作卡片**：`ai.chat`（打开对话）、`ai.processClipboard`（选项网格选模板，直接处理当前剪贴板）。
- **六个服务商**：OpenAI / DeepSeek / Moonshot / 智谱 / Ollama（本地免 Key）/ 自定义（OpenAI 兼容），各自带默认 baseURL 与模型。
- **流式**：SSE `data:` 增量解析，逐字上屏；请求体、endpoint 拼接、错误体提取都放在 `PasteCore` 纯逻辑里，可单测。
- **密钥**：只进钥匙串（service `com.pastelite.app.ai`，account = 服务商），永不落 JSON、不进日志。
- **配置页**：设置窗口新增 AI Tab，含服务商、接口地址、模型、Key、温度、max tokens、系统提示词、热键、测试连接。
- **验收**：无 Key 时提示"X 需要 API Key"而非静默失败；Esc 关闭；`pastelite://ai` 可外部唤起。

## 8. 屏幕策略

- 面板、AI 对话、设置、主界面统一走 `ScreenTargeting`：**指定屏幕名 → 鼠标所在屏 → 主屏**。
- 设置 → 通用 → 屏幕：可选"跟随鼠标"或某块具体显示器，默认跟随鼠标。
- 开发期把窗口固定到外接显示器，测试与截图都在外接屏完成，主屏留给其他工作。

## 9. 第五阶段：卡片分类（按软件自己的卡片类型）

- **分类条**：面板顶部一行胶囊——「全部」+ 按代码里已有的七类卡片（文本 / 链接 / 富文本 / 颜色 / 图片 / PDF / 文件，只显示当前有内容的）+「动作」（执行过的配置卡片）+ 自建分类 + `＋`。选中态用该类颜色填充。
- **归类**：卡片右键 →「分类」多选勾选；或选中卡片按 `⇧⌘1–9` 归入第 1–9 个分类；再按一次移出。
- **筛选**：点类型胶囊只看该类卡片；「动作」只看执行过的配置卡片；自建分类只看手动归入的卡片。任何筛选下都不混入动作模板。
- **配色**：卡片头部用分类色（覆盖类型色），一眼区分「服务器 / 提示词 / 个人信息」这类分组。
- **持久化**：`categories.json` 存分类；归属写在 `ClipItem.categoryIDs`（可选字段，旧数据无需迁移）。
- **自动化**：`pastelite://filter?id=<分类ID>`、`pastelite://assign?index=<0..8>`，供快捷指令/脚本调用。

## 10. Agent 接口（v1 已实现）

把卡片语义暴露成 HTTP，agent 可以像人操作面板一样读写。

- 传输：`127.0.0.1:47820`（可改端口）+ Bearer token，关掉开关即停止监听。
- 能力：`/health`、`/clips`（列/建/取/复制/粘贴/删）、`/actions`（列/执行，破坏性需 `confirm`）、`/categories`、`/cards/{id}/categories`。
- 分层：`PasteCore/AgentAPI.swift`（DTO 与信封）→ `PasteInfra/AgentRouter.swift`（业务路由，纯主线程、可单测）→ `PasteInfra/AgentServer.swift`（Network.framework 极简 HTTP/1.1）。网络层只做解析与鉴权，不掺业务。
- 与 UI 的关系：agent 写历史 → 面板实时刷新（走仓库的 objectWillChange）；agent 改分类 → `PanelViewModel.reloadCategories()`。
- 测试：`Tests/PasteInfraTests/AgentAPITests.swift`（路由 10 例 + HTTP 解析 3 例）。
- 下一步：面板控制、AI 转发（`/v1/ai/ask`）。

## 11. 统计

- 模型：`PasteCore/UsageStats.swift` 纯函数计算（注入 `now`/`calendar`，可测），字段含总量、今日、近 7 天、置顶、动作执行数、字符数、类型分布、来源、分类、动作排行、每日柱、24 小时分布。
- 界面：`PasteUI/StatsView.swift`（独立窗口 800×840，`pastelite://stats`、菜单栏「统计…」、主界面按钮三处入口），14/7/30 天可切换；首页 `统计` 卡片给缩略时间线。
- 接口：`GET /v1/stats`，agent 可直接读取同一份数据。
- 测试：`Tests/PasteCoreTests/StatsTests.swift`（7 例）。

## 12. MCP server（已实现）

- 形态：`PasteLiteMCP` 可执行目标（product `pastelite-mcp`），stdio + JSON-RPC 2.0，`protocolVersion` 取 `2025-06-18`。
- 分层：`PasteMCPKit/AgentTransport.swift`（传输抽象 + `URLSession` 实现，token 从环境变量或 token 文件读）→ `PasteMCPKit/MCPServer.swift`（协议与工具/资源定义，纯「一行进一行出」）→ `PasteLiteMCP/main.swift`（读 stdin 循环，日志走 stderr）。
- 工具 11 个：`paste_list`/`paste_get`/`paste_create`/`paste_copy`/`paste_paste`/`paste_delete`/`actions_list`/`action_run`/`categories_list`/`category_create`/`stats`；资源 `pastelite://stats` 与 `pastelite://clip/<id>`。
- 不重写业务：所有调用转本机 HTTP 接口，破坏性动作的 `confirm` 拦截仍在路由层，MCP 不提供旁路。
- 测试：`Tests/PasteMCPKitTests/MCPTests.swift`（10 例，假传输层覆盖协议、参数映射、错误信封、资源读取）。

## 13. 自动化规则（已实现）

- 目标：把「从哪来 / 到哪去」变成可配置的定向处理，替代手工整理。
- 模型：`AutomationRule`（方向 + 应用目标 + 类型范围 + 动作），`AppTarget` 支持 Bundle ID 精确匹配和应用名模糊匹配（应对豆包这类 Bundle ID 不确定的应用），空目标不生效以防误伤全局。
- 两条内置示例：`终端里粘贴为纯文本`（iTerm2 / Terminal / Warp / Ghostty）、`从豆包复制的内容归入豆包`（自动创建「豆包」分类）。
- 执行：复制时在 `AppDelegate.capture` 改写条目（补分类、丢 RTF/HTML、trim）；粘贴时在 `PanelController.paste` 计算 `plainText` 与 trim 后的副本，不改仓库里的原条目。
- 边界：只在复制 / 粘贴两个入口生效，不影响同步、Agent 接口和复制卡片本身；规则禁用后立即失效，无需重启。
- 测试：`Tests/PasteCoreTests/RuleTests.swift`（14 例）、`Tests/PasteInfraTests/RuleStoreTests.swift`（3 例）。
- 下一步：把规则暴露到 Agent 接口 / MCP（`GET /v1/rules`、`rule_create`），以及「按正则改写」这类内容级动作。

## 14. 粘贴栈（已实现）

- 语义：先进先出的粘贴队列。`⌘S` 把选中卡片加入队尾，`⌘⇧S` 移出，`⌘↩` 粘贴队首并出栈；粘完自动轮到下一张。
- 为什么只存 id：卡片内容已经在历史里，栈再存一份会产生双份数据和同步冲突；`stack.json` 只有 `clipID + addedAt`，历史删除后自动失效。
- 失效保护：`PanelController` 粘贴失败（如辅助功能未授权）时调用 `handlePasteFailure` 把队首 `restore` 回去，不会因为按了一次快捷键丢卡片。
- 容量 20，超出提示已满；栈重启后保留（本机队列，不参与 iCloud 同步）。
- 入口：面板 `⌘S`/`⌘⇧S`/`⌘↩`、卡片右键「加入/移出粘贴栈」、分类条「粘贴栈 N」、右上角胶囊（含右键菜单：粘贴下一张 / 清空）、菜单栏「粘贴栈…」、`pastelite://filter?stack=1`。
- 视觉：栈内卡片头部显示「栈 N」，胶囊与分类 chip 使用独立的青色（`Palette.stack`），不占用内容类型色。
- 测试：`PasteCoreTests/PasteStackTests`（7）、`PasteInfraTests/StackStoreTests`（6）、`PasteUITests/PanelStackTests`（3）。
- 下一步：把栈暴露到 Agent 接口 / MCP（`GET /v1/stack`、`stack_push`），以及「整栈一次粘贴成多段文本」。

## 15. 拟物化卡片（已实现）

目标：在 Apple 的克制质感里加一层"真实材料"，而不是把界面做成复古皮肤。

- 纸：按卡片类型分配纸色（便签 / 相纸 / 牛皮纸 / 公文白），叠离屏生成的纸纹与点格；深色模式换深纸色。
- 叠：底部一张中性底纸，按序号轻微旋转错位，露出"一叠纸"的边缘；悬停抬卡时底纸留在原位，像纸被拿起来。
- 装订：页头压槽 + letterpress 标题 + 页头投在纸面上的影子；便签顶边贴一条两端撕口的半透明胶带。
- 取舍：底纸不用分类色（避免像描边）；纸纹强度以"放大才看得出"为上限；装饰只在便签 / 图片两类上出现，动作卡保持干净。

## 16. 粘贴队列改成独立浮窗（已实现）

参考 Paste 的 Paste Stack：队列不再只是面板里的一个筛选，而是一块单独的小浮窗。

- ⇧⌘C 呼出，不激活 App，焦点留在目标应用；点击即粘、粘完出队。
- 顺序可调：拖动实时重排，右上角 ↑↓ 进入排序模式（上移 / 下移 / 移出），右键菜单同款。
- 窗口高度跟着行数走，超过 7 行滚动；空态只显示一行提示。
- 粘贴失败按原下标还原；目标应用取自「最后一次真正激活的非自身 App」。

## 17. Linux 式双击复制（已实现）

- 单击卡片：只选中（悬停本来就会选中），不再直接粘贴。
- 双击内容卡片：复制到剪贴板，面板保持打开并提示「已复制」，可以接着双击下一张。
- 双击动作卡片：执行（动作没有正文，复制没有意义）。
- 鼠标粘贴：悬停卡片时底部浮出「粘贴」胶囊；键盘路径（回车 / ⌘1–9）不变。
- 为什么不给单击加延时：双击窗口跟随系统设置（默认 0.5s），延迟会让每次鼠标粘贴都变慢；改成「单击选中」后两条路径互不冲突。
