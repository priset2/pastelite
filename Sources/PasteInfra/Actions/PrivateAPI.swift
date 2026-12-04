import AppKit
import CoreAudio
import CoreGraphics
import Darwin
import Foundation

/// 系统私有框架的薄封装。取不到符号时安全返回 nil，由调用方给出提示。
enum PrivateAPI {
    private static func load(_ framework: String, _ symbol: String) -> UnsafeMutableRawPointer? {
        guard let handle = dlopen(framework, RTLD_NOW) else { return nil }
        return dlsym(handle, symbol)
    }

    // MARK: - 蓝牙（IOBluetooth）

    private static let bluetoothFramework = "/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth"

    static func bluetoothPower() -> Bool? {
        guard let pointer = load(bluetoothFramework, "IOBluetoothPreferenceGetControllerPowerState") else { return nil }
        typealias Function = @convention(c) () -> Int32
        return unsafeBitCast(pointer, to: Function.self)() != 0
    }

    static func setBluetoothPower(_ on: Bool) -> Bool {
        guard let pointer = load(bluetoothFramework, "IOBluetoothPreferenceSetControllerPowerState") else { return false }
        typealias Function = @convention(c) (Int32) -> Void
        unsafeBitCast(pointer, to: Function.self)(on ? 1 : 0)
        return true
    }

    // MARK: - 亮度（DisplayServices）

    private static let displayFramework = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"

    static func brightness() -> Double? {
        guard let pointer = load(displayFramework, "DisplayServicesGetBrightness") else { return nil }
        typealias Function = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
        var value: Float = 0
        let status = unsafeBitCast(pointer, to: Function.self)(CGMainDisplayID(), &value)
        return status == 0 ? Double(value) : nil
    }

    static func setBrightness(_ level: Double) -> Bool {
        guard let pointer = load(displayFramework, "DisplayServicesSetBrightness") else { return false }
        typealias Function = @convention(c) (CGDirectDisplayID, Float) -> Int32
        let clamped = Float(min(max(level, 0), 1))
        _ = unsafeBitCast(pointer, to: Function.self)(CGMainDisplayID(), clamped)
        return true
    }

    // MARK: - 夜览（CoreBrightness，私有 API）

    static var nightShiftAvailable: Bool { NSClassFromString("CBBlueLightClient") != nil }

    static func setNightShift(_ on: Bool) -> Bool {
        guard let type = NSClassFromString("CBBlueLightClient") as? NSObject.Type else { return false }
        let client = type.init()
        let selector = NSSelectorFromString("setEnabled:")
        guard client.responds(to: selector) else { return false }
        let method = client.method(for: selector)
        typealias Function = @convention(c) (AnyObject, Selector, Bool) -> Bool
        _ = unsafeBitCast(method, to: Function.self)(client, selector, on)
        return true
    }
}

/// 默认输入设备的音量（用于「麦克风静音」）
enum AudioHardware {
    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func defaultInputDevice() -> AudioDeviceID? {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var property = address(kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &size, &device)
        return status == noErr && device != 0 ? device : nil
    }

    static func inputVolume() -> Float? {
        guard let device = defaultInputDevice() else { return nil }
        for element in [kAudioObjectPropertyElementMain, 1] as [AudioObjectPropertyElement] {
            var property = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: element
            )
            guard AudioObjectHasProperty(device, &property) else { continue }
            var volume: Float = 0
            var size = UInt32(MemoryLayout<Float>.size)
            if AudioObjectGetPropertyData(device, &property, 0, nil, &size, &volume) == noErr {
                return volume
            }
        }
        return nil
    }

    @discardableResult
    static func setInputVolume(_ value: Float) -> Bool {
        guard let device = defaultInputDevice() else { return false }
        let clamped = min(max(value, 0), 1)
        var applied = false
        for element in [kAudioObjectPropertyElementMain, 1] as [AudioObjectPropertyElement] {
            var property = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: element
            )
            guard AudioObjectHasProperty(device, &property) else { continue }
            var volume = clamped
            if AudioObjectSetPropertyData(device, &property, 0, nil, UInt32(MemoryLayout<Float>.size), &volume) == noErr {
                applied = true
            }
        }
        return applied
    }
}
