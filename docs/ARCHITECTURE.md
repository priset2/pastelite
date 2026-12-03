# 架构说明

```
PasteLite/
├── Package.swift                 # SPM 清单：4 个产品 target + 2 个测试 target
├── Sources/
│   ├── PasteCore/                # 领域层：纯 Swift，无 UI / AppKit 依赖
│   │   ├── ClipItem.swift        #   条目模型 + 派生展示文本（headline / body / footer）
│   │   ├── ClipPayload.swift     #   从剪贴板读出的原始载荷
│   │   ├── ClipKindClassifier.swift  # 文本 vs 链接判定
│   │   ├── HistoryPolicy.swift   #   去重、置顶保留、限额淘汰
│   │   ├── RelativeTime.swift    #   相对时间文案
│   │   └── HistoryPersisting.swift   # 持久化协议（扩展点）
│   ├── PasteInfra/               # 基础设施层：AppKit / Carbon / ServiceManagement
│   │   ├── ClipboardReader.swift #   NSPasteboard 读取、敏感类型过滤、类型优先级
│   │   ├── ClipboardWatcher.swift#   轮询 changeCount
│   │   ├── ClipItemFactory.swift #   Payload → ClipItem（含图片落盘、SHA256）
│   │   ├── ImageStore.swift      #   图片目录管理
│   │   ├── JSONHistoryStore.swift#   JSON 原子写入（实现 HistoryPersisting）
│   │   ├── HistoryRepository.swift#  运行时状态：@Published items + 去抖保存
│   │   ├── PasteService.swift   #   写回剪贴板 + CGEvent 模拟 ⌘V（实现 PasteExecuting）
│   │   ├── AppSettings.swift    #   UserDefaults 包装（热键 / 限额 / 开机启动 / 排除应用）
│   │   └── HotkeyManager.swift  #   Carbon 全局热键 + 键位字符转换
│   ├── PasteUI/                  # 界面层：SwiftUI
│   │   ├── PanelController.swift #   NSPanel 生命周期、键盘事件监听、失焦隐藏
│   │   ├── PanelViewModel.swift  #   搜索 / 选择 / 快捷键动作
│   │   ├── PanelView.swift       #   搜索栏 + 横向卡片流 + 空状态 + 底部提示
│   │   ├── ClipCard.swift        #   卡片（类型色头、来源图标、预览、页脚、右键菜单）
│   │   ├── PreviewOverlay.swift  #   预览层
│   │   ├── SettingsView.swift    #   设置窗口（通用 / 快捷键 / 隐私 / 关于）
│   │   ├── SettingsViewModel.swift
│   │   └── Theme/                 #   调色板、来源图标、缩略图加载
│   └── PasteLite/                # 应用层
│       ├── PasteLiteApp.swift    #   @main、Settings 场景
│       ├── AppDelegate.swift     #   状态栏、热键注册、监听启动、事件接线
│       └── AppContainer.swift    #   依赖组装（唯一 new 的地方）
├── Tests/
│   ├── PasteCoreTests/
│   └── PasteInfraTests/
├── Resources/                    # Info.plist、AppIcon.icns
├── scripts/
│   ├── build-app.sh              # swift build → .app bundle → codesign
│   └── gen-icon.swift            # 用 AppKit 绘制图标 → iconset → icns
└── docs/
```

## 依赖方向

```
PasteLite (App) ──▶ PasteUI ──▶ PasteInfra ──▶ PasteCore
      └──────────────────────────┴───────────────┘
```

Core 不知道 AppKit；Infra 不知道 SwiftUI；UI 通过协议/回调和 Infra 交互；App 层只做组装。

## 扩展点

| 未来需求 | 改动位置 |
|---|---|
| SQLite / 全文检索 | 新增 `SQLiteHistoryStore: HistoryPersisting`，`AppContainer` 换一行 |
| 富文本保留 | `ClipItem` 增加原始类型数据字段；`PasteService.write` 回写全部类型 |
| 置顶/分类板块 | `ClipItem.isPinned` 已预留；`HistoryPolicy.trim` 已保护置顶项 |
| 纯文本粘贴 | `PasteService.write(_:plainText:)` 已预留 |
| 多设备同步 | 在 Infra 新增 `SyncService`，监听 `HistoryRepository` 变化 |
| 插件 / 片段库 | UI 新增 `SnippetProvider` 协议，卡片流按 section 合并渲染 |
