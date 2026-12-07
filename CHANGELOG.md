# 更新日志

格式参考 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/)，版本号遵循语义化版本。

发布由 GitHub Actions 完成：推送 `v<版本号>` 标签后，[release.yml](.github/workflows/release.yml) 会把本文件里「## <版本号>」这一节作为 Release 说明。
所以发版前要做两件事：把「未发布」小节改成版本号和日期，并把 [Resources/Info.plist](Resources/Info.plist) 的 `CFBundleShortVersionString` 改成同一个版本号——对不上的话工作流会直接失败。

## 未发布

（开发中的改动先记在这里，发版时改成「## x.y.z - 日期」。）

## 0.2.0 - 2026-12-07

第一个公开发布的版本：在 v0.1 的基础上补齐了检索、安全、自动化和 Agent 接口，并把一轮代码审查里发现的问题全部修掉。

### 新增

- 搜索：自由文本 + `kind:` / `app:` / `before:` / `after:` / `pinned:` / `snippet:` 操作符；空格分开的多个词都要命中，引号里的词组按整体匹配；图片 OCR 出的文字也参与搜索。
- Secret 卡片：右键标记或用规则自动标记，正文遮罩，复制 / 粘贴前要 Touch ID 或登录密码；文本、富文本、链接、OCR 正文用 AES-GCM 加密落盘，密钥放在登录钥匙串；不参与 iCloud 同步、不进搜索、默认不进备份，对 Agent 接口与 MCP 完全不可见。
- 自动化规则：按应用定向，可对所有应用生效，可加一层内容正则（例：`^\d{6}$` + 不记录，验证码永远不进历史）；动作有归入板块、转纯文本、去首尾空白、标记为 Secret、不记录。
- 暂停记录：菜单栏、主界面、设置、快捷指令、`pastelite://recording?paused=1` 与 Agent 接口都能切换，重启后自动恢复。
- 保留时长：在条数上限之外按天保留（7–365 天），置顶与板块内的卡片不受影响。
- 粘贴为文件：图片、文本卡片以文件形式粘贴到访达、邮件、聊天软件。
- 二维码：文本、链接卡片生成二维码；预览里可识别截图中的二维码。
- 片段变量：`{date}` `{time}` `{clipboard}` `{uuid}` 等，日期可带格式与偏移（`{date+7:yyyy年M月d日}`）。
- 文字工具：19 种变换，分清理 / 大小写 / 标记 / 编码 / 日期五组；JSON 格式化保留字段原有顺序和数字写法。
- 粘贴队列、板块、场景卡片、快捷指令（App Intents）、多选批量操作、统计面板、多屏设置。
- 备份：导出 / 导入 zip；Secret 卡片可以设口令加密后一起导出。
- Agent 接口：本地 HTTP（只监听回环 + Bearer token），含剪贴板记录开关；`pastelite-mcp` MCP server（13 个工具）；`scripts/pastelite-agent` 命令行。
- 发布流水线：GitHub Actions 在 Apple Silicon 与 Intel 上构建、测试；推送 `v*` 标签自动把通用二进制发布到 Releases。

### 修复

- Agent 接口的 `/v1/clips/{id}/copy`、`/paste` 与 `/v1/actions/{id}` 被列表路由吞掉，从未生效；接口还会泄漏 Secret 卡片与卡片数量。
- Secret 卡片可以绕过 Touch ID，明文会出现在粘贴队列窗口与首页；备份和删除记录里带有 Secret 明文。
- 重新复制同一内容会丢掉 Secret / 置顶 / 板块标记。
- 退出守卫挡住了注销与重启。
- 历史写入是 O(n²)，几千条时每次写入都卡住主线程；统计在每次渲染时重新计算并读盘。
- 片段里写 `{}` 会崩溃；行首行尾锚定的正则因为多出的换行而失效。
- 命令超时后读取管道的线程不退出；保持唤醒的时长不对。
- 钥匙串读取失败时旧密钥被覆盖。
- 复制 Agent token 时，token 自己进了历史。
- MCP 与命令行的查询参数没有做 URL 编码。
