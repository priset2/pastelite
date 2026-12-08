# 路线图

| 阶段 | 目标 | 状态 |
|---|---|---|
| P1 | 基础剪贴板历史 + 动作卡模块化：监听、面板卡片流、搜索、键盘导航、粘贴、热键、设置、主界面、Liquid Glass、JSON 持久化 | ✅ 已完成（v0.1.0） |
| P2 | 体验打磨：置顶区、纯文本粘贴 ⇧⌘V、富文本（RTF/HTML）保留、颜色 / PDF / 多种位图支持、预览增强（代码高亮、PDF 原文预览）、拖拽导出图片 | 🟡 进行中（富文本、颜色、PDF、预览已完成） |
| P3 | 片段与板块：自定义板块（加入即置顶）、文本片段与变量、按应用过滤、快捷键自定义 | ✅ 已完成（v0.2） |
| P4 | 存储/检索升级：图片 OCR 索引、搜索操作符（类型 / 应用 / 日期 / 置顶 / 片段）、SQLite + FTS5 | 🟡 进行中（OCR、操作符已完成；SQLite 待做） |
| P5 | 同步与安全：iCloud 云盘同步（多设备快照合并 + 墓碑）、iPhone 快捷指令 inbox 推送、通用剪贴板兼容；Secret 卡片 + Touch ID、备份导入导出、App Intents | 🟡 进行中（同步 / inbox / Secret / 备份 / Intents 已完成；全量加密待做） |
| P6 | 场景与跨平台：会议 / 专注 / 演示场景卡、自定义组合、iOS 伴侣 App / 分享扩展、Windows 迁移 | 🟡 场景卡已完成；Windows 设计稿见 [WINDOWS.md](WINDOWS.md)；iOS 规划 |
| P7 | 加固与补全：退出守卫（挡住注销 / 重启）、PDF 启动被误删、备份与墓碑里的 Secret 明文、Agent 接口泄漏 Secret 与失效路由、重新复制丢标记、保持唤醒时长、去重与统计的 O(n²) / 重复计算、命令管道阻塞、钥匙串密钥被覆盖；新增暂停记录、保留时长、粘贴为文件、二维码、批量删除、规则（不记录 / Secret / 内容匹配 / 所有应用）、片段变量与文本变换扩展、多词搜索、单击粘贴 | ✅ 已完成 |
| P8 | 发布与分发：GitHub Actions（Apple Silicon + Intel 上构建、测试、打包）、推送 `v*` 标签自动发布通用二进制到 Releases、`SHA256SUMS`、更新日志驱动 Release 说明 | ✅ 已完成（v0.2.0） |
| P9 | 竞品对标：拼音 / 容错 / 相关度搜索与命中高亮、废纸篓与撤销删除、「常用」排序、15 种新变换、片段填空与 `{cursor}`、智能识别、屏幕共享隐私、不记录下一次复制、悬浮置顶卡片；响应速度：剪贴板 0.1 秒轮询 + 读不出来重试 + 分步写入补全、图片 / PDF 后台转码、面板窗口级淡入 + 启动预热、卡片贴图化 | ✅ 已发布（v0.3.0） |

## 待做（需要先定设计）

| 事项 | 为什么还没做 |
|---|---|
| Developer ID 签名与公证 | 需要付费的 Apple 开发者账号。有了之后发布包不再被 Gatekeeper 拦，`release.yml` 里换成相应签名身份即可 |
| Secret 的图片 / PDF 附件加密 | 现在只加密卡片的文字字段，附件文件本身在磁盘上是明文（界面是遮罩的）。要做完整得加密附件目录，并同步改 `ImageStore`、预览、粘贴三处 |
| iCloud 端到端加密同步 | iCloud 云盘目录里的快照是明文。需要先定密钥怎么在设备间交换（口令？钥匙串同步？）以及丢钥匙时的恢复策略 |
| 自定义场景（勾选动作 + 一键还原） | 需要每个动作都能读回原状态，目前只有一部分动作能读 |
| 从面板拖出卡片到访达 | 「粘贴为文件」已覆盖最常见的路径；拖拽导出要再接一套拖放会话 |
| 预览里的代码语法高亮 | 需要引入或自写高亮方案；与「无第三方依赖」的目标要权衡 |
| Agent 触发破坏性动作时在应用内弹确认 | 现在靠 `confirm: true` 两步确认；应用内确认要设计成超时即取消的非阻塞流程 |
| SQLite + 全文检索 | 数据量到几千条之前，现有的过滤 + 搜索词法足够快 |
| Windows 版 | 设计已经定了方向（[WINDOWS.md](WINDOWS.md)），动工前要先跑完里面的一次性验证：PasteCore 能不能在 Windows 上编译并通过测试，决定核心是「共享」还是「重写」 |

## 竞品对标（2026-12 调研）

调研看了这些产品，只读官方页面、文档和商店说明：

- Mac：Paste、PasteNow、Copy 'Em、PastePal、CleanClip、SuperClipboard、Klip、iPaste、iCopy
- 启动器与文本扩展：Raycast、Alfred 6、PopClip、LaunchBar、Keyboard Maestro、espanso、TextExpander
- Windows / Linux：Ditto、CopyQ、PowerToys、ClipClip
- 跨平台与跨设备：快贴、CrossPaste、LocalSend、KDE Connect、Snipaste / PixPin
- 系统级：Win+V、Android / HyperOS / HarmonyOS 的剪贴板

**已经是独有、没找到同类产品的**：Agent 接口（本地 HTTP）+ MCP + 命令行这一整层、规则驱动的自动归板、单张卡片加密 + Touch ID、在面板里直接做文本变换。Paste 从 2025 年起也内置了 MCP server，这一项不再独有。

**这一轮借来的**：

| 功能 | 参照 | 出处里提到的痛点 |
|---|---|---|
| 拼音、容错、相关度排序、命中高亮 | Paste 的 Power Search；Klip、Octoclip、Kopit、FastClip 的拼音搜索 | 拼音搜索在 Mac 剪贴板工具里仍然少见 |
| 废纸篓 + 撤销删除 | Paste 建议板第 5 名（78 票）；ClipBox 的 30 天回收站 | 误删是用户提得最多的请求之一 |
| 「常用」按粘贴次数排序 | Copy 'Em | — |
| 片段填空 `{ask:…}`、`{cursor}` | Raycast、Alfred、LaunchBar、Keyboard Maestro、espanso、TextExpander | 文本扩展工具的标配 |
| 净化链接 | Paste 建议板（15 票） | — |
| 更多文本变换（34 种） | PastePal（75+）、Keyboard Maestro（约 40） | 数量上还有差距 |
| 屏幕共享时隐藏窗口 | Paste（2025-10）、CopyQ | — |
| 粘贴后面板保持打开 | Paste 建议板第 6 名（72 票） | — |
| 智能识别（验证码 / 快递 / 电话 / 邮箱） | ClipBox、Cutling；HyperOS、OpenHarmony 的系统级识别 | — |
| 悬浮置顶卡片 | Snipaste / PixPin 的贴图、Raycast Notes | 现在只做了文字和图片；贴图的缩放、旋转、透明度、贴边收起还没做 |

## 下一批候选（按建议顺序）

1. **局域网直连、端到端加密的同步 + 配对码**。CrossPaste、Ditto 的好友、KDE Connect、LocalSend 都是这个路子；它也是没有共同云盘时 Mac ↔ Windows 同步的唯一办法。iCloud 快照目前是明文。
2. **Windows 版**。见 [WINDOWS.md](WINDOWS.md)。Windows 上已有 Ditto、CopyQ、快贴、CrossPaste，系统自带 Win+V 和 PowerToys 是免费基线；能带过去的差异点是 Agent 接口 / MCP、拼音搜索、规则、片段、面板内变换。
3. **iOS 伴侣 App / 分享扩展**。Paste、PasteNow、Copied 都有。iOS 不允许后台读剪贴板，采集只能靠键盘扩展或分享扩展；Universal Clipboard 只有一个槽位、留存时间不固定。
4. **多组剪贴板（Copy Buffers，Ditto）**、**给单张卡片设全局快捷键**（Ditto / Pastebot / CopyLess）、**Paste-and-Press 与 Split Copy**（CleanClip）、**跟随前台应用**。
5. **连按两次 ⌘C 合并复制**（Alfred / LaunchBar）、**自动遮罩像密码的卡片**（Keyboard Maestro）、**保留应用私有的粘贴板格式**（CleanClip）、**从面板拖出到访达**。
6. **可保存的 AI 提示词动作，每个动作单独选模型**（PowerToys Advanced Paste）；**本地模型服务商**（Ollama / LM Studio）；**把 Apple 基础模型也接成一个服务商**（Paste、Quip 的做法）；**预测「下一张要粘贴的卡片」**（Paste 的 Intelligent Clipboard，要靠屏幕录制权限读当前应用，隐私成本高，要做必须默认关闭）。
7. **英文界面**、**MCP 访问治理**；悬浮置顶卡片还可以补 Snipaste / PixPin 那套贴图操作（滚轮缩放、旋转、透明度、鼠标穿透、贴边收起）。
