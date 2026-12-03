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

/// 虚拟键码 → 当前键盘布局下的显示字符
enum KeyCharacter {
    private static let fallback: [UInt32: String] = [
        UInt32(kVK_Space): "空格", UInt32(kVK_Return): "↵", UInt32(kVK_Tab): "⇥",
        UInt32(kVK_Delete): "⌫", UInt32(kVK_Escape): "⎋", UInt32(kVK_LeftArrow): "←",
        UInt32(kVK_RightArrow): "→", UInt32(kVK_UpArrow): "↑", UInt32(kVK_DownArrow): "↓",
    ]

    static func string(for keyCode: UInt32) -> String {
        if let current = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue() {
            if let layoutData = TISGetInputSourceProperty(current, kTISPropertyUnicodeKeyLayoutData)?
                .assumingMemoryBound(to: UCKeyboardLayout.self) {
                var deadKeyState: UInt32 = 0
                let maxLength = 4
                var length = 0
                var characters = [UniChar](repeating: 0, count: maxLength)
                let status = UCKeyTranslate(layoutData, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0,
                                           UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                                           &deadKeyState, maxLength, &length, &characters)
                if status == noErr, length > 0 {
                    return String(utf16CodeUnits: characters, count: length).uppercased()
                }
            }
        }
        return fallback[keyCode] ?? "键(\(keyCode))"
    }
}
