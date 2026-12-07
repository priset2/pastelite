# PasteLite

面向 macOS 的轻量剪贴板历史工具。原生 Swift / SwiftUI，无第三方依赖，安装包约 4 MB。

> 形态参考 [Paste](https://pasteapp.io) 的底部卡片流：**剪贴板内容、系统配置、执行状态都是同一种卡片**，粘贴一张卡片等于执行它（例如粘贴「音量 40%」= 把音量调到 40%）。

**现状**：v0.2 开发中，功能已可日常使用。构建只需 Command Line Tools（macOS 14+，Swift 5.9+ 工具链）。

## 特性

- **底部卡片流面板**：⇧⌘V 呼出，横向浏览剪贴板历史，`回车` 粘贴，`空格` 预览，`⌘⌫` 删除，`Esc` 关闭；**单击选中、双击复制**（Linux 式），鼠标粘贴用悬停浮出的「粘贴」胶囊。
- **搜索**：自由文本 + `kind:` / `app:` / `before:` / `after:` / `pinned:` / `snippet:` 操作符，例：`kind:image app:豆包 before:2026-12-01 发票`；图片 OCR 文字也会被索引。
- **一切皆卡片**：可执行的操作（如调节音量）和剪贴板内容一样是卡片——搜索到动作卡，调整参数，回车即"粘贴=执行"。执行过的实例可保存、再次执行。
- **Liquid Glass + 纸片质感**：面板用系统原生玻璃（旧系统回退材质），卡片本身是一张有厚度的纸——按类型分纸色、纸纹与点格，底部压着一叠纸，便签顶边贴着一条撕口胶带。
- **主界面 + 设置**：状态、统计、最近记录、模块、权限一览；通用 / 快捷键 / 规则 / 隐私 / 同步 / 模块 / AI / 关于。
- **丰富类型**：文本、链接、富文本（保留 RTF/HTML 格式）、颜色、PNG/JPEG/GIF/HEIC 等图片、PDF、多文件 / 文件夹，粘贴时原样还原。
- **链接预览**：链接卡用系统 LinkPresentation 抓网页标题、图标与题图；正文里的链接会在预览里列成域名胶囊，一键提取成独立链接卡。
- **链接列表自动拆分**：一次复制多条链接（换行、逗号、竖线分隔）会直接生成多张链接卡，保持原顺序。
- **预览与编辑**：图片走系统 Quick Look 预览，支持旋转、翻转、裁剪、标注（画笔 / 箭头 / 矩形）、调整大小、Vision OCR 提取文字（可复制或存成文本卡）；文本 / 链接可直接改正文写回历史。
- **iCloud 同步**：多台 Mac 登录同一 Apple 账户即自动合并历史（文本、富文本、颜色、≤ 2 MB 图片）；删除会同步传播。
- **跨设备**：兼容系统通用剪贴板；iPhone「快捷指令」把文本「存储文件」到 iCloud 云盘 `PasteLite/inbox`，一分钟后自动进入 Mac 历史。
- **板块**：顶部胶囊条按卡片类型自动分组，也可 `＋` 建自定义板块并用 `⇧⌘1–9`、右键菜单归入；加入板块的卡片会自动置顶，不会被历史限额淘汰。
- **粘贴队列**：⇧⌘C 打开独立小浮窗（不抢焦点），点哪张就粘哪张、粘完出队；支持全部粘贴、撤销上一张、拖动或 ↑↓ 调整顺序，⌘S / ⌘⇧S 加入 / 移出，重启后队列还在。设置里可开启「复制后自动入队」。
- **自动化规则**：按应用定向处理——从豆包复制的内容自动归入「豆包」板块，粘到 iTerm / 终端时自动转成纯文本（去掉网页样式）。规则在设置 → 规则里管理，可开关、可编辑、可加自定义规则。
- **系统调控卡片**：深色模式、桌面图标、程序坞、夜览、音量、静音、麦克风、亮度、保持唤醒、屏保、锁屏、睡眠、清空废纸篓、推出磁盘、蓝牙、系统设置面板——每项都是卡片，也能"粘贴=执行"。
- **AI 对话**：⌥⌘A 或面板里的 AI 胶囊；支持 OpenAI / DeepSeek / Moonshot / 智谱 / Ollama / 自定义，Key 存钥匙串；任意卡片右键即可让 AI 解释、翻译、总结、润色。
- **文字工具**：预览里一键调用系统翻译（macOS 15+，语言包由系统管理）或 AI 优化；右键「转换并粘贴」支持去 HTML、合并空白、大小写、Markdown 引用 / 代码块、JSON 格式化 / 压缩、URL 解码；⌥↩ 强制纯文本。
- **片段**：任意文本卡右键「存为片段」，粘贴时展开 `{date}`、`{time}`、`{datetime}`、`{clipboard}`、`{uuid}`；顶部「片段」胶囊单独筛选。
- **Secret 卡片**：右键标记后卡片正文遮罩，复制 / 粘贴前要求 Touch ID 或登录密码；文本、富文本、链接、OCR 正文用 AES-GCM 加密落盘，密钥在登录钥匙串，且不参与 iCloud 同步（图片附件暂未加密）。
- **备份**：设置 → 通用可导出 / 导入 zip（历史、板块、规则、图片与 PDF），用于换机或本地备份。
- **场景卡片**：会议模式、专注模式、演示模式一张卡按顺序执行多个系统动作。
- **快捷指令**：内置 App Intents，可在「快捷指令」/ Siri 中打开面板、搜索、存入文字、粘贴最新卡片。
- **统计**：独立统计面板（`pastelite://stats` 或主界面「统计」）——累计/今日/近 7 天、14 天柱状图、类型分布、活跃时段、来源应用与常用动作排行；首页也有一条时间线缩略图。
- **多屏**：设置里可选面板与窗口出现在哪块屏幕，默认跟随鼠标。
- **隐私**：忽略密码管理器标记的 concealed / transient 类型，可排除指定应用。

## 构建

只需 Command Line Tools（无需 Xcode）：

```bash
scripts/build-app.sh        # 产物 build/PasteLite.app
scripts/build-app.sh --run  # 构建并启动
scripts/test.sh             # 运行测试（swift-testing）
```

首次粘贴到其它应用需在「系统设置 → 隐私与安全性 → 辅助功能」中允许 PasteLite。

## 安装（本地构建）

```bash
git clone <this-repo> && cd pastelite
scripts/build-app.sh --run      # 产出 build/PasteLite.app 并启动
```

应用是 `LSUIElement`（无 Dock 图标），启动后从菜单栏图标或 `⇧⌘V` 使用。

## 目录

```
Sources/PasteCore   领域模型（纯 Swift）
Sources/PasteInfra  AppKit / Carbon / 持久化 / 动作模块
Sources/PasteUI     SwiftUI 界面
Sources/PasteLite   应用入口与依赖组装
docs/               PLAN · ARCHITECTURE · ROADMAP
```

详见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) 与 [docs/ROADMAP.md](docs/ROADMAP.md)。

## AI Agent 接口

PasteLite 可以被本机 AI agent 直接调用：本地 HTTP + Bearer token，默认 `127.0.0.1:47820`，只监听回环。

- 开启：设置 → 模块 → Agent 接口（token 存在 `~/Library/Application Support/PasteLite/agent-token.txt`，权限 600）
- 文档：`docs/AGENT-API.md`
- 命令行：`./scripts/pastelite-agent health`、`clips --limit 5`、`add "文字"`、`run system.volume '{"value":40}'`

```bash
TOKEN=$(cat ~/Library/Application\ Support/PasteLite/agent-token.txt)
curl -s localhost:47820/v1/health -H "Authorization: Bearer $TOKEN"
```

## MCP server

`pastelite-mcp` 把同一套接口封装成标准 MCP server（stdio），可以直接挂到 Claude Desktop、Cursor 等客户端：

```bash
swift build -c release --product pastelite-mcp
```

```json
{
  "mcpServers": {
    "pastelite": {
      "command": "/你的路径/pastelite/.build/release/pastelite-mcp",
      "env": { "PASTELITE_PORT": "47820" }
    }
  }
}
```

11 个工具（列卡片、读卡片、写剪贴板、粘贴、执行系统动作、分类、统计）+ 2 类资源。详见 [docs/MCP.md](docs/MCP.md)。
