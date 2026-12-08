import AppKit
import Foundation
import PasteCore

/// 存储与磁盘：清空废纸篓、推出所有磁盘
public final class StorageModule: ActionModule, @unchecked Sendable {
    public static let emptyTrashID = "system.emptyTrash"
    public static let ejectDisksID = "system.ejectDisks"

    public let moduleID = "storage"
    public let displayName = "存储与磁盘"

    public init() {}

    public var definitions: [ActionDefinition] {
        [
            // 标题里写明「系统」：PasteLite 自己也有废纸篓（面板里删掉的卡片），搜「废纸篓」时两张卡不能混
            ActionDefinition(
                id: Self.emptyTrashID, title: "清空系统废纸篓",
                keywords: ["清空系统废纸篓", "系统废纸篓", "废纸篓", "trash", "empty trash", "清理"],
                symbol: "trash", category: "存储",
                isDestructive: true,
                hint: "不可撤销。在面板中需再次回车确认"
            ),
            ActionDefinition(
                id: Self.ejectDisksID, title: "推出所有磁盘",
                keywords: ["推出磁盘", "弹出", "eject", "disk", "移动硬盘", "U盘"],
                symbol: "eject", category: "存储"
            ),
        ]
    }

    public func execute(_ instance: ActionInstance) throws {
        switch instance.definitionID {
        case Self.emptyTrashID:
            do {
                try CommandRunner.appleScript("tell application \"Finder\" to empty trash", timeout: 60)
            } catch {
                throw ActionError.unsupported("无法清空废纸篓。请在「系统设置 → 隐私与安全性 → 自动化」中允许 PasteLite 控制「访达」。")
            }

        case Self.ejectDisksID:
            do {
                try CommandRunner.appleScript("tell application \"Finder\" to eject (every disk whose ejectable is true)", timeout: 30)
            } catch {
                throw ActionError.unsupported("无法推出磁盘。请在「系统设置 → 隐私与安全性 → 自动化」中允许 PasteLite 控制「访达」。")
            }

        default:
            throw ActionError.unknown(instance.definitionID)
        }
    }
}
