# PasteLite

[![CI](https://github.com/priset2/pastelite/actions/workflows/ci.yml/badge.svg)](https://github.com/priset2/pastelite/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/priset2/pastelite)](https://github.com/priset2/pastelite/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/priset2/pastelite/total)](https://github.com/priset2/pastelite/releases)

面向 macOS 的轻量剪贴板历史工具。原生 Swift / SwiftUI，无第三方依赖，安装包约 4 MB。

> 交互形态是一条底部横向卡片流：**剪贴板内容、系统配置、执行状态都是同一种卡片**，粘贴一张卡片等于执行它（例如粘贴「音量 40%」= 把音量调到 40%）。

要求 macOS 14（Sonoma）或更高版本，Apple Silicon 与 Intel 均可。构建只需 Command Line Tools（无需 Xcode）。

## 下载安装

### 从 Release 下载

1. 打开 [Releases](https://github.com/priset2/pastelite/releases/latest)，下载 `PasteLite-<版本号>-macOS-universal.zip`（Apple Silicon 与 Intel 通用）。
2. 校验（可选）：把同一页的 `SHA256SUMS` 和 zip 放在同一目录，执行 `shasum -a 256 -c SHA256SUMS`，看到 `OK` 即可。
3. 解压，把 `PasteLite.app` 拖进「应用程序」。
4. 首次打开会被系统拦截（原因见[签名与 Gatekeeper](#签名与-gatekeeper)）：到「系统设置 → 隐私与安全性」底部点「仍要打开」；或者在终端执行：

   ```bash
   xattr -dr com.apple.quarantine /Applications/PasteLite.app
   ```

5. 第一次往别的应用里粘贴时，在「系统设置 → 隐私与安全性 → 辅助功能」里允许 PasteLite。

### 签名与 Gatekeeper

Release 里的 App 是 **ad-hoc 签名**的：没有 Apple Developer ID，也没有经过公证。所以首次打开要手动放行；请只从本仓库的 Release 下载，并用 `SHA256SUMS` 校验。

自己构建的版本同样是 ad-hoc 签名，而且每次重新构建签名都会变，「辅助功能」要重新授权一次。想免掉这一步：在「钥匙串访问 → 证书助理 → 创建证书」里建一个自签名的**代码签名**证书，名字设为 `PasteLite Dev`，`scripts/build-app.sh` 检测到它会优先用它签名（也可以用 `PASTELITE_SIGN_IDENTITY` 指定别的名字）。

### 从源码构建

```bash
git clone https://github.com/priset2/pastelite.git
cd pastelite
scripts/build-app.sh --run   # 产出 build/PasteLite.app 并启动
```

要 Apple Silicon + Intel 的通用二进制：

```bash
PASTELITE_ARCHS="arm64 x86_64" scripts/build-app.sh
```

> 重新构建之前先从菜单栏退出正在运行的 PasteLite：直接覆盖 `build/PasteLite.app` 会动到正在运行的程序。

## 快速上手

PasteLite 是菜单栏应用（没有 Dock 图标）。启动后：

1. 复制任何内容，按 `⇧⌘V` 呼出底部卡片流，选中一张按 `回车` 粘贴。
2. 首次使用需要授权：**辅助功能**（往别的应用里粘贴）；执行「清空废纸篓」「锁屏」这类系统卡片时，系统会再问一次**自动化**；切换蓝牙时问**蓝牙**。呼出面板用的热键不需要「输入监控」，二维码识别只作用于已经复制的图片，不需要「屏幕录制」。
3. 菜单栏图标可以呼出面板、暂停记录、清空历史；主界面里有统计和设置的入口。

## 快捷键

| 位置 | 按键 | 作用 |
| --- | --- | --- |
| 全局 | `⇧⌘V` | 呼出 / 收起面板（设置里可改） |
| 全局 | `⇧⌘C` | 粘贴队列浮窗 |
| 全局 | `⌥⌘A` | AI 对话（设置里可改） |
| 面板 | `←` `→`（或 `↑` `↓`） | 移动选中 |
| 面板 | `回车` | 粘贴选中的卡片 |
| 面板 | `⌥↩` | 以纯文本粘贴 |
| 面板 | `⌘1–9` | 直接粘贴第 N 张卡片 |
| 面板 | `空格` | 预览 |
| 面板 | `⌘⌫` | 删除（删多选的卡片要按两次确认） |
| 面板 | `Esc` | 关闭预览或面板 |
| 面板 | `⌘A` | 标记当前筛选下的全部内容卡片 |
| 面板 | `⌘` 点选 | 多选；多选后 `⌘C` 合并复制 |
| 面板 | `⇧⌘1–9` | 把选中的卡片归入第 N 个板块 |
| 面板 | `⌘S` / `⌘⇧S` | 把选中的卡片加入 / 移出粘贴队列 |
| 面板 | `⌘↩` / `⌘Z` | 粘贴队列里的下一张 / 撤销上一张 |
| 粘贴队列 | `↑` `↓` 或拖动 | 调整队列顺序 |

## 特性

- **底部卡片流面板**：⇧⌘V 呼出，横向浏览剪贴板历史，`回车` 粘贴，`⌥↩` 纯文本粘贴，`空格` 预览，`⌘⌫` 删除，`Esc` 关闭；**单击选中、双击复制**（Linux 式），鼠标粘贴用悬停浮出的「粘贴」胶囊。手快的人可以在设置里打开「单击卡片直接粘贴」。
- **搜索**：自由文本 + `kind:` / `app:` / `before:` / `after:` / `pinned:` / `snippet:` 操作符，例：`kind:image app:豆包 before:2026-12-01 发票`；空格分开的多个词都要命中（`发票 2026` 能搜到「2026年发票」），引号里的词组按整体匹配；图片 OCR 文字也会被索引。
- **一切皆卡片**：可执行的操作（如调节音量）和剪贴板内容一样是卡片——搜索到动作卡，调整参数，回车即"粘贴=执行"。执行过的实例可保存、再次执行。
- **Liquid Glass + 纸片质感**：面板用系统原生玻璃（旧系统回退材质），卡片本身是一张有厚度的纸——按类型分纸色、纸纹与点格，底部压着一叠纸，便签顶边贴着一条撕口胶带。
- **主界面 + 设置**：状态、统计、最近记录、模块、权限一览；通用 / 快捷键 / 规则 / 隐私 / 同步 / 模块 / AI / 关于。
- **丰富类型**：文本、链接、富文本（保留 RTF/HTML 格式）、颜色、PNG/JPEG/GIF/HEIC 等图片、PDF、多文件 / 文件夹，粘贴时原样还原。
- **链接预览**：链接卡用系统 LinkPresentation 抓网页标题、图标与题图；正文里的链接会在预览里列成域名胶囊，一键提取成独立链接卡。
- **链接列表自动拆分**：一次复制多条链接（换行、逗号、竖线分隔）会直接生成多张链接卡，保持原顺序。
- **预览与编辑**：图片走系统 Quick Look 预览，支持旋转、翻转、裁剪、标注（画笔 / 箭头 / 矩形）、调整大小、Vision OCR 提取文字（自动识别语种；可复制或存成卡片）、识别截图里的二维码（结果是链接可以直接打开）；文本 / 链接可直接改正文写回历史。
- **粘贴为文件**：图片、文本卡片右键或预览里选「粘贴为文件」，访达、邮件、聊天软件收到的就是一个 `PasteLite-时间戳.png` / `.txt` 文件，而不是一段内容。
- **二维码**：文本、链接卡片一键生成二维码，手机扫码带走；可复制图片、存成 PNG。
- **iCloud 同步**：多台 Mac 登录同一 Apple 账户即自动合并历史（文本、富文本、颜色、≤ 2 MB 图片、≤ 5 MB PDF）；删除会同步传播（删除记录只存指纹的哈希，90 天后自动清理）。
- **跨设备**：兼容系统通用剪贴板；iPhone「快捷指令」把文本「存储文件」到 iCloud 云盘 `PasteLite/inbox`，一分钟后自动进入 Mac 历史。
- **板块**：顶部胶囊条按卡片类型自动分组，也可 `＋` 建自定义板块并用 `⇧⌘1–9`、右键菜单归入；加入板块的卡片会自动置顶，不会被历史限额淘汰。
- **粘贴队列**：⇧⌘C 打开独立小浮窗（不抢焦点），点哪张就粘哪张、粘完出队；支持全部粘贴、撤销上一张、拖动或 ↑↓ 调整顺序，⌘S / ⌘⇧S 加入 / 移出，重启后队列还在。设置里可开启「复制后自动入队」。
- **自动化规则**：按应用定向处理——从豆包复制的内容自动归入「豆包」板块，粘到 iTerm / 终端时自动转成纯文本（去掉网页样式）。规则可以是「对所有应用生效」，也可以加一层内容匹配（正则）：所有应用 + `^\d{6}$` + 不记录 = 验证码永远不进历史。动作有归入板块、转纯文本、去首尾空白、标记为 Secret、不记录。规则在设置 → 规则里管理，可开关、可编辑、可加自定义规则。
- **系统调控卡片**：深色模式、桌面图标、程序坞、夜览、音量、静音、麦克风、亮度、保持唤醒、屏保、锁屏、睡眠、清空废纸篓、推出磁盘、蓝牙、系统设置面板——每项都是卡片，也能"粘贴=执行"。
- **AI 对话**：⌥⌘A 或面板里的 AI 胶囊；支持 OpenAI / DeepSeek / Moonshot / 智谱 / Ollama / 自定义，Key 存钥匙串；任意卡片右键即可让 AI 解释、翻译、总结、润色。
- **文字工具**：预览里一键调用系统翻译（macOS 15+，语言包由系统管理）或 AI 优化；右键「转换并粘贴」有 19 种变换，按清理 / 大小写 / 标记 / 编码 / 日期分组——去 HTML、去不可见字符、驼峰与下划线、Markdown、JSON 格式化 / 压缩 / 字符串转义、URL 与 Base64 编解码、时间戳转日期；JSON 格式化保留字段原有顺序和数字写法。⌥↩ 强制纯文本。
- **片段**：任意文本卡右键「存为片段」，粘贴时展开变量——`{date}` `{date+7}` `{date-3}`、`{time}`、`{datetime}`、`{year}` `{month}` `{day}` `{hour}` `{minute}` `{second}`、`{weekday}`、`{clipboard}`、`{uuid}`；日期类还能带格式，如 `{date:MM/dd}`、`{date+7:yyyy年M月d日}`。顶部「片段」胶囊单独筛选。
- **Secret 卡片**：右键标记后卡片正文遮罩，复制 / 粘贴 / 从粘贴队列粘出前要求 Touch ID 或登录密码；文本、富文本、链接、OCR 正文用 AES-GCM 加密落盘，密钥在登录钥匙串（取不到时绝不覆盖旧密钥），且不参与 iCloud 同步、不进搜索、对 AI Agent / MCP 完全不可见（图片附件暂未加密）。也可以用规则自动标记，比如「终端里复制的内容 → 标记为 Secret」。
- **备份**：设置 → 通用可导出 / 导入 zip（历史、板块、规则、图片与 PDF），用于换机或本地备份。Secret 卡片默认不放进备份；需要的话导出时设一个口令加密，导入时用同一个口令解开。
- **暂停记录**：菜单栏图标、主界面开关、设置、快捷指令、`pastelite://recording?paused=1` 或 Agent 接口都能一键暂停——复制密码、填验证码的时候不会进历史。暂停期间菜单栏图标会变成带暂停标记的样式；重启后自动恢复记录。
- **保留时长**：除了条数上限，还可以按天保留（7 / 30 / 90 / 180 / 365 天），过期的卡片自动清理；置顶的和放进板块的卡片不受影响。
- **多选与批量操作**：`⌘A` 标记当前筛选下的全部内容卡片，`⌘ 点选` 多选；多选后 `⌘C` 合并复制、一次全部加入粘贴队列、右键删除已选（`⌘⌫` 需要按两次确认）。
- **场景卡片**：会议模式、专注模式、演示模式一张卡按顺序执行多个系统动作。
- **快捷指令**：内置 App Intents，可在「快捷指令」/ Siri 中打开面板、搜索、存入文字、粘贴最新卡片。
- **统计**：独立统计面板（`pastelite://stats` 或主界面「统计」）——累计/今日/近 7 天、14 天柱状图、类型分布、活跃时段、来源应用与常用动作排行；首页也有一条时间线缩略图。
- **多屏**：设置里可选面板与窗口出现在哪块屏幕，默认跟随鼠标。
- **隐私**：忽略密码管理器标记的 concealed / transient 类型，可排除指定应用。

## 安全与隐私

PasteLite 默认只在本地工作：没有统计、上报，也没有第三方依赖。

- **数据存放**：历史、图片、板块、规则都在 `~/Library/Application Support/PasteLite/`。
- **iCloud 同步**：检测到 iCloud 云盘时**默认开启**，历史（不含 Secret）会经 iCloud 云盘在登录同一 Apple 账户的 Mac 之间合并；不想用就在设置 → 同步里关闭。同步快照是明文，端到端加密还在[路线图](docs/ROADMAP.md)里。
- **AI**：只有你主动发起对话、或对卡片使用 AI 功能时，卡片内容才会发给你配置的模型服务商；API Key 存在钥匙串。
- **链接预览**：链接卡片会用系统 LinkPresentation 向该链接的站点抓取标题、图标与题图——也就是会访问你复制过的网址。
- **Secret 卡片**：文字字段用 AES-GCM 加密落盘，密钥在登录钥匙串；复制 / 粘贴前要 Touch ID 或登录密码；不参与同步、不进搜索、默认不进备份，对 Agent 接口和 MCP 完全不可见。
- **Agent 接口**：默认关闭。开启后只监听 `127.0.0.1`，需要 Bearer token；任何拿到 token 的本机进程都能读写你非 Secret 的历史，不用的时候在设置里关掉。
- **系统权限**：只会在用到时请求——辅助功能（粘贴）、自动化（系统卡片）、蓝牙（蓝牙卡片）。

## AI Agent 接口

PasteLite 可以被本机 AI agent 直接调用：本地 HTTP + Bearer token，默认 `127.0.0.1:47820`，只监听回环。

- 开启：设置 → 模块 → Agent 接口（token 存在 `~/Library/Application Support/PasteLite/agent-token.txt`，权限 600）
- 文档：[docs/AGENT-API.md](docs/AGENT-API.md)
- 命令行：`./scripts/pastelite-agent health`、`clips --limit 5`、`clips --q "发票 2026"`、`add "文字"`、`run system.volume '{"value":40}'`、`recording pause`

```bash
TOKEN=$(cat ~/Library/Application\ Support/PasteLite/agent-token.txt)
curl -s localhost:47820/v1/health -H "Authorization: Bearer $TOKEN"
```

## MCP server

`pastelite-mcp` 把同一套接口封装成标准 MCP server（stdio），可以直接挂到 Claude Desktop、Cursor 等客户端。它不在 Release 的 zip 里，需要自己构建：

```bash
swift build -c release --product pastelite-mcp
```

```json
{
  "mcpServers": {
    "pastelite": {
      "command": "/path/to/pastelite/.build/release/pastelite-mcp",
      "env": { "PASTELITE_PORT": "47820" }
    }
  }
}
```

13 个工具（列卡片、读卡片、写剪贴板、粘贴、执行系统动作、分类、统计、暂停 / 恢复记录）+ 2 类资源。详见 [docs/MCP.md](docs/MCP.md)。

## URL scheme

`pastelite://` 开头的地址可以用在「快捷指令」、脚本或 Alfred / Raycast 里：

| 地址 | 作用 |
| --- | --- |
| `pastelite://panel` | 呼出面板 |
| `pastelite://filter?kind=image` | 呼出面板并筛选：`kind` 取值同搜索里的 `kind:`，也可以用 `actions`、`stack` 或 `id=<板块ID>` |
| `pastelite://assign?index=1` | 把面板里选中的卡片归入第 N 个板块 |
| `pastelite://stack` · `pastelite://stats` · `pastelite://settings?tab=ai` | 粘贴队列 / 统计 / 设置 |
| `pastelite://ai` | AI 对话 |
| `pastelite://recording?paused=1` | 暂停记录；`paused=0` 恢复，不带参数则切换 |

## 构建、测试与发布

只需 Command Line Tools（无需 Xcode）：

```bash
scripts/build-app.sh        # 产物 build/PasteLite.app
scripts/test.sh             # 运行测试（swift-testing）
```

发布由 GitHub Actions 完成，不需要开发者证书，也不需要配置 Secret：

- **CI**（[ci.yml](.github/workflows/ci.yml)）：推送到 `main` 或提交 PR 时，在 Apple Silicon（macOS 26、macOS 15）与 Intel（macOS 26）三种环境里构建、跑测试、打包 `.app`。
- **Release**（[release.yml](.github/workflows/release.yml)）：推送 `v<版本号>` 标签时，先校验标签、`Resources/Info.plist` 的版本号和 [CHANGELOG.md](CHANGELOG.md) 的小节三者一致，再跑测试、构建通用二进制、打包成 zip 连同 `SHA256SUMS` 发布到 [Releases](https://github.com/priset2/pastelite/releases)。

发一版的步骤：

1. 在 [CHANGELOG.md](CHANGELOG.md) 里把「未发布」小节改成这一版的版本号和日期。
2. 把 `Resources/Info.plist` 的 `CFBundleShortVersionString` 改成同一个版本号，提交。
3. `git tag v0.3.0 && git push origin v0.3.0`。
4. 到 [Actions](https://github.com/priset2/pastelite/actions) 等 Release 工作流跑完。带 `-` 后缀的标签（如 `v0.3.0-beta.1`）会发布成预发布版。

## 目录

```
Sources/PasteCore     领域模型（纯 Swift）
Sources/PasteInfra    AppKit / Carbon / 持久化 / 动作模块
Sources/PasteUI       SwiftUI 界面
Sources/PasteLite     应用入口与依赖组装
Sources/PasteMCPKit   MCP server 逻辑（一行进、一行出）
Sources/PasteLiteMCP  pastelite-mcp 可执行入口
Tests/                swift-testing 测试（Core / Infra / UI / MCP）
docs/                 PLAN · ARCHITECTURE · AGENT-API · MCP · ROADMAP
scripts/              build-app.sh · test.sh · pastelite-agent · gen-icon.swift
.github/workflows/    CI 与 Release
CHANGELOG.md          更新日志（Release 说明的来源）
```

详见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) 与 [docs/ROADMAP.md](docs/ROADMAP.md)。

## 常见问题

**提示「无法打开」或「已损坏，无法打开」？**
这是 Gatekeeper 拦截未签名应用，不是文件坏了。按[签名与 Gatekeeper](#签名与-gatekeeper)放行，或执行 `xattr -dr com.apple.quarantine /Applications/PasteLite.app`。

**重新构建后又要点一遍「辅助功能」？**
ad-hoc 签名每次构建都会变，系统的授权记录跟着失效。建一个名为 `PasteLite Dev` 的自签名代码签名证书即可，做法见上文。

**密码、验证码不想被记录？**
复制之前先暂停记录（菜单栏，或 `pastelite://recording?paused=1`）；一劳永逸的办法是加规则，例如「所有应用 + `^\d{6}$` → 不记录」，或者「终端 → 标记为 Secret」。密码管理器标记为 concealed 的内容默认就不会记录。

**数据在哪，怎么彻底删除？**
`~/Library/Application Support/PasteLite/`（历史、图片、设置数据）、`~/Library/Preferences/com.pastelite.app.plist`、iCloud 云盘里的 `PasteLite` 文件夹（开了同步才有），以及钥匙串里 PasteLite 的条目（Secret 密钥与 AI Key）。

**Intel Mac 能用吗？**
能。Release 是通用二进制；系统要求是 macOS 14 或更高版本。

## 已知限制

- Secret 卡片只加密文字字段，图片 / PDF 附件本身在磁盘上仍是明文（界面上是遮罩的）。
- iCloud 同步的快照没有端到端加密。
- 发布包是 ad-hoc 签名、未公证，首次打开要手动放行。
- 历史存在 JSON 文件里；数据量到几千条之前够用，SQLite + 全文检索在[路线图](docs/ROADMAP.md)里。

其余计划见 [docs/ROADMAP.md](docs/ROADMAP.md)，每个版本的变化见 [CHANGELOG.md](CHANGELOG.md)。

## Windows 版本

同一仓库的 [`PasteLite-Windows/`](PasteLite-Windows/) 是 Windows 实现：纯 C# + Win32 API，界面用 Avalonia/Skia 渲染，与这里的 Swift 版共享同一套产品概念（卡片流、板块、队列、动作卡），代码互不依赖。

- 构建：`dotnet build PasteLite-Windows/src/PasteLite.App/PasteLite.App.csproj`（需要 .NET SDK 8）
- 测试：`dotnet test PasteLite-Windows/tests/PasteLite.Core.Tests/PasteLite.Core.Tests.csproj`
- 下载：[Releases · windows-v0.1.0](https://github.com/priset2/pastelite/releases/tag/windows-v0.1.0)（自包含包 + 依赖运行时包 + SHA256）
- 打包：`pwsh PasteLite-Windows/scripts/publish-win.ps1`
- 安全与隐私边界：[PasteLite-Windows/docs/SECURITY.md](PasteLite-Windows/docs/SECURITY.md)

Windows 版目前是 0.1.0，尚未在真机上做完整的键鼠验证，欢迎按 [验证清单](PasteLite-Windows/docs/PLAN.md) 反馈问题。
