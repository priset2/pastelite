import AppKit
import Foundation
import PasteCore

/// 连接：蓝牙开关
public final class ConnectivityModule: ActionModule, ActionStateProviding, @unchecked Sendable {
    public static let bluetoothID = "system.bluetooth"

    public let moduleID = "connectivity"
    public let displayName = "连接"

    public init() {}

    public var definitions: [ActionDefinition] {
        [
            ActionDefinition(
                id: Self.bluetoothID, title: "蓝牙",
                keywords: ["蓝牙", "bluetooth", "bt", "耳机", "无线"],
                symbol: "wave.3.right", category: "连接",
                parameter: .toggle("蓝牙"),
                hint: "首次读取会请求蓝牙权限；切换后需要几秒生效",
                stateNeedsConsent: true
            ),
        ]
    }

    public func execute(_ instance: ActionInstance) throws {
        guard instance.definitionID == Self.bluetoothID,
              let definition = definitions.first(where: { $0.id == instance.definitionID }),
              let parameter = definition.parameter else {
            throw ActionError.unknown(instance.definitionID)
        }
        let on = parameter.normalize(instance.actionValue).boolValue ?? false
        guard PrivateAPI.setBluetoothPower(on) else {
            throw ActionError.unsupported("这台 Mac 不支持通过 PasteLite 控制蓝牙。")
        }
    }

    public func currentValue(for definition: ActionDefinition) async -> ActionValue? {
        guard definition.id == Self.bluetoothID, let power = PrivateAPI.bluetoothPower() else { return nil }
        return .toggle(power)
    }
}
