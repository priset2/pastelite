import AppKit
import Carbon
import PasteCore

/// 基于 Carbon RegisterEventHotKey 的全局热键
public final class HotkeyManager {
    private static let signature: OSType = {
        // 'PLTX'
        let chars: [UInt8] = [0x50, 0x4C, 0x54, 0x58]
        return OSType(chars[0]) << 24 | OSType(chars[1]) << 16 | OSType(chars[2]) << 8 | OSType(chars[3])
    }()
    private static let hotkeyID = UInt32(1)

    private var handlerRef: EventHandlerRef?
    private var hotkeyRef: EventHotKeyRef?
    private var action: (() -> Void)?
    public private(set) var currentHotkey: Hotkey?

    public init() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let userData = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData -> OSStatus in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, id.signature == HotkeyManager.signature, id.id == HotkeyManager.hotkeyID else {
                return OSStatus(eventNotHandledErr)
            }
            let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
            manager.dispatch()
            return noErr
        }, 1, &eventType, userData, &handlerRef)
    }

    deinit {
        unregister()
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }

    /// 注册（替换）热键。返回 false 表示该组合已被其他应用占用。
    @discardableResult
    public func register(_ hotkey: Hotkey, action: @escaping () -> Void) -> Bool {
        unregister()
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(hotkey.keyCode), UInt32(hotkey.modifiers),
                                        EventHotKeyID(signature: Self.signature, id: Self.hotkeyID),
                                        GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else {
            Log.app.error("注册热键 \(hotkey.displayString, privacy: .public) 失败: \(status, privacy: .public)")
            return false
        }
        hotkeyRef = ref
        currentHotkey = hotkey
        self.action = action
        return true
    }

    public func unregister() {
        if let hotkeyRef {
            UnregisterEventHotKey(hotkeyRef)
            self.hotkeyRef = nil
        }
        action = nil
    }

    private func dispatch() {
        let action = self.action
        DispatchQueue.main.async { action?() }
    }
}

/// 虚拟键码 → 显示字符
/// 中文等输入法下 TIS 可能取不到 Unicode 键盘布局数据，因此以 ANSI 键码表为主，TIS 仅作补充。
enum KeyCharacter {
    private static let ansiTable: [UInt32: String] = [
        UInt32(kVK_ANSI_A): "A", UInt32(kVK_ANSI_S): "S", UInt32(kVK_ANSI_D): "D", UInt32(kVK_ANSI_F): "F",
        UInt32(kVK_ANSI_G): "G", UInt32(kVK_ANSI_H): "H", UInt32(kVK_ANSI_J): "J", UInt32(kVK_ANSI_K): "K",
        UInt32(kVK_ANSI_L): "L", UInt32(kVK_ANSI_Z): "Z", UInt32(kVK_ANSI_X): "X", UInt32(kVK_ANSI_C): "C",
        UInt32(kVK_ANSI_V): "V", UInt32(kVK_ANSI_B): "B", UInt32(kVK_ANSI_N): "N", UInt32(kVK_ANSI_M): "M",
        UInt32(kVK_ANSI_Q): "Q", UInt32(kVK_ANSI_W): "W", UInt32(kVK_ANSI_E): "E", UInt32(kVK_ANSI_R): "R",
        UInt32(kVK_ANSI_T): "T", UInt32(kVK_ANSI_Y): "Y", UInt32(kVK_ANSI_U): "U", UInt32(kVK_ANSI_I): "I",
        UInt32(kVK_ANSI_O): "O", UInt32(kVK_ANSI_P): "P",
        UInt32(kVK_ANSI_0): "0", UInt32(kVK_ANSI_1): "1", UInt32(kVK_ANSI_2): "2", UInt32(kVK_ANSI_3): "3",
        UInt32(kVK_ANSI_4): "4", UInt32(kVK_ANSI_5): "5", UInt32(kVK_ANSI_6): "6", UInt32(kVK_ANSI_7): "7",
        UInt32(kVK_ANSI_8): "8", UInt32(kVK_ANSI_9): "9",
        UInt32(kVK_ANSI_Semicolon): ";", UInt32(kVK_ANSI_Quote): "'", UInt32(kVK_ANSI_Grave): "`",
        UInt32(kVK_ANSI_Comma): ",", UInt32(kVK_ANSI_Period): ".", UInt32(kVK_ANSI_Slash): "/",
        UInt32(kVK_ANSI_Backslash): "\\", UInt32(kVK_ANSI_LeftBracket): "[", UInt32(kVK_ANSI_RightBracket): "]",
        UInt32(kVK_ANSI_KeypadDecimal): ".", UInt32(kVK_ANSI_KeypadMultiply): "*", UInt32(kVK_ANSI_KeypadPlus): "+",
        UInt32(kVK_ANSI_KeypadDivide): "/", UInt32(kVK_ANSI_KeypadEnter): "↵", UInt32(kVK_ANSI_KeypadEquals): "=",
        UInt32(kVK_Space): "空格", UInt32(kVK_Return): "↵", UInt32(kVK_Tab): "⇥", UInt32(kVK_Delete): "⌫",
        UInt32(kVK_Escape): "⎋", UInt32(kVK_LeftArrow): "←", UInt32(kVK_RightArrow): "→",
        UInt32(kVK_UpArrow): "↑", UInt32(kVK_DownArrow): "↓", UInt32(kVK_Home): "↖", UInt32(kVK_End): "↘",
        UInt32(kVK_PageUp): "⇞", UInt32(kVK_PageDown): "⇟", UInt32(kVK_ForwardDelete): "⌦",
        UInt32(kVK_F1): "F1", UInt32(kVK_F2): "F2", UInt32(kVK_F3): "F3", UInt32(kVK_F4): "F4",
        UInt32(kVK_F5): "F5", UInt32(kVK_F6): "F6", UInt32(kVK_F7): "F7", UInt32(kVK_F8): "F8",
        UInt32(kVK_F9): "F9", UInt32(kVK_F10): "F10", UInt32(kVK_F11): "F11", UInt32(kVK_F12): "F12",
    ]

    static func string(for keyCode: UInt32) -> String {
        if let character = ansiTable[keyCode] { return character }
        if let translated = translate(keyCode, source: TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue()) {
            return translated
        }
        return "键(\(keyCode))"
    }

    /// 通过当前键盘布局翻译（非 ANSI 键位时使用）
    private static func translate(_ keyCode: UInt32, source: TISInputSource?) -> String? {
        guard let source,
              let layoutData = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)?
                .assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
        var deadKeyState: UInt32 = 0
        let maxLength = 4
        var length = 0
        var characters = [UniChar](repeating: 0, count: maxLength)
        let status = UCKeyTranslate(layoutData, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0,
                                   UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                                   &deadKeyState, maxLength, &length, &characters)
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: characters, count: length).uppercased()
    }
}
