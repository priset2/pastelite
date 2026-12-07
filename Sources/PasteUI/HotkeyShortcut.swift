import AppKit
import Carbon
import SwiftUI
import PasteInfra

public extension Hotkey {
    /// SwiftUI 按钮用的快捷键，跟随用户设置的呼出热键（主界面的「打开面板」按钮）。
    ///
    /// 按键不是单个字母或数字（方向键、F 键、⇧ 打出来的符号）时返回 nil，调用方退回默认值——
    /// SwiftUI 的 `KeyboardShortcut` 只认 `KeyEquivalent`，表达不了这些键。
    var swiftUIShortcut: KeyboardShortcut? {
        let key = String(displayString.dropFirst(modifierString.count))
        guard key.count == 1, let scalar = key.unicodeScalars.first, scalar.isASCII,
              scalar.properties.isAlphabetic || (0x30...0x39).contains(scalar.value) else { return nil }
        var modifiers: SwiftUI.EventModifiers = []
        if self.modifiers & UInt32(cmdKey) != 0 { modifiers.insert(.command) }
        if self.modifiers & UInt32(optionKey) != 0 { modifiers.insert(.option) }
        if self.modifiers & UInt32(controlKey) != 0 { modifiers.insert(.control) }
        if self.modifiers & UInt32(shiftKey) != 0 { modifiers.insert(.shift) }
        return KeyboardShortcut(KeyEquivalent(Character(key.lowercased())), modifiers: modifiers)
    }
}
