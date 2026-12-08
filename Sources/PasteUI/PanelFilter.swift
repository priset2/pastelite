import PasteCore

/// 面板顶部的筛选维度：全部 / 卡片类型 / 动作卡片 / 自建分类
public enum PanelFilter: Hashable {
    case all
    case kind(ClipKind)
    case actions
    case stack
    case snippets
    case custom(String)
    /// 废纸篓：删掉的卡片在这里保留 30 天
    case trash
    /// 常用：按粘贴次数从多到少
    case frequentlyUsed
}
