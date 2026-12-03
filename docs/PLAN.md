# PasteLite 开发计划

> 一款面向 macOS 的轻量剪贴板历史工具。交互形态参考 Paste（底部横向卡片流），
> 技术路线坚持 Swift 原生 + SwiftUI，不依赖 Xcode 工程与第三方库。

## 0. 总体原则

| 原则 | 落地方式 |
|---|---|
| 轻量化 | Swift Package Manager 直接构建，SwiftUI + AppKit，无第三方依赖；release 二进制 < 1 MB |
| 简洁、符合 Apple 设计语言 | 底部浮层面板、材质背景（NSVisualEffectView / `.ultraThinMaterial`）、SF Symbols、系统字体、原生 Settings 窗口 |
| 长周期开发 | Git 管线：每个功能点一次 conventional commit；`docs/ROADMAP.md` 维护阶段规划 |
| 模块可扩展 | 4 个 SPM target 分层（Core / Infra / UI / App），边界处用协议解耦（存储、粘贴执行、热键） |

## 1. 技术决策

- **最低系统**：macOS 14 Sonoma（`NSRunningApplication.activate(from:)`、SwiftUI 新式 `onChange` 等 API 可直接使用）。
- **剪贴板监听**：`Timer` 每 0.4 s 轮询 `NSPasteboard.general.changeCount`。无需事件tap、无需辅助功能权限，开销极小。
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
