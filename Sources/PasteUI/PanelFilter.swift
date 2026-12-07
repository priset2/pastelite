import PasteCore

/// 面板顶部的筛选维度：全部 / 卡片类型 / 动作卡片 / 自建分类
public enum PanelFilter: Hashable {
    case all
    case kind(ClipKind)
    case actions
    case stack
    case snippets
    case custom(String)
}
